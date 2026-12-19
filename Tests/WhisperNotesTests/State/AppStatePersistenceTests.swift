import Foundation
import Testing
@testable import WhisperNotesLib

/// Persistence behaviour seen through `AppState`: failed writes, audio files and the Markdown export.
@MainActor
final class AppStatePersistenceTests {
    let temp: TemporaryDirectory
    let notesDir: URL
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        notesDir = temp.url.appendingPathComponent("notes")
        appState = AppState(db: Database(path: temp.path("test.db")), notesFolder: NotesFolder(baseURL: notesDir))
    }

    @Test func failedWriteShowsTheErrorAndWritesNoMarkdown() throws {
        appState.createTranscription(title: "Lost", content: "x", folderId: UUID(), duration: 0, audioFilename: nil)
        let message = try #require(appState.errorMessage)
        #expect(message.contains("FOREIGN KEY"))
        #expect(appState.transcriptions.isEmpty)
        #expect(try markdownFiles().isEmpty)
    }

    @Test func failedDeleteKeepsTheMarkdownFile() throws {
        appState.createTranscription(title: "Kept", content: "x", folderId: nil, duration: 0, audioFilename: nil)
        let note = appState.transcriptions[0]
        try executeRawSQL(
            at: temp.path("test.db"),
            "CREATE TRIGGER refuse BEFORE DELETE ON transcriptions BEGIN SELECT RAISE(ABORT, 'disk refused'); END"
        )
        appState.deleteTranscription(note)
        #expect(appState.errorMessage != nil)
        #expect(try markdownFiles().count == 1)
    }

    @Test func notesWithTheSameTitleEachKeepTheirFile() throws {
        for _ in 0 ..< 6 {
            appState.createTranscription(title: "Riunione", content: "x", folderId: nil, duration: 0, audioFilename: nil)
        }
        #expect(try markdownFiles().count == 6)
        appState.deleteTranscription(appState.transcriptions[0])
        #expect(try markdownFiles().count == 5)
    }

    @Test func deletingAFolderKeepsTheUsersFilesInIt() throws {
        let folder = appState.createFolder(name: "Work")
        appState.createTranscription(title: "Note", content: "x", folderId: folder.id, duration: 0, audioFilename: nil)
        let photo = notesDir.appendingPathComponent("Work/photo.png")
        try Data([1]).write(to: photo)
        appState.deleteFolder(folder)
        #expect(FileManager.default.fileExists(atPath: photo.path))
        #expect(try markdownFiles().count == 1)
    }

    /// A taken name is refused, so the two folders' notes never mix in one directory.
    @Test func renamingAFolderToATakenNameLeavesItsNotesWhereTheyAre() throws {
        let work = appState.createFolder(name: "Work")
        let job = appState.createFolder(name: "Job")
        appState.createTranscription(title: "A", content: "x", folderId: work.id, duration: 0, audioFilename: nil)
        appState.createTranscription(title: "B", content: "x", folderId: job.id, duration: 0, audioFilename: nil)
        appState.renameFolder(work, to: "Job")
        #expect(appState.errorMessage != nil)
        #expect(try markdownFiles().filter { $0.hasPrefix("Work/") }.count == 1)
        #expect(try markdownFiles().filter { $0.hasPrefix("Job/") }.count == 1)
    }

    private func markdownFiles() throws -> [String] {
        let all = FileManager.default.subpaths(atPath: notesDir.path) ?? []
        return all.filter { $0.hasSuffix(".md") }
    }
}
