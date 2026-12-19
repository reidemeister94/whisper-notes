import Foundation
import Testing
@testable import WhisperNotesLib

/// Protocol, ordering, timeout, crash and idle logic of the engine, against in-memory workers.
@MainActor
struct TranscriptionEngineTests {
    let workers = FakeWorkers()
    let audio = URL(fileURLWithPath: "/tmp/memo.wav")

    private func makeEngine(
        timeoutFloor: TimeInterval = 5,
        idleDelay: Duration = .seconds(60),
        audioSeconds: TimeInterval = 0
    ) -> TranscriptionEngine {
        TranscriptionEngine(
            launcher: workers.launcher,
            timeoutFloor: timeoutFloor,
            idleDelay: idleDelay,
            audioDuration: { _ in audioSeconds }
        )
    }

    @Test func transcribeSendsOneRequestAndReturnsItsText() async throws {
        let engine = makeEngine()

        let text = try await engine.transcribe(audioURL: audio, language: "it", verbatim: true)

        #expect(text == "text of /tmp/memo.wav")
        let request = try #require(workers.requests.first)
        #expect(request.op == "transcribe")
        #expect(request.audio == "/tmp/memo.wav")
        #expect(request.language == "it")
        #expect(request.verbatim == true)
    }

    @Test func aFullPassAsksForTimestampsAndReturnsTheTimedWords() async throws {
        let engine = makeEngine()

        let transcript = try await engine.transcript(audioURL: audio, language: "it", verbatim: false)
        let text = try await engine.transcribe(audioURL: audio, language: "it", verbatim: false)

        #expect(transcript.text == "text of /tmp/memo.wav")
        #expect(transcript.words == [
            TimedWord(text: "text", start: 0, end: 0.5), TimedWord(text: "of", start: 1, end: 1.5),
            TimedWord(text: "/tmp/memo.wav", start: 2, end: 2.5),
        ])
        #expect(text == "text of /tmp/memo.wav")
        // The live preview's plain request leaves the field out, so the worker skips the aligner.
        #expect(workers.requests.map(\.timestamps) == [true, nil])
    }

    @Test func anAnswerWithoutWordsGivesNoTimings() async throws {
        workers.respond = { worker, request in worker.emit(#"{"id": \#(request.id), "ok": true, "text": "ciao"}"#) }
        let transcript = try await makeEngine().transcript(audioURL: audio, language: "it", verbatim: false)
        #expect(transcript == Transcript(text: "ciao", words: []))
    }

    @Test func theWorkerStartsLazilyAndPrepareLoadsTheModelOnce() async throws {
        let engine = makeEngine()
        #expect(workers.launched.isEmpty)

        engine.prepare()
        await eventually { engine.isModelLoaded }
        engine.prepare()
        _ = try await engine.transcribe(audioURL: audio, language: "it", verbatim: false)

        #expect(workers.launched.count == 1)
        #expect(workers.requests.map(\.op) == ["load", "transcribe"])
    }

    @Test func requestsRunOneAtATimeAndAreMatchedById() async throws {
        var held: [FakeRequest] = []
        workers.respond = { _, request in held.append(request) }
        let engine = makeEngine()

        async let first = engine.transcribe(audioURL: URL(fileURLWithPath: "/a.wav"), language: "it", verbatim: false)
        async let second = engine.transcribe(audioURL: URL(fileURLWithPath: "/b.wav"), language: "it", verbatim: false)
        await eventually { held.count == 1 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(held.count == 1) // the second waits for the first answer

        let worker = try #require(workers.launched.first)
        worker.emit(#"{"id": 999, "ok": true, "text": "stray"}"#)
        // The two calls may reach the engine in either order; each must get the answer to its own audio.
        try #require(!held.isEmpty)
        worker.answer(held[0], text: "answer for \(held[0].audio ?? "")")
        await eventually { held.count == 2 }
        try #require(held.count > 1)
        worker.answer(held[1], text: "answer for \(held[1].audio ?? "")")

        #expect(try await first == "answer for /a.wav")
        #expect(try await second == "answer for /b.wav")
    }

    @Test func aBackendErrorFailsTheRequestAndKeepsTheWorker() async {
        workers.respond = { worker, request in worker.fail(request, error: "Audio file not found: /tmp/memo.wav") }
        let engine = makeEngine()

        await #expect(throws: TranscriptionEngineError.backend("Audio file not found: /tmp/memo.wav")) {
            try await engine.transcribe(audioURL: audio, language: "it", verbatim: false)
        }
        _ = try? await engine.transcribe(audioURL: audio, language: "it", verbatim: false)

        #expect(workers.launched.count == 1)
    }

    @Test func aCrashFailsTheRequestAndTheNextRequestStartsAFreshWorker() async throws {
        workers.respond = { worker, _ in worker.crash(code: 9) }
        let engine = makeEngine()

        await #expect(throws: TranscriptionEngineError.workerExited(9)) {
            try await engine.transcribe(audioURL: audio, language: "it", verbatim: false)
        }
        workers.respond = { worker, request in worker.answer(request, text: "again") }
        let text = try await engine.transcribe(audioURL: audio, language: "it", verbatim: false)

        #expect(text == "again")
        #expect(workers.launched.count == 2)
    }

    @Test func aTimeoutKillsTheWorkerAndALateAnswerIsIgnored() async throws {
        var held: [FakeRequest] = []
        workers.respond = { _, request in held.append(request) }
        let engine = makeEngine(timeoutFloor: 0.1)

        await #expect(throws: TranscriptionEngineError.timedOut(seconds: 0.1)) {
            try await engine.transcribe(audioURL: audio, language: "it", verbatim: false)
        }
        let stale = try #require(workers.launched.first)
        #expect(stale.isTerminated)
        try #require(!held.isEmpty)
        stale.answer(held[0], text: "late")

        workers.respond = { worker, request in worker.answer(request, text: "fresh") }
        #expect(try await engine.transcribe(audioURL: audio, language: "it", verbatim: false) == "fresh")
        #expect(workers.launched.count == 2)
    }

    @Test func theTimeoutGrowsWithTheAudioDuration() async throws {
        workers.respond = { worker, request in
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                worker.answer(request, text: "long")
            }
        }
        // The answer comes after the 0.1 s floor; the long audio leaves a margin that a busy machine cannot use up.
        let engine = makeEngine(timeoutFloor: 0.1, audioSeconds: 60)

        #expect(try await engine.transcribe(audioURL: audio, language: "it", verbatim: false) == "long")
    }

    @Test func progressEventsReachTheCallerInOrderBeforeTheText() async throws {
        workers.respond = { worker, request in
            worker.progress(request, done: 8, total: 12)
            worker.emit(#"{"id": 999, "event": "progress", "done": 1, "total": 2}"#)
            worker.progress(request, done: 12, total: 12)
            worker.answer(request, text: "long")
        }
        let engine = makeEngine()
        var progress: [[Int]] = []

        let text = try await engine.transcribe(audioURL: audio, language: "it", verbatim: false) { done, total in
            progress.append([done, total])
        }

        #expect(text == "long")
        #expect(progress == [[8, 12], [12, 12]])
    }

    @Test func noTimeoutWhileTheModelDownloads() async throws {
        workers.respond = { worker, request in
            worker.emit(#"{"id": \#(request.id), "event": "downloading"}"#)
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                worker.answer(request, text: "after download")
            }
        }
        let engine = makeEngine(timeoutFloor: 0.1)
        var downloading: [Bool] = []
        engine.onDownloadingChange = { downloading.append($0) }

        let text = try await engine.transcribe(audioURL: audio, language: "it", verbatim: false)

        #expect(text == "after download")
        #expect(downloading == [true, false])
    }

    @Test func anIdleWorkerStopsAndTheNextRequestStartsAnother() async throws {
        let engine = makeEngine(idleDelay: .milliseconds(100))

        _ = try await engine.transcribe(audioURL: audio, language: "it", verbatim: false)
        let first = try #require(workers.launched.first)
        await eventually { first.isTerminated }
        #expect(first.isTerminated)
        #expect(!engine.isRunning)

        _ = try await engine.transcribe(audioURL: audio, language: "it", verbatim: false)
        #expect(workers.launched.count == 2)
    }

    @Test func shutdownStopsTheWorker() async throws {
        let engine = makeEngine()
        _ = try await engine.transcribe(audioURL: audio, language: "it", verbatim: false)

        engine.shutdown()

        #expect(workers.launched.first?.isTerminated == true)
        #expect(!engine.isRunning)
    }

    @Test func shutdownFailsEveryPendingRequestAndStartsNoWorker() async {
        var held: [FakeRequest] = []
        workers.respond = { _, request in held.append(request) }
        let engine = makeEngine()

        let first = Task { try await engine.transcribe(audioURL: URL(fileURLWithPath: "/a.wav"), language: "it", verbatim: false) }
        let second = Task { try await engine.transcribe(audioURL: URL(fileURLWithPath: "/b.wav"), language: "it", verbatim: false) }
        await eventually { held.count == 1 }
        engine.shutdown()

        await #expect(throws: TranscriptionEngineError.self) { try await first.value }
        await #expect(throws: TranscriptionEngineError.self) { try await second.value }
        await #expect(throws: TranscriptionEngineError.self) {
            try await engine.transcribe(audioURL: audio, language: "it", verbatim: false)
        }
        #expect(workers.launched.count == 1)
        #expect(!engine.isRunning)
    }

    @Test func stopFailsEveryPendingRequestAndALaterOneStartsAFreshWorker() async throws {
        var held: [FakeRequest] = []
        workers.respond = { _, request in held.append(request) }
        let engine = makeEngine()

        let first = Task { try await engine.transcribe(audioURL: URL(fileURLWithPath: "/a.wav"), language: "it", verbatim: false) }
        let second = Task { try await engine.transcribe(audioURL: URL(fileURLWithPath: "/b.wav"), language: "it", verbatim: false) }
        await eventually { held.count == 1 }
        engine.stop()

        await #expect(throws: TranscriptionEngineError.self) { try await first.value }
        await #expect(throws: TranscriptionEngineError.self) { try await second.value }
        #expect(workers.launched.count == 1)
        workers.respond = { worker, request in worker.answer(request, text: "after setup") }
        #expect(try await engine.transcribe(audioURL: audio, language: "it", verbatim: false) == "after setup")
        #expect(workers.launched.count == 2)
    }

    @Test func aLaunchFailureIsReported() async {
        workers.launchError = CocoaError(.fileNoSuchFile)
        let engine = makeEngine()

        await #expect(throws: TranscriptionEngineError.self) {
            try await engine.transcribe(audioURL: audio, language: "it", verbatim: false)
        }
    }

    @Test func errorMessagesAreClear() {
        #expect(TranscriptionEngineError.timedOut(seconds: 125).errorDescription
            == "Transcription took longer than 125 seconds and was stopped.")
        #expect(TranscriptionEngineError.backend("boom").errorDescription == "boom")
        #expect(TranscriptionEngineError.workerExited(1).errorDescription?.contains("worker.log") == true)
    }
}
