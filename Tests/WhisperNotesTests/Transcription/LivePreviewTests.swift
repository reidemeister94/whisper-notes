import AVFoundation
import Foundation
import Testing
@testable import WhisperNotesLib

/// The draft text of the recording sheet: one segment at a time, temp files removed, Stop wins.
@MainActor
final class LivePreviewTests {
    let temp: TemporaryDirectory
    let preview: LivePreview
    private var calls: [URL] = []
    private var held: [CheckedContinuation<String, Error>] = []

    init() throws {
        temp = try TemporaryDirectory()
        preview = LivePreview(directory: temp.url)
    }

    private func segment(seconds: Double = 1) -> [Float] {
        (0 ..< Int(seconds * 16000)).map { Float(0.2 * sin(Double($0) / 5)) }
    }

    /// A transcriber that waits until the test answers it, as the worker does. Weak: the preview keeps its
    /// transcriber, and a strong capture would keep this test and its temp folder alive forever.
    private func holdingTranscriber() -> LivePreview.Transcriber {
        { [weak self] url in
            guard let self else { throw CancellationError() }
            calls.append(url)
            return try await withCheckedThrowingContinuation { self.held.append($0) }
        }
    }

    private var tempFiles: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: temp.url.path)) ?? []
    }

    @Test func eachSegmentIsTranscribedFromItsOwnWavAndTheTextGrows() async {
        var lengths: [AVAudioFramePosition] = []
        preview.start { url in
            try lengths.append(AVAudioFile(forReading: url).length)
            return lengths.count == 1 ? "Prima frase." : "Seconda frase."
        }

        preview.add(segment(seconds: 1))
        preview.add(segment(seconds: 2))
        await eventually { preview.text == "Prima frase. Seconda frase." }

        #expect(preview.text == "Prima frase. Seconda frase.")
        #expect(lengths == [16000, 32000])
        #expect(tempFiles.isEmpty)
    }

    @Test func segmentsWaitForTheOneInFlight() async throws {
        preview.start(holdingTranscriber())

        preview.add(segment())
        preview.add(segment())
        await eventually { held.count == 1 }
        #expect(preview.pending.count == 1)
        #expect(calls.count == 1)

        try #require(!held.isEmpty)
        held[0].resume(returning: "uno")
        await eventually { held.count == 2 }
        try #require(held.count > 1)
        held[1].resume(returning: "due")
        await eventually { preview.text == "uno due" }
        #expect(preview.text == "uno due")
    }

    @Test func silentSegmentsAddNoText() async {
        var answers = ["", "parola"]
        preview.start { _ in answers.removeFirst() }

        preview.add(segment())
        preview.add(segment())
        await eventually { answers.isEmpty }

        await eventually { preview.text == "parola" }
        #expect(preview.text == "parola")
    }

    @Test func stopDropsPendingSegmentsIgnoresTheAnswerInFlightAndRemovesItsFile() async throws {
        preview.start(holdingTranscriber())
        preview.add(segment())
        preview.add(segment())
        await eventually { held.count == 1 }
        #expect(tempFiles.count == 1)

        preview.stop()
        preview.add(segment())
        try #require(!held.isEmpty)
        held[0].resume(returning: "troppo tardi")
        await eventually { !preview.isTranscribing }

        #expect(!preview.isTranscribing)
        #expect(preview.pending.isEmpty)
        #expect(preview.text.isEmpty)
        #expect(calls.count == 1)
        #expect(tempFiles.isEmpty)
    }

    @Test func aFailingBackendEndsThePreviewWithoutAnError() async throws {
        preview.start(holdingTranscriber())
        preview.add(segment())
        preview.add(segment())
        await eventually { held.count == 1 }

        try #require(!held.isEmpty)
        held[0].resume(throwing: TranscriptionEngineError.workerExited(1))
        await eventually { !preview.isTranscribing }
        preview.add(segment())

        #expect(!preview.isTranscribing)
        #expect(preview.pending.isEmpty)
        #expect(calls.count == 1)
        #expect(tempFiles.isEmpty)
        #expect(preview.text.isEmpty)
    }

    @Test func withoutStartSegmentsAreIgnored() {
        preview.add(segment())

        #expect(!preview.isTranscribing)
        #expect(preview.pending.isEmpty)
        #expect(tempFiles.isEmpty)
        #expect(preview.text.isEmpty)
    }
}

/// The preview against the app's engine: the recording's settings, and Stop handing the worker to the note.
@MainActor
final class LivePreviewEngineTests {
    let temp: TemporaryDirectory
    let workers = FakeWorkers()
    let appState: AppState
    let preview: LivePreview
    let segment = [Float](repeating: 0.1, count: 16000)

    init() throws {
        temp = try TemporaryDirectory()
        appState = try AppStateTranscriptionTests.makeAppState(in: temp, workers: workers, stamp: .matching)
        preview = LivePreview(directory: temp.url)
    }

    @Test func thePreviewUsesTheLanguageAndStyleOfTheRecording() async throws {
        appState.transcriptStyle = .verbatim
        appState.language = "de"
        preview.start { [appState] in try await appState.transcribePreview(of: $0, language: "en") }
        preview.add(segment)
        await eventually { !preview.text.isEmpty }

        let request = try #require(workers.requests.first)
        #expect(request.language == "en")
        #expect(request.verbatim == true)

        let fallback = LivePreview(directory: temp.url)
        fallback.start { [appState] in try await appState.transcribePreview(of: $0, language: nil) }
        fallback.add(segment)
        await eventually { workers.requests.count == 2 }
        #expect(workers.requests.last?.language == "de")
    }

    @Test func atStopTheNoteWaitsOnlyForThePreviewInFlight() async throws {
        var held: [FakeRequest] = []
        workers.respond = { _, request in held.append(request) }
        preview.start { [appState] in try await appState.transcribePreview(of: $0, language: nil) }
        for _ in 0 ..< 3 {
            preview.add(segment)
        }
        await eventually { held.count == 1 }

        preview.stop()
        let audio = appState.db.audioDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        try FileManager.default.createDirectory(at: appState.db.audioDirectory, withIntermediateDirectories: true)
        try Data("RIFF".utf8).write(to: audio)
        appState.saveRecording(Recording(url: audio, duration: 3), title: "Memo", folderId: nil, language: nil)
        let worker = try #require(workers.launched.first)
        try #require(!held.isEmpty)
        worker.answer(held[0], text: "anteprima")
        await eventually { held.count == 2 }
        try #require(held.count > 1)
        #expect(held[1].audio == audio.path)
        worker.answer(held[1], text: "testo finale")
        await eventually { appState.transcriptionStates.isEmpty }

        #expect(workers.requests.count == 2)
        #expect(appState.transcriptions.first?.content == "testo finale")
        #expect(preview.text.isEmpty)
    }
}
