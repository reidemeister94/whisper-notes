import AppKit
import SwiftUI

/// The menu bar item's menu: the state, Start/Stop, the last note's text, the window and Quit.
public struct QuickCaptureMenu: View {
    public static let mainWindowID = "main"

    @EnvironmentObject private var state: AppState

    public init() {}

    public var body: some View {
        QuickCaptureMenuContent(capture: state.quickCapture)
    }
}

/// The menu bar icon: a waveform when idle, a record mark while recording, a bubble while transcribing,
/// and a warning when the last capture went wrong.
public struct QuickCaptureMenuBarIcon: View {
    @EnvironmentObject private var state: AppState

    public init() {}

    public var body: some View {
        QuickCaptureIcon(capture: state.quickCapture)
    }
}

private struct QuickCaptureIcon: View {
    /// Observed so the transcribing state, which lives in `AppState`, redraws the icon.
    @EnvironmentObject private var state: AppState
    @ObservedObject var capture: LiveQuickCapture

    var body: some View {
        switch capture.status {
        case .recording: Image(systemName: "record.circle.fill")
        case .transcribing: Image(systemName: "text.bubble")
        case .idle:
            Image(systemName: capture.problem == nil && state.backendStatus.isReady ? "waveform" : "exclamationmark.triangle")
        }
    }
}

private struct QuickCaptureMenuContent: View {
    /// Observed so the transcribing state and the last note, which live in `AppState`, stay current.
    @EnvironmentObject private var state: AppState
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var capture: LiveQuickCapture

    private var statusLine: String {
        switch capture.status {
        case .recording: "Recording \(capture.recorder.formatTime(capture.recorder.elapsedTime))"
        case .transcribing: "Transcribing\u{2026}"
        case .idle: state.backendStatus.menuLabel
        }
    }

    var body: some View {
        Text(statusLine)
        if let problem = capture.problem {
            Text(problem)
        }
        Button(capture.status == .recording ? "Stop Recording" : "Start Recording") {
            capture.toggle()
        }
        if capture.status != .recording, !state.backendStatus.isReady {
            // One label for every state: it may need a download, an update, or be installing already.
            SettingsLink { Text("Open Speech Model Settings\u{2026}") }
        }
        if let note = capture.lastTranscribedNote {
            Divider()
            Text(note.title)
            Button("Copy Text") {
                capture.copyText(of: note)
            }
        }
        Divider()
        Button("Open WhisperNotes") {
            MainWindow.show(openWindow)
        }
        Button("Quit WhisperNotes") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

@MainActor
enum MainWindow {
    /// The window may be closed, so bring the existing one forward or open a new one, never a second.
    static func show(_ openWindow: OpenWindowAction) {
        NSApp.activate()
        let window = NSApp.windows.first {
            $0.identifier?.rawValue.hasPrefix(QuickCaptureMenu.mainWindowID) == true && ($0.isVisible || $0.isMiniaturized)
        }
        if let window {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: QuickCaptureMenu.mainWindowID)
        }
    }
}

extension BackendStatus {
    /// The menu's status line when no take runs: what the speech model needs, in a few words.
    var menuLabel: String {
        switch self {
        case .ready: "Ready"
        case .notInstalled: "Speech model not installed"
        case .outdated: "Speech model needs an update"
        case .settingUp: "Installing the speech model\u{2026}"
        case .scriptMissing: "Speech components missing"
        }
    }
}
