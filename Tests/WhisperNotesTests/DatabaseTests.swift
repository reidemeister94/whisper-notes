import Foundation
import Testing
@testable import WhisperNotesLib

/// Swift Testing creates one instance per test, so init/deinit are the per-test setUp/tearDown.
final class DatabaseTests {
    let dbPath = NSTemporaryDirectory() + "test-\(UUID().uuidString).db"
    let db: Database

    init() {
        db = Database(path: dbPath)
    }

    deinit {
        try? FileManager.default.removeItem(atPath: dbPath)
    }

    // MARK: - Empty database

    @Test func emptyDatabaseReturnsEmptyArrays() {
        #expect(db.fetchFolders().isEmpty)
        #expect(db.fetchTags().isEmpty)
        #expect(db.fetchTranscriptions().isEmpty)
    }

    // MARK: - Folder CRUD

    @Test func insertAndFetchFolder() {
        let folder = Folder(id: UUID(), name: "Test Folder", sortOrder: 0, createdAt: Date())
        db.insertFolder(folder)
        let fetched = db.fetchFolders()
        #expect(fetched.count == 1)
        #expect(fetched[0].id == folder.id)
        #expect(fetched[0].name == "Test Folder")
        #expect(fetched[0].sortOrder == 0)
    }

    @Test func fetchFoldersSortedByOrder() {
        let f1 = Folder(id: UUID(), name: "B Folder", sortOrder: 1, createdAt: Date())
        let f2 = Folder(id: UUID(), name: "A Folder", sortOrder: 0, createdAt: Date())
        db.insertFolder(f1)
        db.insertFolder(f2)
        let fetched = db.fetchFolders()
        #expect(fetched[0].name == "A Folder")
        #expect(fetched[1].name == "B Folder")
    }

    @Test func updateFolder() {
        var folder = Folder(id: UUID(), name: "Original", sortOrder: 0, createdAt: Date())
        db.insertFolder(folder)
        folder.name = "Updated"
        db.updateFolder(folder)
        let fetched = db.fetchFolders()
        #expect(fetched[0].name == "Updated")
    }

    @Test func deleteFolder() {
        let folder = Folder(id: UUID(), name: "ToDelete", sortOrder: 0, createdAt: Date())
        db.insertFolder(folder)
        db.deleteFolder(folder.id)
        #expect(db.fetchFolders().isEmpty)
    }

    @Test func deleteFolderSetsFolderIdToNull() {
        let folder = Folder(id: UUID(), name: "F", sortOrder: 0, createdAt: Date())
        db.insertFolder(folder)
        let t = makeTranscription(folderId: folder.id)
        db.insertTranscription(t)
        db.deleteFolder(folder.id)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].folderId == nil)
    }

    @Test func folderTranscriptionCount() {
        let folder = Folder(id: UUID(), name: "F", sortOrder: 0, createdAt: Date())
        db.insertFolder(folder)
        for i in 0 ..< 3 {
            db.insertTranscription(makeTranscription(title: "T\(i)", folderId: folder.id))
        }
        let fetched = db.fetchFolders()
        #expect(fetched[0].transcriptionCount == 3)
    }

    // MARK: - Tag CRUD

    @Test func insertAndFetchTag() {
        let tag = Tag(id: UUID(), name: "Important", color: "#FF453A")
        db.insertTag(tag)
        let fetched = db.fetchTags()
        #expect(fetched.count == 1)
        #expect(fetched[0].name == "Important")
        #expect(fetched[0].color == "#FF453A")
    }

    @Test func tagUniqueName() {
        let tag1 = Tag(id: UUID(), name: "Dup", color: "#FF453A")
        let tag2 = Tag(id: UUID(), name: "Dup", color: "#0A84FF")
        db.insertTag(tag1)
        db.insertTag(tag2) // INSERT OR IGNORE
        let fetched = db.fetchTags()
        #expect(fetched.count == 1)
        #expect(fetched[0].color == "#FF453A")
    }

    @Test func updateTag() {
        var tag = Tag(id: UUID(), name: "Old", color: "#FF453A")
        db.insertTag(tag)
        tag.name = "New"
        tag.color = "#0A84FF"
        db.updateTag(tag)
        let fetched = db.fetchTags()
        #expect(fetched[0].name == "New")
        #expect(fetched[0].color == "#0A84FF")
    }

    @Test func deleteTag() {
        let tag = Tag(id: UUID(), name: "ToDelete", color: "#FF453A")
        db.insertTag(tag)
        db.deleteTag(tag.id)
        #expect(db.fetchTags().isEmpty)
    }

    @Test func deleteTagCascadesFromTranscriptions() {
        let tag = Tag(id: UUID(), name: "T", color: "#FF453A")
        db.insertTag(tag)
        let t = makeTranscription(tags: [tag])
        db.insertTranscription(t)
        db.deleteTag(tag.id)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].tags.isEmpty)
    }

    // MARK: - Transcription CRUD

    @Test func insertAndFetchTranscription() {
        let t = makeTranscription(
            title: "Test", content: "Hello world",
            isFavorite: true, duration: 42.5, audioFilename: "test.wav"
        )
        db.insertTranscription(t)
        let fetched = db.fetchTranscriptions()
        #expect(fetched.count == 1)
        #expect(fetched[0].title == "Test")
        #expect(fetched[0].content == "Hello world")
        #expect(fetched[0].isFavorite)
        #expect(abs(fetched[0].duration - 42.5) <= 0.1)
        #expect(fetched[0].audioFilename == "test.wav")
    }

    @Test func transcriptionOrderedByCreatedAtDesc() {
        let old = makeTranscription(title: "Old", createdAt: Date(timeIntervalSinceNow: -3600))
        let new = makeTranscription(title: "New", createdAt: Date())
        db.insertTranscription(old)
        db.insertTranscription(new)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].title == "New")
        #expect(fetched[1].title == "Old")
    }

    @Test func updateTranscription() {
        var t = makeTranscription(title: "Original", content: "A")
        db.insertTranscription(t)
        t.title = "Updated"
        t.content = "B"
        t.isFavorite = true
        db.updateTranscription(t)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].title == "Updated")
        #expect(fetched[0].content == "B")
        #expect(fetched[0].isFavorite)
    }

    @Test func deleteTranscription() {
        let t = makeTranscription()
        db.insertTranscription(t)
        db.deleteTranscription(t.id)
        #expect(db.fetchTranscriptions().isEmpty)
    }

    @Test func transcriptionWithTags() {
        let tag1 = Tag(id: UUID(), name: "Tag1", color: "#FF453A")
        let tag2 = Tag(id: UUID(), name: "Tag2", color: "#0A84FF")
        db.insertTag(tag1)
        db.insertTag(tag2)
        let t = makeTranscription(tags: [tag1, tag2])
        db.insertTranscription(t)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].tags.count == 2)
        let names = Set(fetched[0].tags.map(\.name))
        #expect(names.contains("Tag1"))
        #expect(names.contains("Tag2"))
    }

    @Test func syncTagsReplacesExistingTags() {
        let tag1 = Tag(id: UUID(), name: "T1", color: "#FF453A")
        let tag2 = Tag(id: UUID(), name: "T2", color: "#0A84FF")
        db.insertTag(tag1)
        db.insertTag(tag2)
        var t = makeTranscription(tags: [tag1])
        db.insertTranscription(t)
        t.tags = [tag2]
        db.updateTranscription(t)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].tags.count == 1)
        #expect(fetched[0].tags[0].name == "T2")
    }

    @Test func transcriptionWithFolder() {
        let folder = Folder(id: UUID(), name: "F", sortOrder: 0, createdAt: Date())
        db.insertFolder(folder)
        let t = makeTranscription(folderId: folder.id)
        db.insertTranscription(t)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].folderId == folder.id)
    }

    // MARK: - Edge cases

    @Test func insertTranscriptionWithNilFolder() {
        let t = makeTranscription(folderId: nil)
        db.insertTranscription(t)
        let fetched = db.fetchTranscriptions()
        #expect(fetched.count == 1)
        #expect(fetched[0].folderId == nil)
    }

    @Test func fetchTranscriptionsWithNoTags() {
        let t = makeTranscription()
        db.insertTranscription(t)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].tags.isEmpty)
    }

    @Test func deleteNonExistentFolder() {
        db.deleteFolder(UUID()) // Should not crash
        #expect(db.fetchFolders().isEmpty)
    }

    @Test func deleteNonExistentTag() {
        db.deleteTag(UUID()) // Should not crash
        #expect(db.fetchTags().isEmpty)
    }

    @Test func deleteNonExistentTranscription() {
        db.deleteTranscription(UUID()) // Should not crash
        #expect(db.fetchTranscriptions().isEmpty)
    }

    // MARK: - Helpers

    private func makeTranscription(
        title: String = "Test",
        content: String = "",
        folderId: UUID? = nil,
        isFavorite: Bool = false,
        duration: TimeInterval = 0,
        audioFilename: String? = nil,
        createdAt: Date = Date(),
        tags: [Tag] = []
    ) -> Transcription {
        Transcription(
            id: UUID(), title: title, content: content, folderId: folderId,
            isFavorite: isFavorite, duration: duration, audioFilename: audioFilename,
            createdAt: createdAt, updatedAt: createdAt, tags: tags
        )
    }
}
