import AppKit
import Testing
@testable import WhisperNotesLib

/// Typing in the search field and changing the sidebar choice, with the real window: each change filters the notes
/// and redraws the list.
@MainActor
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
final class SearchBenchmarks {
    @Test(arguments: [5000, 20000]) func search(notes: Int) throws {
        let library = try BenchLibrary(notes: notes)
        let appState = library.makeAppState()
        let window = BenchWindow(appState)
        // A selected note that every prefix of the query matches, so each keystroke also checks the selection.
        appState.selectedTranscriptionId = try #require(appState.transcriptions.first { $0.title == "Nota 1234" }).id
        window.render()
        let type = { (query: String) in
            appState.searchText = query
            window.render()
        }
        let clear = { type("") }
        let show = { (sidebar: SidebarSelection) in
            appState.sidebarSelection = sidebar
            window.render()
        }
        var rows = [
            Benchmark.measureSteps("type \"Nota 1234\", per key", runs: 3, steps: Self.prefixes("Nota 1234"), reset: clear, type),
            Benchmark.measureSteps("type \"ciao\" (no note matches), per key", runs: 3, steps: Self.prefixes("ciao"), reset: clear, type),
            Benchmark.measureSteps("clear a search with one match", runs: 3, steps: [""], reset: { type("Nota 1234") }, type),
            Benchmark.measureSteps("Favorites, then All Notes", runs: 3, steps: [.all], reset: { show(.favorites) }, show),
        ]
        // Each key of the no-match query on its own, typed after the keys before it.
        for (index, prefix) in Self.prefixes("ciao").enumerated() {
            let before = Self.prefixes("ciao").prefix(index)
            rows.append(Benchmark.measureSteps("type \"ciao\", key \(index + 1) (\"\(prefix)\")", runs: 5, steps: [prefix], reset: {
                clear()
                before.forEach(type)
            }, type))
        }
        rows.append(firstKeyAfterLaunch(library))
        Benchmark.report("Search and sidebar (\(notes.formatted()) notes)", rows)
    }

    /// The first key typed in a window just opened, with the launch work done.
    private func firstKeyAfterLaunch(_ library: BenchLibrary) -> Benchmark.Row {
        var launched: (appState: AppState, window: BenchWindow)?
        let launch = {
            launched = nil
            let appState = library.makeAppState()
            launched = (appState, BenchWindow(appState))
        }
        let type = { (query: String) in
            launched?.appState.searchText = query
            launched?.window.render()
        }
        return Benchmark.measureSteps("first key after launch (\"N\")", runs: 3, steps: ["N"], reset: launch, type)
    }

    private static func prefixes(_ query: String) -> [String] {
        (1 ... query.count).map { String(query.prefix($0)) }
    }
}
