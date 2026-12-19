import Foundation

/// Tags: create, rename, recolor and delete. A tag's name is in the front matter of every note that carries it, so a
/// rename or a delete writes those notes' Markdown again.
extension AppState {
    /// The name as stored: trimmed and at most 50 characters; nil when nothing is left.
    private static func tagName(from typed: String) -> String? {
        let name = String(typed.trimmingCharacters(in: .whitespaces).prefix(50))
        return name.isEmpty ? nil : name
    }

    /// Names that differ only in capital letters are one tag, as in Obsidian.
    private func tag(named name: String, except id: UUID? = nil) -> Tag? {
        tags.first { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    func noteCount(withTag id: UUID) -> Int {
        transcriptions.lazy.filter { $0.tags.contains { $0.id == id } }.count
    }

    /// A name that exists already means that tag.
    @discardableResult
    func createTag(name: String, color: String) -> Tag {
        let name = Self.tagName(from: name) ?? "Untitled Tag"
        if let existing = tag(named: name) {
            return existing
        }
        let t = Tag(id: UUID(), name: name, color: color)
        guard persist({ try db.insertTag(t) }) else { return t }
        reload()
        return t
    }

    /// nil (Esc), an empty name or the same name leave the tag as it is.
    func finishRenamingTag(_ id: UUID, to name: String?) {
        guard let name, let tag = tags.first(where: { $0.id == id }) else { return }
        renameTag(tag, to: name)
    }

    func renameTag(_ tag: Tag, to typed: String) {
        guard let name = Self.tagName(from: typed), name != tag.name else { return }
        if let other = self.tag(named: name, except: tag.id) {
            errorMessage = "There is already a tag named \u{201C}\(other.name)\u{201D}. Choose another name."
            return
        }
        var renamed = tag
        renamed.name = name
        guard persist({ try db.updateTag(renamed) }) else { return }
        reload()
        rewriteMarkdown(ofNotesWith: tag.id)
    }

    func recolorTag(_ tag: Tag, to color: String) {
        var recolored = tag
        recolored.color = color
        guard color != tag.color, persist({ try db.updateTag(recolored) }) else { return }
        reload()
    }

    func confirmDeleteTag(_ tag: Tag) {
        tagToDelete = tag
    }

    func executeDeleteTag() {
        guard let tag = tagToDelete else { return }
        deleteTag(tag)
        tagToDelete = nil
    }

    /// The notes keep everything but the tag.
    func deleteTag(_ tag: Tag) {
        let carriers = Set(transcriptions.filter { $0.tags.contains { $0.id == tag.id } }.map(\.id))
        guard persist({ try db.deleteTag(tag.id) }) else { return }
        if sidebarSelection == .tag(tag.id) {
            sidebarSelection = .all
        }
        reload()
        for note in transcriptions where carriers.contains(note.id) {
            notesFolder.write(note, folderName: folderName(for: note.folderId))
        }
    }

    private func rewriteMarkdown(ofNotesWith tagId: UUID) {
        for note in transcriptions where note.tags.contains(where: { $0.id == tagId }) {
            notesFolder.write(note, folderName: folderName(for: note.folderId))
        }
    }

    func addTag(_ tag: Tag, to transcription: Transcription) {
        addTag(tag, toNotes: [transcription.id])
    }

    func removeTag(_ tag: Tag, from transcription: Transcription) {
        removeTag(tag, fromNotes: [transcription.id])
    }
}
