import Foundation
import Testing
@testable import WhisperNotesLib

/// A quick capture's text is pasted into the app that was in front at Stop, right after it is copied.
@MainActor
final class QuickCapturePasteTests {
    let temp: TemporaryDirectory
    let workers = FakeWorkers()
    let appState: AppState
    let fake = FakePasteSystem()
    var capture: QuickCapture<FakeRecorder>!
    /// The fake clipboard's change count, and every copy and paste in order.
    var changes = 0
    var events: [String] = []
    var held: [FakeRequest] = []

    init() throws {
        temp = try TemporaryDirectory()
        appState = try AppStateTranscriptionTests.makeAppState(in: temp, workers: workers, stamp: .matching)
        capture = try QuickCapture(
            appState: appState, defaults: temp.defaults(), recorder: FakeRecorder(directory: appState.db.audioDirectory),
            play: { _ in },
            copy: { [weak self] in
                self?.events.append("copy \($0)")
                self?.changes += 1
            },
            clipboardChanges: { [weak self] in self?.changes ?? 0 },
            pasteSystem: fake.system
        )
        fake.onPress = { [weak self] in self?.events.append("paste") }
        capture.autoPaste.isOn = true
        workers.respond = { [weak self] worker, request in
            if request.op == "transcribe" {
                self?.held.append(request)
            } else {
                worker.answer(request, text: "")
            }
        }
    }

    private func answer(_ text: String) async throws {
        await eventually { held.count == 1 }
        try #require(held.count == 1)
        try #require(workers.launched.first).answer(held[0], text: text)
        await eventually { capture.status == .idle }
    }

    @Test func theTextIsCopiedThenPastedIntoTheAppInFrontAtStop() async throws {
        capture.toggle()
        capture.toggle()
        try await answer("ciao")

        #expect(events == ["copy ciao", "paste"])
        #expect(capture.problem == nil)
    }

    @Test func anotherAppInFrontGetsNothingAndTheMenuSaysWhy() async throws {
        capture.toggle()
        capture.toggle()
        fake.frontApp = 200
        try await answer("ciao")

        #expect(events == ["copy ciao"])
        #expect(capture.problem == PasteSkip.appChanged.message)
    }

    @Test func somethingCopiedAfterStopIsNeitherReplacedNorPasted() async throws {
        capture.toggle()
        capture.toggle()
        changes += 1
        try await answer("ciao")

        #expect(events.isEmpty)
        #expect(capture.problem == PasteSkip.clipboardChanged.message)
        #expect(appState.transcriptions.first?.content == "ciao")
    }

    @Test func withoutAccessAnyMoreTheTextIsOnlyCopied() async throws {
        fake.allowed = false
        capture.toggle()
        capture.toggle()
        try await answer("ciao")

        #expect(events == ["copy ciao"])
        // The setting was turned on while access was allowed, so this reads as access macOS took back.
        #expect(capture.problem == PasteSkip.accessLost.message)
    }

    @Test func aTakeStoppedWithWhisperNotesInFrontIsNotPasted() async throws {
        fake.frontApp = FakePasteSystem.ownApp
        capture.toggle()
        capture.toggle()
        try await answer("ciao")

        #expect(events == ["copy ciao"])
        #expect(capture.problem == nil)
    }

    @Test func withCopyingOffNothingIsPasted() async throws {
        capture.copiesText = false
        capture.toggle()
        capture.toggle()
        try await answer("ciao")

        #expect(events.isEmpty)
        #expect(capture.problem == nil)
    }

    /// The sheet's take is saved in the app, where the user is looking; it is never pasted.
    @Test func aTakeFromTheSheetIsNotPasted() async throws {
        let options = TakeOptions()
        capture.showSheet(options)
        capture.toggle()
        capture.toggle()
        try await answer("ciao")

        #expect(events.isEmpty)
    }
}
