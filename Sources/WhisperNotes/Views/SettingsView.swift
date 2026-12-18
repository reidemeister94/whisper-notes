import AppKit
import SwiftUI

public struct SettingsView: View {
    @EnvironmentObject var state: AppState

    public init() {}

    public var body: some View {
        Form {
            BackendSettingsSection()

            Section("Language") {
                Picker("Transcription language", selection: $state.language) {
                    ForEach(SupportedLanguage.all) { lang in
                        Text("\(lang.name) (\(lang.code))").tag(lang.code)
                    }
                }
                Text("Cohere does not detect the language. \"Italian default\" passes Italian to the local transcriber.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            QuickCaptureSettingsSection()

            VocabularySettingsView()

            Section("Storage") {
                HStack {
                    // Chosen only with Browse: a typed path would apply at each keystroke and create folders on the way.
                    Text(state.notesPath)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Browse") {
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
                    .accessibilityHint("Open folder picker to choose notes storage location")
                }
                Text("Markdown files are saved here. Changing the folder writes every note into the new one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 700)
        .padding()
    }
}
