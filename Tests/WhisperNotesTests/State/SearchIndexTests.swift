import Foundation
import Testing
@testable import WhisperNotesLib

/// The folded notes prepared in the background at launch: the first search finds them ready, and a note that changed
/// after the copy was taken is still found by what it says now.
@MainActor
struct SearchIndexTests {
    private let launchedAt = Date(timeIntervalSince1970: 1_000_000)

    private func note(_ content: String) -> Transcription {
        Transcription(
            id: UUID(), title: "Nota", content: content, folderId: nil, isFavorite: false, duration: 0, audioFilename: nil,
            createdAt: launchedAt, updatedAt: launchedAt, tags: []
        )
    }

    private func edited(_ note: Transcription, to content: String) -> Transcription {
        var edited = note
        edited.content = content
        edited.updatedAt = launchedAt.addingTimeInterval(5)
        return edited
    }

    private func matches(_ query: String, in notes: [Transcription], of index: SearchIndex) throws -> [UUID] {
        try index.results(of: #require(NoteSearch(query)), in: notes) { _ in true }.map(\.id)
    }

    @Test func aPreparedIndexHoldsEveryNoteAndFindsThem() async throws {
        let notes = [note("la riunione sul budget"), note("niente di nuovo")]
        let index = SearchIndex()

        await index.prepare(notes)

        #expect(index.foldedCount == 2)
        #expect(try matches("budget", in: notes, of: index) == [notes[0].id])
    }

    @Test func aNoteEditedAfterTheLaunchCopyIsFoundByItsNewText() async throws {
        let original = note("il preventivo di marzo")
        let now = edited(original, to: "il consuntivo di marzo")
        let index = SearchIndex()

        await index.prepare([original])

        #expect(try matches("consuntivo", in: [now], of: index) == [now.id])
        #expect(try matches("preventivo", in: [now], of: index).isEmpty)
    }

    /// The user typed before the background fold ended: what that search folded is kept over the older copy.
    @Test func aSearchBeforeThePreparationEndsIsNotUndoneByIt() async throws {
        let original = note("il preventivo di marzo")
        let now = edited(original, to: "il consuntivo di marzo")
        let index = SearchIndex()
        #expect(try matches("consuntivo", in: [now], of: index) == [now.id])

        await index.prepare([original])

        #expect(try matches("consuntivo", in: [now], of: index) == [now.id])
        #expect(try matches("preventivo", in: [now], of: index).isEmpty)
    }
}
