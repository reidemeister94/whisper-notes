import Foundation
import Testing
@testable import WhisperNotesLib

/// Managing tags from the sidebar: rename, recolor and delete after a confirmation.
@MainActor
final class AppStateTagTests {
    let temp: TemporaryDirectory
    let notesDir: URL
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        notesDir = temp.url.appendingPathComponent("notes")
        appState = AppState(db: Database(path: temp.path("test.db")), notesFolder: NotesFolder(baseURL: notesDir))
    }

    private func note(_ title: String, tagged tag: Tag) throws -> UUID {
        let id = try #require(appState.createTranscription(title: title, content: "", folderId: nil, duration: 0, audioFilename: nil))
        appState.addTag(tag, toNotes: [id])
        return id
    }

    private func markdown(of id: UUID) throws -> String {
        let note = try #require(appState.transcriptions.first { $0.id == id })
        return try String(contentsOf: appState.markdownURL(of: note), encoding: .utf8)
    }

    // MARK: - Rename

    @Test func renamingATagRenamesItOnEveryNoteAndInTheirMarkdown() throws {
        let tag = appState.createTag(name: "lavoro", color: "#0A84FF")
        let id = try note("Call", tagged: tag)

        appState.renameTag(tag, to: "  work  ")

        #expect(appState.tags.map(\.name) == ["work"])
        #expect(appState.transcriptions.first { $0.id == id }?.tags.map(\.name) == ["work"])
        #expect(try markdown(of: id).contains("tags: [\"work\"]"))
    }

    @Test func aRenamedTagIsFoundBySearchUnderItsNewName() throws {
        let tag = appState.createTag(name: "lavoro", color: "#0A84FF")
        _ = try note("Call", tagged: tag)
        appState.searchText = "work"
        #expect(appState.filteredTranscriptions.isEmpty)

        appState.renameTag(tag, to: "work")

        #expect(appState.filteredTranscriptions.map(\.title) == ["Call"])
    }

    @Test(arguments: ["Work", "work", " WORK "])
    func aRenameToAnotherTagsNameIsRefused(name: String) throws {
        appState.createTag(name: "Work", color: "#0A84FF")
        let other = appState.createTag(name: "Home", color: "#0A84FF")

        appState.renameTag(other, to: name)

        #expect(appState.tags.map(\.name) == ["Home", "Work"])
        #expect(try #require(appState.errorMessage).contains("\u{201C}Work\u{201D}"))
    }

    @Test func aTagCanChangeTheCaseOfItsOwnName() {
        let tag = appState.createTag(name: "work", color: "#0A84FF")

        appState.renameTag(tag, to: "Work")

        #expect(appState.tags.map(\.name) == ["Work"])
        #expect(appState.errorMessage == nil)
    }

    @Test(arguments: [nil, "", "   "])
    func noNameKeepsTheTag(name: String?) {
        let tag = appState.createTag(name: "Work", color: "#0A84FF")

        appState.finishRenamingTag(tag.id, to: name)

        #expect(appState.tags.map(\.name) == ["Work"])
    }

    /// The new-tag field and the tag picker: a name that exists means that tag, not a second one the database refuses.
    @Test func creatingATagThatExistsReturnsTheExistingOne() {
        let work = appState.createTag(name: "Work", color: "#0A84FF")

        let again = appState.createTag(name: "work", color: "#FF453A")

        #expect(again == work)
        #expect(appState.tags == [work])
    }

    // MARK: - Recolor

    @Test func recoloringATagChangesItEverywhere() throws {
        let tag = appState.createTag(name: "Work", color: "#0A84FF")
        let id = try note("Call", tagged: tag)

        appState.recolorTag(tag, to: "#FF453A")

        #expect(appState.tags.map(\.color) == ["#FF453A"])
        #expect(appState.transcriptions.first { $0.id == id }?.tags.map(\.color) == ["#FF453A"])
    }

    // MARK: - Delete

    @Test func deletingATagAsksFirstAndSaysHowManyNotesCarryIt() throws {
        let tag = appState.createTag(name: "Work", color: "#0A84FF")
        _ = try note("A", tagged: tag)
        _ = try note("B", tagged: tag)

        appState.confirmDeleteTag(tag)

        #expect(appState.tags == [tag])
        #expect(appState.tagToDelete == tag)
        #expect(appState.noteCount(withTag: tag.id) == 2)
    }

    @Test func confirmingTheDeleteRemovesTheTagFromTheNotesAndTheirMarkdown() throws {
        let tag = appState.createTag(name: "Work", color: "#0A84FF")
        let id = try note("A", tagged: tag)
        appState.sidebarSelection = .tag(tag.id)
        appState.confirmDeleteTag(tag)

        appState.executeDeleteTag()

        #expect(appState.tags.isEmpty)
        #expect(appState.tagToDelete == nil)
        #expect(appState.sidebarSelection == .all)
        #expect(appState.transcriptions.first { $0.id == id }?.tags.isEmpty == true)
        #expect(try !markdown(of: id).contains("tags:"))
    }
}
