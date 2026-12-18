import SwiftUI

/// The window's primary action, floating at the foot of the notes list: Record when idle, Stop with the elapsed
/// time while a take runs, whoever started it (the button, Cmd+N, the global shortcut or the menu bar).
struct RecordControl: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject var capture: LiveQuickCapture

    var body: some View {
        RecordButton(
            isRecording: capture.recorder.isRecording,
            elapsed: capture.recorder.formatTime(capture.recorder.elapsedTime),
            isWaiting: capture.recorder.isAwaitingPermission
        ) {
            if capture.recorder.isRecording {
                capture.toggle()
            } else {
                state.startNewRecording()
            }
        }
    }
}

/// The look of the record action alone, so it renders without a microphone.
struct RecordButton: View {
    let isRecording: Bool
    let elapsed: String
    var isWaiting = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                    .contentTransition(.symbolEffect(.replace))
                Text(isRecording ? "Stop" : "Record")
                if isRecording {
                    Text(elapsed)
                        .monospacedDigit()
                        .opacity(0.85)
                }
            }
            .font(.title3.weight(.semibold))
            .padding(.horizontal, 10)
            .frame(minWidth: 150, minHeight: 30)
        }
        .primaryActionStyle(tint: .red)
        .controlSize(.large)
        .disabled(isWaiting)
        .help(isWaiting ? "Allow the microphone to start recording" : isRecording ? "Stop and save the note" : "New Recording (⌘N)")
        .accessibilityLabel(isRecording ? "Stop recording, \(elapsed)" : "Record a new note")
    }
}
