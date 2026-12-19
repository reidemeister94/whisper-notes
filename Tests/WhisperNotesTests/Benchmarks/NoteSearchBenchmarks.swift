import Foundation
import Testing
@testable import WhisperNotesLib

/// What one keystroke in the search field costs before the list draws: filtering and ranking every note.
@MainActor
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
final class NoteSearchBenchmarks {
    @Test(arguments: [5000, 20000]) func search(notes: Int) async throws {
        let temp = try TemporaryDirectory()
        let db = Database(path: temp.path("bench.db"))
        try SyntheticLibrary.fill(db, notes: notes)
        let appState = AppState(db: db, notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("notes")))
        let queries = [
            ("a common word", "preventivo"),
            ("a title", "Nota 1234"),
            ("no note matches", "ciaone"),
            ("an accent left out", "venerdi"),
        ]
        var rows = queries.map { label, query in
            // A trailing space is the same search but new text, so no run reuses the list's last notes.
            var trailingSpace = false
            return Benchmark.measure("filteredTranscriptions, \(label) (\"\(query)\")") {
                trailingSpace.toggle()
                appState.searchText = trailingSpace ? query + " " : query
                _ = appState.filteredTranscriptions
            }
        }
        let miss = try #require(NoteSearch("ciaone"))
        rows.append(Benchmark.measure("first search before the index is ready (folds every note)", runs: 3) {
            _ = SearchIndex().results(of: miss, in: appState.transcriptions) { _ in true }
        })
        let clock = ContinuousClock()
        var preparing: [Duration] = []
        var firstSearch: [Duration] = []
        for _ in 0 ..< 3 {
            let index = SearchIndex()
            await preparing.append(clock.measure { await index.prepare(appState.transcriptions) })
            firstSearch.append(clock.measure { _ = index.results(of: miss, in: appState.transcriptions) { _ in true } })
        }
        rows.append(Benchmark.row("preparing the index at launch (off the main thread)", preparing))
        rows.append(Benchmark.row("first search after launch, index prepared", firstSearch))
        appState.searchText = "venerdi"
        let visible = Array(appState.filteredTranscriptions.prefix(20))
        let search = try #require(appState.search)
        rows.append(Benchmark.measure("passages of 20 visible rows") {
            for note in visible {
                _ = search.passage(in: note.content)
            }
        })
        Benchmark.report("Search (\(notes.formatted()) notes)", rows)
    }
}
