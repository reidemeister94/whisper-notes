import Foundation
import SQLite3

/// The word timings of a note's last transcription: one row per note, its words as one text and their times as one
/// blob, so a 25-minute note (about 4,000 words) is one row of about 60 KB that loads in one read.
extension Database {
    /// One line per word, and two little-endian Int32 per word in `times`: start and end in milliseconds.
    static let wordTimingsMigration = """
    CREATE TABLE word_timings (
        note_id TEXT PRIMARY KEY REFERENCES transcriptions(id) ON DELETE CASCADE,
        words TEXT NOT NULL,
        times BLOB NOT NULL
    );
    """

    /// The note's words in audio order; empty for a note never transcribed with timings.
    func wordTimings(noteId: UUID) -> [TimedWord] {
        guard let stmt = prepare("SELECT words, times FROM word_timings WHERE note_id = ?") else { return [] }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, index: 1, value: noteId.uuidString)
        guard sqlite3_step(stmt) == SQLITE_ROW, let text = column(stmt, index: 0) else { return [] }
        let count = Int(sqlite3_column_bytes(stmt, 1))
        let times = sqlite3_column_blob(stmt, 1).map { Data(bytes: $0, count: count) } ?? Data()
        return Self.decodeWordTimings(words: text, times: times)
    }

    /// Replaces the note's timings; an empty list removes them. Runs inside the caller's transaction, with the
    /// note's new text.
    func replaceWordTimings(noteId: UUID, _ words: [TimedWord]) throws {
        try run("DELETE FROM word_timings WHERE note_id = ?") { stmt in
            bind(stmt, index: 1, value: noteId.uuidString)
        }
        guard !words.isEmpty else { return }
        let encoded = Self.encodeWordTimings(words)
        try run("INSERT INTO word_timings (note_id, words, times) VALUES (?, ?, ?)") { stmt in
            bind(stmt, index: 1, value: noteId.uuidString)
            bind(stmt, index: 2, value: encoded.words)
            _ = encoded.times.withUnsafeBytes { bytes in
                sqlite3_bind_blob(stmt, 3, bytes.baseAddress, Int32(bytes.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
        }
    }

    static func encodeWordTimings(_ words: [TimedWord]) -> (words: String, times: Data) {
        // A model word never holds a line break; one in a word would split it in two on load.
        let text = words.map { $0.text.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\n")
        var times = Data(capacity: words.count * 8)
        for word in words {
            for seconds in [word.start, word.end] {
                withUnsafeBytes(of: Int32(clamping: Int((seconds * 1000).rounded())).littleEndian) { times.append(contentsOf: $0) }
            }
        }
        return (text, times)
    }

    static func decodeWordTimings(words text: String, times: Data) -> [TimedWord] {
        let texts = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard times.count == texts.count * 8 else { return [] }
        return times.withUnsafeBytes { raw in
            texts.enumerated().map { index, word in
                let start = Int32(littleEndian: raw.loadUnaligned(fromByteOffset: index * 8, as: Int32.self))
                let end = Int32(littleEndian: raw.loadUnaligned(fromByteOffset: index * 8 + 4, as: Int32.self))
                return TimedWord(text: String(word), start: Double(start) / 1000, end: Double(end) / 1000)
            }
        }
    }
}
