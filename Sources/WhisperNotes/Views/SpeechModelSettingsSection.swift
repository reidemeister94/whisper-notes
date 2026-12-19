import AppKit
import SwiftUI

/// The speech model in plain words: whether it works, the one action that fixes it, and what it is.
/// Repair and diagnostics wait behind Troubleshooting, which opens by itself when an install fails.
struct SpeechModelSettingsSection: View {
    @EnvironmentObject var state: AppState
    @State private var showsTroubleshooting = false
    @State private var diskSize: Int64?

    var body: some View {
        let model = state.speechModelState
        Section("Speech Model") {
            SpeechModelStatusRow(model: model) { state.runBackendSetup() }
            SpeechModelAbout(diskSize: diskSize, isInstalled: model == .ready)
            DisclosureGroup("Troubleshooting", isExpanded: $showsTroubleshooting) {
                SpeechModelTroubleshooting()
            }
        }
        .onAppear {
            state.refreshBackendStatus()
            openTroubleshootingIfFailed(state.speechModelState)
        }
        .onChange(of: model) { _, new in openTroubleshootingIfFailed(new) }
        .task(id: model) {
            let folder = SpeechModel.cacheDirectory()
            diskSize = await Task.detached(priority: .utility) { SpeechModel.diskSize(of: folder) }.value
        }
    }
}

extension SpeechModelSettingsSection {
    private func openTroubleshootingIfFailed(_ model: SpeechModelState) {
        if case .failed = model {
            showsTroubleshooting = true
        }
    }
}

/// One line that says whether transcription works, and at most one button that fixes it.
struct SpeechModelStatusRow: View {
    let model: SpeechModelState
    let install: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                icon.frame(width: 18)
                VStack(alignment: .leading, spacing: 3) {
                    Text(headline).font(.headline)
                    Text(detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if case .failed(.needsUV) = model {
                CopyableCommand(command: InstallFailure.uvInstallCommand)
            }
            if let action {
                HStack {
                    Spacer()
                    Button(action, action: install)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var icon: some View {
        switch model {
        case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .installing: ProgressView().controlSize(.small)
        case .notInstalled, .needsUpdate: Image(systemName: "arrow.down.circle").foregroundStyle(.tint)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .damaged: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }

    private var headline: String {
        switch model {
        case .ready: "Installed, ready to transcribe"
        case .notInstalled: "Not installed yet"
        case .needsUpdate: "Update needed"
        case .installing: "Installing the speech model"
        case .failed: "The installation did not finish"
        case .damaged: "Missing from the app"
        }
    }

    private var detail: String {
        switch model {
        case .ready: "Runs on this Mac and works offline. Your recordings never leave it."
        case .notInstalled:
            "WhisperNotes downloads its speech model, \(SpeechModel.name), once: about \(SpeechModel.downloadSize). "
                + "After that it works offline."
        case .needsUpdate: "This version of WhisperNotes needs newer components for the speech model. The model itself is kept."
        case let .installing(phase): phase.text
        case let .failed(failure): failure.text
        case .damaged: BackendStatus.scriptMissing.message
        }
    }

    private var action: String? {
        switch model {
        case .notInstalled: "Download Speech Model"
        case .needsUpdate: "Update Speech Model"
        case .failed: "Try Again"
        case .ready, .installing, .damaged: nil
        }
    }
}

/// The model's facts, true in every state, from `SpeechModel`.
private struct SpeechModelAbout: View {
    let diskSize: Int64?
    let isInstalled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(SpeechModel.name).font(.headline)
                Link(SpeechModel.id, destination: SpeechModel.pageURL)
                    .font(.caption)
            }
            Text(
                "An open speech-to-text model (\(SpeechModel.license) licence) that runs entirely on this Mac, through MLX on Apple Silicon."
            )
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        VStack(alignment: .leading, spacing: 4) {
            Text("Languages")
            Text(SupportedLanguage.all.map(\.name).joined(separator: ", "))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        LabeledContent("Size on disk") {
            if let diskSize {
                HStack {
                    Text(ByteCountFormatter.string(fromByteCount: diskSize, countStyle: .file))
                    Button("Show in Finder") { reveal(SpeechModel.cacheDirectory()) }
                        .controlSize(.small)
                }
            } else {
                // The cache may live where this app does not look; the installed state is still true.
                Text(isInstalled ? "About \(SpeechModel.downloadSize)" : "Not downloaded yet (about \(SpeechModel.downloadSize))")
            }
        }
    }
}

/// Repair and diagnostics, for when the plain status is not enough.
private struct SpeechModelTroubleshooting: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Reinstall Speech Model") { state.runBackendSetup() }
                    .disabled(state.setupRun?.isRunning == true)
                Button("Show Transcription Log") { reveal(state.backend.workerLogURL) }
                    .disabled(!FileManager.default.fileExists(atPath: state.backend.workerLogURL.path))
            }
            if let run = state.setupRun {
                Text("Installer output").font(.caption).foregroundStyle(.secondary)
                SetupLogView(run: run)
            }
            Text("The installer can also run in Terminal:").font(.caption).foregroundStyle(.secondary)
            CopyableCommand(command: state.backend.setupCommand)
        }
        .padding(.vertical, 4)
    }
}

struct CopyableCommand: View {
    let command: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(command)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(3)
            Spacer()
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            }
            .controlSize(.small)
            .accessibilityHint("Copies the command to the clipboard")
        }
    }
}

/// The installer's output, kept scrolled to the newest line.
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
            .frame(height: 120)
            .onChange(of: run.lines.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
        }
    }
}

@MainActor
private func reveal(_ url: URL) {
    NSWorkspace.shared.activateFileViewerSelecting([url])
}
