import Foundation

/// Keeps the list's notes between redraws, and tells the list when to build itself anew.
///
/// Every change of `AppState`, a selection included, redraws the list, which asks for its notes again; the last
/// result is reused while the notes, the sidebar choice and the search stay the same, so a click does not search the
/// library again.
@MainActor
final class NoteFilter {
    private struct Query: Equatable {
        let notes: [Transcription]
        let sidebar: SidebarSelection?
        let search: String
    }

    private var last: (query: Query, result: [Transcription])?
    /// Changes when the list may gain rows it did not show, such as Favorites to All Notes or a shorter search.
    /// The list view rebuilds then, because SwiftUI's diff of rows into a list that shows some froze the window for
    /// seconds (Favorites to All Notes took 10 s at 5,000 notes) while a rebuild takes 65 ms; a change that only
    /// removes rows diffs faster than that.
    private(set) var generation = 0

    func notes(
        in all: [Transcription], sidebar: SidebarSelection?, search: String, filter: () -> [Transcription]
    ) -> [Transcription] {
        let query = Query(notes: all, sidebar: sidebar, search: search)
        // Recent depends on the clock, so it is never reused.
        if let last, last.query == query, sidebar != .recent {
            return last.result
        }
        if let last, !Self.narrows(from: last.query, to: query) {
            generation += 1
        }
        let result = Signposts.interval("Filter notes", filter)
        last = (query, result)
        return result
    }

    /// Every note `new` shows, `old` showed too: the same sidebar choice or one inside All Notes, and each word of
    /// the old search inside a word of the new one, since a note must contain every word. A change of the notes
    /// themselves (an edit, a new note) adds at most a row or two, which the diff handles quickly.
    private static func narrows(from old: Query, to new: Query) -> Bool {
        guard old.sidebar == new.sidebar || old.sidebar == .all || old.sidebar == nil else { return false }
        let newWords = words(new.search)
        return words(old.search).allSatisfy { word in
            newWords.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    private static func words(_ search: String) -> [Substring] {
        search.split(whereSeparator: \.isWhitespace)
    }
}
