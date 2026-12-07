import AppKit
import SwiftUI

public struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @State private var showSavedConfirmation = false

    public init() {}

    public var body: some View {
        Form {
            cohereSection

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

            Section("Storage") {
                HStack {
                    TextField("Notes folder", text: $state.notesPath)
                        .textFieldStyle(.roundedBorder)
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
                Text("Markdown files are saved here")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                if showSavedConfirmation {
                    Label("Saved", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.caption)
                        .transition(.opacity)
                }
                Spacer()
                Button("Save") {
                    state.saveSettings()
                    withAnimation {
                        showSavedConfirmation = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        withAnimation {
                            showSavedConfirmation = false
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 620)
        .padding()
    }

    private var cohereSection: some View {
        Section("Cohere Transcribe") {
            HStack {
                if FileManager.default.fileExists(atPath: CohereService.defaultBackendScriptURL.path) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                    Text("Bundled script found")
                } else {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                    Text("Bundled script missing")
                }

                Spacer()

                if FileManager.default.fileExists(atPath: CohereService.applicationSupportPythonPath) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                    Text("Python environment ready")
                } else {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                    Text("Python environment missing: run setup")
                }
            }
            .font(.caption)

            VStack(alignment: .leading, spacing: 8) {
                Text("Cohere runs locally through the backend bundled with WhisperNotes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("Run setup once. It needs uv and installs MLX-Audio for Cohere Transcribe.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(alignment: .firstTextBaseline) {
                    Text(CohereService.setupCommand)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(3)
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(
                            CohereService.setupCommand,
                            forType: .string
                        )
                    }
                    .accessibilityHint("Copy the Cohere setup command to the clipboard")
                }
            }
        }
    }
}
