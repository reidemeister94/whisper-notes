import Foundation
import Testing
@testable import WhisperNotesLib

/// Swift Testing creates one instance per test, so init/deinit are the per-test setUp/tearDown.
@MainActor
final class AppStateTests {
    let dbPath = NSTemporaryDirectory() + "test-\(UUID().uuidString).db"
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("whisper-test-\(UUID().uuidString)")
    let appState: AppState

    init() {
        appState = AppState(db: Database(path: dbPath), mdSync: MarkdownSync(baseURL: tempDir))
    }

    deinit {
        try? FileManager.default.removeItem(atPath: dbPath)
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Initial state

    @Test func initialStateIsEmpty() {
        #expect(appState.transcriptions.isEmpty)
        #expect(appState.folders.isEmpty)
        #expect(appState.tags.isEmpty)
        #expect(!appState.showRecording)
        #expect(!appState.isTranscribing)
        #expect(appState.sidebarSelection == .all)
        #expect(appState.selectedTranscription == nil)
    }

    // MARK: - Transcription CRUD

    @Test func createTranscription() {
        appState.createTranscription(title: "Test", content: "Hello", folderId: nil, duration: 42, audioFilename: "a.wav")
        #expect(appState.transcriptions.count == 1)
        #expect(appState.transcriptions[0].title == "Test")
        #expect(appState.transcriptions[0].content == "Hello")
        #expect(abs(appState.transcriptions[0].duration - 42) <= 0.1)
        #expect(appState.selectedTranscription?.title == "Test")
    }

    @Test func updateTranscription() {
        appState.createTranscription(title: "Old", content: "", folderId: nil, duration: 0, audioFilename: nil)
        var t = appState.transcriptions[0]
        t.title = "New"
        t.content = "Updated content"
        appState.updateTranscription(t)
        #expect(appState.transcriptions[0].title == "New")
        #expect(appState.transcriptions[0].content == "Updated content")
    }

    @Test func deleteTranscription() {
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        let t = appState.transcriptions[0]
        appState.selectedTranscriptionId = t.id
        appState.deleteTranscription(t)
        #expect(appState.transcriptions.isEmpty)
        #expect(appState.selectedTranscription == nil)
    }

    @Test func toggleFavorite() {
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        let t = appState.transcriptions[0]
        #expect(!t.isFavorite)
        appState.toggleFavorite(t)
        #expect(appState.transcriptions[0].isFavorite)
        appState.toggleFavorite(appState.transcriptions[0])
        #expect(!appState.transcriptions[0].isFavorite)
    }

    // MARK: - Filtered transcriptions

    @Test func filteredTranscriptionsAll() {
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.createTranscription(title: "B", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.sidebarSelection = .all
        #expect(appState.filteredTranscriptions.count == 2)
    }

    @Test func filteredTranscriptionsFavorites() {
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.createTranscription(title: "B", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.toggleFavorite(appState.transcriptions[0])
        appState.sidebarSelection = .favorites
        #expect(appState.filteredTranscriptions.count == 1)
    }

    @Test func filteredTranscriptionsRecent() {
        appState.createTranscription(title: "Recent", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.sidebarSelection = .recent
        #expect(appState.filteredTranscriptions.count == 1)
    }

    @Test func filteredTranscriptionsByFolder() throws {
        appState.createFolder(name: "Work")
        let folderId = try #require(appState.folders.first?.id)
        appState.createTranscription(title: "InFolder", content: "", folderId: folderId, duration: 0, audioFilename: nil)
        appState.createTranscription(title: "NoFolder", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.sidebarSelection = .folder(folderId)
        #expect(appState.filteredTranscriptions.count == 1)
        #expect(appState.filteredTranscriptions[0].title == "InFolder")
    }

    @Test func filteredTranscriptionsUncategorized() throws {
        appState.createFolder(name: "Work")
        let folderId = try #require(appState.folders.first?.id)
        appState.createTranscription(title: "InFolder", content: "", folderId: folderId, duration: 0, audioFilename: nil)
        appState.createTranscription(title: "NoFolder", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.sidebarSelection = .folder(SidebarSelection.uncategorizedFolderID)
        #expect(appState.filteredTranscriptions.count == 1)
        #expect(appState.filteredTranscriptions[0].title == "NoFolder")
    }

    @Test func filteredTranscriptionsByTag() throws {
        appState.createTag(name: "Important", color: "#FF453A")
        let tag = try #require(appState.tags.first)
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.createTranscription(title: "B", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.addTag(tag, to: appState.transcriptions[0])
        appState.sidebarSelection = .tag(tag.id)
        #expect(appState.filteredTranscriptions.count == 1)
    }

    @Test func filteredTranscriptionsSearch() {
        appState.createTranscription(title: "Meeting Notes", content: "budget discussion", folderId: nil, duration: 0, audioFilename: nil)
        appState.createTranscription(title: "Shopping List", content: "milk", folderId: nil, duration: 0, audioFilename: nil)
        appState.searchText = "budget"
        #expect(appState.filteredTranscriptions.count == 1)
        #expect(appState.filteredTranscriptions[0].title == "Meeting Notes")
    }

    @Test func searchIsCaseInsensitive() {
        appState.createTranscription(title: "HELLO World", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.searchText = "hello"
        #expect(appState.filteredTranscriptions.count == 1)
    }

    @Test func searchIgnoresAccentsAndCase() {
        appState.createTranscription(title: "Domanda", content: "Perché no?", folderId: nil, duration: 0, audioFilename: nil)
        appState.createTranscription(title: "Città", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.searchText = "perche"
        #expect(appState.filteredTranscriptions.map(\.title) == ["Domanda"])
        appState.searchText = "CITTA"
        #expect(appState.filteredTranscriptions.map(\.title) == ["Città"])
    }

    @Test func searchMatchesContent() {
        appState.createTranscription(title: "Note", content: "secret keyword here", folderId: nil, duration: 0, audioFilename: nil)
        appState.searchText = "keyword"
        #expect(appState.filteredTranscriptions.count == 1)
    }

    // MARK: - Folder CRUD

    @Test func createFolder() {
        appState.createFolder(name: "Work")
        #expect(appState.folders.count == 1)
        #expect(appState.folders[0].name == "Work")
    }

    @Test func createFolderReturnsFolder() {
        let folder = appState.createFolder(name: "Projects")
        #expect(folder.name == "Projects")
        #expect(appState.folders.first(where: { $0.id == folder.id })?.name == "Projects")
    }

    @Test func renameFolder() {
        appState.createFolder(name: "Old")
        let folder = appState.folders[0]
        appState.renameFolder(folder, to: "New")
        #expect(appState.folders[0].name == "New")
    }

    @Test func deleteFolder() {
        appState.createFolder(name: "ToDelete")
        let folder = appState.folders[0]
        appState.sidebarSelection = .folder(folder.id)
        appState.deleteFolder(folder)
        #expect(appState.folders.isEmpty)
        #expect(appState.sidebarSelection == .all)
    }

    // MARK: - Tag CRUD

    @Test func createTag() {
        appState.createTag(name: "Work", color: "#FF453A")
        #expect(appState.tags.count == 1)
        #expect(appState.tags[0].name == "Work")
    }

    @Test func deleteTag() {
        appState.createTag(name: "ToDelete", color: "#FF453A")
        let tag = appState.tags[0]
        appState.sidebarSelection = .tag(tag.id)
        appState.deleteTag(tag)
        #expect(appState.tags.isEmpty)
        #expect(appState.sidebarSelection == .all)
    }

    @Test func addTagToTranscription() throws {
        appState.createTag(name: "T", color: "#FF453A")
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        let tag = appState.tags[0]
        let t = appState.transcriptions[0]
        appState.addTag(tag, to: t)
        let updated = try #require(appState.transcriptions.first { $0.id == t.id })
        #expect(updated.tags.count == 1)
        #expect(updated.tags[0].name == "T")
    }

    @Test func removeTagFromTranscription() throws {
        appState.createTag(name: "T", color: "#FF453A")
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        let tag = appState.tags[0]
        appState.addTag(tag, to: appState.transcriptions[0])
        let updated = try #require(appState.transcriptions.first { $0.id == appState.transcriptions[0].id })
        appState.removeTag(tag, from: updated)
        let result = appState.transcriptions[0]
        #expect(result.tags.isEmpty)
    }

    @Test func addDuplicateTagDoesNothing() throws {
        appState.createTag(name: "T", color: "#FF453A")
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        let tag = appState.tags[0]
        appState.addTag(tag, to: appState.transcriptions[0])
        let updated = try #require(appState.transcriptions.first { $0.id == appState.transcriptions[0].id })
        appState.addTag(tag, to: updated)
        let result = appState.transcriptions[0]
        #expect(result.tags.count == 1)
    }

    // MARK: - Helpers

    @Test func folderNameForId() {
        appState.createFolder(name: "Work")
        let folderId = appState.folders[0].id
        #expect(appState.folderName(for: folderId) == "Work")
        #expect(appState.folderName(for: nil) == nil)
        #expect(appState.folderName(for: UUID()) == nil)
    }

    // MARK: - Language

    @Test func defaultLanguageIsAuto() {
        #expect(appState.language == "auto")
    }

    @Test func languageCanBeChanged() {
        appState.language = "en"
        #expect(appState.language == "en")
    }

    @Test func settingsPersistOnChange() throws {
        let suite = "WhisperNotesTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(db: Database(path: dbPath), mdSync: MarkdownSync(baseURL: tempDir), defaults: defaults)
        state.language = "en"
        state.completeSetup()
        #expect(defaults.string(forKey: "language") == "en")
        #expect(defaults.bool(forKey: "hasCompletedSetup"))
    }

    @Test func changingNotesFolderPersistsItAndWritesEveryNoteThere() throws {
        let suite = "WhisperNotesTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let newDir = tempDir.appendingPathComponent("moved")
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(db: Database(path: dbPath), mdSync: MarkdownSync(baseURL: tempDir), defaults: defaults)
        state.createTranscription(title: "Kept", content: "text", folderId: nil, duration: 0, audioFilename: nil)

        state.notesPath = newDir.path

        #expect(defaults.string(forKey: "notesPath") == newDir.path)
        #expect(state.mdSync.baseURL.path == newDir.path)
        let files = try FileManager.default.contentsOfDirectory(atPath: newDir.path)
        #expect(files.filter { $0.hasSuffix(".md") }.count == 1)
    }

    @Test func hasCompletedSetupDefaultsToTrue() {
        // Test init sets hasCompletedSetup = true to skip setup in tests
        #expect(appState.hasCompletedSetup)
    }

    @Test func hasCompletedSetupCanBeOverridden() {
        let tmpDb = NSTemporaryDirectory() + "test-\(UUID().uuidString).db"
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(atPath: tmpDb)
            try? FileManager.default.removeItem(at: tmpDir)
        }
        let db = Database(path: tmpDb)
        let mdSync = MarkdownSync(baseURL: tmpDir)
        let state = AppState(db: db, mdSync: mdSync, hasCompletedSetup: false)
        #expect(!state.hasCompletedSetup)
    }

    // MARK: - Markdown sync integration

    @Test func createTranscriptionWritesMarkdown() {
        appState.createTranscription(title: "MarkdownTest", content: "Hello", folderId: nil, duration: 0, audioFilename: nil)
        let fileURL = tempDir.appendingPathComponent("MarkdownTest.md")
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test func deleteTranscriptionRemovesMarkdown() {
        appState.createTranscription(title: "ToDelete", content: "", folderId: nil, duration: 0, audioFilename: nil)
        let t = appState.transcriptions[0]
        appState.deleteTranscription(t)
        let fileURL = tempDir.appendingPathComponent("ToDelete.md")
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    // MARK: - createTag returns Tag

    @Test func createTagReturnsTag() {
        let tag = appState.createTag(name: "Returned", color: "#FF453A")
        #expect(tag.name == "Returned")
        #expect(tag.color == "#FF453A")
        #expect(appState.tags.count == 1)
        #expect(appState.tags[0].id == tag.id)
    }

    // MARK: - Input validation

    @Test func createFolderTrimsWhitespace() {
        let folder = appState.createFolder(name: "  Spaces  ")
        #expect(folder.name == "Spaces")
    }

    @Test func createFolderEmptyNameUsesDefault() {
        let folder = appState.createFolder(name: "   ")
        #expect(folder.name == "New Folder")
    }

    @Test func createFolderTruncatesLongName() {
        let longName = String(repeating: "A", count: 300)
        let folder = appState.createFolder(name: longName)
        #expect(folder.name.count == 200)
    }

    @Test func renameFolderRejectsEmptyName() {
        appState.createFolder(name: "Original")
        let folder = appState.folders[0]
        appState.renameFolder(folder, to: "   ")
        #expect(appState.folders[0].name == "Original")
    }

    @Test func createTagTrimsWhitespace() {
        let tag = appState.createTag(name: "  Spaces  ", color: "#FF453A")
        #expect(tag.name == "Spaces")
    }

    @Test func createTagTruncatesLongName() {
        let longName = String(repeating: "B", count: 100)
        let tag = appState.createTag(name: longName, color: "#FF453A")
        #expect(tag.name.count == 50)
    }

    // MARK: - Drag and drop

    @Test func handleDropMovesTranscription() throws {
        appState.createFolder(name: "Target")
        let folderId = try #require(appState.folders.first?.id)
        appState.createTranscription(title: "Drag Me", content: "", folderId: nil, duration: 0, audioFilename: nil)
        let t = appState.transcriptions[0]
        let result = appState.handleDrop(uuidStrings: [t.id.uuidString], targetFolderId: folderId)
        #expect(result)
        #expect(appState.transcriptions[0].folderId == folderId)
    }

    @Test func handleDropWithInvalidUUID() {
        let result = appState.handleDrop(uuidStrings: ["not-a-uuid"], targetFolderId: nil)
        #expect(result) // Returns true because array isn't empty, even if no match
    }

    @Test func handleDropWithEmptyArray() {
        let result = appState.handleDrop(uuidStrings: [], targetFolderId: nil)
        #expect(!result)
    }

    // MARK: - Delete selected item

    @Test func deleteSelectedItemDeletesTranscription() {
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.selectedTranscriptionId = appState.transcriptions[0].id
        appState.deleteSelectedItem()
        #expect(appState.transcriptionToDelete != nil)
        #expect(appState.folderToDelete == nil)
    }

    @Test func deleteSelectedItemDeletesFolder() {
        appState.createFolder(name: "F")
        let folder = appState.folders[0]
        appState.sidebarSelection = .folder(folder.id)
        appState.selectedTranscriptionId = nil
        appState.deleteSelectedItem()
        #expect(appState.folderToDelete != nil)
    }

    @Test func toggleFavoriteSelectedWithNoSelection() {
        appState.selectedTranscriptionId = nil
        appState.toggleFavoriteSelected() // Should not crash
    }

    // MARK: - Error message

    @Test func errorMessageInitiallyNil() {
        #expect(appState.errorMessage == nil)
    }
}
