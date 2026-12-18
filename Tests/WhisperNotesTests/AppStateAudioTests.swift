import Foundation
import Testing
@testable import WhisperNotesLib

/// Audio that reaches notes outside the recording sheet: playback, imported files and recovered recordings.
@MainActor
final class AppStateAudioTests {
    let temp: TemporaryDirectory
    let workers = FakeWorkers()
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        appState = try AppStateTranscriptionTests.makeAppState(in: temp, workers: workers, stamp: .matching)
    }

    private func note(_ id: UUID?) -> Transcription? {
        appState.transcriptions.first { $0.id == id }
    }

    // MARK: - Playback

    @Test func aNoteWithAudioPlaysItsFileFromTheAudioFolder() throws {
        let id = try #require(appState.createTranscription(
            title: "A", content: "", folderId: nil, duration: 1, audioFilename: "take.wav"
        ))
        let typed = try #require(appState.createTranscription(
            title: "B", content: "typed", folderId: nil, duration: 0, audioFilename: nil
        ))

        #expect(try appState.audioURL(for: #require(note(id))) == appState.db.audioDirectory.appendingPathComponent("take.wav"))
        #expect(try appState.audioURL(for: #require(note(typed))) == nil)
    }
}
