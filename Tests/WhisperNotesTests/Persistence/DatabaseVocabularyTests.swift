import Foundation
import Testing
@testable import WhisperNotesLib

final class DatabaseVocabularyTests {
    let temp: TemporaryDirectory
    let db: Database

    init() throws {
        temp = try TemporaryDirectory()
        db = Database(path: temp.path("test.db"))
    }

    @Test func insertsAndFetchesEntriesSortedByHeardIgnoringCase() throws {
        let aws = VocabularyEntry(id: UUID(), heard: "avs", written: "AWS")
        try db.insertVocabularyEntry(VocabularyEntry(id: UUID(), heard: "Dublato", written: "deployato"))
        try db.insertVocabularyEntry(aws)
        #expect(db.fetchVocabulary().map(\.heard) == ["avs", "Dublato"])
        #expect(db.fetchVocabulary().first == aws)
    }

    @Test func updatesAnEntry() throws {
        var entry = VocabularyEntry(id: UUID(), heard: "avs", written: "AWS")
        try db.insertVocabularyEntry(entry)
        entry.heard = "a v s"
        entry.written = "Amazon Web Services"
        try db.updateVocabularyEntry(entry)
        #expect(db.fetchVocabulary() == [entry])
    }

    @Test func deletesAnEntry() throws {
        let entry = VocabularyEntry(id: UUID(), heard: "avs", written: "AWS")
        try db.insertVocabularyEntry(entry)
        try db.deleteVocabularyEntry(entry.id)
        #expect(db.fetchVocabulary().isEmpty)
    }

    @Test func duplicateIdThrows() throws {
        let entry = VocabularyEntry(id: UUID(), heard: "avs", written: "AWS")
        try db.insertVocabularyEntry(entry)
        #expect(throws: DatabaseError.self) { try self.db.insertVocabularyEntry(entry) }
    }

    @Test func databaseAtVersionOneKeepsItsNotesAndGainsAnEmptyVocabulary() throws {
        let path = temp.path("v1.db")
        try executeRawSQL(at: path, Database.migrations[0] + """
        INSERT INTO transcriptions (id, title, content, created_at, updated_at)
            VALUES ('A1B2C3D4-E5F6-4711-8899-AABBCCDDEEFF', 'Old note', 'Ciao', '2026-12-01T10:00:00.000Z', '2026-12-01T10:00:00.000Z');
        PRAGMA user_version = 1;
        """)
        let upgraded = Database(path: path)
        #expect(upgraded.schemaVersion == Database.migrations.count)
        #expect(upgraded.fetchTranscriptions().map(\.title) == ["Old note"])
        #expect(upgraded.fetchVocabulary().isEmpty)
        try upgraded.insertVocabularyEntry(VocabularyEntry(id: UUID(), heard: "avs", written: "AWS"))
        #expect(upgraded.fetchVocabulary().count == 1)
    }
}
