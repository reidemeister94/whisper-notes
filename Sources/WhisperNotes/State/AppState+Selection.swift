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

    /// Cmd+C in the list and Copy Text: the texts in list order, separated by a blank line. The edited note is saved
    /// first, so its text is the one on screen.
    func copiedText(of ids: Set<UUID>) -> String {
        flushDraft()
        return transcriptions.filter { ids.contains($0.id) }.map(\.content).joined(separator: "\n\n")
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

    func removeTag(_ tag: Tag, fromNotes ids: Set<UUID>) {
        updateNotes(ids) { $0.tags.removeAll { $0.id == tag.id } }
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

    /// One transaction, one Markdown write per changed note and one list update, however many notes change.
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
        guard !pairs.isEmpty, persist({ try Signposts.interval("Save notes") { try db.updateTranscriptions(pairs.map(\.new)) } })
        else { return }
        for (old, new) in pairs {
            notesFolder.write(
                new, folderName: folderName(for: new.folderId),
                previousTitle: old.title, previousFolderName: folderName(for: old.folderId)
            )
        }
        applyUpdated(pairs.map(\.new))
    }
}
