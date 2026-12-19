import SwiftUI

/// The sheet of a take. The take is already running when it opens (Record and Cmd+N start it); every take runs in
/// `QuickCapture`, and the sheet only supplies its options, shows its state and offers Stop or Cancel.
struct RecordingView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var capture: LiveQuickCapture
    @StateObject private var options = TakeOptions()
    @State private var confirmsDiscard = false
    @Environment(\.dismiss) private var dismiss

    init(capture: LiveQuickCapture) {
        self.capture = capture
    }

    private var recorder: AudioRecorder {
        capture.recorder
    }

    var body: some View {
        RecordingPanel(
            take: TakeDisplay(
                isRecording: recorder.isRecording,
                elapsed: recorder.formatTime(recorder.elapsedTime),
                level: recorder.level,
                isQuiet: recorder.isQuiet,
                isWaiting: recorder.isAwaitingPermission,
                problem: capture.problem,
                backend: state.backendStatus
            ),
            options: options,
            preview: capture.preview,
            onToggle: { capture.toggle() },
            onCancel: cancel
        )
        // Esc and the window's close do nothing while recording: Stop saves, a click on Cancel discards.
        .interactiveDismissDisabled(recorder.isRecording)
        .confirmationDialog("Discard this recording?", isPresented: $confirmsDiscard) {
            Button("Discard", role: .destructive) { discard() }
            Button("Keep Recording", role: .cancel) {}
        } message: {
            Text("\(recorder.formatTime(recorder.elapsedTime)) of audio will be lost.")
        }
        .onAppear { capture.showSheet(options) }
        .onDisappear { capture.sheetClosed(options) }
    }

    /// A short take goes at once; a longer one asks first, as losing it costs more than a click.
    private func cancel() {
        if recorder.isRecording, recorder.elapsedTime >= 30 {
            confirmsDiscard = true
        } else {
            discard()
        }
    }

    private func discard() {
        capture.discard()
        dismiss()
    }
}

/// What the sheet shows of the running take, so the panel renders without a microphone.
struct TakeDisplay {
    var isRecording: Bool
    var elapsed: String
    var level: Float
    var isQuiet = false
    var isWaiting = false
    var problem: String?
    var backend: BackendStatus = .ready

    /// Esc is pressed by reflex, to leave a field; while recording it would discard a short take with no question.
    var cancelShortcut: KeyboardShortcut? {
        isRecording ? nil : .cancelAction
    }
}

struct RecordingPanel: View {
    @EnvironmentObject var state: AppState
    let take: TakeDisplay
    @ObservedObject var options: TakeOptions
    let preview: LivePreview?
    let onToggle: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if !take.backend.isReady {
                BackendNotReadyBanner(status: take.backend)
                    .padding([.horizontal, .top], 20)
            }
            meter
                .padding(.top, 28)
                .padding(.bottom, 16)
            if let preview {
                LivePreviewText(preview: preview)
            }
            TakeOptionsForm(options: options)
            footer
        }
        .frame(width: 440)
    }

    private var meter: some View {
        VStack(spacing: 10) {
            Text(take.elapsed)
                .font(.system(size: 44, weight: .light).monospacedDigit())
                .foregroundStyle(take.isRecording ? .primary : .tertiary)
            LevelMeter(level: take.isRecording ? take.level : 0)
            Text(hint)
                .font(.callout)
                .foregroundStyle(take.problem == nil ? .secondary : Color.red)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24)
        }
    }

    private var hint: String {
        if let problem = take.problem { return problem }
        if take.isWaiting { return "Allow the microphone to start recording." }
        if take.isQuiet { return "No sound detected. Check the input in System Settings > Sound." }
        return take.isRecording ? "Recording. Speak naturally." : "Ready to record."
    }

    private var footer: some View {
        HStack {
            Button("Cancel", role: .cancel, action: onCancel)
                .keyboardShortcut(take.cancelShortcut)
            Spacer()
            Button(action: onToggle) {
                Label(take.isRecording ? "Stop and Save" : "Record", systemImage: take.isRecording ? "stop.fill" : "mic.fill")
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
            .disabled(take.isWaiting)
        }
        .padding(20)
    }
}

/// Title, folder and language of the take; read when it is saved, so changes made while recording count.
private struct TakeOptionsForm: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var options: TakeOptions

    // swiftlint:disable:next force_unwrapping
    private let newFolderSentinel = UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
    private let defaultLanguageSentinel = ""

    /// "auto" is Italian for the model, so the default reads as the language it really is.
    private var defaultLanguageName: String {
        let code = CohereBackend.backendLanguage(state.language)
        return SupportedLanguage.named(code)?.name ?? code
    }

    var body: some View {
        Form {
            TextField("Title", text: $options.title)
            if let name = options.newFolderName {
                HStack {
                    TextField("New folder", text: Binding(get: { name }, set: { options.newFolderName = $0 }))
                        .onSubmit { options.commitNewFolder(in: state) }
                    Button("Cancel") {
                        options.newFolderName = nil
                        options.folderId = nil
                    }
                    .controlSize(.small)
                }
            } else {
                Picker("Folder", selection: $options.folderId) {
                    Text("Uncategorized").tag(nil as UUID?)
                    ForEach(state.folders) { folder in
                        Text(folder.name).tag(folder.id as UUID?)
                    }
                    Divider()
                    Text("New Folder\u{2026}").tag(newFolderSentinel as UUID?)
                }
                .onChange(of: options.folderId) { _, newValue in
                    if newValue == newFolderSentinel {
                        options.folderId = nil
                        options.newFolderName = ""
                    }
                }
            }
            Picker("Language", selection: Binding(
                get: { options.language ?? defaultLanguageSentinel },
                set: { options.language = $0 == defaultLanguageSentinel ? nil : $0 }
            )) {
                Text("Default (\(defaultLanguageName))").tag(defaultLanguageSentinel)
                Divider()
                ForEach(SpeechModel.languages) { lang in
                    Text(lang.name).tag(lang.code)
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(height: 170)
    }
}

/// The preview as a draft: secondary text that follows the latest words.
struct LivePreviewText: View {
    @ObservedObject var preview: LivePreview

    var body: some View {
        if !preview.text.isEmpty {
            ScrollViewReader { proxy in
                ScrollView {
                    Text(preview.text)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id(0)
                }
                .onChange(of: preview.text) { proxy.scrollTo(0, anchor: .bottom) }
            }
            .padding(12)
            .frame(height: 96)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 20)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Transcription preview")
            .accessibilityValue(preview.text)
        }
    }
}

/// Seven bars that light with the input level, so the user sees the microphone hears them.
struct LevelMeter: View {
    let level: Float

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            ForEach(0 ..< 7, id: \.self) { i in
                Capsule()
                    .fill(level > 0.15 + Float(i) * 0.11 ? AnyShapeStyle(.red) : AnyShapeStyle(.quaternary))
                    .frame(width: 4, height: 8 + CGFloat(min(i, 6 - i)) * 6)
            }
        }
        .frame(height: 28)
        .animation(.linear(duration: 0.1), value: level)
        .accessibilityElement()
        .accessibilityLabel("Input level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }
}
