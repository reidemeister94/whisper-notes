import Foundation
import Testing
@testable import WhisperNotesLib

/// The real worker and model. Opt-in: set WHISPER_NOTES_COHERE_PYTHON to a venv made by
/// setup_cohere_backend.sh (with WHISPER_NOTES_COHERE_HOME pointing elsewhere than the app's own).
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment[CohereBackend.pythonOverrideKey] != nil))
struct TranscriptionEngineIntegrationTests {
    @Test(.timeLimit(.minutes(5)))
    func theRealWorkerLoadsOnceAndTranscribesWarm() async throws {
        let temp = try TemporaryDirectory()
        var backend = CohereBackend.live()
        backend.workerLogURL = temp.url.appendingPathComponent("worker.log")
        #expect(backend.status() == .ready)
        let phrase = "Questa è una prova di registrazione."
        let audio = temp.url.appendingPathComponent("phrase.wav")
        try say(phrase, to: audio)
        let engine = TranscriptionEngine(launcher: backend.makeLauncher())
        defer { engine.shutdown() }

        let coldStart = ContinuousClock.now
        try await engine.load()
        let loaded = ContinuousClock.now - coldStart
        let first = try await engine.transcribe(audioURL: audio, language: "auto", verbatim: false)
        let warmStart = ContinuousClock.now
        let warm = try await engine.transcribe(audioURL: audio, language: "it", verbatim: true)
        let warmTime = ContinuousClock.now - warmStart

        print("INTEGRATION cold start (launch + load): \(loaded); warm phrase: \(warmTime); text: \(first)")
        #expect(CohereRecordingSmokeTest.transcription(first, matches: phrase))
        #expect(CohereRecordingSmokeTest.transcription(warm, matches: phrase))
        #expect(engine.isRunning) // the same worker served the load and both phrases
    }

    private func say(_ phrase: String, to url: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-v", "Alice", "--data-format=LEI16@16000", "-o", url.path, phrase]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }
}
