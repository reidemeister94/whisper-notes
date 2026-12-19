import AppKit
import Testing
@testable import WhisperNotesLib

/// Moving through the list with the arrow keys, with the real window: each selection loads the note into the editor.
@MainActor
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
final class SelectionBenchmarks {
    @Test(arguments: [5000, 20000]) func selection(notes: Int) throws {
        let library = try BenchLibrary(notes: notes)
        let appState = library.makeAppState()
        let window = BenchWindow(appState)
        let ids = appState.transcriptions.prefix(30).map(\.id)
        let select = { (id: UUID) in
            appState.selectedTranscriptionId = id
            window.render()
        }
        let selectFirst = { select(ids[0]) }
        let editThenSelect = { (id: UUID) in
            appState.draftContent += " x"
            select(id)
        }
        let selectAllThenOne = { (all: Bool) in
            if all {
                appState.selectAllNotes()
            } else {
                appState.selectedTranscriptionId = ids[1]
            }
            window.render()
        }
        let next = Array(ids.dropFirst())
        let rows = [
            Benchmark.measureSteps("select the next note", steps: next, reset: selectFirst, select),
            Benchmark.measureSteps("select the next note after an edit (saves it)", steps: next, reset: selectFirst, editThenSelect),
            Benchmark.measureSteps("select all, then one note", steps: [true, false], reset: selectFirst, selectAllThenOne),
        ]
        Benchmark.report("Selecting notes (\(notes.formatted()) notes)", rows)
    }
}
