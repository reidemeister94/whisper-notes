import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Click, then press the new shortcut; Esc cancels. The x button turns the shortcut off.
struct ShortcutRecorder: View {
    @Binding var shortcut: HotKeyShortcut?
    @Binding var isEditing: Bool
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button(isEditing ? "Press a shortcut…" : shortcut?.displayString ?? "Off") {
                if isEditing {
                    endEditing()
                } else {
                    beginEditing()
                }
            }
            .frame(minWidth: 140)
            if shortcut != nil, !isEditing {
                Button {
                    shortcut = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Turn off the shortcut")
            }
        }
        .onDisappear { endEditing() }
    }

    private func beginEditing() {
        isEditing = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                endEditing()
            } else if let pressed = HotKeyShortcut(
                keyCode: event.keyCode,
                modifiers: event.modifierFlags,
                characters: event.characters(byApplyingModifiers: [])
            ) {
                shortcut = pressed
                endEditing()
            }
            // Swallowed while listening, so the press neither types nor runs a menu command.
            return nil
        }
    }

    private func endEditing() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        isEditing = false
    }
}

struct QuickCaptureSettingsSection: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        QuickCaptureSettings(capture: state.quickCapture)
    }
}

private struct QuickCaptureSettings: View {
    @ObservedObject var capture: LiveQuickCapture

    var body: some View {
        Section("Quick Capture") {
            LabeledContent("Shortcut") {
                ShortcutRecorder(shortcut: $capture.shortcut, isEditing: $capture.isEditingShortcut)
            }
            if capture.isEditingShortcut {
                Text("Include Control or Command. Esc cancels.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if capture.shortcutRefused {
                Text("macOS refused this shortcut; another app may use it. Choose another.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Toggle("Copy quick-capture text to clipboard", isOn: $capture.copiesText)
            AutoPasteSettings(autoPaste: capture.autoPaste, copiesText: capture.copiesText)
            Text(
                "Press the shortcut in any app to start recording and again to stop. The note is saved with no folder "
                    + "and transcribed in the background; the menu bar icon shows the progress."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        // macOS sends no notice when the Accessibility permission changes; coming back from System Settings
        // activates the app.
        .onAppear { capture.autoPaste.refreshAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            capture.autoPaste.refreshAccess()
        }
    }
}
