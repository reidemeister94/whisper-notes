import XCTest
@testable import WhisperNotesLib

final class CohereRecordingSmokeTestTests: XCTestCase {
    private let phrase = "Questa e' una prova di registrazione con il motore Cohere in WhisperNotes."

    func testTranscriptionOfThePhraseMatches() {
        XCTAssertTrue(CohereRecordingSmokeTest.transcription(
            "Questa è una prova di registrazione con il motore Cohere in Whisper Notes.",
            matches: phrase
        ))
    }

    func testUnrelatedTextDoesNotMatch() {
        // Cohere invented this from a silent recording.
        XCTAssertFalse(CohereRecordingSmokeTest.transcription(
            "Che era costato tanti sforzi. La situazione interna a livello politico è la migliore dal 2011.",
            matches: phrase
        ))
    }

    func testEmptyTranscriptionDoesNotMatch() {
        XCTAssertFalse(CohereRecordingSmokeTest.transcription("", matches: phrase))
    }
}
