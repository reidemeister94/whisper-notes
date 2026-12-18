import Foundation

/// A word or phrase the transcriber always gets wrong (`heard`) and the text the user wants instead (`written`).
public struct VocabularyEntry: Identifiable, Hashable {
    public let id: UUID
    public var heard: String
    public var written: String

    public init(id: UUID, heard: String, written: String) {
        self.id = id
        self.heard = heard
        self.written = written
    }
}

/// Replaces each `heard` phrase in a transcript with its `written` text, exactly as the user typed it.
/// A phrase is a run of words (letters and digits); case and accents are ignored, any whitespace between
/// words matches any other, and other punctuation between words must match. At each word the longest
/// phrase wins, and replaced text is never matched again.
struct Vocabulary {
    private struct Word {
        let range: Range<String.Index>
        let key: String
    }

    private struct Phrase {
        let words: [String]
        let gaps: [String]
        let written: String
    }

    /// Phrases by their first word, longest first.
    private let phrases: [String: [Phrase]]

    init(_ entries: [VocabularyEntry]) {
        var phrases: [String: [Phrase]] = [:]
        for entry in entries {
            let (words, gaps) = Self.split(entry.heard)
            guard let first = words.first else { continue }
            phrases[first, default: []].append(Phrase(words: words, gaps: gaps, written: entry.written))
        }
        self.phrases = phrases.mapValues { $0.sorted { $0.words.count > $1.words.count } }
    }

    func apply(to text: String) -> String {
        guard !phrases.isEmpty else { return text }
        let words = Self.words(in: text)
        var output = ""
        var copied = text.startIndex
        var index = 0
        while index < words.count {
            guard let phrase = phrases[words[index].key]?.first(where: { matches($0, words[index...], in: text) }) else {
                index += 1
                continue
            }
            output += text[copied ..< words[index].range.lowerBound]
            output += phrase.written
            copied = words[index + phrase.words.count - 1].range.upperBound
            index += phrase.words.count
        }
        return output + text[copied...]
    }

    /// Why `heard` and `written` cannot be saved, or nil when they can. `excluding` is the entry being edited.
    static func problem(heard: String, written: String, among entries: [VocabularyEntry], excluding id: UUID? = nil) -> String? {
        let heard = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        // Punctuation at the ends would be ignored by matching, so "C++" would replace every "C".
        guard let first = heard.first, let last = heard.last, first.isWordCharacter, last.isWordCharacter else {
            return "“Heard” must start and end with a letter or digit."
        }
        if written.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "“Written” cannot be empty."
        }
        let key = matchKey(heard)
        if entries.contains(where: { $0.id != id && matchKey($0.heard) == key }) {
            return "“\(heard)” is already in the vocabulary."
        }
        return nil
    }

    // MARK: - Words

    private func matches(_ phrase: Phrase, _ words: ArraySlice<Word>, in text: String) -> Bool {
        guard words.count >= phrase.words.count else { return false }
        let start = words.startIndex
        for offset in 1 ..< phrase.words.count {
            let previous = words[start + offset - 1], word = words[start + offset]
            guard word.key == phrase.words[offset],
                  Self.gapKey(text[previous.range.upperBound ..< word.range.lowerBound]) == phrase.gaps[offset - 1]
            else { return false }
        }
        return true
    }

    /// Two `heard` values with the same key match the same text.
    private static func matchKey(_ heard: String) -> String {
        let (words, gaps) = split(heard)
        return zip(gaps, words.dropFirst()).reduce(words.first ?? "") { $0 + $1.0 + $1.1 }
    }

    private static func split(_ heard: String) -> (words: [String], gaps: [String]) {
        let words = words(in: heard)
        let gaps = zip(words, words.dropFirst()).map { gapKey(heard[$0.range.upperBound ..< $1.range.lowerBound]) }
        return (words.map(\.key), gaps)
    }

    private static func words(in text: String) -> [Word] {
        var words: [Word] = []
        var start: String.Index?
        for index in text.indices {
            let isWord = text[index].isWordCharacter
            if isWord, start == nil {
                start = index
            } else if !isWord, let wordStart = start {
                words.append(word(text[wordStart ..< index]))
                start = nil
            }
        }
        if let start {
            words.append(word(text[start...]))
        }
        return words
    }

    private static func word(_ text: Substring) -> Word {
        Word(range: text.startIndex ..< text.endIndex, key: text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil))
    }

    /// The transcriber and macOS text fields each produce both apostrophes, and line breaks
    /// or double spaces are layout, not words.
    private static func gapKey(_ gap: Substring) -> String {
        var key = ""
        for character in gap {
            if character.isWhitespace {
                if key.last != " " { key.append(" ") }
            } else {
                key.append(character == "’" ? "'" : character)
            }
        }
        return key
    }
}

private extension Character {
    var isWordCharacter: Bool {
        isLetter || isNumber
    }
}
