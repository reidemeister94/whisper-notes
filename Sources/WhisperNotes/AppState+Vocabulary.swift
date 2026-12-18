import Foundation

extension AppState {
    /// The transcript with the user's vocabulary applied; the transcription flow calls it on every new transcription.
    func applyVocabulary(to text: String) -> String {
        Vocabulary(vocabulary).apply(to: text)
    }

    /// Why the values cannot be saved, or nil when they can. `excluding` is the entry being edited.
    func vocabularyProblem(heard: String, written: String, excluding id: UUID? = nil) -> String? {
        Vocabulary.problem(heard: heard, written: written, among: vocabulary, excluding: id)
    }

    /// Returns whether the entry was saved.
    @discardableResult
    func addVocabularyEntry(heard: String, written: String) -> Bool {
        let entry = VocabularyEntry(id: UUID(), heard: heard, written: written).trimmed
        guard vocabularyProblem(heard: entry.heard, written: entry.written) == nil,
              persist({ try db.insertVocabularyEntry(entry) })
        else { return false }
        vocabulary = db.fetchVocabulary()
        return true
    }

    /// Returns whether the entry is saved; invalid values leave the stored entry unchanged.
    @discardableResult
    func updateVocabularyEntry(_ entry: VocabularyEntry) -> Bool {
        let entry = entry.trimmed
        guard entry != vocabulary.first(where: { $0.id == entry.id }) else { return true }
        guard vocabularyProblem(heard: entry.heard, written: entry.written, excluding: entry.id) == nil,
              persist({ try db.updateVocabularyEntry(entry) })
        else { return false }
        vocabulary = db.fetchVocabulary()
        return true
    }

    func deleteVocabularyEntry(_ entry: VocabularyEntry) {
        guard persist({ try db.deleteVocabularyEntry(entry.id) }) else { return }
        vocabulary = db.fetchVocabulary()
    }
}

private extension VocabularyEntry {
    var trimmed: VocabularyEntry {
        VocabularyEntry(
            id: id,
            heard: heard.trimmingCharacters(in: .whitespacesAndNewlines),
            written: written.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}
