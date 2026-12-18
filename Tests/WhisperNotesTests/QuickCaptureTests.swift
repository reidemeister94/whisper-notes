import Combine
import Foundation
import Testing
@testable import WhisperNotesLib

/// Answers like `AudioRecorder` without a microphone: each start succeeds, is denied or fails as configured.
@MainActor
final class FakeRecorder: CaptureRecorder {
    enum Start { case records, denied, fails, asksPermission }

    @Published private(set) var isRecording = false
    @Published private(set) var elapsedTime: TimeInterval = 0
    @Published private(set) var permissionDenied = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var interruptedRecording: Recording?

    var isRecordingPublisher: Published<Bool>.Publisher {
        $isRecording
    }

    var interruptedRecordingPublisher: Published<Recording?>.Publisher {
        $interruptedRecording
    }

    private let directory: URL
    private let start: Start
    var duration: TimeInterval = 4

    init(directory: URL, start: Start) {
        self.directory = directory
        self.start = start
    }

    func startRecording() {
        switch start {
        case .records: isRecording = true
        case .denied: permissionDenied = true
        case .fails: errorMessage = "Could not start the microphone."
        case .asksPermission: break
        }
    }

    /// The user answers the microphone prompt.
    func answerPrompt(granted: Bool) {
        if granted {
            isRecording = true
        } else {
            permissionDenied = true
        }
    }

    func stopRecording() -> Recording? {
        guard isRecording else { return nil }
        isRecording = false
        guard duration > 0 else { return nil }
        let url = directory.appendingPathComponent("\(UUID().uuidString).wav")
        try? Data("RIFF".utf8).write(to: url)
        return Recording(url: url, duration: duration)
    }

    func interrupt() {
        interruptedRecording = stopRecording()
        errorMessage = "Recording stopped: the input device went away."
    }
}

@MainActor
final class QuickCaptureTests {
    let temp: TemporaryDirectory
    let workers = FakeWorkers()
    let defaults: UserDefaults
    let suiteName = "whisper-notes-test-\(UUID().uuidString)"
    let appState: AppState
    var nextStart = FakeRecorder.Start.records
    var cues: [QuickCaptureCue] = []
    var copied: [String] = []
    var held: [FakeRequest] = []

    init() throws {
        temp = try TemporaryDirectory()
        defaults = try #require(UserDefaults(suiteName: suiteName))
        appState = try AppStateTranscriptionTests.makeAppState(in: temp, workers: workers, stamp: .matching)
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func makeCapture() -> QuickCapture<FakeRecorder> {
        QuickCapture(
            appState: appState,
            defaults: defaults,
            makeRecorder: { [unowned self] in FakeRecorder(directory: appState.db.audioDirectory, start: nextStart) },
            play: { [unowned self] in cues.append($0) },
            copy: { [unowned self] in copied.append($0) }
        )
    }

    private func holdTranscriptions() {
        workers.respond = { [unowned self] worker, request in
            if request.op == "transcribe" {
                held.append(request)
            } else {
                worker.answer(request, text: "")
            }
        }
    }

    // MARK: - Press, speak, press

    @Test func aPressStartsRecordingAndASecondPressSavesTheNoteAndCopiesItsText() async throws {
        appState.language = "en"
        let capture = makeCapture()

        capture.toggle()
        #expect(capture.status == .recording)
        #expect(cues == [.start])

        capture.toggle()
        #expect(cues == [.start, .stop])
        let note = try #require(appState.transcriptions.first)
        #expect(note.title.hasPrefix("Recording "))
        #expect(note.folderId == nil)
        #expect(note.audioFilename != nil)

        await eventually { appState.transcriptionStates.isEmpty }
        let text = try #require(appState.transcriptions.first?.content)
        #expect(!text.isEmpty)
        #expect(copied == [text])
        #expect(workers.requests.last?.language == "en")
        #expect(capture.status == .idle)
        #expect(capture.problem == nil)
    }

    @Test func theTitleIsRecordingWithDateAndTime() throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 9, minute: 5)))
        #expect(QuickCapture<FakeRecorder>.title(at: date) == "Recording 2026-12-18 09:05")
    }

    @Test func isTranscribingUntilTheTextArrives() async throws {
        holdTranscriptions()
        let capture = makeCapture()
        capture.toggle()
        capture.toggle()

        #expect(capture.status == .transcribing)
        await eventually { held.count == 1 }
        try #require(workers.launched.first).answer(held[0], text: "ciao")
        await eventually { capture.status == .idle }
        #expect(copied == ["ciao"])
    }

    @Test func withCopyingOffTheClipboardIsLeftAlone() async {
        let capture = makeCapture()
        capture.copiesText = false

        capture.toggle()
        capture.toggle()
        await eventually { appState.transcriptionStates.isEmpty }

        #expect(appState.transcriptions.first?.content.isEmpty == false)
        #expect(copied.isEmpty)
    }

    // MARK: - One recorder shared with the sheet

    @Test func aPressWhileTheSheetIsOpenIsHandedToTheSheet() {
        let capture = makeCapture()
        appState.showRecording = true

        capture.toggle()

        #expect(capture.sheetToggleRequests == 1)
        #expect(!capture.recorder.isRecording)
        #expect(cues.isEmpty)
    }

    @Test func theSheetOpensOnAFreshRecorderWhenIdle() {
        let capture = makeCapture()
        nextStart = .fails
        capture.toggle()
        #expect(capture.problem != nil)

        nextStart = .records
        appState.showRecording = true

        #expect(capture.problem == nil)
    }

    @Test func theSheetTakesOverARecordingInProgress() {
        let capture = makeCapture()
        capture.toggle()
        let recorder = capture.recorder

        appState.showRecording = true

        #expect(capture.recorder === recorder)
        #expect(capture.recorder.isRecording)
    }

    @Test func anInterruptionWhileTheSheetIsOpenIsLeftToTheSheet() {
        let capture = makeCapture()
        capture.toggle()
        appState.showRecording = true

        capture.recorder.interrupt()

        #expect(appState.transcriptions.isEmpty)
    }

    // MARK: - Microphone prompt

    /// Otherwise the prompt's answer would start a recorder nobody owns and leave the microphone on.
    @Test func pressesWhileTheMicrophonePromptIsOpenAreIgnored() {
        nextStart = .asksPermission
        let capture = makeCapture()
        capture.toggle()
        let asking = capture.recorder

        capture.toggle()
        appState.showRecording = true

        #expect(capture.recorder === asking)
        #expect(capture.sheetToggleRequests == 0)
    }

    @Test func afterThePromptIsGrantedTheNextPressStops() {
        nextStart = .asksPermission
        let capture = makeCapture()
        capture.toggle()

        capture.recorder.answerPrompt(granted: true)
        #expect(cues == [.start])
        capture.toggle()

        #expect(appState.transcriptions.count == 1)
    }

    @Test func afterThePromptIsDeniedTheNextPressTriesAgain() {
        nextStart = .asksPermission
        let capture = makeCapture()
        capture.toggle()
        capture.recorder.answerPrompt(granted: false)
        #expect(capture.problem == QuickCapture<FakeRecorder>.microphoneDeniedMessage)

        nextStart = .records
        capture.toggle()

        #expect(capture.status == .recording)
    }

    // MARK: - Failures are visible

    @Test func aDeniedMicrophoneIsShownAndSignalled() {
        nextStart = .denied
        let capture = makeCapture()

        capture.toggle()

        #expect(capture.status == .idle)
        #expect(capture.problem?.contains("Microphone") == true)
        #expect(cues == [.failure])
    }

    @Test func aRecorderThatCannotStartIsShownAndSignalled() {
        nextStart = .fails
        let capture = makeCapture()

        capture.toggle()

        #expect(capture.problem == "Could not start the microphone.")
        #expect(cues == [.failure])
    }

    @Test func anInterruptedCaptureIsSavedAndExplained() async {
        let capture = makeCapture()
        capture.toggle()

        capture.recorder.interrupt()

        #expect(appState.transcriptions.count == 1)
        #expect(capture.problem == "Recording stopped: the input device went away.")
        await eventually { appState.transcriptionStates.isEmpty }
        #expect(copied.count == 1)
    }

    @Test func anEmptyRecordingIsReported() {
        let capture = makeCapture()
        capture.toggle()

        capture.recorder.duration = 0
        capture.toggle()

        #expect(appState.transcriptions.isEmpty)
        #expect(capture.problem == "No audio was recorded.")
    }

    @Test func withoutABackendTheNoteKeepsItsAudioAndTheReasonIsShown() throws {
        try FileManager.default.removeItem(at: appState.backend.stampURL)
        let capture = makeCapture()

        capture.toggle()
        capture.toggle()

        let note = try #require(appState.transcriptions.first)
        #expect(note.audioFilename != nil)
        #expect(note.content.isEmpty)
        #expect(capture.problem == "Saved without text: \(BackendStatus.outdated.message)")
        #expect(copied.isEmpty)
    }

    @Test func aNewCaptureClearsTheLastProblem() throws {
        try FileManager.default.removeItem(at: appState.backend.stampURL)
        let capture = makeCapture()
        capture.toggle()
        capture.toggle()

        capture.toggle()

        #expect(capture.problem == nil)
    }

    // MARK: - Menu and settings

    @Test func theLastTranscribedNoteIsTheNewestWithTextAndItsTextCanBeCopied() throws {
        let capture = makeCapture()
        appState.createTranscription(title: "Old", content: "old text", folderId: nil, duration: 1, audioFilename: nil)
        appState.createTranscription(title: "Empty", content: "", folderId: nil, duration: 1, audioFilename: nil)

        let note = try #require(capture.lastTranscribedNote)
        #expect(note.title == "Old")

        capture.copyText(of: note)
        #expect(copied == ["old text"])
    }

    @Test func settingsPersistAndDefaultToOn() {
        let first = makeCapture()
        #expect(first.shortcut == .default)
        #expect(first.copiesText)

        first.shortcut = nil
        first.copiesText = false

        let second = makeCapture()
        #expect(second.shortcut == nil)
        #expect(!second.copiesText)
    }
}
