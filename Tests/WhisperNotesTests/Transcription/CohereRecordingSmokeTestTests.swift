import Foundation
import Testing
@testable import WhisperNotesLib

struct CohereRecordingSmokeTestTests {
    private let phrase = "Questa e' una prova di registrazione con il motore Cohere in WhisperNotes."

    @Test func transcriptionOfThePhraseMatches() {
        #expect(CohereRecordingSmokeTest.transcription(
            "Questa è una prova di registrazione con il motore Cohere in Whisper Notes.",
            matches: phrase
        ))
    }

    @Test func unrelatedTextDoesNotMatch() {
        // Cohere invented this from a silent recording.
        #expect(!CohereRecordingSmokeTest.transcription(
            "Che era costato tanti sforzi. La situazione interna a livello politico è la migliore dal 2011.",
            matches: phrase
        ))
    }

    @Test func emptyTranscriptionDoesNotMatch() {
        #expect(!CohereRecordingSmokeTest.transcription("", matches: phrase))
    }

    @MainActor
    @Test func theSmokeTestStateLivesOnlyInItsOwnFolder() throws {
        let root = try TemporaryDirectory()

        let state = CohereRecordingSmokeTest.makeIsolatedAppState(root: root.url)

        let inside = { (path: String) in path.hasPrefix(root.url.path) }
        #expect(inside(state.db.path))
        #expect(inside(state.db.audioDirectory.path))
        #expect(inside(state.notesPath))
        #expect(inside(state.backend.workerLogURL.path))
        #expect(state.hasCompletedSetup)
    }
}
