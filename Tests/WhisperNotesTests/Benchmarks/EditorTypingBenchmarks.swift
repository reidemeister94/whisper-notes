import AppKit
import SwiftUI
import Testing
@testable import WhisperNotesLib

/// One keystroke in the note editor, rendered by the real window content at 5,000 notes.
@MainActor
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
final class EditorTypingBenchmarks {
    let temp: TemporaryDirectory
    let appState: AppState
    let host: NSHostingView<AnyView>
    let window: NSWindow

    init() throws {
        temp = try TemporaryDirectory()
        let db = Database(path: temp.path("bench.db"))
        try PersistenceBenchmarks.fill(db, notes: 5000)
        appState = AppState(db: db, notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("notes")))
        _ = NSApplication.shared
        host = NSHostingView(rootView: AnyView(ContentView().environmentObject(appState)))
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.contentView = host
    }

    /// Lets SwiftUI apply the pending change and lay the window out, as the next run loop turn would.
    private func render() {
        RunLoop.main.run(until: Date())
        host.layoutSubtreeIfNeeded()
    }

    @Test func typing() {
        appState.selectedTranscriptionId = appState.transcriptions[1].id
        render()
        var rows = [Benchmark.measure("render with no change", runs: 31) { render() }]
        rows.append(Benchmark.measure("keystroke, All Transcriptions", runs: 31) {
            appState.draftContent += "a"
            render()
        })
        appState.searchText = "Nota 1"
        render()
        rows.append(Benchmark.measure("keystroke, while a search is active", runs: 31) {
            appState.draftContent += "a"
            render()
        })
        Benchmark.report("Editor typing (5,000 notes)", rows)
    }
}
