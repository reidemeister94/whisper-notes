import Foundation

/// Several selected notes: select all, and the actions that apply to every one of them.
extension AppState {
    /// The selected notes in list order.
    var selectedNotes: [Transcription] {
        transcriptions.filter { selectedNoteIds.contains($0.id) }
    }

    /// Cmd+A in the notes list: every note the list shows under the current folder, tag and search.
    func selectAllNotes() {
        selectedNoteIds = Set(filteredTranscriptions.map(\.id))
    }

    func moveNotes(_ ids: Set<UUID>, toFolder folderId: UUID?) {
        updateNotes(ids) { $0.folderId = folderId }
    }

    func addTag(_ tag: Tag, toNotes ids: Set<UUID>) {
        updateNotes(ids) { note in
            if !note.tags.contains(where: { $0.id == tag.id }) {
                note.tags.append(tag)
            }
        }
    }

    /// Cmd+D. Like Finder's tags: favorites all of them unless every one already is.
    public func toggleFavoriteSelected() {
        toggleFavorite(selectedNoteIds)
    }

    func toggleFavorite(_ ids: Set<UUID>) {
        let favorite = !areAllFavorites(ids)
        updateNotes(ids) { $0.isFavorite = favorite }
    }

    func areAllFavorites(_ ids: Set<UUID>) -> Bool {
        transcriptions.lazy.filter { ids.contains($0.id) }.allSatisfy(\.isFavorite)
    }

    /// The selected notes travel together when the dragged row is one of them.
    func dragPayload(for id: UUID) -> String {
        guard selectedNoteIds.contains(id) else { return id.uuidString }
        return selectedNotes.map(\.id.uuidString).joined(separator: "\n")
    }

    /// Accepts payloads from `dragPayload(for:)`: one id per line.
    func handleDrop(uuidStrings: [String], targetFolderId: UUID?) -> Bool {
        let ids = uuidStrings.flatMap { $0.split(separator: "\n") }.compactMap { UUID(uuidString: String($0)) }
        moveNotes(Set(ids), toFolder: targetFolderId)
        return !uuidStrings.isEmpty
    }

    /// One Markdown file per note, named after its title; a name already taken gets the id's first characters.
    func exportNotes(_ ids: Set<UUID>, to directory: URL) throws {
        let fm = FileManager.default
        for note in transcriptions where ids.contains(note.id) {
            let base = note.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            var url = directory.appendingPathComponent("\(base).md")
            if fm.fileExists(atPath: url.path) {
                url = directory.appendingPathComponent("\(base) \(note.id.uuidString.prefix(8)).md")
            }
            try Self.markdown(title: note.title, content: note.content).write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static func markdown(title: String, content: String) -> String {
        "# \(title)\n\n\(content)\n"
    }

    /// One transaction, one Markdown write per changed note and one reload, however many notes change.
    private func updateNotes(_ ids: Set<UUID>, _ change: (inout Transcription) -> Void) {
        let now = Date()
        let pairs: [(old: Transcription, new: Transcription)] = transcriptions.compactMap { old in
            guard ids.contains(old.id) else { return nil }
            var new = old
            change(&new)
            guard new != old else { return nil }
            new.updatedAt = now
            return (old, new)
        }
        guard !pairs.isEmpty, persist({ try db.updateTranscriptions(pairs.map(\.new)) }) else { return }
        for (old, new) in pairs {
            notesFolder.write(
                new, folderName: folderName(for: new.folderId),
                previousTitle: old.title, previousFolderName: folderName(for: old.folderId)
            )
        }
        reload()
    }
}
