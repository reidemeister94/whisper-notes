import Foundation
import SQLite3

/// The vocabulary table: spoken forms and how to write them.
extension Database {
    func fetchVocabulary() -> [VocabularyEntry] {
        guard let stmt = prepare("SELECT id, heard, written FROM vocabulary ORDER BY heard COLLATE NOCASE") else { return [] }
        defer { sqlite3_finalize(stmt) }
        var result: [VocabularyEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            result.append(VocabularyEntry(
                id: UUID(uuidString: column(stmt, index: 0) ?? "") ?? UUID(),
                heard: column(stmt, index: 1) ?? "",
                written: column(stmt, index: 2) ?? ""
            ))
        }
        return result
    }

    func insertVocabularyEntry(_ entry: VocabularyEntry) throws {
        try run("INSERT INTO vocabulary (id, heard, written) VALUES (?, ?, ?)") { stmt in
            bind(stmt, index: 1, value: entry.id.uuidString)
            bind(stmt, index: 2, value: entry.heard)
            bind(stmt, index: 3, value: entry.written)
        }
    }

    func updateVocabularyEntry(_ entry: VocabularyEntry) throws {
        try run("UPDATE vocabulary SET heard = ?, written = ? WHERE id = ?") { stmt in
            bind(stmt, index: 1, value: entry.heard)
            bind(stmt, index: 2, value: entry.written)
            bind(stmt, index: 3, value: entry.id.uuidString)
        }
    }

    func deleteVocabularyEntry(_ id: UUID) throws {
        try run("DELETE FROM vocabulary WHERE id = ?") { stmt in
            bind(stmt, index: 1, value: id.uuidString)
        }
    }
}
