import Foundation

/// The titles the app gives a recording whose title the user left to it: dated until the text arrives, then the
/// text's first words, so the list reads as what was said.
enum NoteTitle {
    /// About what the list row shows of a title in a narrow window.
    static let maxLength = 60

    private static let sentenceEnds: Set<Character> = [".", "!", "?", "…"]
    private static let trailingPunctuation: Set<Character> = [".", ",", ";", ":", "!", "?", "…", "-", "–", "—"]

    static func dated(at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return "Recording \(formatter.string(from: date))"
    }

    /// The first sentence or line, cut at a word boundary when longer than `maxLength`, without trailing
    /// punctuation; nil when the text has no words. Reads only the characters it can return.
    static func fromText(_ text: String) -> String? {
        // One character past the limit shows whether a word ends exactly there, one more whether a stop ends it.
        let head = Array(text.drop(while: \.isWhitespace).prefix(maxLength + 2))
        var end = head.endIndex
        for index in head.indices {
            let next = index + 1 < head.endIndex ? head[index + 1] : nil
            // "3.5" or "mlx-audio.py" go on: a stop ends the sentence only before a space.
            if head[index].isNewline || (sentenceEnds.contains(head[index]) && next?.isWhitespace == true) {
                end = index
                break
            }
        }
        var title = head[..<end]
        if title.count > maxLength {
            let window = title.prefix(maxLength + 1)
            title = window.lastIndex(where: \.isWhitespace).map { window[..<$0] } ?? title.prefix(maxLength)
        }
        while let last = title.last, last.isWhitespace || trailingPunctuation.contains(last) {
            title.removeLast()
        }
        return title.isEmpty ? nil : String(title)
    }
}
