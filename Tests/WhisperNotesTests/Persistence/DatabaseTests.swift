import Foundation
import Testing
@testable import WhisperNotesLib

/// Swift Testing creates one instance per test, so init and the release of `temp` are the per-test setUp/tearDown.
final class DatabaseTests {
    let temp: TemporaryDirectory
    let db: Database

    init() throws {
        temp = try TemporaryDirectory()
        db = Database(path: temp.path("test.db"))
    }

    // MARK: - Empty database

    @Test func emptyDatabaseReturnsEmptyArrays() {
        #expect(db.fetchFolders().isEmpty)
        #expect(db.fetchTags().isEmpty)
        #expect(db.fetchTranscriptions().isEmpty)
    }

    // MARK: - Folder CRUD

    @Test func insertAndFetchFolder() throws {
        let folder = Folder(id: UUID(), name: "Test Folder", sortOrder: 0, createdAt: Date())
        try db.insertFolder(folder)
        let fetched = db.fetchFolders()
        #expect(fetched.count == 1)
        #expect(fetched[0].id == folder.id)
        #expect(fetched[0].name == "Test Folder")
        #expect(fetched[0].sortOrder == 0)
    }

    @Test func fetchFoldersSortedByOrder() throws {
        let f1 = Folder(id: UUID(), name: "B Folder", sortOrder: 1, createdAt: Date())
        let f2 = Folder(id: UUID(), name: "A Folder", sortOrder: 0, createdAt: Date())
        try db.insertFolder(f1)
        try db.insertFolder(f2)
        let fetched = db.fetchFolders()
        #expect(fetched[0].name == "A Folder")
        #expect(fetched[1].name == "B Folder")
    }

    @Test func updateFolder() throws {
        var folder = Folder(id: UUID(), name: "Original", sortOrder: 0, createdAt: Date())
        try db.insertFolder(folder)
        folder.name = "Updated"
        try db.updateFolder(folder)
        let fetched = db.fetchFolders()
        #expect(fetched[0].name == "Updated")
    }

    @Test func deleteFolder() throws {
        let folder = Folder(id: UUID(), name: "ToDelete", sortOrder: 0, createdAt: Date())
        try db.insertFolder(folder)
        try db.deleteFolder(folder.id)
        #expect(db.fetchFolders().isEmpty)
    }

    @Test func deleteFolderSetsFolderIdToNull() throws {
        let folder = Folder(id: UUID(), name: "F", sortOrder: 0, createdAt: Date())
        try db.insertFolder(folder)
        let t = makeTranscription(folderId: folder.id)
        try db.insertTranscription(t)
        try db.deleteFolder(folder.id)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].folderId == nil)
    }

    @Test func folderTranscriptionCount() throws {
        let folder = Folder(id: UUID(), name: "F", sortOrder: 0, createdAt: Date())
        try db.insertFolder(folder)
        for i in 0 ..< 3 {
            try db.insertTranscription(makeTranscription(title: "T\(i)", folderId: folder.id))
        }
        let fetched = db.fetchFolders()
        #expect(fetched[0].transcriptionCount == 3)
    }

    // MARK: - Tag CRUD

    @Test func insertAndFetchTag() throws {
        let tag = Tag(id: UUID(), name: "Important", color: "#FF453A")
        try db.insertTag(tag)
        let fetched = db.fetchTags()
        #expect(fetched.count == 1)
        #expect(fetched[0].name == "Important")
        #expect(fetched[0].color == "#FF453A")
    }

    @Test func tagUniqueName() throws {
        let tag1 = Tag(id: UUID(), name: "Dup", color: "#FF453A")
        let tag2 = Tag(id: UUID(), name: "Dup", color: "#0A84FF")
        try db.insertTag(tag1)
        try db.insertTag(tag2) // INSERT OR IGNORE
        let fetched = db.fetchTags()
        #expect(fetched.count == 1)
        #expect(fetched[0].color == "#FF453A")
    }

    @Test func updateTag() throws {
        var tag = Tag(id: UUID(), name: "Old", color: "#FF453A")
        try db.insertTag(tag)
        tag.name = "New"
        tag.color = "#0A84FF"
        try db.updateTag(tag)
        let fetched = db.fetchTags()
        #expect(fetched[0].name == "New")
        #expect(fetched[0].color == "#0A84FF")
    }

    @Test func deleteTag() throws {
        let tag = Tag(id: UUID(), name: "ToDelete", color: "#FF453A")
        try db.insertTag(tag)
        try db.deleteTag(tag.id)
        #expect(db.fetchTags().isEmpty)
    }

    @Test func deleteTagCascadesFromTranscriptions() throws {
        let tag = Tag(id: UUID(), name: "T", color: "#FF453A")
        try db.insertTag(tag)
        let t = makeTranscription(tags: [tag])
        try db.insertTranscription(t)
        try db.deleteTag(tag.id)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].tags.isEmpty)
    }

    // MARK: - Transcription CRUD

    @Test func insertAndFetchTranscription() throws {
        let t = makeTranscription(
            title: "Test", content: "Hello world",
            isFavorite: true, duration: 42.5, audioFilename: "test.wav"
        )
        try db.insertTranscription(t)
        let fetched = db.fetchTranscriptions()
        #expect(fetched.count == 1)
        #expect(fetched[0].title == "Test")
        #expect(fetched[0].content == "Hello world")
        #expect(fetched[0].isFavorite)
        #expect(abs(fetched[0].duration - 42.5) <= 0.1)
        #expect(fetched[0].audioFilename == "test.wav")
    }

    @Test func transcriptionOrderedByCreatedAtDesc() throws {
        let old = makeTranscription(title: "Old", createdAt: Date(timeIntervalSinceNow: -3600))
        let new = makeTranscription(title: "New", createdAt: Date())
        try db.insertTranscription(old)
        try db.insertTranscription(new)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].title == "New")
        #expect(fetched[1].title == "Old")
    }

    @Test func updateTranscription() throws {
        var t = makeTranscription(title: "Original", content: "A")
        try db.insertTranscription(t)
        t.title = "Updated"
        t.content = "B"
        t.isFavorite = true
        try db.updateTranscription(t)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].title == "Updated")
        #expect(fetched[0].content == "B")
        #expect(fetched[0].isFavorite)
    }

    @Test func aNoteKeepsItsLanguageAndWhetherItsTitleIsAutomatic() throws {
        var t = makeTranscription(title: "Recording 2026-12-18 15:30")
        t.language = "en"
        t.hasAutomaticTitle = true
        try db.insertTranscription(t)
        #expect(db.fetchTranscriptions().first?.language == "en")
        #expect(db.fetchTranscriptions().first?.hasAutomaticTitle == true)

        t.language = "fr"
        t.hasAutomaticTitle = false
        try db.updateTranscription(t)

        #expect(db.fetchTranscriptions().first?.language == "fr")
        #expect(db.fetchTranscriptions().first?.hasAutomaticTitle == false)
    }

    @Test func aNoteKeepsWhenTheWorkerLastAnswered() throws {
        var t = makeTranscription(title: "Muted", audioFilename: "m.wav")
        try db.insertTranscription(t)
        #expect(db.fetchTranscriptions().first?.transcribedAt == nil)

        let answered = Date(timeIntervalSince1970: 1_797_000_000.25)
        t.transcribedAt = answered
        try db.updateTranscription(t)

        #expect(db.fetchTranscriptions().first?.transcribedAt == answered)
    }

    @Test func aNoteWithoutALanguageReadsAsNone() throws {
        try db.insertTranscription(makeTranscription(title: "Typed"))
        #expect(db.fetchTranscriptions().first?.language == nil)
        #expect(db.fetchTranscriptions().first?.hasAutomaticTitle == false)
    }

    @Test func deleteTranscription() throws {
        let t = makeTranscription()
        try db.insertTranscription(t)
        try db.deleteTranscription(t.id)
        #expect(db.fetchTranscriptions().isEmpty)
    }

    @Test func transcriptionWithTags() throws {
        let tag1 = Tag(id: UUID(), name: "Tag1", color: "#FF453A")
        let tag2 = Tag(id: UUID(), name: "Tag2", color: "#0A84FF")
        try db.insertTag(tag1)
        try db.insertTag(tag2)
        let t = makeTranscription(tags: [tag1, tag2])
        try db.insertTranscription(t)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].tags.count == 2)
        let names = Set(fetched[0].tags.map(\.name))
        #expect(names.contains("Tag1"))
        #expect(names.contains("Tag2"))
    }

    @Test func syncTagsReplacesExistingTags() throws {
        let tag1 = Tag(id: UUID(), name: "T1", color: "#FF453A")
        let tag2 = Tag(id: UUID(), name: "T2", color: "#0A84FF")
        try db.insertTag(tag1)
        try db.insertTag(tag2)
        var t = makeTranscription(tags: [tag1])
        try db.insertTranscription(t)
        t.tags = [tag2]
        try db.updateTranscription(t)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].tags.count == 1)
        #expect(fetched[0].tags[0].name == "T2")
    }

    @Test func transcriptionWithFolder() throws {
        let folder = Folder(id: UUID(), name: "F", sortOrder: 0, createdAt: Date())
        try db.insertFolder(folder)
        let t = makeTranscription(folderId: folder.id)
        try db.insertTranscription(t)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].folderId == folder.id)
    }

    @Test func datesRoundTripToTheMillisecond() throws {
        let created = Date(timeIntervalSince1970: 1_765_000_000.123)
        let updated = Date(timeIntervalSince1970: 1_765_000_100.456)
        var t = makeTranscription(createdAt: created)
        t.updatedAt = updated
        try db.insertTranscription(t)
        let fetched = db.fetchTranscriptions()[0]
        #expect(abs(fetched.createdAt.timeIntervalSince(created)) < 0.001)
        #expect(abs(fetched.updatedAt.timeIntervalSince(updated)) < 0.001)
    }

    // MARK: - Edge cases

    @Test func insertTranscriptionWithNilFolder() throws {
        let t = makeTranscription(folderId: nil)
        try db.insertTranscription(t)
        let fetched = db.fetchTranscriptions()
        #expect(fetched.count == 1)
        #expect(fetched[0].folderId == nil)
    }

    @Test func fetchTranscriptionsWithNoTags() throws {
        let t = makeTranscription()
        try db.insertTranscription(t)
        let fetched = db.fetchTranscriptions()
        #expect(fetched[0].tags.isEmpty)
    }

    @Test func deleteNonExistentFolder() throws {
        try db.deleteFolder(UUID()) // Should not crash
        #expect(db.fetchFolders().isEmpty)
    }

    @Test func deleteNonExistentTag() throws {
        try db.deleteTag(UUID()) // Should not crash
        #expect(db.fetchTags().isEmpty)
    }

    @Test func deleteNonExistentTranscription() throws {
        try db.deleteTranscription(UUID()) // Should not crash
        #expect(db.fetchTranscriptions().isEmpty)
    }

    // MARK: - Audio files

    @Test func deletingANoteDeletesItsRecording() throws {
        let audio = try makeRecording("a.wav")
        let t = makeTranscription(audioFilename: "a.wav")
        try db.insertTranscription(t)
        try db.deleteTranscription(t.id)
        #expect(!FileManager.default.fileExists(atPath: audio.path))
    }

    @Test func failedDeleteKeepsTheRecording() throws {
        let audio = try makeRecording("a.wav")
        let t = makeTranscription(audioFilename: "a.wav")
        try db.insertTranscription(t)
        try executeRawSQL(
            at: temp.path("test.db"),
            "CREATE TRIGGER refuse BEFORE DELETE ON transcriptions BEGIN SELECT RAISE(ABORT, 'refused'); END"
        )
        #expect(throws: DatabaseError.self) { try self.db.deleteTranscription(t.id) }
        #expect(FileManager.default.fileExists(atPath: audio.path))
    }

    @Test func deletingANoteWhoseRecordingIsMissingSucceeds() throws {
        let t = makeTranscription(audioFilename: "gone.wav")
        try db.insertTranscription(t)
        try db.deleteTranscription(t.id)
        #expect(db.fetchTranscriptions().isEmpty)
    }

    @Test func orphanedRecordingsAreListedNotDeleted() throws {
        let orphan = try makeRecording("orphan.wav")
        _ = try makeRecording("kept.wav")
        _ = try makeRecording(".DS_Store")
        try db.insertTranscription(makeTranscription(audioFilename: "kept.wav"))
        #expect(db.orphanedAudioFiles() == ["orphan.wav"])
        #expect(FileManager.default.fileExists(atPath: orphan.path))
    }

    @Test func noAudioFolderMeansNoOrphans() {
        #expect(db.orphanedAudioFiles().isEmpty)
    }

    private func makeRecording(_ name: String) throws -> URL {
        try FileManager.default.createDirectory(at: db.audioDirectory, withIntermediateDirectories: true)
        let url = db.audioDirectory.appendingPathComponent(name)
        try Data([0]).write(to: url)
        return url
    }

    // MARK: - Write failures

    @Test func insertIntoMissingFolderThrows() {
        #expect(throws: DatabaseError.self) { try self.db.insertTranscription(self.makeTranscription(folderId: UUID())) }
        #expect(db.fetchTranscriptions().isEmpty)
    }

    @Test func insertFailingOnATagLinkStoresNothing() {
        let unknownTag = Tag(id: UUID(), name: "Never inserted", color: "#FF453A")
        #expect(throws: DatabaseError.self) { try self.db.insertTranscription(self.makeTranscription(tags: [unknownTag])) }
        #expect(db.fetchTranscriptions().isEmpty)
    }

    @Test func updateFailingOnATagLinkKeepsTheStoredNote() throws {
        let tag = Tag(id: UUID(), name: "Kept", color: "#FF453A")
        try db.insertTag(tag)
        var t = makeTranscription(title: "Before", tags: [tag])
        try db.insertTranscription(t)
        t.title = "After"
        t.tags = [Tag(id: UUID(), name: "Never inserted", color: "#FF453A")]
        #expect(throws: DatabaseError.self) { try self.db.updateTranscription(t) }
        let stored = db.fetchTranscriptions()
        #expect(stored.map(\.title) == ["Before"])
        #expect(stored[0].tags.map(\.name) == ["Kept"])
    }

    @Test func renamingATagToAnExistingNameThrows() throws {
        try db.insertTag(Tag(id: UUID(), name: "Taken", color: "#FF453A"))
        var tag = Tag(id: UUID(), name: "Free", color: "#FF453A")
        try db.insertTag(tag)
        tag.name = "Taken"
        #expect(throws: DatabaseError.self) { try self.db.updateTag(tag) }
    }

    @Test func duplicateFolderIdThrows() throws {
        let folder = Folder(id: UUID(), name: "F", sortOrder: 0, createdAt: Date())
        try db.insertFolder(folder)
        #expect(throws: DatabaseError.self) { try self.db.insertFolder(folder) }
    }

    // MARK: - Schema versions

    @Test func newDatabaseIsAtLatestVersion() {
        #expect(db.schemaVersion == Database.migrations.count)
    }

    @Test func databaseFromVersionZeroKeepsItsDataAndBecomesVersionOne() throws {
        let path = temp.path("legacy.db")
        try makeLegacyDatabase(at: path)
        let upgraded = Database(path: path)
        #expect(upgraded.schemaVersion == Database.migrations.count)
        let notes = upgraded.fetchTranscriptions()
        #expect(notes.map(\.title) == ["Legacy note"])
        #expect(notes[0].createdAt == Date(timeIntervalSince1970: 1_796_119_200))
        #expect(notes[0].tags.map(\.name) == ["Work"])
        #expect(upgraded.fetchFolders().map(\.transcriptionCount) == [1])
    }

    /// Only notes still waiting for their first text can get a title from it, so only those are marked: a dated or
    /// recovered title on a note with audio and no text. A typed title and a transcribed note stay as they are.
    @Test func upgradingMarksTheDatedTitlesOfNotesStillWaitingForText() throws {
        let path = temp.path("legacy.db")
        try makeLegacyDatabase(at: path)
        try executeRawSQL(at: path, """
        INSERT INTO transcriptions (id, title, content, audio_filename, created_at, updated_at) VALUES
            ('n1', 'Recording 2026-12-18 15:30', '', 'a.wav', 'd', 'd'),
            ('n2', 'Recovered recording 18 Dec 2026 at 15:31', '', 'b.wav', 'd', 'd'),
            ('n3', 'Recording 2026-12-18 15:32', 'Già trascritta', 'c.wav', 'd', 'd'),
            ('n4', 'Recording of the board', '', 'd.wav', 'd', 'd');
        """)

        let notes = Database(path: path).fetchTranscriptions()

        let automatic = Set(notes.filter(\.hasAutomaticTitle).map(\.title))
        #expect(automatic == ["Recording 2026-12-18 15:30", "Recovered recording 18 Dec 2026 at 15:31"])
        #expect(notes.allSatisfy { $0.language == nil })
    }

    @Test func reopeningAMigratedDatabaseChangesNothing() throws {
        try db.insertFolder(Folder(id: UUID(), name: "F", sortOrder: 0, createdAt: Date()))
        let reopened = Database(path: temp.path("test.db"))
        #expect(reopened.schemaVersion == Database.migrations.count)
        #expect(reopened.fetchFolders().count == 1)
    }

    /// The schema and a row as the app wrote them before `PRAGMA user_version` was used.
    private func makeLegacyDatabase(at path: String) throws {
        try executeRawSQL(at: path, """
        PRAGMA journal_mode=WAL;
        CREATE TABLE folders (id TEXT PRIMARY KEY, name TEXT NOT NULL, sort_order INTEGER DEFAULT 0, created_at TEXT NOT NULL);
        CREATE TABLE tags (id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, color TEXT NOT NULL DEFAULT '#0A84FF');
        CREATE TABLE transcriptions (
            id TEXT PRIMARY KEY, title TEXT NOT NULL, content TEXT NOT NULL DEFAULT '',
            folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL, is_favorite INTEGER DEFAULT 0,
            duration REAL DEFAULT 0, audio_filename TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL
        );
        CREATE TABLE transcription_tags (
            transcription_id TEXT REFERENCES transcriptions(id) ON DELETE CASCADE,
            tag_id TEXT REFERENCES tags(id) ON DELETE CASCADE,
            PRIMARY KEY (transcription_id, tag_id)
        );
        CREATE INDEX idx_transcriptions_folder ON transcriptions(folder_id);
        CREATE INDEX idx_transcriptions_favorite ON transcriptions(is_favorite);
        CREATE INDEX idx_transcriptions_created ON transcriptions(created_at);
        INSERT INTO folders VALUES ('6F1C2F9E-6A43-4C55-9B57-1D2B7C8E9F01', 'Inbox', 0, '2026-12-01T10:00:00.000Z');
        INSERT INTO tags VALUES ('0B7A3C1D-2E4F-4A6B-8C9D-0E1F2A3B4C5D', 'Work', '#FF453A');
        INSERT INTO transcriptions VALUES ('A1B2C3D4-E5F6-4711-8899-AABBCCDDEEFF', 'Legacy note', 'Ciao',
            '6F1C2F9E-6A43-4C55-9B57-1D2B7C8E9F01', 1, 12.5, 'x.wav', '2026-12-01T10:00:00.000Z', '2026-12-01T10:00:00.000Z');
        INSERT INTO transcription_tags VALUES ('A1B2C3D4-E5F6-4711-8899-AABBCCDDEEFF', '0B7A3C1D-2E4F-4A6B-8C9D-0E1F2A3B4C5D');
        """)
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
