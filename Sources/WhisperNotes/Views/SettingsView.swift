import AppKit
import SwiftUI

public struct SettingsView: View {
    @EnvironmentObject var state: AppState

    public init() {}

    public var body: some View {
        Form {
            SpeechModelSettingsSection()

            Section("Transcription") {
                Picker("Language", selection: $state.language) {
                    ForEach(SupportedLanguage.all) { lang in
                        Text(lang.name).tag(lang.code)
                    }
                }
                Text(
                    "Choose the language you speak most: the speech model uses it as a hint and still writes other languages. "
                        + "Each recording can still pick another."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Picker("Transcript style", selection: $state.transcriptStyle) {
                    ForEach(TranscriptStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
                Text("Clean drops fillers and repetitions; Verbatim keeps every word as spoken.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            QuickCaptureSettingsSection()

            VocabularySettingsView()

            Section("Storage") {
                LabeledContent("Notes folder") {
                    HStack {
                        // Chosen only with Browse: a typed path would apply at each keystroke and create folders on the way.
                        Text(state.notesPath)
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Choose\u{2026}") { chooseNotesFolder() }
                    }
                }
                Text(
                    "Every note is also saved here in its own folder: a Markdown file and a compressed copy of its audio. "
                        + "A new folder receives every note."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .frame(minHeight: 560, idealHeight: 720)
    }

    private func chooseNotesFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.begin { response in
            if response == .OK, let url = panel.url {
                state.notesPath = url.path
            }
        }
    }
}
