import Foundation
import Testing
@testable import WhisperNotesLib

/// Word timings placed on the text after the vocabulary and the user's edits.
struct TranscriptTimelineTests {
    /// One second per word: word i spans i ... i + 0.5.
    private func timed(_ text: String) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { TimedWord(text: String($1), start: Double($0), end: Double($0) + 0.5) }
    }

    /// Each timed word of `text` with its start, in text order.
    private func placed(_ text: String, _ words: [TimedWord]) -> [String: Double] {
        let nsText = text as NSString
        var result: [String: Double] = [:]
        for entry in TranscriptTimeline(text: text, words: words).entries {
            result[nsText.substring(with: entry.range)] = entry.start
        }
        return result
    }

    @Test func theTextAsTranscribedGetsEveryWordsTime() {
        let words = timed("Ciao, come stai? Bene.")
        let timeline = TranscriptTimeline(text: "Ciao, come stai?\n\nBene.", words: words)
        #expect(timeline.entries.map(\.start) == [0, 1, 2, 3])
        #expect(timeline.entries.map(\.range) == [
            NSRange(location: 0, length: 5), NSRange(location: 6, length: 4), NSRange(location: 11, length: 5),
            NSRange(location: 18, length: 5),
        ])
    }

    @Test func aFixedWordKeepsTheTimeOfTheWordItReplaced() {
        let result = placed("il preventivo va rivisto", timed("il preventiv va rivisto"))
        #expect(result == ["il": 0, "preventivo": 1, "va": 2, "rivisto": 3])
    }

    @Test func aVocabularyPhraseTakesTheSpanOfTheWordsItJoined() throws {
        let words = timed("chiedi a chat gpt adesso")
        let text = Vocabulary([VocabularyEntry(id: UUID(), heard: "chat gpt", written: "ChatGPT")]).apply(to: "chiedi a chat gpt adesso")
        let timeline = TranscriptTimeline(text: text, words: words)
        let entry = try #require(timeline.entries.first { (text as NSString).substring(with: $0.range) == "ChatGPT" })
        #expect(entry.start == 2)
        #expect(entry.end == 3.5)
        #expect(timeline.entries.map(\.start) == [0, 1, 2, 4])
    }

    @Test func aTypedWordHasNoTimeAndADeletedWordIsSkipped() {
        let result = placed("uno tre quattro aggiunto cinque", timed("uno due tre quattro cinque"))
        #expect(result == ["uno": 0, "tre": 2, "quattro": 3, "cinque": 4])
    }

    @Test func aRewrittenPassageSharesTheSpanByLength() {
        let timeline = TranscriptTimeline(text: "inizio xx yyyy fine", words: timed("inizio a b c fine"))
        // "xx yyyy" replaced the words from 1 to 3.5: 2.5 s shared as 2 to 4 characters.
        let starts = timeline.entries.map(\.start), ends = timeline.entries.map(\.end)
        #expect(starts.count == 4)
        #expect(starts[1] == 1 && abs(ends[1] - (1 + 2.5 / 3)) < 1e-9)
        #expect(abs(starts[2] - ends[1]) < 1e-9 && ends[2] == 3.5)
        #expect(starts[3] == 4)
    }

    @Test func aTypedNoteOrANoteWithoutTimingsHasNoEntries() {
        #expect(TranscriptTimeline(text: "testo", words: []).entries.isEmpty)
        #expect(TranscriptTimeline(text: " \n ", words: timed("a b")).entries.isEmpty)
    }

    @Test func theWordAtATimeIsHeldThroughThePauseAfterIt() {
        let timeline = TranscriptTimeline(text: "a b c", words: timed("a b c"))
        #expect(timeline.entry(at: -1) == nil)
        #expect(timeline.entry(at: 0)?.start == 0)
        #expect(timeline.entry(at: 0.9)?.start == 0)
        #expect(timeline.entry(at: 1)?.start == 1)
        #expect(timeline.entry(at: 99)?.start == 2)
    }

    @Test func aClickPlaysTheWordThereOrTheNextTimedOne() {
        // "uno nuovo due": "nuovo" was typed, so a click on it plays "due".
        let timeline = TranscriptTimeline(text: "uno nuovo due", words: timed("uno due"))
        #expect(timeline.time(atCharacter: 0) == 0)
        #expect(timeline.time(atCharacter: 3) == 0) // the end of "uno"
        #expect(timeline.time(atCharacter: 5) == 1)
        #expect(timeline.time(atCharacter: 13) == 1) // after the last word
        #expect(TranscriptTimeline(text: "x", words: []).time(atCharacter: 0) == nil)
    }

    @Test func rangesCountUTF16LikeTheTextView() {
        let text = "è 🎙️ ok"
        let timeline = TranscriptTimeline(text: text, words: timed("è 🎙️ ok"))
        #expect(timeline.entries.map { (text as NSString).substring(with: $0.range) } == ["è", "🎙️", "ok"])
    }

    @Test func theDiffFindsALongestCommonSubsequence() {
        var seed: UInt64 = 7
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }
        for _ in 0 ..< 300 {
            let a = (0 ..< next(12)).map { _ in next(4) }, b = (0 ..< next(12)).map { _ in next(4) }
            let pairs = TranscriptTimeline.commonSubsequence(a, b, maxEdits: 100) ?? []
            #expect(pairs.count == lcsLength(a, b), "\(a) \(b)")
            #expect(pairs.allSatisfy { a[$0.0] == b[$0.1] })
            #expect(zip(pairs, pairs.dropFirst()).allSatisfy { $0.0 < $1.0 && $0.1 < $1.1 })
        }
    }

    @Test func theDiffGivesUpPastItsLimit() {
        #expect(TranscriptTimeline.commonSubsequence([1, 2, 3], [4, 5, 6], maxEdits: 5) == nil)
        #expect(TranscriptTimeline.commonSubsequence([1, 2, 3], [4, 5, 6], maxEdits: 6)?.isEmpty == true)
    }

    private func lcsLength(_ a: [Int], _ b: [Int]) -> Int {
        var table = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in a.indices {
            for j in b.indices {
                table[i + 1][j + 1] = a[i] == b[j] ? table[i][j] + 1 : max(table[i][j + 1], table[i + 1][j])
            }
        }
        return table[a.count][b.count]
    }
}
