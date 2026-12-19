import Foundation

/// After a write of notes, the list takes the written notes instead of reading every note back: a full reload took
/// 12 ms at 5,000 notes and 50 ms at 20,000, and it ran on every autosave, favorite, tag change and transcription.
/// The written values are what the database now holds, so the list stays equal to it; tags keep the database's
/// order, by name. Folder counts are read again only when a note enters or leaves a folder.
extension AppState {
    func applyUpdated(_ notes: [Transcription]) {
        let written = Dictionary(notes.map { ($0.id, Self.stored($0)) }, uniquingKeysWith: { _, last in last })
        var list = transcriptions
        var foldersChanged = false
        for index in list.indices {
            guard let note = written[list[index].id] else { continue }
            foldersChanged = foldersChanged || note.folderId != list[index].folderId
            list[index] = note
        }
        finishListUpdate(list, foldersChanged: foldersChanged)
    }

    /// The list is newest first, as the database returns it.
    func applyInserted(_ note: Transcription) {
        var list = transcriptions
        list.insert(Self.stored(note), at: list.firstIndex { $0.createdAt < note.createdAt } ?? list.endIndex)
        finishListUpdate(list, foldersChanged: note.folderId != nil)
    }

    func applyDeleted(_ ids: Set<UUID>) {
        let foldersChanged = transcriptions.contains { ids.contains($0.id) && $0.folderId != nil }
        finishListUpdate(transcriptions.filter { !ids.contains($0.id) }, foldersChanged: foldersChanged)
    }

    private func finishListUpdate(_ list: [Transcription], foldersChanged: Bool) {
        Signposts.interval("List update") {
            transcriptions = list
            if foldersChanged {
                folders = db.fetchFolders()
            }
        }
        // As after a reload, an unedited draft follows the stored note.
        if !hasUnsavedDraft {
            loadDraft()
        }
    }

    /// The note as `fetchTranscriptions` would return it: each tag once, by name.
    private static func stored(_ note: Transcription) -> Transcription {
        var seen = Set<UUID>()
        var stored = note
        stored.tags = note.tags.filter { seen.insert($0.id).inserted }.sorted { $0.name < $1.name }
        return stored
    }
}
