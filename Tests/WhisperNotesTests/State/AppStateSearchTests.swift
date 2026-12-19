import Foundation
import Testing
@testable import WhisperNotesLib

/// The notes list while a search is active: which notes it shows and in which order.
@MainActor
final class AppStateSearchTests {
    let temp: TemporaryDirectory
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        appState = AppState(
            db: Database(path: temp.path("test.db")), notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("notes"))
        )
    }

    @discardableResult
    private func note(_ title: String, _ content: String = "", folder: UUID? = nil) throws -> UUID {
        try #require(appState.createTranscription(title: title, content: content, folderId: folder, duration: 0, audioFilename: nil))
    }

    private var listed: [String] {
        appState.filteredTranscriptions.map(\.title)
    }

    /// The first key after launch finds every note folded, instead of folding the library on the main thread.
    @Test func launchPreparesTheSearchIndexInTheBackground() async throws {
        try note("Uno", "la riunione sul budget")
        try note("Due", "niente di nuovo")

        appState.finishLaunch()

        await eventually { appState.searchIndex.foldedCount == 2 }
        appState.searchText = "budget"
        #expect(listed == ["Uno"])
    }

    /// Notes are created oldest first, so the list without a search is newest first.
    @Test func titleMatchesComeFirstThenTagMatchesThenTextMatchesEachNewestFirst() throws {
        try note("Old title deploy")
        try note("Text only", "il deploy di ieri")
        let tagged = try note("Tagged")
        try note("New title Deploy")
        try note("Unrelated", "niente")
        appState.addTag(appState.createTag(name: "deploy", color: "#0A84FF"), toNotes: [tagged])

        appState.searchText = "deploy"

        #expect(listed == ["New title Deploy", "Old title deploy", "Tagged", "Text only"])
    }

    @Test func theSearchAppliesWithinTheSidebarSelection() throws {
        let work = appState.createFolder(name: "Work").id
        try note("Budget at home")
        try note("Budget at work", folder: work)
        appState.sidebarSelection = .folder(work)

        appState.searchText = "budget"

        #expect(listed == ["Budget at work"])
    }

    @Test func anEditedNoteIsFoundByItsNewTextAtOnce() throws {
        let id = try note("Call", "old words")
        appState.searchText = "nuove"
        #expect(listed.isEmpty)

        var edited = try #require(appState.transcriptions.first { $0.id == id })
        edited.content = "parole nuove"
        appState.updateTranscription(edited)

        #expect(listed == ["Call"])
        appState.searchText = "old"
        #expect(listed.isEmpty)
    }

    @Test func aDeletedNoteIsNoLongerFound() throws {
        let id = try note("Budget")
        appState.searchText = "budget"
        #expect(listed == ["Budget"])

        appState.deleteNotes([id])

        #expect(listed.isEmpty)
    }
}
