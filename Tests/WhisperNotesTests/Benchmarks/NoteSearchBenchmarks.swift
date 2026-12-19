import Foundation
import Testing
@testable import WhisperNotesLib

/// What one keystroke in the search field costs before the list draws: filtering and ranking every note.
@MainActor
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
final class NoteSearchBenchmarks {
    @Test(arguments: [5000, 20000]) func search(notes: Int) throws {
        let temp = try TemporaryDirectory()
        let db = Database(path: temp.path("bench.db"))
        try PersistenceBenchmarks.fill(db, notes: notes)
        let appState = AppState(db: db, notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("notes")))
        let queries = [
            ("a common word", "preventivo"),
            ("a title", "Nota 1234"),
            ("no note matches", "ciaone"),
            ("an accent left out", "venerdi"),
        ]
        var rows = queries.map { label, query in
            appState.searchText = query
            return Benchmark.measure("filteredTranscriptions, \(label) (\"\(query)\")") { _ = appState.filteredTranscriptions }
        }
        let miss = try #require(NoteSearch("ciaone"))
        rows.append(Benchmark.measure("first search after launch (folds every note)", runs: 3) {
            _ = SearchIndex().results(of: miss, in: appState.transcriptions) { _ in true }
        })
        appState.searchText = "venerdi"
        let visible = Array(appState.filteredTranscriptions.prefix(20))
        let search = try #require(appState.search)
        rows.append(Benchmark.measure("passages and bold words of 20 visible rows") {
            for note in visible {
                _ = search.passage(in: note.content)
                _ = search.highlighted(note.title)
            }
        })
        Benchmark.report("Search (\(notes.formatted()) notes)", rows)
    }
}
