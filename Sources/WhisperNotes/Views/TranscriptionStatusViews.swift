import SwiftUI

/// Shown in the recording sheet while the speech model is not ready; recording stays allowed.
struct BackendNotReadyBanner: View {
    let status: BackendStatus

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(status.message)
                    .font(.callout)
                Text("You can still record: the note keeps its audio and is transcribed once the speech model is ready.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            OpenSettingsButton()
        }
        .padding(10)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct OpenSettingsButton: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Open Settings") { openSettings() }
            .controlSize(.small)
    }
}

/// The note's transcription state above its text: progress, model download, error, or not transcribed.
struct TranscriptionStatusBanner: View {
    let note: Transcription
    @EnvironmentObject var state: AppState

    var body: some View {
        switch state.transcriptionStates[note.id] {
        case .importing:
            row {
                ProgressView().controlSize(.small)
                Text("Importing…")
            }
        case let .transcribing(progress):
            row {
                ProgressView().controlSize(.small)
                Text(
                    state.isDownloadingModel
                        ? "Downloading the speech model, about \(SpeechModel.downloadSize). This happens once."
                        : Self.transcribingText(progress)
                )
            }
        case let .failed(message):
            failureRow(message)
        // After a relaunch the stored answer still says why the note has no text, so it never reads as waiting.
        case nil where note.hasNoSpeech:
            failureRow(AppState.noSpeechMessage)
        case nil where note.isWaitingForText:
            row {
                Image(systemName: "waveform")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                // The install transcribes every waiting note by itself, so the one step left is in Settings.
                if state.backendStatus.isReady {
                    Text("Not transcribed yet.")
                    Spacer()
                    transcribeButton("Transcribe…")
                } else {
                    Text("Transcribed once the speech model is ready.")
                    Spacer()
                    OpenSettingsButton()
                }
            }
        case nil:
            EmptyView()
        }
    }

    static func transcribingText(_ progress: Double?) -> String {
        guard let progress else { return "Transcribing…" }
        return "Transcribing… \(Int(progress * 100))%"
    }

    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) { content() }
                .font(.callout)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
        }
    }

    private func failureRow(_ message: String) -> some View {
        row {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(message).textSelection(.enabled)
            Spacer()
            // A model that is not ready is fixed in Settings; retrying first would fail the same way.
            if state.backendStatus.isReady {
                transcribeButton("Retry…")
            } else {
                OpenSettingsButton()
            }
        }
    }

    private func transcribeButton(_ title: String) -> some View {
        Button(title) { state.transcriptionRequestNoteId = note.id }
            .controlSize(.small)
    }
}

/// A small marker in the list row while a note is transcribed, or when it has audio but no text.
struct TranscriptionRowBadge: View {
    let note: Transcription
    @EnvironmentObject var state: AppState

    var body: some View {
        switch state.transcriptionStates[note.id] {
        case .importing:
            ProgressView()
                .controlSize(.mini)
                .help("Importing")
        case let .transcribing(progress):
            ProgressView()
                .controlSize(.mini)
                .help(TranscriptionStatusBanner.transcribingText(progress))
        case let .failed(message):
            badge(help: message)
        case nil where note.hasNoSpeech:
            badge(help: AppState.noSpeechMessage)
        case nil where note.isWaitingForText:
            badge(help: "Not transcribed yet")
        case nil:
            EmptyView()
        }
    }

    private func badge(help: String) -> some View {
        Image(systemName: "exclamationmark.circle")
            .font(.caption)
            .foregroundStyle(.orange)
            .help(help)
            .accessibilityLabel(help)
    }
}

/// Transcribes a note's stored audio with a chosen language; confirms before replacing existing text.
struct TranscribeSheet: View {
    let note: Transcription
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var language = ""

    /// The editor's text counts too, so unsaved typing is not replaced without a warning.
    private var hasText: Bool {
        let text = state.selectedTranscriptionId == note.id ? state.draftContent : note.content
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(hasText ? "Transcribe Again" : "Transcribe Recording")
                .font(.headline)
            Picker("Language", selection: $language) {
                ForEach(SupportedLanguage.all) { lang in
                    Text(lang.name).tag(lang.code)
                }
            }
            Text("Transcript style: \(state.transcriptStyle.label). Change it in Settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if hasText {
                Label("The new text replaces the current text of this note.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(hasText ? "Replace Text" : "Transcribe") {
                    state.transcribe(noteId: note.id, language: language)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { language = state.transcriptionLanguage(of: note) }
    }
}
