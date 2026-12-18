import AppKit
import SwiftUI

/// Settings for the local transcriber: readiness, in-app setup with live output, and transcript style.
struct BackendSettingsSection: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Section("Transcription") {
            Label {
                Text(state.backendStatus.message)
            } icon: {
                Image(systemName: state.backendStatus.isReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(state.backendStatus.isReady ? .green : .orange)
            }

            Picker("Transcript style", selection: $state.transcriptStyle) {
                ForEach(TranscriptStyle.allCases) { style in
                    Text(style.label).tag(style)
                }
            }
            Text("Clean drops fillers and repetitions; Verbatim keeps every word as spoken.")
                .font(.caption)
                .foregroundStyle(.secondary)

            setupControls
            if let run = state.setupRun {
                SetupLogView(run: run)
            }
            manualSetup
        }
        .onAppear { state.refreshBackendStatus() }
    }

    private var setupControls: some View {
        HStack {
            Button(state.backendStatus.isReady ? "Run Setup Again" : "Run Setup") {
                state.runBackendSetup()
            }
            .disabled(state.setupRun?.isRunning == true)

            if let run = state.setupRun {
                if run.isRunning {
                    ProgressView().controlSize(.small)
                    Text("Setting up…").foregroundStyle(.secondary)
                } else if run.succeeded {
                    Label("Setup finished", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Label("Setup failed (exit code \(run.exitCode ?? 1))", systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                }
            }
            Spacer()
        }
        .font(.callout)
    }

    private var manualSetup: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Setup needs uv (brew install uv) and downloads about 4 GB the first time. It can also run in Terminal:")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text(state.backend.setupCommand)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(3)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(state.backend.setupCommand, forType: .string)
                }
                .accessibilityHint("Copy the setup command to the clipboard")
            }
        }
    }
}

/// The setup script's output, kept scrolled to the newest line.
private struct SetupLogView: View {
    let run: SetupRun

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(run.lines.joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(height: 1).id("end")
            }
            .frame(height: 140)
            .onChange(of: run.lines.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
        }
    }
}
