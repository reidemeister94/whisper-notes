import Foundation
import Testing
@testable import WhisperNotesLib

struct VocabularyTests {
    private func apply(_ text: String, _ pairs: KeyValuePairs<String, String>) -> String {
        Vocabulary(pairs.map { VocabularyEntry(id: UUID(), heard: $0.key, written: $0.value) }).apply(to: text)
    }

    // MARK: - Matching

    @Test func replacesWholeWordsIgnoringCase() {
        let text = apply("Ho dublato su avs ieri", ["AVS": "AWS", "dublato": "deployato"])
        #expect(text == "Ho deployato su AWS ieri")
    }

    @Test func ignoresAccentsOnBothSides() {
        #expect(apply("Un caffé, poi un CAFFÈ", ["caffe": "caffè"]) == "Un caffè, poi un caffè")
        #expect(apply("perche no", ["perché": "perché"]) == "perché no")
    }

    @Test func writesTheReplacementExactlyAsTyped() {
        #expect(apply("Dublato ieri. DUBLATO oggi", ["dublato": "deployato"]) == "deployato ieri. deployato oggi")
    }

    @Test func apostrophesAndPunctuationAreWordBoundaries() {
        let text = apply("l'AVS, poi (AVS). Su l’AVS!\nAVS", ["AVS": "AWS"])
        #expect(text == "l'AWS, poi (AWS). Su l’AWS!\nAWS")
    }

    @Test func neverMatchesInsideAWord() {
        #expect(apply("AVSX ravs avs2 Avs", ["avs": "AWS"]) == "AVSX ravs avs2 AWS")
    }

    @Test func matchesPhrasesAcrossAnyWhitespace() {
        let pairs: KeyValuePairs = ["silvio pava netto": "Silvio Pavanetto"]
        #expect(apply("Ciao Silvio  Pava\nNetto.", pairs) == "Ciao Silvio Pavanetto.")
        #expect(apply("Silvio, pava netto", pairs) == "Silvio, pava netto")
    }

    @Test func punctuationInsideAPhraseMustMatch() {
        let pairs: KeyValuePairs = ["dell'avs": "dell'AWS"]
        #expect(apply("Il costo dell’AVS e dell AVS", pairs) == "Il costo dell'AWS e dell AVS")
    }

    @Test func prefersTheLongestPhrase() {
        let text = apply("il data lake e la data", ["data": "dati", "data lake": "Data Lake"])
        #expect(text == "il Data Lake e la dati")
    }

    @Test func replacesInOnePass() {
        #expect(apply("a b", ["a": "b", "b": "c"]) == "b c")
        #expect(apply("AVS", ["avs": "AVS su AWS"]) == "AVS su AWS")
    }

    @Test func keepsTheTextWithoutEntriesOrMatches() {
        #expect(apply("Testo invariato.", [:]) == "Testo invariato.")
        #expect(apply("", ["a": "b"]).isEmpty)
        #expect(apply("  niente qui  ", ["avs": "AWS"]) == "  niente qui  ")
    }

    // MARK: - Validation

    @Test func rejectsAHeardValueWithoutAWordAtEachEnd() {
        #expect(Vocabulary.problem(heard: "  ", written: "x", among: []) != nil)
        #expect(Vocabulary.problem(heard: "...", written: "x", among: []) != nil)
        #expect(Vocabulary.problem(heard: "C++", written: "x", among: []) != nil)
        #expect(Vocabulary.problem(heard: "dell'avs", written: "x", among: []) == nil)
    }

    @Test func rejectsAnEmptyReplacement() {
        #expect(Vocabulary.problem(heard: "avs", written: " ", among: []) != nil)
    }

    @Test func rejectsADuplicateIgnoringCaseAccentsAndSpacing() {
        let existing = VocabularyEntry(id: UUID(), heard: "Caffè  Latte", written: "x")
        #expect(Vocabulary.problem(heard: "caffe latte", written: "y", among: [existing]) != nil)
        #expect(Vocabulary.problem(heard: "caffe latte", written: "y", among: [existing], excluding: existing.id) == nil)
        #expect(Vocabulary.problem(heard: "caffe", written: "y", among: [existing]) == nil)
    }
}
