import Foundation
import Testing
@testable import WhisperNotesLib

struct FakeRequest: Decodable {
    let id: Int
    let op: String
    let audio: String?
    let language: String?
    let verbatim: Bool?
    let timestamps: Bool?
}

/// Launches in-memory workers that answer like `cohere_transcribe.py --serve`, without a process or a model.
@MainActor
final class FakeWorkers {
    private(set) var launched: [FakeWorker] = []
    /// What a new worker does with each request; by default it answers at once.
    var respond: (FakeWorker, FakeRequest) -> Void = { worker, request in
        worker.answer(request, text: "text of \(request.audio ?? request.op)")
    }

    var launchError: Error?

    var launcher: WorkerLauncher {
        { onLine, onExit in
            if let error = self.launchError { throw error }
            let worker = FakeWorker(owner: self, onLine: onLine, onExit: onExit)
            self.launched.append(worker)
            return worker
        }
    }

    var requests: [FakeRequest] {
        launched.flatMap(\.requests)
    }
}

@MainActor
final class FakeWorker: WorkerProcess {
    private let onLine: @MainActor (String) -> Void
    private let onExit: @MainActor (Int32) -> Void
    private weak var owner: FakeWorkers?
    private(set) var requests: [FakeRequest] = []
    private(set) var isTerminated = false

    init(owner: FakeWorkers, onLine: @escaping @MainActor (String) -> Void, onExit: @escaping @MainActor (Int32) -> Void) {
        self.owner = owner
        self.onLine = onLine
        self.onExit = onExit
    }

    func send(_ line: Data) throws {
        if isTerminated { throw CocoaError(.fileWriteUnknown) }
        let request = try JSONDecoder().decode(FakeRequest.self, from: line)
        requests.append(request)
        owner?.respond(self, request)
    }

    func terminate() {
        isTerminated = true
        Task { @MainActor in onExit(15) }
    }

    /// Delivered later, as lines from a pipe are.
    func emit(_ line: String) {
        Task { @MainActor in onLine(line) }
    }

    /// With timestamps asked, each word of `text` is timed one second after the last: word i spans i ... i + 0.5.
    func answer(_ request: FakeRequest, text: String) {
        guard request.timestamps == true else {
            emit(#"{"id": \#(request.id), "ok": true, "text": "\#(text)", "seconds": 0.1}"#)
            return
        }
        let words = text.split(separator: " ").enumerated()
            .map { #"{"w": "\#($1)", "s": \#(Double($0)), "e": \#(Double($0) + 0.5)}"# }
            .joined(separator: ", ")
        emit(#"{"id": \#(request.id), "ok": true, "text": "\#(text)", "words": [\#(words)], "seconds": 0.1}"#)
    }

    func progress(_ request: FakeRequest, done: Int, total: Int) {
        emit(#"{"id": \#(request.id), "event": "progress", "done": \#(done), "total": \#(total)}"#)
    }

    func fail(_ request: FakeRequest, error: String) {
        emit(#"{"id": \#(request.id), "ok": false, "error": "\#(error)"}"#)
    }

    func crash(code: Int32) {
        isTerminated = true
        Task { @MainActor in onExit(code) }
    }
}

/// Waits for a condition that background tasks make true, and fails the test if it never does. The limit is
/// generous: a loaded CI machine runs hundreds of tests at once on the main actor, and 5 s once timed out there.
@MainActor
func eventually(
    within limit: TimeInterval = 60, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool
) async {
    let deadline = Date().addingTimeInterval(limit)
    while !condition() {
        guard Date() < deadline else {
            Issue.record("The condition was still false after \(Int(limit)) s.", sourceLocation: sourceLocation)
            return
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
}
