import Foundation
import Testing
@testable import WhisperNotesLib

/// The vocabulary runs on every new transcription: a 20,000-character transcript with 200 entries must stay well under 50 ms.
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
struct VocabularyBenchmarks {
    @Test func vocabulary() {
        // Half the entries are two-word phrases that start with a word the text repeats, so phrase checks run too.
        let entries = (0 ..< 200).map { index in
            VocabularyEntry(
                id: UUID(),
                heard: index.isMultiple(of: 2) ? "parola\(index)" : "progetto variante\(index)",
                written: "W\(index)"
            )
        }
        let words = "la riunione di oggi sul budget del progetto ha deciso che il preventivo va rivisto entro venerdì parola42, l'avs"
            .split(separator: " ")
        var text = ""
        var index = 0
        while text.count < 20000 {
            text += words[index % words.count] + (index.isMultiple(of: 17) ? ".\n" : " ")
            index += 1
        }
        var vocabulary = Vocabulary(entries)
        var output = ""
        let rows = [
            Benchmark.measure("Vocabulary init, 200 entries") { vocabulary = Vocabulary(entries) },
            Benchmark.measure("Vocabulary.apply, 20,000 characters") { output = vocabulary.apply(to: text) },
            Benchmark.measure("init + apply (one transcription)") { output = Vocabulary(entries).apply(to: text) },
        ]
        #expect(output.contains("W42"))
        Benchmark.report("Vocabulary (200 entries, 20,000 characters)", rows)
    }
}
