import AppKit
import SwiftUI
import Testing
@testable import WhisperNotesLib

/// One keystroke in the note editor, rendered by the real window content at 5,000 notes.
@MainActor
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
final class EditorTypingBenchmarks {
    @Test func typing() throws {
        let library = try BenchLibrary(notes: 5000)
        let appState = library.makeAppState()
        let window = BenchWindow(appState)
        let note = try #require(appState.transcriptions.first { $0.title == "Nota 1234" })
        appState.selectedTranscriptionId = note.id
        window.render()
        var rows = [Benchmark.measure("render with no change", runs: 31) { window.render() }]
        rows.append(Benchmark.measure("keystroke, All Notes", runs: 31) {
            appState.draftContent += "a"
            window.render()
        })
        // The selected note matches, so the editor stays on screen.
        appState.searchText = "Nota 1234"
        window.render()
        try #require(appState.selectedTranscriptionId == note.id)
        rows.append(Benchmark.measure("keystroke, while a search is active", runs: 31) {
            appState.draftContent += "a"
            window.render()
        })
        Benchmark.report("Editor typing (5,000 notes)", rows)
    }
}
