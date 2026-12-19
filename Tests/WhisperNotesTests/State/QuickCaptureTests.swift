import Combine
import Foundation
import Testing
@testable import WhisperNotesLib

/// Answers like `AudioRecorder` without a microphone: each start records, is denied, fails or opens the prompt,
/// as `start` says at that moment.
@MainActor
final class FakeRecorder: CaptureRecorder {
    enum Start { case records, denied, fails, asksPermission }

    @Published private(set) var isRecording = false
    @Published private(set) var elapsedTime: TimeInterval = 0
    @Published private(set) var permissionDenied = false
    @Published private(set) var isAwaitingPermission = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var interruptedRecording: Recording?
    var onSegment: (@MainActor ([Float]) -> Void)?

    var isRecordingPublisher: Published<Bool>.Publisher {
        $isRecording
    }

    var interruptedRecordingPublisher: Published<Recording?>.Publisher {
        $interruptedRecording
    }

    private let directory: URL
    var start = Start.records
    var duration: TimeInterval = 4
    private(set) var prompts = 0

    init(directory: URL) {
        self.directory = directory
    }

    func startRecording() {
        guard !isRecording, !isAwaitingPermission else { return }
        errorMessage = nil
        interruptedRecording = nil
        permissionDenied = false
        switch start {
        case .records: isRecording = true
        case .denied: permissionDenied = true
        case .fails: errorMessage = "Could not start the microphone."
        case .asksPermission:
            prompts += 1
            isAwaitingPermission = true
        }
    }

    /// The user answers the microphone prompt.
    func answerPrompt(granted: Bool) {
        isAwaitingPermission = false
        if granted {
            isRecording = true
        } else {
            permissionDenied = true
        }
    }

    /// A finished speech segment, as the writer hands it on.
    func emitSegment() {
        onSegment?([Float](repeating: 0.1, count: 16000))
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
    let appState: AppState
    var cues: [QuickCaptureCue] = []
    var copied: [String] = []
    var held: [FakeRequest] = []

    init() throws {
        temp = try TemporaryDirectory()
        defaults = try temp.defaults()
        appState = try AppStateTranscriptionTests.makeAppState(in: temp, workers: workers, stamp: .matching)
    }

    private func makeCapture(for state: AppState? = nil) -> QuickCapture<FakeRecorder> {
        let state = state ?? appState
        return QuickCapture(
            appState: state,
            defaults: defaults,
            recorder: FakeRecorder(directory: state.db.audioDirectory),
            // Weak, not unowned: a test that fails early ends while its transcription still runs and calls these.
            play: { [weak self] in self?.cues.append($0) },
            copy: { [weak self] in self?.copied.append($0) },
            clipboardChanges: { 0 }
        )
    }

    private func holdTranscriptions() {
        workers.respond = { [weak self] worker, request in
            if request.op == "transcribe" {
                self?.held.append(request)
            } else {
                worker.answer(request, text: "")
            }
        }
    }

    private func sheet(title: String = "Standup", folderId: UUID? = nil, language: String? = nil) -> TakeOptions {
        let options = TakeOptions()
        options.title = title
        options.folderId = folderId
        options.language = language
        return options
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

        await eventually { copied.count == 1 }
        let text = try #require(appState.transcriptions.first?.content)
        #expect(!text.isEmpty)
        #expect(copied == [text])
        #expect(workers.requests.last?.language == "en")
        #expect(capture.status == .idle)
        #expect(capture.problem == nil)
    }

    /// The shortcut once worked a single time per launch: the second take never started.
    @Test func everyTwoPressesSaveANote() async {
        let capture = makeCapture()

        capture.toggle()
        capture.toggle()
        await eventually { appState.transcriptionStates.isEmpty }
        capture.toggle()
        #expect(capture.status == .recording)
        capture.toggle()

        #expect(appState.transcriptions.count == 2)
        #expect(cues == [.start, .stop, .start, .stop])
    }

    @Test func theTitleIsRecordingWithDateAndTime() throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 9, minute: 5)))
        #expect(TakeOptions.title(at: date) == "Recording 2026-12-18 09:05")
    }

    @Test func isTranscribingUntilTheTextArrives() async throws {
        holdTranscriptions()
        let capture = makeCapture()
        capture.toggle()
        capture.toggle()

        #expect(capture.status == .transcribing)
        await eventually { held.count == 1 }
        try #require(!held.isEmpty)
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

    // MARK: - The sheet supplies the options of the take

    @Test func withTheSheetOpenEveryTakeUsesItsTitleFolderAndLanguage() async {
        let folder = appState.createFolder(name: "Meetings")
        let capture = makeCapture()
        capture.showSheet(sheet(folderId: folder.id, language: "de"))

        for _ in 0 ..< 4 {
            capture.toggle()
        }
        await eventually { appState.transcriptionStates.isEmpty }

        #expect(appState.transcriptions.map(\.title) == ["Standup", "Standup"])
        #expect(appState.transcriptions.allSatisfy { $0.folderId == folder.id })
        #expect(workers.requests.filter { $0.op == "transcribe" }.map(\.language) == ["de", "de"])
        #expect(copied.isEmpty)
    }

    @Test func aTakeStartedByTheShortcutAndStoppedFromTheSheetUsesTheSheetsOptions() throws {
        let capture = makeCapture()
        capture.toggle()

        capture.showSheet(sheet(title: "Call"))
        capture.toggle()

        #expect(try #require(appState.transcriptions.first).title == "Call")
    }

    @Test func aTakeStartedFromTheSheetAndStoppedByTheShortcutUsesTheSheetsOptionsAndClosesIt() throws {
        let capture = makeCapture()
        appState.showRecording = true
        capture.showSheet(sheet(title: "Call"))
        capture.toggle()

        capture.toggle()

        #expect(try #require(appState.transcriptions.first).title == "Call")
        #expect(!appState.showRecording)
    }

    /// With the main window closed, New Recording sets `showRecording` but no sheet appears.
    @Test func aPressWithNoSheetOnScreenRecordsEvenIfOneWasAskedFor() {
        let capture = makeCapture()
        appState.showRecording = true

        capture.toggle()
        #expect(capture.status == .recording)
        capture.toggle()

        #expect(appState.transcriptions.first?.title.hasPrefix("Recording ") == true)
    }

    @Test func recordStartsATakeButNeverStopsOne() {
        let capture = makeCapture()

        capture.record()
        #expect(capture.status == .recording)
        capture.record()
        #expect(capture.status == .recording)
        #expect(appState.transcriptions.isEmpty)
    }

    @Test func discardStopsTheTakeAndKeepsNothing() {
        let capture = makeCapture()
        let options = sheet(title: "Oops")
        capture.showSheet(options)
        capture.record()

        capture.discard()
        capture.sheetClosed(options)

        #expect(capture.status == .idle)
        #expect(capture.problem == nil)
        #expect(appState.transcriptions.isEmpty)
        let audio = (try? FileManager.default.contentsOfDirectory(atPath: appState.db.audioDirectory.path)) ?? []
        #expect(audio.isEmpty)
    }

    @Test func aNewFolderTypedInTheSheetIsCreatedWhenTheTakeIsSaved() throws {
        let capture = makeCapture()
        let options = sheet()
        options.newFolderName = "Clients"
        capture.showSheet(options)

        capture.toggle()
        capture.toggle()

        let folder = try #require(appState.folders.first { $0.name == "Clients" })
        #expect(appState.transcriptions.first?.folderId == folder.id)
    }

    @Test func aSheetThatDisappearsWhileRecordingSavesTheTake() {
        let capture = makeCapture()
        let options = sheet(title: "Call")
        capture.showSheet(options)
        capture.toggle()

        capture.sheetClosed(options)

        #expect(capture.status != .recording)
        #expect(appState.transcriptions.map(\.title) == ["Call"])
    }

    @Test func anOlderSheetClosingLateLeavesTheNewOneAttached() throws {
        let capture = makeCapture()
        let old = sheet(title: "Old")
        capture.showSheet(old)
        capture.showSheet(sheet(title: "New"))

        capture.sheetClosed(old)
        capture.toggle()
        capture.toggle()

        #expect(try #require(appState.transcriptions.first).title == "New")
    }

    // MARK: - Microphone prompt

    @Test func pressesWhileTheMicrophonePromptIsOpenAreIgnoredAndDoNotStack() {
        let capture = makeCapture()
        capture.recorder.start = .asksPermission
        capture.toggle()

        capture.toggle()
        capture.toggle()
        #expect(capture.recorder.prompts == 1)
        #expect(capture.status == .idle)

        capture.recorder.answerPrompt(granted: true)
        #expect(cues == [.start])
        capture.toggle()
        #expect(appState.transcriptions.count == 1)
    }

    @Test func aDeniedMicrophoneThenAllowedInSettingsRecordsOnTheNextPress() {
        let capture = makeCapture()
        capture.recorder.start = .denied
        capture.toggle()
        #expect(capture.problem == QuickCapture<FakeRecorder>.microphoneDeniedMessage)
        #expect(cues == [.failure])

        capture.recorder.start = .records
        capture.toggle()

        #expect(capture.status == .recording)
        #expect(capture.problem == nil)
    }

    // MARK: - Failures are visible

    @Test func aRecorderThatCannotStartIsShownAndSignalled() {
        let capture = makeCapture()
        capture.recorder.start = .fails

        capture.toggle()

        #expect(capture.problem == "Could not start the microphone.")
        #expect(cues == [.failure])
    }

    @Test func anInterruptedRecordingIsSavedOnceWhoeverStartedIt() async {
        let capture = makeCapture()
        capture.toggle()
        capture.recorder.interrupt()
        #expect(appState.transcriptions.count == 1)
        #expect(capture.problem == "Recording stopped: the input device went away.")

        capture.showSheet(sheet(title: "Call"))
        capture.toggle()
        capture.recorder.interrupt()

        #expect(appState.transcriptions.count == 2)
        #expect(appState.transcriptions.filter { $0.title == "Call" }.count == 1)
        await eventually { appState.transcriptionStates.isEmpty }
        // Only the take with no sheet copies its text, at the moment its state clears.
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

    // MARK: - Live preview

    @Test func aTakeTheSheetShowsGetsAPreviewInTheSheetsLanguage() async {
        let capture = makeCapture()
        capture.showSheet(sheet(language: "en"))
        capture.toggle()

        capture.recorder.emitSegment()
        await eventually { capture.preview?.text.isEmpty == false }

        #expect(capture.preview?.text.isEmpty == false)
        #expect(workers.requests.first { $0.op == "transcribe" }?.language == "en")
    }

    @Test func aSheetOpenedDuringATakeShowsItsPreview() {
        let capture = makeCapture()
        capture.toggle()
        #expect(capture.preview == nil)

        capture.showSheet(sheet())

        #expect(capture.preview != nil)
    }

    @Test func aTakeWithNoSheetSendsNoPreviewRequest() async throws {
        let capture = makeCapture()
        capture.toggle()

        capture.recorder.emitSegment()
        #expect(capture.preview == nil)
        capture.toggle()
        await eventually { appState.transcriptionStates.isEmpty }

        let note = try #require(appState.transcriptions.first)
        let audio = try #require(appState.audioURL(for: note))
        #expect(workers.requests.filter { $0.op == "transcribe" }.map(\.audio) == [audio.path])
    }

    /// `AppState` owns the capture and the capture owns the preview, so a preview that held either strongly
    /// would keep both, and every temp folder of a test, alive forever.
    @Test func thePreviewKeepsNeitherTheAppStateNorTheCaptureAlive() async throws {
        var state: AppState? = try AppStateTranscriptionTests.makeAppState(in: temp, workers: workers, stamp: .matching)
        var capture: QuickCapture<FakeRecorder>? = try makeCapture(for: #require(state))
        capture?.showSheet(sheet())
        capture?.toggle()
        capture?.recorder.emitSegment()
        await eventually { capture?.preview?.isTranscribing == false && capture?.preview?.text.isEmpty == false }
        weak var weakState = state
        weak var weakCapture = capture
        weak var weakPreview = capture?.preview

        state = nil
        #expect(weakState == nil)
        capture = nil
        #expect(weakCapture == nil)
        #expect(weakPreview == nil)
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
