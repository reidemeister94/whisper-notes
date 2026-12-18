import Foundation
import Testing
@testable import WhisperNotesLib

/// Several notes selected at once: select all, batch delete, move, tag, favorite and export.
@MainActor
final class AppStateSelectionTests {
    let temp: TemporaryDirectory
    let notesDir: URL
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        notesDir = temp.url.appendingPathComponent("notes")
        appState = AppState(db: Database(path: temp.path("test.db")), notesFolder: NotesFolder(baseURL: notesDir))
    }

    @discardableResult
    private func note(_ title: String, content: String = "", folder: UUID? = nil, audio: String? = nil) throws -> UUID {
        try #require(appState.createTranscription(
            title: title, content: content, folderId: folder, duration: 0, audioFilename: audio
        ))
    }

    private func stored(_ id: UUID) -> Transcription? {
        appState.transcriptions.first { $0.id == id }
    }

    private var markdownFiles: [String] {
        let files = FileManager.default.enumerator(atPath: notesDir.path)?.allObjects as? [String] ?? []
        return files.filter { $0.hasSuffix(".md") }.sorted()
    }

    // MARK: - Selection model

    @Test func oneSelectedNoteIsTheEditedNoteAndSeveralAreNot() throws {
        let a = try note("A")
        let b = try note("B")

        appState.selectedNoteIds = [a]
        #expect(appState.selectedTranscriptionId == a)
        #expect(appState.selectedTranscription?.title == "A")

        appState.selectedNoteIds = [a, b]
        #expect(appState.selectedTranscriptionId == nil)
        #expect(appState.selectedTranscription == nil)
        #expect(Set(appState.selectedNotes.map(\.id)) == [a, b])

        appState.selectedTranscriptionId = b
        #expect(appState.selectedNoteIds == [b])
        appState.selectedTranscriptionId = nil
        #expect(appState.selectedNoteIds.isEmpty)
    }

    @Test func extendingTheSelectionSavesTheDraftAndEmptiesTheEditor() throws {
        let a = try note("A")
        let b = try note("B")
        appState.selectedTranscriptionId = a
        appState.draftContent = "typed"

        appState.selectedNoteIds = [a, b]

        #expect(stored(a)?.content == "typed")
        #expect(!appState.hasUnsavedDraft)
        #expect(appState.draftTitle.isEmpty)
        #expect(appState.autosaveTask == nil)

        appState.selectedNoteIds = [b]
        #expect(appState.draftTitle == "B")
    }

    // MARK: - Select all

    @Test func selectAllSelectsEveryNoteOfTheCurrentList() throws {
        let folder = appState.createFolder(name: "Work")
        let tag = appState.createTag(name: "idea", color: "#FF453A")
        let a = try note("Alpha", folder: folder.id)
        let b = try note("Beta", content: "budget")
        let c = try note("Gamma", folder: folder.id)
        try appState.toggleFavorite(#require(stored(b)))
        try appState.addTag(tag, to: #require(stored(c)))

        let uncategorized = SidebarSelection.folder(SidebarSelection.uncategorizedFolderID)
        expectSelectAll(.all, "", selects: [a, b, c])
        expectSelectAll(.favorites, "", selects: [b])
        expectSelectAll(.recent, "", selects: [a, b, c])
        expectSelectAll(.folder(folder.id), "", selects: [a, c])
        expectSelectAll(uncategorized, "", selects: [b])
        expectSelectAll(.tag(tag.id), "", selects: [c])
        expectSelectAll(.all, "budg", selects: [b])
        expectSelectAll(.folder(folder.id), "gam", selects: [c])
    }

    private func expectSelectAll(_ sidebar: SidebarSelection, _ search: String, selects expected: Set<UUID>) {
        appState.sidebarSelection = sidebar
        appState.searchText = search
        appState.selectAllNotes()
        #expect(appState.selectedNoteIds == expected, "\(sidebar) \(search)")
    }

    @Test func selectAllSavesTheDraftOfTheOpenNote() throws {
        let a = try note("A")
        try note("B")
        appState.selectedTranscriptionId = a
        appState.draftTitle = "A renamed"

        appState.selectAllNotes()

        #expect(stored(a)?.title == "A renamed")
        #expect(appState.selectedNoteIds.count == 2)
    }

    @Test func hiddenNotesLeaveTheSelection() throws {
        let folder = appState.createFolder(name: "Work")
        let a = try note("Alpha", folder: folder.id)
        let b = try note("Beta")
        appState.sidebarSelection = .all
        appState.selectAllNotes()

        appState.searchText = "alp"
        #expect(appState.selectedNoteIds == [a])

        appState.searchText = ""
        appState.selectedNoteIds = [a, b]
        appState.sidebarSelection = .folder(folder.id)
        #expect(appState.selectedNoteIds == [a])
    }

    // MARK: - Delete

    @Test func deleteAsksOnceForTheWholeSelection() throws {
        let a = try note("A")
        let b = try note("B")
        appState.selectedNoteIds = [a, b]

        appState.deleteSelectedItem()

        #expect(appState.notesToDelete == [a, b])
        #expect(appState.folderToDelete == nil)
        #expect(appState.transcriptions.count == 2)
    }

    @Test func confirmedBatchDeleteRemovesRowsRecordingsAndMarkdown() throws {
        let audio = appState.db.audioDirectory
        try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
        for name in ["a.wav", "b.wav"] {
            try Data("RIFF".utf8).write(to: audio.appendingPathComponent(name))
        }
        let folder = appState.createFolder(name: "Work")
        let a = try note("A", folder: folder.id, audio: "a.wav")
        let b = try note("B", audio: "b.wav")
        let kept = try note("Kept")
        appState.sidebarSelection = .all
        appState.selectedNoteIds = [a, b]

        appState.deleteSelectedItem()
        appState.executeDeleteNotes()

        #expect(appState.transcriptions.map(\.id) == [kept])
        #expect(appState.db.fetchTranscriptions().map(\.id) == [kept])
        #expect(try FileManager.default.contentsOfDirectory(atPath: audio.path).isEmpty)
        #expect(markdownFiles.count == 1)
        #expect(markdownFiles.first?.hasPrefix("Kept") == true)
        #expect(appState.selectedNoteIds.isEmpty)
        #expect(appState.notesToDelete == nil)
    }

    @Test func batchDeleteDiscardsThePendingEditOfADeletedNote() throws {
        let a = try note("A")
        appState.selectedTranscriptionId = a
        appState.draftTitle = "Renamed"

        appState.deleteNotes([a])

        #expect(appState.transcriptions.isEmpty)
        #expect(markdownFiles.isEmpty)
    }

    // MARK: - Batch changes

    @Test func moveTagAndFavoriteApplyToEverySelectedNote() throws {
        let folder = appState.createFolder(name: "Work")
        let tag = appState.createTag(name: "idea", color: "#FF453A")
        let a = try note("A")
        let b = try note("B")
        let other = try note("Other")
        appState.selectedNoteIds = [a, b]

        appState.moveNotes([a, b], toFolder: folder.id)
        appState.addTag(tag, toNotes: [a, b])
        appState.toggleFavoriteSelected()

        for id in [a, b] {
            #expect(stored(id)?.folderId == folder.id)
            #expect(stored(id)?.tags.map(\.id) == [tag.id])
            #expect(stored(id)?.isFavorite == true)
        }
        #expect(stored(other)?.folderId == nil)
        #expect(stored(other)?.isFavorite == false)
        #expect(markdownFiles.filter { $0.hasPrefix("Work/") }.count == 2)
        #expect(appState.selectedNoteIds == [a, b])
    }

    @Test func favoriteTogglesOffOnlyWhenEverySelectedNoteIsAFavorite() throws {
        let a = try note("A")
        let b = try note("B")
        try appState.toggleFavorite(#require(stored(a)))
        appState.selectedNoteIds = [a, b]

        appState.toggleFavoriteSelected()
        #expect(stored(a)?.isFavorite == true)
        #expect(stored(b)?.isFavorite == true)

        appState.toggleFavoriteSelected()
        #expect(stored(a)?.isFavorite == false)
        #expect(stored(b)?.isFavorite == false)
    }

    // MARK: - Drag

    @Test func draggingASelectedNoteCarriesTheWholeSelection() throws {
        let folder = appState.createFolder(name: "Work")
        let a = try note("A")
        let b = try note("B")
        let c = try note("C")
        appState.selectedNoteIds = [a, b]

        let payload = appState.dragPayload(for: a)
        #expect(Set(payload.split(separator: "\n").map(String.init)) == [a.uuidString, b.uuidString])
        #expect(appState.dragPayload(for: c) == c.uuidString)

        #expect(appState.handleDrop(uuidStrings: [payload], targetFolderId: folder.id))
        #expect(stored(a)?.folderId == folder.id)
        #expect(stored(b)?.folderId == folder.id)
        #expect(stored(c)?.folderId == nil)
    }

    // MARK: - Export

    @Test func exportWritesOneMarkdownFilePerNoteWithoutOverwriting() throws {
        let a = try note("Same", content: "first")
        let b = try note("Same", content: "second")
        let destination = temp.url.appendingPathComponent("export")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        try appState.exportNotes([a, b], to: destination)

        let files = try FileManager.default.contentsOfDirectory(atPath: destination.path)
        #expect(files.count == 2)
        let texts = try files.map { try String(contentsOf: destination.appendingPathComponent($0), encoding: .utf8) }
        #expect(Set(texts) == ["# Same\n\nfirst\n", "# Same\n\nsecond\n"])
    }
}
