import Combine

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

    var onEdit: (() -> Void)?
}
