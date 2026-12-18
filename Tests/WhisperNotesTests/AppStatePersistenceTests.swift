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
        appState = AppState(db: Database(path: temp.path("test.db")), mdSync: MarkdownSync(baseURL: notesDir))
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

    private func markdownFiles() throws -> [String] {
        let all = FileManager.default.subpaths(atPath: notesDir.path) ?? []
        return all.filter { $0.hasSuffix(".md") }
    }
}
