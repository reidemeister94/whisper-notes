import AppKit
import SwiftUI
import Testing
@testable import WhisperNotesLib

/// The costs of word timings on a 25-minute note (about 4,000 words): mapping them onto the edited text, loading
/// them, and a keystroke in the editor that shows that note.
@MainActor
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
final class SyncedTranscriptBenchmarks {
    let temp: TemporaryDirectory

    init() throws {
        temp = try TemporaryDirectory()
    }

    @Test func timeline() {
        let words = LongTranscript.words
        let text = LongTranscript.text
        // The vocabulary joins "chat gpt", and the user fixed or added a word in 30 places through the note.
        var edited = Vocabulary([VocabularyEntry(id: UUID(), heard: "chat gpt", written: "ChatGPT")]).apply(to: text)
        for position in stride(from: 1000, to: edited.utf16.count - 200, by: edited.utf16.count / 30) {
            let index = edited.utf16.index(edited.startIndex, offsetBy: position)
            edited.insert(contentsOf: " detto", at: index)
        }
        // Every word changed: past the diff's limit, so the bound of the worst case shows.
        let rewritten = words.map { $0.text.uppercased() }.joined(separator: " ")
        var count = 0
        let rows = [
            Benchmark.measure("4,000 words, text as transcribed", runs: 31) {
                count = TranscriptTimeline(text: text, words: words).entries.count
            },
            Benchmark.measure("4,000 words, vocabulary and 30 edits", runs: 31) {
                count = TranscriptTimeline(text: edited, words: words).entries.count
            },
            Benchmark.measure("4,000 words, every word changed", runs: 9) {
                count = TranscriptTimeline(text: rewritten, words: words).entries.count
            },
        ]
        #expect(count == LongTranscript.wordCount)
        Benchmark.report("Word timings on the text (4,000 words)", rows)
    }

    @Test func storageAndTyping() throws {
        let db = Database(path: temp.path("bench.db"))
        let appState = AppState(db: db, notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("notes")))
        let id = try #require(appState.createTranscription(
            title: "Meeting", content: LongTranscript.text, folderId: nil, duration: 1500, audioFilename: nil
        ))
        try db.replaceWordTimings(noteId: id, LongTranscript.words)
        var loaded: [TimedWord] = []
        var rows = [Benchmark.measure("load 4,000 word timings", runs: 31) { loaded = db.wordTimings(noteId: id) }]
        #expect(loaded.count == LongTranscript.wordCount)

        _ = NSApplication.shared
        let host = NSHostingView(rootView: AnyView(ContentView().environmentObject(appState)))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        appState.selectedTranscriptionId = id
        RunLoop.main.run(until: Date())
        host.layoutSubtreeIfNeeded()
        rows.append(Benchmark.measure("keystroke in a 4,000-word note", runs: 31) {
            appState.draftContent += "a"
            RunLoop.main.run(until: Date())
            host.layoutSubtreeIfNeeded()
        })
        Benchmark.report("Word timings, storage and editor (25-minute note)", rows)
    }
}
