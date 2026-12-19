import Foundation
import Testing
@testable import WhisperNotesLib

/// The search typed in the toolbar: which notes match, in which order, and the passage each row shows.
struct NoteSearchTests {
    private func note(_ title: String, _ content: String = "", tags: [String] = []) -> SearchableNote {
        SearchableNote(Transcription(
            id: UUID(), title: title, content: content, folderId: nil, isFavorite: false, duration: 0, audioFilename: nil,
            createdAt: Date(), updatedAt: Date(), tags: tags.map { Tag(id: UUID(), name: $0, color: "#0A84FF") }
        ))
    }

    /// The bold parts of a highlighted text, in order.
    private func bold(_ text: AttributedString) -> [String] {
        text.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(text[$0.range].characters) }
    }

    @Test func aBlankSearchIsNoSearch() {
        #expect(NoteSearch("") == nil)
        #expect(NoteSearch("   \n") == nil)
    }

    @Test func caseAndAccentsAreIgnoredBothWays() throws {
        let search = try #require(NoteSearch("PERCHE"))
        #expect(search.rank(of: note("Domanda", "Ma perché no?")) == .text)
        let accented = try #require(NoteSearch("perché"))
        #expect(accented.rank(of: note("Domanda", "perche senza accento")) == .text)
    }

    /// Words are found anywhere and in any order, like a search in Mail: "budget riunione" finds "la riunione sul budget".
    @Test func everyWordMustAppearSomewhere() throws {
        let search = try #require(NoteSearch("budget riunione"))
        #expect(search.rank(of: note("Lunedì", "la riunione sul budget")) == .text)
        #expect(search.rank(of: note("Lunedì", "la riunione di oggi")) == nil)
    }

    @Test func aTitleMatchRanksBeforeATagMatchBeforeAText() throws {
        let search = try #require(NoteSearch("deploy"))
        #expect(search.rank(of: note("Deploy di venerdì")) == .title)
        #expect(search.rank(of: note("Venerdì", tags: ["deploy"])) == .tag)
        #expect(search.rank(of: note("Venerdì", "il deploy è andato")) == .text)
        #expect(NoteSearch.Rank.title < .tag && NoteSearch.Rank.tag < .text)
    }

    /// The weakest field a word needed decides the rank: one word only in the text makes it a text match.
    @Test func theRankIsTheWeakestFieldAnyWordNeeded() throws {
        let search = try #require(NoteSearch("deploy rollback"))
        #expect(search.rank(of: note("Deploy rollback")) == .title)
        #expect(search.rank(of: note("Deploy", tags: ["rollback"])) == .tag)
        #expect(search.rank(of: note("Deploy", "serve un rollback", tags: ["rollback"])) == .tag)
        #expect(search.rank(of: note("Deploy", "serve un rollback")) == .text)
    }

    @Test func highlightingBoldsEveryOccurrenceOfEveryWordAsWritten() throws {
        let search = try #require(NoteSearch("perche budget"))
        let text = search.highlighted("Perché il BUDGET? perché sì")
        #expect(String(text.characters) == "Perché il BUDGET? perché sì")
        #expect(bold(text) == ["Perché", "BUDGET", "perché"])
    }

    @Test func overlappingWordsAreBoldOnce() throws {
        let search = try #require(NoteSearch("riunio unione"))
        #expect(bold(search.highlighted("la riunione")) == ["riunione"])
    }

    /// A long transcript is one line; the row shows the text around the first match, not its first 200 characters.
    @Test func thePassageStartsShortlyBeforeTheFirstMatchOnAWordBoundary() throws {
        let filler = String(repeating: "parole di riempimento ", count: 40)
        let content = filler + "qui si parla del preventivo\ncon il cliente " + filler
        let search = try #require(NoteSearch("preventivo"))
        let passage = try #require(search.passage(in: content))
        let text = String(passage.characters)

        #expect(text.hasPrefix("\u{2026}"))
        #expect(text.dropFirst().first?.isWhitespace == false)
        #expect(text.contains("qui si parla del preventivo con il cliente"))
        #expect(text.count <= Transcription.previewLength + 1)
        #expect(bold(passage) == ["preventivo"])
    }

    @Test func aMatchNearTheStartShowsTheTextFromItsStart() throws {
        let search = try #require(NoteSearch("budget"))
        let passage = try #require(search.passage(in: "Il budget è approvato."))
        #expect(String(passage.characters) == "Il budget è approvato.")
    }

    @Test func thePassageUsesTheEarliestOfTheWords() throws {
        let search = try #require(NoteSearch("cliente preventivo"))
        let passage = try #require(search.passage(in: "preventivo inviato, poi il cliente ha risposto"))
        #expect(String(passage.characters).hasPrefix("preventivo"))
        #expect(bold(passage) == ["preventivo", "cliente"])
    }

    @Test func noPassageWhenTheTextDoesNotMatch() throws {
        let search = try #require(NoteSearch("deploy"))
        #expect(search.passage(in: "nessuna corrispondenza") == nil)
    }
}
