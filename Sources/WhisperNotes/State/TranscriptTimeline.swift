import Foundation

/// A note's timed words placed on its text as it is now, as UTF-16 ranges for the text view.
///
/// The stored words are the model's; the text has the vocabulary applied and the user's edits. The text's words
/// (runs without whitespace) are matched to the stored ones with a word-level diff. An unchanged word keeps its
/// times. A run of changed words between two unchanged ones takes the span of the stored words it replaced: one to
/// one when the counts agree (a fixed typo, a vocabulary word), else shared by length. A typed word that replaced
/// nothing has no time.
struct TranscriptTimeline {
    struct Entry: Equatable {
        let range: NSRange
        let start: TimeInterval
        let end: TimeInterval
    }

    /// In text order. Starts never decrease, because the diff keeps the order of both sides.
    let entries: [Entry]

    /// The most inserted plus deleted words the diff looks for in the changed middle of the text; past it the middle
    /// is shared by length. The diff's time grows with the text times the edits, its memory with the edits squared.
    static let maxEdits = 1000

    init(text: String, words: [TimedWord]) {
        let tokens = Self.tokens(in: text)
        guard !tokens.isEmpty, !words.isEmpty else {
            entries = []
            return
        }
        var entries: [Entry] = []
        entries.reserveCapacity(tokens.count)
        var previous = (token: 0, word: 0)
        for pair in Self.matches(tokens.map(\.text), words.map(\.text)) + [(tokens.count, words.count)] {
            Self.fill(&entries, tokens[previous.token ..< pair.0], words[previous.word ..< pair.1])
            if pair.0 < tokens.count {
                entries.append(Entry(range: tokens[pair.0].range, start: words[pair.1].start, end: words[pair.1].end))
            }
            previous = (pair.0 + 1, pair.1 + 1)
        }
        self.entries = entries
    }

    /// The word being spoken at `time`: the last one that started by then, held through the pause after it.
    func entry(at time: TimeInterval) -> Entry? {
        let index = firstIndex { $0.start > time }
        return index > 0 ? entries[index - 1] : nil
    }

    /// Where playback starts for a click at UTF-16 offset `index`: the word there (a caret just after a word counts
    /// as on it) or the next timed one, else the last timed word.
    func time(atCharacter index: Int) -> TimeInterval? {
        let found = firstIndex { NSMaxRange($0.range) >= index }
        return found < entries.count ? entries[found].start : entries.last?.start
    }

    /// Entries are in text order and in time order, so both lookups are binary searches.
    private func firstIndex(where isPast: (Entry) -> Bool) -> Int {
        var low = 0, high = entries.count
        while low < high {
            let middle = (low + high) / 2
            if isPast(entries[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    // MARK: - Words of the text

    struct Token {
        let range: NSRange
        let text: String
    }

    /// The text's runs of non-whitespace, the same split the worker's words come from.
    static func tokens(in text: String) -> [Token] {
        var tokens: [Token] = []
        var start: String.Index?
        var startOffset = 0, offset = 0
        let utf16 = text.utf16
        var index = utf16.startIndex
        while index != utf16.endIndex {
            let isSpace = Self.isWhitespace(utf16[index])
            if !isSpace, start == nil {
                (start, startOffset) = (index, offset)
            } else if isSpace, let wordStart = start {
                tokens.append(Token(
                    range: NSRange(location: startOffset, length: offset - startOffset),
                    text: String(text[wordStart ..< index])
                ))
                start = nil
            }
            index = utf16.index(after: index)
            offset += 1
        }
        if let start {
            tokens.append(Token(range: NSRange(location: startOffset, length: offset - startOffset), text: String(text[start...])))
        }
        return tokens
    }

    private static func isWhitespace(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x09 ... 0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000 ... 0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000: true
        default: false
        }
    }

    // MARK: - Matching

    /// Index pairs (token, word) of unchanged words, in order: the common start and end, and a diff of the middle.
    static func matches(_ tokens: [String], _ words: [String]) -> [(Int, Int)] {
        let limit = min(tokens.count, words.count)
        var prefix = 0
        while prefix < limit, tokens[prefix] == words[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < limit - prefix, tokens[tokens.count - 1 - suffix] == words[words.count - 1 - suffix] {
            suffix += 1
        }
        var pairs = (0 ..< prefix).map { ($0, $0) }
        let middleTokens = tokens[prefix ..< tokens.count - suffix], middleWords = words[prefix ..< words.count - suffix]
        if !middleTokens.isEmpty, !middleWords.isEmpty {
            // The diff compares integers: one id per distinct word.
            var ids: [String: Int] = [:]
            func id(_ word: String) -> Int {
                if let known = ids[word] { return known }
                ids[word] = ids.count
                return ids.count - 1
            }
            let a = middleTokens.map(id), b = middleWords.map(id)
            for (i, j) in commonSubsequence(a, b, maxEdits: maxEdits) ?? [] {
                pairs.append((prefix + i, prefix + j))
            }
        }
        pairs += (0 ..< suffix).reversed().map { (tokens.count - 1 - $0, words.count - 1 - $0) }
        return pairs
    }

    /// The index pairs of a longest common subsequence of `a` and `b`, or nil when more than `maxEdits` insertions
    /// and deletions separate them. Myers' O((N + M) D) diff; `trace[d]` keeps the furthest x on each diagonal k in
    /// -d ... d before round d, for the walk back.
    static func commonSubsequence(_ a: [Int], _ b: [Int], maxEdits: Int) -> [(Int, Int)]? {
        let n = a.count, m = b.count
        let maxD = min(n + m, maxEdits)
        var v = [Int](repeating: 0, count: 2 * maxD + 3)
        let center = maxD + 1
        var trace: [[Int]] = []
        for d in 0 ... maxD {
            trace.append(Array(v[(center - d) ... (center + d)]))
            for k in stride(from: -d, through: d, by: 2) {
                var x = k == -d || (k != d && v[center + k - 1] < v[center + k + 1]) ? v[center + k + 1] : v[center + k - 1] + 1
                var y = x - k
                while x < n, y < m, a[x] == b[y] {
                    x += 1
                    y += 1
                }
                v[center + k] = x
                if x >= n, y >= m {
                    return walkBack(trace, n: n, m: m)
                }
            }
        }
        return nil
    }

    private static func walkBack(_ trace: [[Int]], n: Int, m: Int) -> [(Int, Int)] {
        var pairs: [(Int, Int)] = []
        var (x, y) = (n, m)
        for d in stride(from: trace.count - 1, through: 0, by: -1) {
            let v = trace[d], k = x - y
            let previousK = k == -d || (k != d && v[k - 1 + d] < v[k + 1 + d]) ? k + 1 : k - 1
            let previousX = d == 0 ? 0 : v[previousK + d]
            let previousY = d == 0 ? 0 : previousX - previousK
            while x > previousX, y > previousY {
                x -= 1
                y -= 1
                pairs.append((x, y))
            }
            (x, y) = (previousX, previousY)
        }
        return pairs.reversed()
    }

    /// Times for a run of changed words from the stored words they replaced.
    private static func fill(_ entries: inout [Entry], _ tokens: ArraySlice<Token>, _ words: ArraySlice<TimedWord>) {
        guard let first = words.first, let last = words.last, !tokens.isEmpty else { return }
        if tokens.count == words.count {
            for (token, word) in zip(tokens, words) {
                entries.append(Entry(range: token.range, start: word.start, end: word.end))
            }
            return
        }
        let total = Double(tokens.reduce(0) { $0 + $1.range.length })
        let span = last.end - first.start
        var start = first.start
        for token in tokens {
            let end = start + span * Double(token.range.length) / total
            entries.append(Entry(range: token.range, start: start, end: end))
            start = end
        }
    }
}
