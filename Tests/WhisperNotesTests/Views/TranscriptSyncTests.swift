import AppKit
import Foundation
import Testing
@testable import WhisperNotesLib

/// Stands in for AVAudioPlayer so no test plays sound.
private final class SilentEngine: PlaybackEngine {
    var duration: TimeInterval = 60
    var currentTime: TimeInterval = 0
    var rate: Float = 1
    var isPlaying = false

    func play() -> Bool {
        isPlaying = true
        return true
    }

    func pause() {
        isPlaying = false
    }
}

/// Playing from a word and highlighting the word being played, on a real text view with a silent player.
@MainActor
final class TranscriptSyncTests {
    private let engine = SilentEngine()
    let textView = TranscriptTextView(usingTextLayoutManager: false)
    let sync: TranscriptSync

    init() {
        let engine = engine
        sync = TranscriptSync(playback: AudioPlayback { _ in engine })
        textView.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        textView.string = "uno due tre"
        textView.sync = sync
        sync.textView = textView
        // Word i at i ... i + 0.5 s.
        sync.words = ["uno", "due", "tre"].enumerated().map { TimedWord(text: $1, start: Double($0), end: Double($0) + 0.5) }
    }

    private func load() async {
        await sync.playback.load(URL(fileURLWithPath: "/notes/a.wav"))
    }

    private func highlighted(at index: Int) -> Bool {
        textView.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: index, effectiveRange: nil) != nil
    }

    @Test func playingFromAWordSeeksToItAndHighlightsIt() async {
        await load()

        #expect(sync.play(fromCharacter: 5))

        #expect(engine.currentTime == 1)
        #expect(sync.playback.status == .playing)
        #expect(highlighted(at: 4) && highlighted(at: 6))
        #expect(!highlighted(at: 0) && !highlighted(at: 8))
        sync.playback.stop()
    }

    @Test func theCaretPlaysTheWordAtIt() async {
        await load()
        textView.setSelectedRange(NSRange(location: 9, length: 0))
        sync.playFromCaret()
        #expect(engine.currentTime == 2)
        sync.playback.stop()
    }

    @Test func nothingPlaysWithoutTimingsOrBeforeTheFileIsOpen() async {
        #expect(!sync.play(fromCharacter: 0))
        await load()
        sync.words = []
        #expect(!sync.play(fromCharacter: 0))
        #expect(sync.playback.status == .paused)
    }

    @Test func aSeekWhilePausedMovesTheHighlightAndAStopClearsIt() async {
        await load()
        sync.playback.seek(to: 2.2)
        #expect(highlighted(at: 8))
        sync.playback.seek(to: 0.1)
        #expect(highlighted(at: 0) && !highlighted(at: 8))
        sync.playback.stop()
        #expect(!highlighted(at: 0))
    }

    /// An edit before the word moves it; the timeline follows the text, not the old offsets.
    @Test func theHighlightFollowsEditedText() async {
        await load()
        textView.insertText("zero ", replacementRange: NSRange(location: 0, length: 0))
        sync.textDidChange()
        sync.playback.seek(to: 1.1)
        #expect(highlighted(at: 9)) // "due" now starts at 9
        #expect(!highlighted(at: 0))
    }

    @Test func theContextMenuOffersPlayFromHereOnlyWithTimings() throws {
        let event = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1
        ))
        #expect(textView.menu(for: event)?.items.first?.title == "Play from Here")
        sync.words = []
        #expect(textView.menu(for: event)?.items.first?.title != "Play from Here")
    }

    @Test func voiceOverGetsAPlayAction() {
        #expect(textView.accessibilityCustomActions()?.contains { $0.name == "Play from Here" } == true)
        sync.words = []
        #expect(textView.accessibilityCustomActions()?.contains { $0.name == "Play from Here" } != true)
    }
}
