import AppKit
import SwiftUI

/// The paste toggle of the Quick Capture section, with the Accessibility state while it is on.
struct AutoPasteSettings: View {
    @ObservedObject var autoPaste: AutoPaste
    /// The paste goes through the clipboard, so it works only while the copy is on.
    let copiesText: Bool

    var body: some View {
        Toggle(
            "Paste the text into the app you were using",
            isOn: Binding(get: { copiesText && autoPaste.isOn }, set: { autoPaste.isOn = $0 })
        )
        .disabled(!copiesText)
        Text(
            copiesText
                ? "When the text arrives, WhisperNotes presses \u{2318}V for you in the app that was in front when you "
                + "stopped, if it is still in front. The text also stays on the clipboard."
                : "Needs the copy above: the text is pasted from the clipboard."
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        if copiesText, autoPaste.isOn {
            access
        }
    }

    @ViewBuilder private var access: some View {
        switch autoPaste.access {
        case .allowed:
            Label("Accessibility access allowed", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .notAllowed:
            accessNeeded(
                "To press \u{2318}V in another app, macOS asks you to allow WhisperNotes under Accessibility. "
                    + "It is used only for that one key press. Until you allow it, the text is only copied."
            )
        case .lost:
            accessNeeded(
                "WhisperNotes was allowed before, but macOS no longer accepts it. This happens after the app is rebuilt, "
                    + "because macOS sees each build as a new app. In Accessibility, select WhisperNotes, remove it with "
                    + "the \u{2212} button, and add it again."
            )
        }
    }

    private func accessNeeded(_ explanation: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(explanation, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            Button("Open Accessibility Settings\u{2026}") {
                if let url = PasteSystem.accessibilitySettings {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }
}
