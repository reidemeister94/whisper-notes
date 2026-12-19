import Foundation
import Testing
@testable import WhisperNotesLib

/// The word timings table: one row per note, saved with the note's new text and deleted with the note.
final class DatabaseWordTimingsTests {
    let temp: TemporaryDirectory
    let db: Database

    init() throws {
        temp = try TemporaryDirectory()
        db = Database(path: temp.path("test.db"))
    }

    private let words = [
        TimedWord(text: "Ciao,", start: 0.12, end: 0.5),
        TimedWord(text: "perché", start: 0.5, end: 1.234),
        TimedWord(text: "🎙️", start: 1500.001, end: 1500.75),
    ]

    private func insertNote(content: String = "") throws -> Transcription {
        let note = Transcription(
            id: UUID(), title: "Nota", content: content, folderId: nil, isFavorite: false, duration: 0,
            audioFilename: "a.wav", createdAt: Date(), updatedAt: Date(), tags: []
        )
        try db.insertTranscription(note)
        return note
    }

    @Test func timingsComeBackToTheMillisecond() throws {
        let note = try insertNote()
        try db.replaceWordTimings(noteId: note.id, words)
        #expect(db.wordTimings(noteId: note.id) == words)
    }

    @Test func aNoteWithoutTimingsHasNone() throws {
        #expect(try db.wordTimings(noteId: insertNote().id).isEmpty)
    }

    @Test func aNewTranscriptionReplacesTheTimingsWithItsText() throws {
        var note = try insertNote()
        try db.replaceWordTimings(noteId: note.id, words)
        note.content = "Altro testo"
        let newer = [TimedWord(text: "Altro", start: 0, end: 0.4), TimedWord(text: "testo", start: 0.4, end: 0.9)]

        try db.updateTranscription(note, words: newer)

        #expect(db.wordTimings(noteId: note.id) == newer)
        #expect(db.fetchTranscriptions().first?.content == "Altro testo")
    }

    @Test func anEditKeepsTheTimingsAndAnEmptyListRemovesThem() throws {
        var note = try insertNote()
        try db.updateTranscription(note, words: words)
        note.content = "edited"
        try db.updateTranscription(note)
        #expect(db.wordTimings(noteId: note.id) == words)

        try db.updateTranscription(note, words: [])
        #expect(db.wordTimings(noteId: note.id).isEmpty)
    }

    @Test func deletingTheNoteDeletesItsTimings() throws {
        let note = try insertNote()
        try db.replaceWordTimings(noteId: note.id, words)
        try db.deleteTranscriptions([note.id])
        #expect(db.wordTimings(noteId: note.id).isEmpty)
        #expect(db.strings("SELECT note_id FROM word_timings").isEmpty)
    }

    @Test func theEncodingIsCompact() {
        let encoded = Database.encodeWordTimings(LongTranscript.words)
        // 8 bytes of times a word, and the words as one text: about 60 KB for a 25-minute note.
        #expect(encoded.times.count == LongTranscript.wordCount * 8)
        #expect(encoded.words.utf8.count + encoded.times.count < 70000)
        #expect(Database.decodeWordTimings(words: encoded.words, times: encoded.times) == LongTranscript.words)
    }

    @Test func mismatchedTimesDecodeToNothing() {
        #expect(Database.decodeWordTimings(words: "a\nb", times: Data(count: 8)).isEmpty)
    }

    @Test func aDatabaseFromBeforeTimingsKeepsItsNotesAndGainsTheTable() throws {
        let version = try #require(Database.migrations.firstIndex(of: Database.wordTimingsMigration))
        let path = temp.path("old.db")
        try executeRawSQL(at: path, Database.migrations[..<version].joined(separator: "\n") + """
        INSERT INTO transcriptions (id, title, content, created_at, updated_at)
            VALUES ('A1B2C3D4-E5F6-4711-8899-AABBCCDDEEFF', 'Old note', 'Ciao', '2026-12-01T10:00:00.000Z', '2026-12-01T10:00:00.000Z');
        PRAGMA user_version = \(version);
        """)

        let upgraded = Database(path: path)

        #expect(upgraded.schemaVersion == Database.migrations.count)
        let note = try #require(upgraded.fetchTranscriptions().first)
        #expect(note.title == "Old note")
        #expect(upgraded.wordTimings(noteId: note.id).isEmpty)
        try upgraded.replaceWordTimings(noteId: note.id, words)
        #expect(upgraded.wordTimings(noteId: note.id) == words)
    }
}
