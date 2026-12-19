import Combine
import Foundation

/// The selected note's title and content as the editor holds them. AppState owns it and saves it; it is a separate
/// object so a keystroke re-renders only the editor, not every view observing AppState (that cost 18 ms a key at 5,000 notes; this costs 2
/// ms).
@MainActor
final class NoteDraft: ObservableObject {
    @Published var title = "" {
        didSet { onEdit?() }
    }

    @Published var content = "" {
        didSet { onEdit?() }
    }

    /// The word timings of the note's last transcription, which the editor maps onto the text as it is now.
    /// Empty for a typed note and one transcribed before timings existed.
    @Published private(set) var words: [TimedWord] = []
    /// The note and transcription the words belong to, so a reload reads them again only after a new transcription.
    private(set) var wordsSource: WordsSource?

    var onEdit: (() -> Void)?

    struct WordsSource: Equatable {
        let noteId: UUID
        let transcribedAt: Date?
    }

    func setWords(_ words: [TimedWord], from source: WordsSource?) {
        wordsSource = source
        self.words = words
    }
}
