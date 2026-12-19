import Foundation
import Testing
@testable import WhisperNotesLib

/// Notes left without text by a quit, a crash or a missing speech model are transcribed at the next launch and
/// right after the model is installed, without the user asking.
@MainActor
final class AppStateResumeTests {
    let temp: TemporaryDirectory
    let workers = FakeWorkers()

    init() throws {
        temp = try TemporaryDirectory()
    }

    private func makeAppState(stamp: TestBackend.Stamp = .matching) throws -> AppState {
        try AppStateTranscriptionTests.makeAppState(in: temp, workers: workers, stamp: stamp)
    }

    /// A note as a quit mid-transcription leaves it: audio, no text, and nothing in memory about it.
    @discardableResult
    private func waitingNote(in state: AppState, language: String?, title: String = "Memo") throws -> UUID {
        let folder = state.db.audioDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "\(UUID().uuidString).wav"
        try Data("RIFF".utf8).write(to: folder.appendingPathComponent(name))
        return try #require(state.createTranscription(
            title: title, content: "", folderId: nil, duration: 4, audioFilename: name, language: language
        ))
    }

    private func note(_ id: UUID, in state: AppState) -> Transcription? {
        state.transcriptions.first { $0.id == id }
    }

    @Test func atLaunchEveryNoteWithAudioAndNoTextIsTranscribedInItsLanguage() async throws {
        let state = try makeAppState()
        let english = try waitingNote(in: state, language: "en", title: "Call")
        let older = try waitingNote(in: state, language: nil, title: "Old")
        let done = try #require(state.createTranscription(
            title: "Done", content: "testo", folderId: nil, duration: 4, audioFilename: "done.wav"
        ))
        state.createTranscription(title: "Typed", content: "", folderId: nil, duration: 0, audioFilename: nil)
        state.language = "de"

        state.resumeTranscriptions()
        await eventually { state.transcriptionStates.isEmpty && workers.requests.count == 2 }

        #expect(try #require(note(english, in: state)).content.hasPrefix("text of "))
        #expect(try #require(note(older, in: state)).content.hasPrefix("text of "))
        #expect(note(done, in: state)?.content == "testo")
        #expect(Set(workers.requests.map(\.language)) == ["en", "de"])
        #expect(note(older, in: state)?.language == "de")
    }

    @Test func atLaunchWithoutTheModelNothingIsMarkedFailed() throws {
        let state = try makeAppState(stamp: .none)
        let id = try waitingNote(in: state, language: "en")

        state.resumeTranscriptions()

        #expect(state.transcriptionStates[id] == nil)
        #expect(workers.launched.isEmpty)
    }

    @Test func aNoteThatFailedForTheMissingModelIsTranscribedOnceTheModelIsInstalled() async throws {
        let state = try makeAppState(stamp: .none)
        let id = try waitingNote(in: state, language: "fr")
        state.transcribe(noteId: id, language: "fr")
        #expect(state.transcriptionStates[id] == .failed(BackendStatus.outdated.message))

        let stamp = try TestBackend.shasum(#require(state.backend.requirementsURL))
        state.backend.setupScriptURL = try writeScript("echo \(stamp) > '\(state.backend.stampURL.path)'")
        state.runBackendSetup(uvPath: "/opt/uv-test/uv")
        await eventually { note(id, in: state)?.content.isEmpty == false }

        #expect(state.transcriptionStates[id] == nil)
        #expect(workers.requests.map(\.language) == ["fr"])
    }

    @Test func aFailedInstallQueuesNothing() async throws {
        let state = try makeAppState(stamp: .none)
        let id = try waitingNote(in: state, language: "fr")
        state.backend.setupScriptURL = try writeScript("exit 1")

        state.runBackendSetup(uvPath: "/opt/uv-test/uv")
        await eventually { state.setupRun?.isRunning == false }

        #expect(state.transcriptionStates[id] == nil)
        #expect(workers.launched.isEmpty)
    }

    /// The rule against loops: a failure never queues the note again. It keeps its error and Retry until the next
    /// launch or install, which try it once more.
    @Test func aNoteWithNoSpeechIsTriedOncePerLaunch() async throws {
        workers.respond = { worker, request in worker.answer(request, text: "") }
        let state = try makeAppState()
        let id = try waitingNote(in: state, language: "it")

        state.resumeTranscriptions()
        await eventually { state.transcriptionStates[id] == .failed(AppState.noSpeechMessage) }
        #expect(workers.requests.count == 1)

        let nextLaunch = try makeAppState()
        nextLaunch.resumeTranscriptions()
        await eventually { nextLaunch.transcriptionStates[id] == .failed(AppState.noSpeechMessage) }
        #expect(workers.requests.count == 2)
    }

    private func writeScript(_ body: String) throws -> URL {
        let url = temp.url.appendingPathComponent("setup-\(UUID().uuidString).sh")
        try body.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
