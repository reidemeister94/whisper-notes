import Foundation
import Testing
@testable import WhisperNotesLib

/// The clipboard gets a quick capture's text only while it still holds what it held at Stop.
@MainActor
final class QuickCaptureClipboardTests {
    let temp: TemporaryDirectory
    let workers = FakeWorkers()
    let appState: AppState
    var capture: QuickCapture<FakeRecorder>!
    /// A fake pasteboard: its change count and the texts written to it.
    var changes = 0
    var copied: [String] = []
    var held: [FakeRequest] = []

    init() throws {
        temp = try TemporaryDirectory()
        appState = try AppStateTranscriptionTests.makeAppState(in: temp, workers: workers, stamp: .matching)
        capture = QuickCapture(
            appState: appState, defaults: nil, recorder: FakeRecorder(directory: appState.db.audioDirectory),
            play: { _ in },
            copy: { [weak self] in
                self?.copied.append($0)
                self?.changes += 1
            },
            clipboardChanges: { [weak self] in self?.changes ?? 0 }
        )
        workers.respond = { [weak self] worker, request in
            if request.op == "transcribe" {
                self?.held.append(request)
            } else {
                worker.answer(request, text: "")
            }
        }
    }

    private func answer(_ index: Int, _ text: String) async throws {
        await eventually { held.count > index }
        try #require(held.count > index)
        try #require(workers.launched.first).answer(held[index], text: text)
        await eventually { !appState.isAwaitingText(appState.transcriptions[0].id) }
    }

    /// A long take's text can arrive many seconds after Stop; what the user copied meanwhile is not replaced.
    @Test func textArrivingAfterTheUserCopiedSomethingLeavesTheClipboardAlone() async throws {
        capture.toggle()
        capture.toggle()
        changes += 1 // the user copies a link

        try await answer(0, "ciao")

        #expect(copied.isEmpty)
        #expect(appState.transcriptions.first?.content == "ciao")
    }

    @Test func twoTakesInFlightBothReachTheClipboard() async throws {
        capture.toggle()
        capture.toggle()
        capture.toggle()
        capture.toggle()

        await eventually { held.count == 1 }
        try #require(workers.launched.first).answer(held[0], text: "uno")
        try await answer(1, "due")

        #expect(copied == ["uno", "due"])
    }
}
