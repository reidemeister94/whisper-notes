import AppKit
import Combine

/// What quick capture needs from a recorder; `AudioRecorder` in the app, a fake in tests.
@MainActor
protocol CaptureRecorder: ObservableObject where ObjectWillChangePublisher == ObservableObjectPublisher {
    var isRecording: Bool { get }
    var elapsedTime: TimeInterval { get }
    var permissionDenied: Bool { get }
    var errorMessage: String? { get }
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

/// Owns the app's one recorder. The global shortcut and the menu bar record without a window; the recording
/// sheet shows the same recorder, so the two can never record at once. Each take starts on a fresh recorder,
/// as each sheet used to, so no error or permission state from an earlier take lingers.
@MainActor
final class QuickCapture<Recorder: CaptureRecorder>: ObservableObject {
    static var microphoneDeniedMessage: String {
        "Microphone access is off. Allow WhisperNotes in System Settings > Privacy & Security > Microphone."
    }

    @Published private(set) var recorder: Recorder
    @Published var shortcut: HotKeyShortcut? {
        didSet {
            defaults?.set(HotKeyShortcut.encode(shortcut), forKey: "quickCaptureShortcut")
            applyShortcut()
        }
    }

    @Published var copiesText: Bool {
        didSet { defaults?.set(copiesText, forKey: "copyQuickCaptureText") }
    }

    /// The shortcut is off while the Settings recorder listens, so pressing the current one does not record.
    @Published var isEditingShortcut = false {
        didSet { applyShortcut() }
    }

    /// macOS refused the shortcut, usually because another app holds it.
    @Published private(set) var shortcutRefused = false
    /// Why the last capture has no note or no text; cleared by the next one.
    @Published private(set) var captureProblem: String?
    /// Counts presses made while the sheet is open; the sheet toggles on each, so its title, folder and language apply.
    @Published private(set) var sheetToggleRequests = 0

    private unowned let appState: AppState
    private let defaults: UserDefaults?
    private let makeRecorder: () -> Recorder
    private let play: (QuickCaptureCue) -> Void
    private let copy: (String) -> Void
    /// Notes this capture saved whose text has not arrived yet.
    private var awaitingText: Set<UUID> = []
    private var subscriptions: Set<AnyCancellable> = []
    private var recorderSubscriptions: Set<AnyCancellable> = []
    private var hotKey: GlobalHotKey?
    /// Set from a start until recording begins. While the first-use microphone prompt is open, another press or a
    /// new recorder would let the answer start a recorder nobody owns, leaving the microphone on.
    private var startRequested = false

    init(
        appState: AppState,
        defaults: UserDefaults?,
        makeRecorder: @escaping () -> Recorder,
        play: @escaping (QuickCaptureCue) -> Void = QuickCaptureFeedback.play,
        copy: @escaping (String) -> Void = QuickCaptureFeedback.copy
    ) {
        self.appState = appState
        self.defaults = defaults
        self.makeRecorder = makeRecorder
        self.play = play
        self.copy = copy
        recorder = makeRecorder()
        shortcut = HotKeyShortcut.decode(defaults?.data(forKey: "quickCaptureShortcut"))
        copiesText = defaults?.object(forKey: "copyQuickCaptureText") as? Bool ?? true
        observeRecorder()
        appState.$transcriptionStates
            .sink { [weak self] in self?.settle($0) }
            .store(in: &subscriptions)
        appState.$showRecording
            .sink { [weak self] opening in
                guard let self, opening, !recorder.isRecording, !isAwaitingPermission else { return }
                replaceRecorder()
            }
            .store(in: &subscriptions)
    }

    var status: QuickCaptureStatus {
        if recorder.isRecording { return .recording }
        return appState.transcriptionStates.values.contains(.transcribing) ? .transcribing : .idle
    }

    var problem: String? {
        if recorder.permissionDenied { return Self.microphoneDeniedMessage }
        return recorder.errorMessage ?? captureProblem
    }

    private var isAwaitingPermission: Bool {
        startRequested && !recorder.isRecording && problem == nil
    }

    var lastTranscribedNote: Transcription? {
        appState.transcriptions.first { !$0.content.isEmpty }
    }

    static func title(at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return "Recording \(formatter.string(from: date))"
    }

    /// The shortcut and the menu bar's Start/Stop.
    func toggle() {
        if isAwaitingPermission {
            return
        } else if appState.showRecording {
            sheetToggleRequests += 1
        } else if recorder.isRecording {
            stop()
        } else {
            start()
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
        replaceRecorder()
        captureProblem = nil
        appState.recordingSheetOpened()
        recorder.startRecording()
        startRequested = true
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
        appState.saveRecording(recording, title: Self.title(at: Date()), folderId: nil, language: nil)
        guard let id = appState.transcriptions.first(where: { $0.audioFilename == recording.url.lastPathComponent })?.id else {
            captureProblem = appState.errorMessage ?? "The recording could not be saved."
            return
        }
        awaitingText.insert(id)
        settle(appState.transcriptionStates)
    }

    /// Reads `states` rather than `appState.transcriptionStates`: `@Published` reports a change before storing it.
    /// The note's text is stored before its state clears, so it is already readable here.
    private func settle(_ states: [UUID: NoteTranscriptionState]) {
        for id in awaitingText where states[id] != .transcribing {
            awaitingText.remove(id)
            if case let .failed(message) = states[id] {
                captureProblem = "Saved without text: \(message)"
            } else if copiesText, let text = appState.transcriptions.first(where: { $0.id == id })?.content, !text.isEmpty {
                copy(text)
            }
        }
    }

    private func replaceRecorder() {
        recorder = makeRecorder()
        observeRecorder()
    }

    private func observeRecorder() {
        recorderSubscriptions = []
        recorder.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &recorderSubscriptions)
        recorder.isRecordingPublisher
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] recording in
                if recording {
                    self?.startRequested = false
                }
                self?.play(recording ? .start : .stop)
            }
            .store(in: &recorderSubscriptions)
        // With the sheet open, the sheet saves an interrupted recording with its own title and folder.
        recorder.interruptedRecordingPublisher
            .compactMap { $0 }
            .sink { [weak self] recording in
                guard let self, !appState.showRecording else { return }
                save(recording)
            }
            .store(in: &recorderSubscriptions)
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

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
