import Foundation
import Testing
@testable import WhisperNotesLib

/// Several notes selected at once: select all, batch delete, move, tag and favorite.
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

    // MARK: - Copy

    /// Cmd+C in the list and Copy Text: the texts in list order, newest first, the edited one as typed.
    @Test func copiedTextJoinsTheSelectedNotesWithTheEditorsUnsavedText() throws {
        try note("Other", content: "not selected")
        let older = try note("Older", content: "first")
        let newer = try note("Newer", content: "second")
        appState.draftContent = "second, edited"

        #expect(appState.copiedText(of: [older, newer]) == "second, edited\n\nfirst")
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

    // MARK: - A new note

    private func expectTheListShowsTheSelection() {
        let listed = Set(appState.filteredTranscriptions.map(\.id))
        #expect(!appState.selectedNoteIds.isEmpty)
        #expect(appState.selectedNoteIds.isSubset(of: listed))
    }

    /// An import while a tag, Favorites or a search is shown: the new note is selected, so the list must show it.
    @Test func aNewNoteHiddenByATagOrFavoritesShowsAllNotes() throws {
        let tag = appState.createTag(name: "Work", color: "#0A84FF")
        appState.sidebarSelection = .tag(tag.id)
        let id = try note("Imported")
        #expect(appState.sidebarSelection == .all)
        #expect(appState.selectedNoteIds == [id])
        expectTheListShowsTheSelection()

        appState.sidebarSelection = .favorites
        try note("Another")
        #expect(appState.sidebarSelection == .all)
        expectTheListShowsTheSelection()
    }

    @Test func aNewNoteTheSearchHidesClearsTheSearch() throws {
        try note("Budget")
        appState.searchText = "budget"

        try note("Recording 2026-12-19 10:00")

        #expect(appState.searchText.isEmpty)
        expectTheListShowsTheSelection()
    }

    @Test func aNewNoteTheSearchFindsKeepsTheSearch() throws {
        appState.searchText = "budget"

        try note("Budget call")

        #expect(appState.searchText == "budget")
        expectTheListShowsTheSelection()
    }

    /// A take saved from the sheet into a folder opens that folder, as before.
    @Test func aNewNoteInAFolderOpensTheFolder() throws {
        let work = appState.createFolder(name: "Work").id
        let tag = appState.createTag(name: "Later", color: "#0A84FF")
        appState.sidebarSelection = .tag(tag.id)

        try note("Call", folder: work)

        #expect(appState.sidebarSelection == .folder(work))
        expectTheListShowsTheSelection()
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
}
