import Foundation
@testable import WhisperNotesLib

/// A 25-minute meeting as the model would return it: about 4,000 words, 0.375 s apart, with punctuation.
enum LongTranscript {
    static let wordCount = 4000

    static let words: [TimedWord] = {
        let vocabulary = "allora la riunione di oggi sul budget del progetto ha deciso che il preventivo va rivisto entro venerdì, "
            + "poi Marco chiede chat gpt per l'analisi dei costi. ok."
        let base = vocabulary.split(separator: " ").map(String.init)
        return (0 ..< wordCount).map { index in
            let start = Double(index) * 0.375
            return TimedWord(text: base[index % base.count], start: start, end: start + 0.3)
        }
    }()

    static var text: String {
        words.map(\.text).joined(separator: " ")
    }
}
