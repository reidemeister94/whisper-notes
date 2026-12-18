import Foundation
import Testing
@testable import WhisperNotesLib

/// Swift Testing creates one instance per test, so init/deinit are the per-test setUp/tearDown.
final class MarkdownSyncTests {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("whisper-test-\(UUID().uuidString)")
    let sync: MarkdownSync

    init() {
        sync = MarkdownSync(baseURL: tempDir)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Write

    @Test func writeCreatesMarkdownFile() throws {
        let t = makeTranscription(title: "My Note", content: "Hello world")
        sync.write(t, folderName: nil)
        let fileURL = tempDir.appendingPathComponent("My Note.md")
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
        let content = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(content.contains("# My Note"))
        #expect(content.contains("Hello world"))
        #expect(content.contains("id: \(t.id.uuidString)"))
    }

    @Test func writeIntoFolder() {
        let t = makeTranscription(title: "FolderNote", content: "In folder")
        sync.write(t, folderName: "MyFolder")
        let fileURL = tempDir
            .appendingPathComponent("MyFolder")
            .appendingPathComponent("FolderNote.md")
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test func writeWithTags() throws {
        let tag = Tag(id: UUID(), name: "Important", color: "#FF453A")
        let t = makeTranscription(title: "Tagged", content: "x", tags: [tag])
        sync.write(t, folderName: nil)
        let content = try String(contentsOf: tempDir.appendingPathComponent("Tagged.md"), encoding: .utf8)
        #expect(content.contains("tags: [\"Important\"]"))
    }

    @Test func writeWithFavorite() throws {
        let t = makeTranscription(title: "Fav", content: "x", isFavorite: true)
        sync.write(t, folderName: nil)
        let content = try String(contentsOf: tempDir.appendingPathComponent("Fav.md"), encoding: .utf8)
        #expect(content.contains("favorite: true"))
    }

    @Test func writeWithDuration() throws {
        let t = makeTranscription(title: "Dur", content: "x", duration: 120)
        sync.write(t, folderName: nil)
        let content = try String(contentsOf: tempDir.appendingPathComponent("Dur.md"), encoding: .utf8)
        #expect(content.contains("duration: 120"))
    }

    @Test func writeRenamesOnTitleChange() {
        let old = makeTranscription(title: "OldTitle", content: "x")
        sync.write(old, folderName: nil)
        #expect(FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("OldTitle.md").path
        ))

        let t = makeTranscription(title: "NewTitle", content: "x")
        sync.write(t, folderName: nil, previousTitle: "OldTitle")
        #expect(!FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("OldTitle.md").path
        ))
        #expect(FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("NewTitle.md").path
        ))
    }

    @Test func writeMovesOnFolderChange() {
        let t = makeTranscription(title: "Note", content: "x")
        sync.write(t, folderName: "OldFolder")
        #expect(FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("OldFolder/Note.md").path
        ))

        sync.write(t, folderName: "NewFolder", previousFolderName: "OldFolder")
        #expect(!FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("OldFolder/Note.md").path
        ))
        #expect(FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("NewFolder/Note.md").path
        ))
    }

    // MARK: - Delete

    @Test func deleteRemovesFile() {
        let t = makeTranscription(title: "ToDelete", content: "x")
        sync.write(t, folderName: nil)
        sync.delete(t, folderName: nil)
        #expect(!FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("ToDelete.md").path
        ))
    }

    // MARK: - Folder operations

    @Test func createFolderDir() {
        sync.createFolderDir("Work")
        let dir = tempDir.appendingPathComponent("Work")
        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir))
        #expect(isDir.boolValue)
    }

    @Test func renameFolderDir() {
        sync.createFolderDir("Old")
        sync.renameFolderDir(from: "Old", to: "New")
        #expect(!FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("Old").path
        ))
        #expect(FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("New").path
        ))
    }

    @Test func deleteFolderDirMovesFilesToBase() {
        sync.createFolderDir("ToDelete")
        let t = makeTranscription(title: "MovedNote", content: "x")
        sync.write(t, folderName: "ToDelete")
        sync.deleteFolderDir("ToDelete")
        #expect(!FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("ToDelete").path
        ))
        #expect(FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("MovedNote.md").path
        ))
    }

    // MARK: - Sanitize (tested through public methods)

    @Test func sanitizeStripsInvalidCharacters() {
        let t = makeTranscription(title: "Test/Note:With\\Slashes", content: "x")
        sync.write(t, folderName: nil)
        let fileURL = tempDir.appendingPathComponent("TestNoteWithSlashes.md")
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test func sanitizeEmptyTitleBecomesUntitled() {
        let t = makeTranscription(title: "", content: "x")
        sync.write(t, folderName: nil)
        let fileURL = tempDir.appendingPathComponent("untitled.md")
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
    }

    // MARK: - Helpers

    private func makeTranscription(
        title: String = "Test",
        content: String = "",
        isFavorite: Bool = false,
        duration: TimeInterval = 0,
        tags: [Tag] = []
    ) -> Transcription {
        Transcription(
            id: UUID(), title: title, content: content, folderId: nil,
            isFavorite: isFavorite, duration: duration, audioFilename: nil,
            createdAt: Date(), updatedAt: Date(), tags: tags
        )
    }
}
