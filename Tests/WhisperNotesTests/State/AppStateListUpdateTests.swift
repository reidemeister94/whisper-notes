import Foundation
import Testing
@testable import WhisperNotesLib

/// A write puts the written notes into the list without reading every note back; the list must stay what a
/// full read of the database returns.
@MainActor
final class AppStateListUpdateTests {
    let temp: TemporaryDirectory
    let db: Database
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        db = Database(path: temp.path("test.db"))
        appState = AppState(db: db, notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("notes")))
    }

    /// What the list shows of a note; `updatedAt` is stored to the millisecond, so it is left out.
    private struct Shown: Equatable {
        let id: UUID
        let title: String
        let content: String
        let folderId: UUID?
        let isFavorite: Bool
        let tags: [UUID]

        init(_ note: Transcription) {
            id = note.id
            title = note.title
            content = note.content
            folderId = note.folderId
            isFavorite = note.isFavorite
            tags = note.tags.map(\.id)
        }
    }

    /// Notes created in the same millisecond tie in the database's order, so the order is checked on its own.
    private func expectListMatchesDatabase(sourceLocation: SourceLocation = #_sourceLocation) {
        let byId = { (notes: [Transcription]) in notes.map(Shown.init).sorted { $0.id.uuidString < $1.id.uuidString } }
        #expect(byId(appState.transcriptions) == byId(db.fetchTranscriptions()), sourceLocation: sourceLocation)
        #expect(zip(appState.transcriptions, appState.transcriptions.dropFirst()).allSatisfy { $0.createdAt >= $1.createdAt })
        #expect(appState.folders == db.fetchFolders(), sourceLocation: sourceLocation)
    }

    @Test func createdNotesStayNewestFirst() {
        for title in ["First", "Second", "Third"] {
            appState.createTranscription(title: title, content: "", folderId: nil, duration: 0, audioFilename: nil)
        }
        #expect(appState.transcriptions.map(\.title) == ["Third", "Second", "First"])
        expectListMatchesDatabase()
    }

    @Test func movingANoteUpdatesTheFolderCounts() throws {
        let work = appState.createFolder(name: "Work")
        let home = appState.createFolder(name: "Home")
        let id = try #require(appState.createTranscription(title: "A", content: "", folderId: work.id, duration: 0, audioFilename: nil))
        #expect(appState.folders.first { $0.id == work.id }?.transcriptionCount == 1)
        appState.moveNotes([id], toFolder: home.id)
        #expect(appState.folders.first { $0.id == work.id }?.transcriptionCount == 0)
        #expect(appState.folders.first { $0.id == home.id }?.transcriptionCount == 1)
        expectListMatchesDatabase()
    }

    @Test func tagsKeepTheDatabaseOrder() throws {
        let zebra = appState.createTag(name: "zebra", color: "#FF453A")
        let alpha = appState.createTag(name: "alpha", color: "#30D158")
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        try appState.addTag(zebra, to: #require(appState.transcriptions.first))
        try appState.addTag(alpha, to: #require(appState.transcriptions.first))
        #expect(appState.transcriptions.first?.tags.map(\.name) == ["alpha", "zebra"])
        expectListMatchesDatabase()
    }

    @Test func batchChangesAndDeletesMatchTheDatabase() {
        let folder = appState.createFolder(name: "Work")
        for index in 0 ..< 4 {
            appState.createTranscription(title: "N\(index)", content: "", folderId: folder.id, duration: 0, audioFilename: nil)
        }
        let ids = Set(appState.transcriptions.prefix(2).map(\.id))
        appState.toggleFavorite(ids)
        expectListMatchesDatabase()
        appState.deleteNotes(ids)
        #expect(appState.transcriptions.count == 2)
        #expect(appState.folders.first?.transcriptionCount == 2)
        expectListMatchesDatabase()
    }

    @Test func anUneditedDraftFollowsAWrite() throws {
        let id = try #require(appState.createTranscription(title: "A", content: "old", folderId: nil, duration: 0, audioFilename: nil))
        var note = try #require(appState.transcriptions.first { $0.id == id })
        note.content = "new"
        appState.updateTranscription(note)
        #expect(appState.draftContent == "new")
    }

    // MARK: - Search

    @Test func aSearchSeesAnEditedNote() throws {
        appState.createTranscription(title: "A", content: "apples", folderId: nil, duration: 0, audioFilename: nil)
        appState.searchText = "pears"
        #expect(appState.filteredTranscriptions.isEmpty)
        var note = try #require(appState.transcriptions.first)
        note.content = "pears"
        appState.updateTranscription(note)
        #expect(appState.filteredTranscriptions.map(\.title) == ["A"])
    }

    @Test func theUnfilteredListIsTheNotesThemselves() {
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        #expect(appState.filteredTranscriptions == appState.transcriptions)
        appState.sidebarSelection = .favorites
        #expect(appState.filteredTranscriptions.isEmpty)
    }

    /// The list rebuilds when it may gain rows, and diffs when a change only removes them.
    @Test func theListRebuildsOnlyWhenItMayGainRows() {
        appState.createTranscription(title: "Nota", content: "", folderId: nil, duration: 0, audioFilename: nil)
        let generation = { () -> Int in
            _ = self.appState.filteredTranscriptions
            return self.appState.noteFilter.generation
        }
        let start = generation()
        for query in ["N", "No", "Nota"] {
            appState.searchText = query
        }
        appState.sidebarSelection = .favorites
        #expect(generation() == start)
        appState.searchText = "x Nota"
        #expect(generation() == start)
        appState.searchText = "No"
        #expect(generation() == start + 1)
        appState.sidebarSelection = .all
        #expect(generation() == start + 2)
    }
}
