import Foundation

/// The search typed in the toolbar: every word must appear in the note's title, a tag name or the text, in any order,
/// ignoring case and accents ("perche" finds "perché").
struct NoteSearch {
    /// Where the words were found; a note is ranked by the weakest field any word needed.
    enum Rank: Int, Comparable {
        case title, tag, text

        static func < (lhs: Rank, rhs: Rank) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    /// The words as typed, for highlighting the original text.
    let words: [String]
    private let foldedWords: [[UInt8]]

    /// Characters of text shown before the first match, so the matched word has some context.
    static let passageLead = 30
    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    init?(_ text: String) {
        words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return nil }
        foldedWords = words.map(SearchableNote.fold)
    }

    func rank(of note: SearchableNote) -> Rank? {
        var rank = Rank.title
        for word in foldedWords {
            if Self.contains(note.title, word) { continue }
            if Self.contains(note.tags, word) {
                rank = max(rank, .tag)
                continue
            }
            guard Self.contains(note.content, word) else { return nil }
            rank = .text
        }
        return rank
    }

    /// A byte search on folded text: eight to ten times faster than a case- and accent-insensitive string search.
    private static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty, needle.count <= haystack.count else { return needle.isEmpty }
        return haystack.withUnsafeBytes { text in
            needle.withUnsafeBytes { word in
                memmem(text.baseAddress, text.count, word.baseAddress, word.count) != nil
            }
        }
    }

    // MARK: - Showing the match

    /// `text` with every occurrence of every word in bold, as written in the note.
    func highlighted(_ text: String) -> AttributedString {
        var ranges: [Range<String.Index>] = []
        for word in words {
            var searchStart = text.startIndex
            while let found = text.range(of: word, options: Self.options, range: searchStart ..< text.endIndex) {
                ranges.append(found)
                searchStart = found.upperBound
            }
        }
        var result = AttributedString()
        var position = text.startIndex
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) where range.upperBound > position {
            let start = max(range.lowerBound, position)
            result += AttributedString(text[position ..< start])
            var match = AttributedString(text[start ..< range.upperBound])
            match.inlinePresentationIntent = .stronglyEmphasized
            result += match
            position = range.upperBound
        }
        result += AttributedString(text[position...])
        return result
    }

    /// The text around the first match, on one line and highlighted, or nil when only the title or a tag matched.
    /// It starts a few words before the match, so a long transcript shows where the word is, not its opening.
    func passage(in content: String) -> AttributedString? {
        let first = words.compactMap { content.range(of: $0, options: Self.options)?.lowerBound }.min()
        guard let first else { return nil }
        var start = content.index(first, offsetBy: -Self.passageLead, limitedBy: content.startIndex) ?? content.startIndex
        if start > content.startIndex,
           // Begins at a word rather than inside one.
           let space = content[start ..< first].firstIndex(where: \.isWhitespace)
        {
            start = content.index(after: space)
        }
        let end = content.index(start, offsetBy: Transcription.previewLength, limitedBy: content.endIndex) ?? content.endIndex
        let line = String(content[start ..< end].map { $0.isNewline || $0 == "\t" ? " " : $0 })
        return highlighted((start > content.startIndex ? "\u{2026}" : "") + line)
    }
}

/// A note's title, tag names and text folded once (lower case, no accents) as UTF-8, so every word of a search is a
/// plain byte search.
struct SearchableNote {
    let title: [UInt8]
    /// The tag names, one per line; a search word never holds a line break, so it never spans two names.
    let tags: [UInt8]
    let content: [UInt8]

    init(_ note: Transcription) {
        title = Self.fold(note.title)
        tags = Self.fold(note.tags.map(\.name).joined(separator: "\n"))
        content = Self.fold(note.content)
    }

    /// Plain ASCII, most titles and many notes, is lowered byte by byte; anything else goes through Foundation's
    /// folding, the same rules as the highlighting's case- and accent-insensitive search.
    static func fold(_ text: String) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        for byte in text.utf8 {
            guard byte < 0x80 else {
                return Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).utf8)
            }
            bytes.append(byte >= 0x41 && byte <= 0x5A ? byte + 0x20 : byte)
        }
        return bytes
    }
}

/// The folded notes, kept between keystrokes and folded again only for a note that changed since.
@MainActor
final class SearchIndex {
    private struct Entry: Sendable {
        // Every write of a title or text sets `updatedAt`; the lengths and tags also catch a tag renamed elsewhere.
        let updatedAt: Date
        let titleLength: Int
        let contentLength: Int
        let tags: [Tag]
        let folded: SearchableNote

        init(_ note: Transcription) {
            updatedAt = note.updatedAt
            titleLength = note.title.utf8.count
            contentLength = note.content.utf8.count
            tags = note.tags
            folded = SearchableNote(note)
        }

        func describes(_ note: Transcription) -> Bool {
            updatedAt == note.updatedAt && titleLength == note.title.utf8.count
                && contentLength == note.content.utf8.count && tags == note.tags
        }
    }

    private var entries: [UUID: Entry] = [:]

    /// Folds `notes` off the main thread, so the first search finds them ready. A search before this ends folds what
    /// it needs itself, and a note that changes meanwhile no longer matches its entry, so it is folded again when
    /// searched: the result is never stale.
    func prepare(_ notes: [Transcription]) async {
        let prepared = await Task.detached(priority: .utility) {
            Dictionary(notes.map { ($0.id, Entry($0)) }, uniquingKeysWith: { _, last in last })
        }.value
        // An entry a search made meanwhile is as new as the note was then, never older than the prepared one.
        entries = entries.isEmpty ? prepared : entries.merging(prepared) { current, _ in current }
    }

    var foldedCount: Int {
        entries.count
    }

    /// The notes `include` keeps that match, title matches first, then tag matches, then text matches, each group in
    /// the order of `notes`.
    func results(of search: NoteSearch, in notes: [Transcription], where include: (Transcription) -> Bool) -> [Transcription] {
        var groups: [[Transcription]] = [[], [], []]
        for note in notes where include(note) {
            if let rank = search.rank(of: folded(note)) {
                groups[rank.rawValue].append(note)
            }
        }
        if entries.count > notes.count {
            let ids = Set(notes.map(\.id))
            entries = entries.filter { ids.contains($0.key) }
        }
        return groups.flatMap(\.self)
    }

    private func folded(_ note: Transcription) -> SearchableNote {
        if let entry = entries[note.id], entry.describes(note) {
            return entry.folded
        }
        let entry = Entry(note)
        entries[note.id] = entry
        return entry.folded
    }
}
