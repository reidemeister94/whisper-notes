import AppKit
import Combine

/// What quick capture needs from a recorder; `AudioRecorder` in the app, a fake in tests.
@MainActor
protocol CaptureRecorder: ObservableObject where ObjectWillChangePublisher == ObservableObjectPublisher {
    var isRecording: Bool { get }
    var elapsedTime: TimeInterval { get }
    var permissionDenied: Bool { get }
    var isAwaitingPermission: Bool { get }
    var errorMessage: String? { get }
    var onSegment: (@MainActor ([Float]) -> Void)? { get set }
    var isRecordingPublisher: Published<Bool>.Publisher { get }
    var interruptedRecordingPublisher: Published<Recording?>.Publisher { get }
    func startRecording()
    func stopRecording() -> Recording?
}

extension AudioRecorder: CaptureRecorder {
    var isRecordingPublisher: Published<Bool>.Publisher {
        $isRecording
    }

    var interruptedRecordingPublisher: Published<Recording?>.Publisher {
        $interruptedRecording
    }
}

typealias LiveQuickCapture = QuickCapture<AudioRecorder>

enum QuickCaptureStatus { case idle, recording, transcribing }

/// The short sounds that confirm a capture without a window.
enum QuickCaptureCue { case start, stop, failure }

/// The title, folder and language the recording sheet sets for its take. Read when the take is saved, so edits made
/// while recording count. A take with no sheet on screen, or an empty title, gets its title from the app
/// (`NoteTitle`); with no sheet it also gets no folder and the app's language.
@MainActor
final class TakeOptions: ObservableObject {
    @Published var title = ""
    @Published var folderId: UUID?
    /// The name typed for a new folder; nil when none is being created.
    @Published var newFolderName: String?
    @Published var language: String?

    /// The title the user typed, or nil to leave it to the app.
    var typedTitle: String? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    /// Creates the typed folder and selects it. Called on Enter and when the take is saved, whoever stops it.
    func commitNewFolder(in state: AppState) {
        guard let name = newFolderName, !name.isEmpty else { return }
        folderId = state.createFolder(name: name).id
        newFolderName = nil
    }
}

/// Runs every take, whether the global shortcut, the menu bar or the recording sheet starts or stops it, on the
/// app's one recorder, so two takes can never run at once. The sheet only supplies the options of the take and
/// shows its state and live preview.
@MainActor
final class QuickCapture<Recorder: CaptureRecorder>: ObservableObject {
    static var microphoneDeniedMessage: String {
        "Microphone access is off. Allow WhisperNotes in System Settings > Privacy & Security > Microphone."
    }

    let recorder: Recorder
    /// The draft text of the take the sheet shows; nil without a sheet or a ready backend, so a take with no sheet
    /// sends no preview request.
    @Published private(set) var preview: LivePreview?
    @Published var shortcut: HotKeyShortcut? {
        didSet {
            defaults?.set(HotKeyShortcut.encode(shortcut), forKey: "quickCaptureShortcut")
            applyShortcut()
        }
    }

    @Published var copiesText: Bool {
        didSet { defaults?.set(copiesText, forKey: "copyQuickCaptureText") }
    }

    /// Pastes a quick capture's text into the app that was in front at Stop; it works through the copy above.
    let autoPaste: AutoPaste

    /// The shortcut is off while the Settings recorder listens, so pressing the current one does not record.
    @Published var isEditingShortcut = false {
        didSet { applyShortcut() }
    }

    /// macOS refused the shortcut, usually because another app holds it.
    @Published private(set) var shortcutRefused = false
    /// Why the last take has no note or no text; cleared by the next one.
    @Published private(set) var captureProblem: String?

    private unowned let appState: AppState
    private let defaults: UserDefaults?
    private let play: (QuickCaptureCue) -> Void
    private let copy: (String) -> Void
    private let clipboardChanges: () -> Int
    /// The options of the sheet on screen, if any.
    private var sheet: TakeOptions?
    /// Takes saved with no sheet whose text has not arrived yet, with the clipboard's change count at Stop (their
    /// text goes to the clipboard only if nothing else was copied since) and the app to paste it into.
    private var awaitingText: [UUID: (changesAtStop: Int, target: pid_t?)] = [:]
    private var subscriptions: Set<AnyCancellable> = []
    private var hotKey: GlobalHotKey?

    init(
        appState: AppState,
        defaults: UserDefaults?,
        recorder: Recorder,
        play: @escaping (QuickCaptureCue) -> Void = QuickCaptureFeedback.play,
        copy: @escaping (String) -> Void = QuickCaptureFeedback.copy,
        clipboardChanges: @escaping () -> Int = QuickCaptureFeedback.clipboardChanges,
        pasteSystem: PasteSystem = .live
    ) {
        self.appState = appState
        self.defaults = defaults
        self.recorder = recorder
        self.play = play
        self.copy = copy
        self.clipboardChanges = clipboardChanges
        shortcut = HotKeyShortcut.decode(defaults?.data(forKey: "quickCaptureShortcut"))
        copiesText = defaults?.object(forKey: "copyQuickCaptureText") as? Bool ?? true
        autoPaste = AutoPaste(defaults: defaults, system: pasteSystem)
        observe()
    }

    var status: QuickCaptureStatus {
        if recorder.isRecording { return .recording }
        return appState.transcriptionStates.values.contains(where: \.isTranscribing) ? .transcribing : .idle
    }

    var problem: String? {
        if recorder.permissionDenied { return Self.microphoneDeniedMessage }
        return recorder.errorMessage ?? captureProblem
    }

    var lastTranscribedNote: Transcription? {
        appState.transcriptions.first { !$0.content.isEmpty }
    }

    /// Starts or stops the take: the shortcut, the menu bar and the sheet's record button all call it.
    func toggle() {
        if recorder.isRecording {
            stop()
        } else if !recorder.isAwaitingPermission {
            start()
        }
    }

    /// The Record button and Cmd+N: starts a take unless one already runs, which the sheet then shows.
    func record() {
        if !recorder.isRecording {
            toggle()
        }
    }

    /// The sheet's Cancel: stops the take and deletes its audio, so no note is made.
    func discard() {
        guard let recording = recorder.stopRecording() else { return }
        preview?.stop()
        try? FileManager.default.removeItem(at: recording.url)
    }

    /// The sheet appeared: its options apply to the take from now on, including one already running.
    func showSheet(_ options: TakeOptions) {
        sheet = options
        appState.recordingSheetOpened()
        if recorder.isRecording {
            startPreview()
        }
    }

    /// The sheet disappeared. It cannot be dismissed while recording; if it disappears anyway, the take is saved.
    func sheetClosed(_ options: TakeOptions) {
        // A sheet reopened at once may appear before the old one disappears.
        guard sheet === options else { return }
        if recorder.isRecording {
            stop()
        }
        sheet = nil
        preview = nil
    }

    /// At quit: a running take is saved now, as Stop would save it, with the options of the sheet on screen. Its
    /// text comes at the next launch, which transcribes every note left without one.
    func saveRunningTake() {
        if recorder.isRecording {
            stop()
        }
    }

    func copyText(of note: Transcription) {
        copy(note.content)
    }

    /// Called once by the app at launch; tests never register a system-wide shortcut.
    func activateHotKey() {
        hotKey = GlobalHotKey { [weak self] in self?.toggle() }
        applyShortcut()
    }

    private func applyShortcut() {
        guard let hotKey else { return }
        shortcutRefused = !hotKey.register(isEditingShortcut ? nil : shortcut)
    }

    private func start() {
        captureProblem = nil
        appState.recordingSheetOpened()
        startPreview()
        recorder.startRecording()
        if problem != nil {
            play(.failure)
        }
    }

    private func stop() {
        guard let recording = recorder.stopRecording() else {
            captureProblem = "No audio was recorded."
            return
        }
        save(recording)
    }

    private func save(_ recording: Recording) {
        preview?.stop()
        sheet?.commitNewFolder(in: appState)
        let isQuickCapture = sheet == nil
        // Saving shows and selects the new note; a quick capture comes from anywhere, often while typing in another
        // note, so the list and the editor stay where the user is. The selection change has already saved the draft.
        let position = appState.listPosition
        appState.saveRecording(recording, title: sheet?.typedTitle, folderId: sheet?.folderId, language: sheet?.language)
        if isQuickCapture {
            appState.listPosition = position
        }
        guard let id = appState.transcriptions.first(where: { $0.audioFilename == recording.url.lastPathComponent })?.id else {
            captureProblem = appState.errorMessage ?? "The recording could not be saved."
            return
        }
        if isQuickCapture {
            awaitingText[id] = (clipboardChanges(), autoPaste.target())
            settle(appState.transcriptionStates)
        }
    }

    /// Weak: `AppState` owns this capture, which owns the preview, so a strong capture would keep all three alive.
    private func startPreview() {
        guard sheet != nil, appState.backendStatus.isReady else {
            preview = nil
            return
        }
        let preview = LivePreview()
        preview.start { [weak self] url in
            guard let self else { throw CancellationError() }
            return try await appState.transcribePreview(of: url, language: sheet?.language)
        }
        self.preview = preview
    }

    /// Reads `states` rather than `appState.transcriptionStates`: `@Published` reports a change before storing it.
    /// The note's text is stored before its state clears, so it is already readable here.
    private func settle(_ states: [UUID: NoteTranscriptionState]) {
        for (id, waiting) in awaitingText where states[id]?.isTranscribing != true {
            awaitingText[id] = nil
            if case let .failed(message) = states[id] {
                captureProblem = "Saved without text: \(message)"
            } else if copiesText, let text = appState.transcriptions.first(where: { $0.id == id })?.content, !text.isEmpty {
                let copied = copyIfUnchanged(text, since: waiting.changesAtStop)
                if let reason = autoPaste.paste(textOnClipboard: copied, target: waiting.target) {
                    captureProblem = reason
                }
            }
        }
    }

    /// A long take's text arrives many seconds after Stop; replacing what the user copied meanwhile would lose it.
    /// The text stays in the note and in the menu's Copy Text. Returns whether it copied.
    private func copyIfUnchanged(_ text: String, since changesAtStop: Int) -> Bool {
        guard clipboardChanges() == changesAtStop else { return false }
        copy(text)
        // This copy is the app's own, so other takes waiting since the same moment still count it as unchanged.
        let now = clipboardChanges()
        for (id, waiting) in awaitingText where waiting.changesAtStop == changesAtStop {
            awaitingText[id]?.changesAtStop = now
        }
        return true
    }

    private func observe() {
        appState.$transcriptionStates
            .sink { [weak self] in self?.settle($0) }
            .store(in: &subscriptions)
        recorder.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        recorder.isRecordingPublisher
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] in self?.play($0 ? .start : .stop) }
            .store(in: &subscriptions)
        recorder.interruptedRecordingPublisher
            .compactMap { $0 }
            .sink { [weak self] in self?.save($0) }
            .store(in: &subscriptions)
        recorder.onSegment = { [weak self] in self?.preview?.add($0) }
    }
}

enum QuickCaptureFeedback {
    static func play(_ cue: QuickCaptureCue) {
        let name = switch cue {
        case .start: "Tink"
        case .stop: "Pop"
        case .failure: "Basso"
        }
        NSSound(named: name)?.play()
    }

    static func clipboardChanges() -> Int {
        NSPasteboard.general.changeCount
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
