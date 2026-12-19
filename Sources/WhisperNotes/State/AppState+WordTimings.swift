import Foundation

extension AppState {
    /// Reads the selected note's word timings with its draft, only when the note or its last transcription changed:
    /// a reload after every save would otherwise read them again.
    func loadWordTimings(of note: Transcription?) {
        let source = note.map { NoteDraft.WordsSource(noteId: $0.id, transcribedAt: $0.transcribedAt) }
        guard source != draft.wordsSource else { return }
        draft.setWords(note.map { db.wordTimings(noteId: $0.id) } ?? [], from: source)
    }
}
