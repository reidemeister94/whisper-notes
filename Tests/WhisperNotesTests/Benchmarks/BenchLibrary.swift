import AppKit
import SwiftUI
@testable import WhisperNotesLib

/// A synthetic library of `notes` notes in a temp folder, with a backend that is never ready, so no benchmark starts
/// a worker or reads the real backend.
@MainActor
final class BenchLibrary {
    let temp: TemporaryDirectory
    let db: Database
    let backend: CohereBackend

    init(notes: Int, audio: Bool = false) throws {
        temp = try TemporaryDirectory()
        db = Database(path: temp.path("bench.db"))
        try SyntheticLibrary.fill(db, notes: notes, audio: audio)
        backend = try TestBackend.make(in: temp.url.appendingPathComponent("backend"), stamp: .none)
    }

    /// An encoder that writes an empty file, so the export queue is timed without AAC encoding.
    static let emptyCopy: @Sendable (URL, URL) throws -> Void = { _, destination in
        try Data().write(to: destination)
    }

    var notesFolder: NotesFolder {
        NotesFolder(baseURL: temp.url.appendingPathComponent("notes"), compressAudio: Self.emptyCopy)
    }

    func makeAppState() -> AppState {
        AppState(db: db, notesFolder: notesFolder, backend: backend)
    }
}

/// The real window content in an off-screen window, so a benchmark times what SwiftUI does on screen.
@MainActor
final class BenchWindow {
    let host: NSHostingView<AnyView>
    let window: NSWindow

    init(_ appState: AppState, content: some View = ContentView()) {
        _ = NSApplication.shared
        host = NSHostingView(rootView: AnyView(content.environmentObject(appState)))
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.contentView = host
        render()
    }

    /// Lets SwiftUI apply the pending change and lay the window out, as the next run loop turn would.
    func render() {
        RunLoop.main.run(until: Date())
        host.layoutSubtreeIfNeeded()
    }
}
