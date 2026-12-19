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

    // MARK: - One name, one directory

    /// The notes folder lives on a volume that ignores letter case (APFS by default), and the export drops the
    /// characters file names cannot hold, so these names would all be one directory on disk.
    @Test(arguments: ["Work", "work", "WORK", " Work ", "Wo/rk", "Work:", ".Work"])
    func aRenameToANameThatSharesTheDirectoryIsRefused(name: String) throws {
        appState.createFolder(name: "Work")
        let other = appState.createFolder(name: "Home")

        appState.finishRenamingFolder(other.id, to: name)

        #expect(appState.folders.map(\.name).sorted() == ["Home", "Work"])
        let message = try #require(appState.errorMessage)
        #expect(message.contains("\u{201C}Work\u{201D}"))
    }

    /// Accents make a different directory name, so "Citta" and "Città" are two folders.
    @Test func aNameThatDiffersByAnAccentIsAnotherFolder() {
        appState.createFolder(name: "Città")
        let other = appState.createFolder(name: "Home")

        appState.finishRenamingFolder(other.id, to: "Citta")

        #expect(appState.folders.map(\.name).sorted() == ["Citta", "Città"])
        #expect(appState.errorMessage == nil)
    }

    @Test func aFolderCanChangeTheCaseOfItsOwnName() {
        let folder = appState.createFolder(name: "work")

        appState.finishRenamingFolder(folder.id, to: "Work")

        #expect(appState.folders.map(\.name) == ["Work"])
        #expect(appState.errorMessage == nil)
    }

    /// The recording sheet's new-folder field: a name that exists means that folder.
    @Test func creatingAFolderThatExistsReturnsTheExistingOne() {
        let work = appState.createFolder(name: "Work")

        let again = appState.createFolder(name: "work")

        #expect(again.id == work.id)
        #expect(appState.folders.map(\.name) == ["Work"])
    }

    /// Like Finder: a second New Folder is "New Folder 2".
    @Test func newFoldersGetTheNextFreeName() {
        appState.newFolder()
        appState.newFolder()
        appState.createFolder(name: "new folder 4")
        appState.newFolder()

        #expect(appState.folders.map(\.name).sorted() == ["New Folder", "New Folder 2", "New Folder 3", "new folder 4"])
        #expect(appState.errorMessage == nil)
    }

    /// Folders that already share a name in an older database keep working: each keeps its own notes, also when the
    /// other is renamed or deleted, because every note has its own directory inside the shared one.
    @Test func foldersThatAlreadyShareADirectoryKeepTheirNotesApart() throws {
        let db = appState.db
        let first = Folder(id: UUID(), name: "Work", sortOrder: 0, createdAt: Date())
        let second = Folder(id: UUID(), name: "work", sortOrder: 1, createdAt: Date())
        try db.insertFolder(first)
        try db.insertFolder(second)
        appState.reload()
        try #require(appState.createTranscription(title: "A", content: "a", folderId: first.id, duration: 0, audioFilename: nil))
        try #require(appState.createTranscription(title: "B", content: "b", folderId: second.id, duration: 0, audioFilename: nil))

        appState.finishRenamingFolder(second.id, to: "Personal")
        try appState.deleteFolder(#require(appState.folders.first { $0.id == first.id }))

        let notes = temp.url.appendingPathComponent("notes")
        let files = (FileManager.default.enumerator(atPath: notes.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".md") }
        #expect(files.count == 2)
        #expect(files.contains { $0.hasPrefix("Personal/B ") })
        #expect(files.contains { $0.hasPrefix("A ") })
    }
}
