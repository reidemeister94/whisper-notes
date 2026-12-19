import AppKit
import Combine
import SwiftUI

/// Joins a note's text view to its player: Option-click, "Play from Here" or Play from Cursor plays from a word, and
/// the word being played is highlighted. The highlight is a temporary attribute of the layout manager, so it changes
/// no text, no undo stack and no SwiftUI state: playback re-renders nothing and typing pays nothing for it.
@MainActor
final class TranscriptSync: ObservableObject {
    static let highlightColor = NSColor.findHighlightColor.withAlphaComponent(0.45)
    /// About two updates per short word; the bar's own clock ticks every 200 ms.
    static let tickInterval: TimeInterval = 1.0 / 30
    /// After an edit the view does not scroll to follow the word, so it never moves the text away from the caret.
    static let followPauseAfterEdit: TimeInterval = 3

    let playback: AudioPlayback

    weak var textView: NSTextView? {
        didSet { textDidChange() }
    }

    /// The note's stored words; empty for a note without timings, which then behaves as before.
    var words: [TimedWord] = [] {
        didSet { textDidChange() }
    }

    var hasTimings: Bool {
        !words.isEmpty
    }

    private var timeline: TranscriptTimeline?
    private var highlighted: NSRange?
    private var lastEdit = Date.distantPast
    private var isLoaded = false
    private var ticker: Timer?
    private var observers: Set<AnyCancellable> = []

    init(playback: AudioPlayback? = nil) {
        let playback = playback ?? AudioPlayback()
        self.playback = playback
        // @Published sends in willSet, so the handlers take the new value rather than read the property.
        playback.$status.sink { [weak self] in self?.statusWillChange(to: $0) }.store(in: &observers)
        playback.$currentTime.sink { [weak self] in self?.updateHighlight(at: $0) }.store(in: &observers)
    }

    /// The timeline is rebuilt only when a tick or a click needs it, so a keystroke costs nothing here.
    func textDidChange() {
        timeline = nil
        lastEdit = Date()
    }

    /// Returns whether playback started: the note needs timings and an open player.
    @discardableResult
    func play(fromCharacter index: Int) -> Bool {
        guard playback.isReady, let time = currentTimeline()?.time(atCharacter: index) else { return false }
        playback.play(from: time)
        return true
    }

    func playFromCaret() {
        guard let textView else { return }
        play(fromCharacter: textView.selectedRange().location)
    }

    private func currentTimeline() -> TranscriptTimeline? {
        guard hasTimings, let textView else { return nil }
        if timeline == nil {
            timeline = TranscriptTimeline(text: textView.string, words: words)
            lastEdit = .distantPast
        }
        return timeline
    }

    private func statusWillChange(to status: AudioPlayback.Status) {
        isLoaded = status == .playing || status == .paused
        ticker?.invalidate()
        ticker = nil
        if status == .playing {
            let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateHighlight(at: nil) }
            }
            // The common modes keep it running while the user scrolls.
            RunLoop.main.add(timer, forMode: .common)
            ticker = timer
        }
        updateHighlight(at: nil)
    }

    /// `time` nil reads the player's clock now.
    private func updateHighlight(at time: TimeInterval?) {
        guard let textView, let layout = textView.layoutManager, let length = textView.textStorage?.length else { return }
        let range = isLoaded && hasTimings ? currentTimeline()?.entry(at: time ?? playback.playheadTime)?.range : nil
        guard range != highlighted else { return }
        let wasVisible = highlighted.map { isVisible($0, in: textView) } ?? false
        highlighted = range
        // The whole text, because edits move the old range.
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length))
        guard let range, NSMaxRange(range) <= length else { return }
        layout.addTemporaryAttribute(.backgroundColor, value: Self.highlightColor, forCharacterRange: range)
        if wasVisible, !isVisible(range, in: textView), Date().timeIntervalSince(lastEdit) > Self.followPauseAfterEdit {
            textView.scrollRangeToVisible(range)
        }
    }

    private func isVisible(_ range: NSRange, in textView: NSTextView) -> Bool {
        guard let layout = textView.layoutManager, let container = textView.textContainer,
              NSMaxRange(range) <= (textView.textStorage?.length ?? 0)
        else { return false }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
        rect.origin.x += textView.textContainerOrigin.x
        rect.origin.y += textView.textContainerOrigin.y
        return textView.visibleRect.contains(rect)
    }
}

/// Play from Cursor in the menu bar acts on the note on screen; nil when its note has no timings or no audio.
struct PlayFromCursorKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var playFromCursor: (() -> Void)? {
        get { self[PlayFromCursorKey.self] }
        set { self[PlayFromCursorKey.self] = newValue }
    }
}
