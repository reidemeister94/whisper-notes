import AVFoundation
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
        let first = try await engine.transcribe(audioURL: audio, language: "it", verbatim: false)
        let warmStart = ContinuousClock.now
        let warm = try await engine.transcribe(audioURL: audio, language: "it", verbatim: true)
        let warmTime = ContinuousClock.now - warmStart

        print("INTEGRATION cold start (launch + load): \(loaded); warm phrase: \(warmTime); text: \(first)")
        #expect(CohereRecordingSmokeTest.transcription(first, matches: phrase))
        #expect(CohereRecordingSmokeTest.transcription(warm, matches: phrase))
        #expect(engine.isRunning) // the same worker served the load and both phrases

        // A full pass also brings each word's time: the text's words, in order, within the audio.
        let transcript = try await engine.transcript(audioURL: audio, language: "it", verbatim: false)
        #expect(transcript.text == first)
        #expect(transcript.words.map(\.text) == first.split(separator: " ").map(String.init))
        let length = TranscriptionEngine.audioDuration(of: audio)
        #expect(transcript.words.allSatisfy { $0.start >= 0 && $0.start < $0.end && $0.end <= length + 0.01 })
        #expect(zip(transcript.words, transcript.words.dropFirst()).allSatisfy { $0.start <= $1.start })
    }

    @Test(.timeLimit(.minutes(5)))
    func thePreviewKeepsUpAndStopWaitsOnlyForTheSegmentInFlight() async throws {
        let temp = try TemporaryDirectory()
        var backend = CohereBackend.live()
        backend.workerLogURL = temp.url.appendingPathComponent("worker.log")
        let speech = temp.url.appendingPathComponent("speech.wav")
        try say(Self.paragraph, to: speech)
        let samples = try readSamples(speech)
        let engine = TranscriptionEngine(launcher: backend.makeLauncher())
        defer { engine.shutdown() }
        try await engine.load()
        let transcribe: LivePreview.Transcriber = { try await engine.transcribe(audioURL: $0, language: "it", verbatim: false) }

        let preview = LivePreview(directory: temp.url)
        preview.start(transcribe)
        for seconds in [3, 6, 12] {
            let before = preview.text
            let start = ContinuousClock.now
            preview.add(Array(samples.prefix(seconds * 16000)))
            await eventually { preview.text != before }
            print("INTEGRATION preview of a \(seconds) s segment: \(ContinuousClock.now - start)")
            #expect(preview.text != before)
        }

        let alone = ContinuousClock.now
        _ = try await engine.transcribe(audioURL: speech, language: "it", verbatim: false)
        let finalAlone = ContinuousClock.now - alone
        let stopped = LivePreview(directory: temp.url)
        stopped.start(transcribe)
        for _ in 0 ..< 3 {
            stopped.add(Array(samples.prefix(12 * 16000)))
        }
        try await Task.sleep(for: .milliseconds(20))
        stopped.stop()
        let afterStop = ContinuousClock.now
        let text = try await engine.transcribe(audioURL: speech, language: "it", verbatim: false)
        let finalAfterStop = ContinuousClock.now - afterStop
        print("INTEGRATION final pass of \(samples.count / 16000) s: alone \(finalAlone), after Stop with 12 s in flight \(finalAfterStop)")
        #expect(CohereRecordingSmokeTest.transcription(text, matches: Self.paragraph))
        #expect(try FileManager.default.contentsOfDirectory(atPath: temp.url.path).filter { $0.hasPrefix("preview-") }.isEmpty)
    }

    private static let paragraph = """
    Oggi abbiamo parlato del progetto con il cliente. Il preventivo va rivisto entro venerdì, \
    perché i costi del trasporto sono aumentati. Poi serve una prova completa del flusso, \
    dalla lettura del dato fino alla modifica, per essere sicuri che tutto funzioni. \
    Infine ci rivediamo la settimana prossima per decidere le date della consegna.
    """

    private func readSamples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let data = try #require(buffer.floatChannelData?[0])
        return Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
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
