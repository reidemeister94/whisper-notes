import AVFoundation
import Foundation

/// A running worker as the engine sees it: `LineProcess` in the app, an in-memory fake in tests.
@MainActor
protocol WorkerProcess: AnyObject {
    /// Writes one request line (no newline in `line`); throws when the worker can no longer read it.
    func send(_ line: Data) throws
    func terminate()
}

/// Pieces done and their total, for a transcription longer than one piece.
typealias TranscriptionProgressHandler = @MainActor (_ done: Int, _ total: Int) -> Void

/// Starts a worker. Its stdout lines, then its exit code, arrive on the main actor in order.
typealias WorkerLauncher = @MainActor (
    _ onLine: @escaping @MainActor (String) -> Void,
    _ onExit: @escaping @MainActor (Int32) -> Void
) throws -> WorkerProcess

enum TranscriptionEngineError: LocalizedError, Equatable {
    case launchFailed(String)
    case backend(String)
    case workerExited(Int32)
    case timedOut(seconds: TimeInterval)

    var errorDescription: String? {
        switch self {
        case let .launchFailed(message):
            "The transcription backend could not start: \(message)"
        case let .backend(message):
            message
        case let .workerExited(code):
            "The transcription backend stopped (exit code \(code)). Details are in CohereBackend/worker.log."
        case let .timedOut(seconds):
            "Transcription took longer than \(Int(seconds.rounded(.up))) seconds and was stopped."
        }
    }
}

/// Owns the long-lived `cohere_transcribe.py --serve` worker (README.md in CohereBackend has the protocol).
/// Requests run one at a time. A crash or a timeout fails the request; the next request starts a new worker.
@MainActor
final class TranscriptionEngine {
    /// The loaded model holds about 4.5 GB, so an idle worker is stopped after this long.
    nonisolated static let idleShutdown: Duration = .seconds(300)

    var onDownloadingChange: ((Bool) -> Void)?
    private(set) var isModelLoaded = false

    var isRunning: Bool {
        worker != nil
    }

    private let launcher: WorkerLauncher
    private let timeoutFloor: TimeInterval
    private let idleDelay: Duration
    private let audioDuration: (URL) -> TimeInterval

    private var worker: WorkerProcess?
    /// Bumped for every worker, so lines and exits of a stopped worker are ignored.
    private var generation = 0
    private var nextId = 0
    private var inFlight: InFlight?
    private var queueTail: Task<Void, Never>?
    private var queuedCount = 0
    private var idleTask: Task<Void, Never>?
    private var isShutDown = false
    /// Bumped by `stop()`, so a request queued before it fails instead of starting a worker.
    private var stopCount = 0
    private var isDownloading = false {
        didSet { if isDownloading != oldValue { onDownloadingChange?(isDownloading) } }
    }

    private struct InFlight {
        let id: Int
        let continuation: CheckedContinuation<WorkerReply, Error>
        let onProgress: TranscriptionProgressHandler?
        var timeout: Task<Void, Never>?
    }

    /// `timeoutFloor` plus the audio length bounds each request; a cached model loads in under a second
    /// and 113 s of audio transcribe in 2 s, so the bound only catches a hung worker.
    init(
        launcher: @escaping WorkerLauncher,
        timeoutFloor: TimeInterval = 120,
        idleDelay: Duration = TranscriptionEngine.idleShutdown,
        audioDuration: @escaping (URL) -> TimeInterval = TranscriptionEngine.audioDuration(of:)
    ) {
        self.launcher = launcher
        self.timeoutFloor = timeoutFloor
        self.idleDelay = idleDelay
        self.audioDuration = audioDuration
    }

    /// Loads the model ahead of a transcription; a failure surfaces on the next request.
    func prepare() {
        guard !isModelLoaded else { return }
        Task { try? await load() }
    }

    func load() async throws {
        _ = try await enqueue(WorkerRequest(op: "load"), timeout: timeoutFloor)
    }

    /// `onProgress` gets the pieces done and their total after each batch, only for audio longer than one piece.
    func transcribe(
        audioURL: URL, language: String, verbatim: Bool, onProgress: TranscriptionProgressHandler? = nil
    ) async throws -> String {
        try await run(audioURL: audioURL, language: language, verbatim: verbatim, timestamps: false, onProgress: onProgress).text
    }

    /// The text with the time of each word, for a note's full pass; the live preview needs only `transcribe`.
    func transcript(
        audioURL: URL, language: String, verbatim: Bool, onProgress: TranscriptionProgressHandler? = nil
    ) async throws -> Transcript {
        try await run(audioURL: audioURL, language: language, verbatim: verbatim, timestamps: true, onProgress: onProgress)
    }

    private func run(
        audioURL: URL, language: String, verbatim: Bool, timestamps: Bool, onProgress: TranscriptionProgressHandler?
    ) async throws -> Transcript {
        let request = WorkerRequest(
            op: "transcribe",
            audio: audioURL.path,
            language: language,
            verbatim: verbatim,
            timestamps: timestamps ? true : nil
        )
        let reply = try await enqueue(request, timeout: timeoutFloor + audioDuration(audioURL), onProgress: onProgress)
        let words = (reply.words ?? []).map { TimedWord(text: $0.w, start: $0.s, end: $0.e) }
        return Transcript(text: reply.text ?? "", words: words)
    }

    /// Stops the worker and fails the request in flight and every queued one; a later request starts a new worker.
    func stop() {
        stopCount += 1
        idleTask?.cancel()
        stopWorker()
        complete(.failure(TranscriptionEngineError.workerExited(SIGTERM)))
    }

    /// At quit: like `stop()`, and no worker starts again.
    func shutdown() {
        isShutDown = true
        stop()
    }

    nonisolated static func audioDuration(of url: URL) -> TimeInterval {
        guard let file = try? AVAudioFile(forReading: url) else { return 0 }
        return Double(file.length) / file.fileFormat.sampleRate
    }

    // MARK: - Queue

    private func enqueue(
        _ request: WorkerRequest, timeout: TimeInterval, onProgress: TranscriptionProgressHandler? = nil
    ) async throws -> WorkerReply {
        idleTask?.cancel()
        queuedCount += 1
        defer {
            queuedCount -= 1
            if queuedCount == 0 { scheduleIdleShutdown() }
        }
        let previous = queueTail
        let stopsAtEnqueue = stopCount
        let task = Task {
            await previous?.value
            guard self.stopCount == stopsAtEnqueue, !self.isShutDown else {
                throw TranscriptionEngineError.workerExited(SIGTERM)
            }
            return try await self.send(request, timeout: timeout, onProgress: onProgress)
        }
        queueTail = Task { _ = try? await task.value }
        return try await task.value
    }

    private func send(
        _ request: WorkerRequest, timeout: TimeInterval, onProgress: TranscriptionProgressHandler?
    ) async throws -> WorkerReply {
        let worker = try runningWorker()
        nextId += 1
        var request = request
        request.id = nextId
        let line = try JSONEncoder().encode(request)
        let reply = try await withCheckedThrowingContinuation { continuation in
            inFlight = InFlight(id: request.id, continuation: continuation, onProgress: onProgress)
            do {
                try worker.send(line)
                inFlight?.timeout = startTimeout(id: request.id, seconds: timeout)
            } catch {
                stopWorker()
                complete(.failure(TranscriptionEngineError.workerExited(-1)))
            }
        }
        isModelLoaded = true
        return reply
    }

    private func runningWorker() throws -> WorkerProcess {
        if let worker { return worker }
        generation += 1
        let current = generation
        do {
            let started = try launcher(
                { [weak self] line in self?.handle(line: line, generation: current) },
                { [weak self] code in self?.handleExit(code: code, generation: current) }
            )
            worker = started
            return started
        } catch {
            throw TranscriptionEngineError.launchFailed(error.localizedDescription)
        }
    }

    // MARK: - Worker events

    private func handle(line: String, generation: Int) {
        guard generation == self.generation,
              let reply = try? JSONDecoder().decode(WorkerReply.self, from: Data(line.utf8)),
              let pending = inFlight, reply.id == pending.id
        else { return }
        if let event = reply.event {
            switch event {
            case "downloading":
                // A 4 GB download has no predictable length; the request waits for its answer.
                pending.timeout?.cancel()
                inFlight?.timeout = nil
                isDownloading = true
            case "progress":
                if let done = reply.done, let total = reply.total { pending.onProgress?(done, total) }
            default:
                break
            }
            return
        }
        if reply.ok == true {
            complete(.success(reply))
        } else {
            complete(.failure(TranscriptionEngineError.backend(reply.error ?? "Unknown transcription error.")))
        }
    }

    private func handleExit(code: Int32, generation: Int) {
        guard generation == self.generation else { return }
        worker = nil
        isModelLoaded = false
        complete(.failure(TranscriptionEngineError.workerExited(code)))
    }

    private func complete(_ result: Result<WorkerReply, Error>) {
        guard let pending = inFlight else { return }
        inFlight = nil
        pending.timeout?.cancel()
        isDownloading = false
        pending.continuation.resume(with: result)
    }

    private func startTimeout(id: Int, seconds: TimeInterval) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, inFlight?.id == id else { return }
            stopWorker()
            complete(.failure(TranscriptionEngineError.timedOut(seconds: seconds)))
        }
    }

    private func scheduleIdleShutdown() {
        idleTask?.cancel()
        guard worker != nil else { return }
        idleTask = Task { [weak self, idleDelay] in
            try? await Task.sleep(for: idleDelay)
            guard !Task.isCancelled, let self, queuedCount == 0 else { return }
            stopWorker()
        }
    }

    private func stopWorker() {
        generation += 1
        worker?.terminate()
        worker = nil
        isModelLoaded = false
    }
}

private struct WorkerRequest: Encodable {
    var id = 0
    let op: String
    var audio: String?
    var language: String?
    var verbatim: Bool?
    var timestamps: Bool?
}

private struct WorkerReply: Decodable {
    let id: Int?
    let ok: Bool?
    let text: String?
    let error: String?
    let event: String?
    let done: Int?
    let total: Int?
    let words: [WireWord]?

    /// The protocol's compact form of a timed word (README of CohereBackend).
    struct WireWord: Decodable {
        let w: String
        let s: Double
        let e: Double
    }
}
