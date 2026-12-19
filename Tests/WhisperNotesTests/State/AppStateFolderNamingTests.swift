import Foundation
import Testing
@testable import WhisperNotesLib

@MainActor
final class AppStateFolderNamingTests {
    let temp: TemporaryDirectory
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        appState = AppState(
            db: Database(path: temp.path("test.db")), notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("notes"))
        )
    }

    /// Like Finder: the folder exists at once and its name is ready to type.
    @Test func aNewFolderStartsWithItsNameInEditing() throws {
        appState.newFolder()
        let folder = try #require(appState.folders.first)
        #expect(folder.name == "New Folder")
        #expect(appState.folderBeingRenamed == folder.id)
    }

    @Test func aTypedNameRenamesTheFolder() throws {
        appState.newFolder()
        let folder = try #require(appState.folders.first)
        appState.finishRenamingFolder(folder.id, to: "Meetings")
        #expect(appState.folders.map(\.name) == ["Meetings"])
        #expect(appState.folderBeingRenamed == nil)
    }

    /// Esc, and a name left empty, keep the folder as it was.
    @Test(arguments: [nil, "", "   "])
    func noNameKeepsTheFolder(name: String?) {
        let folder = appState.createFolder(name: "Work")
        appState.folderBeingRenamed = folder.id
        appState.finishRenamingFolder(folder.id, to: name)
        #expect(appState.folders.map(\.name) == ["Work"])
        #expect(appState.folderBeingRenamed == nil)
    }
}
