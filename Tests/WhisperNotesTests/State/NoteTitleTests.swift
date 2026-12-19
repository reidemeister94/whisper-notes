import Foundation
import Testing
@testable import WhisperNotesLib

/// The titles the app gives a note: dated until its text arrives, then the text's first words.
struct NoteTitleTests {
    @Test func theDatedTitleIsRecordingWithDateAndTime() throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 9, minute: 5)))
        #expect(NoteTitle.dated(at: date) == "Recording 2026-12-18 09:05")
    }

    @Test func theTitleIsTheFirstSentenceWithoutItsFullStop() {
        #expect(NoteTitle.fromText("Chiamare Marco per il deploy. Poi il resto.") == "Chiamare Marco per il deploy")
        #expect(NoteTitle.fromText("Funziona la pipeline? Sì.") == "Funziona la pipeline")
        #expect(NoteTitle.fromText("Una nota sola") == "Una nota sola")
    }

    @Test func aLongSentenceIsCutAtAWordBoundaryNearSixtyCharacters() throws {
        let text = "Riunione con il team di piattaforma sul rollout del nuovo cluster Kubernetes in produzione"
        let title = try #require(NoteTitle.fromText(text))
        #expect(title == "Riunione con il team di piattaforma sul rollout del nuovo")
        #expect(title.count <= NoteTitle.maxLength)
        #expect(text.hasPrefix(title + " "))
    }

    @Test func aCutNeverEndsOnPunctuation() {
        let text = "Allora, per il deploy di domani servono: database, cache, code e worker, poi il resto"
        #expect(NoteTitle.fromText(text) == "Allora, per il deploy di domani servono: database, cache")
    }

    @Test func oneWordLongerThanTheLimitIsCutInside() {
        let word = String(repeating: "a", count: 80)
        #expect(NoteTitle.fromText(word) == String(repeating: "a", count: NoteTitle.maxLength))
    }

    @Test func aFullStopInsideANumberOrANameDoesNotEndTheSentence() {
        #expect(NoteTitle.fromText("Versione 3.5 di mlx-audio va bene.") == "Versione 3.5 di mlx-audio va bene")
    }

    @Test func theFirstLineEndsTheSentence() {
        #expect(NoteTitle.fromText("  Lista della spesa\nlatte, pane") == "Lista della spesa")
    }

    @Test func textWithoutWordsGivesNoTitle() {
        #expect(NoteTitle.fromText("") == nil)
        #expect(NoteTitle.fromText("  \n ") == nil)
        #expect(NoteTitle.fromText("...") == nil)
    }
}
