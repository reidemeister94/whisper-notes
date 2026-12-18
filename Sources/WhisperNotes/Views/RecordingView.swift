import SwiftUI

struct RecordingView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var capture: LiveQuickCapture
    @StateObject private var options = TakeOptions()
    @Environment(\.dismiss) private var dismiss

    private let newFolderSentinel = UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
    private let defaultLanguageSentinel = ""

    /// Every take runs in `QuickCapture`; the sheet supplies its options and shows its state.
    init(capture: LiveQuickCapture) {
        self.capture = capture
    }

    private var recorder: AudioRecorder {
        capture.recorder
    }

    private var defaultLanguageName: String {
        SupportedLanguage.all.first { $0.code == state.language }?.name ?? state.language
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            if !state.backendStatus.isReady {
                BackendNotReadyBanner(status: state.backendStatus)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }

            VStack(spacing: 20) {
                titleField
                folderField
                languageField
            }
            .padding(.horizontal, 24)

            Spacer()

            recordingControls

            Spacer()

            if let preview = capture.preview {
                LivePreviewText(preview: preview)
            }

            if let problem = capture.problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }
        }
        .frame(width: 420, height: 620)
        // Esc and the close button do nothing while recording; Stop is the one way out, and it saves.
        .interactiveDismissDisabled(recorder.isRecording)
        .onAppear { capture.showSheet(options) }
        .onDisappear { capture.sheetClosed(options) }
    }

    private var header: some View {
        HStack {
            Text("New Recording")
                .font(.headline)
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .disabled(recorder.isRecording)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    private var titleField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Title")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            TextField("Enter a title...", text: $options.title)
                .textFieldStyle(.roundedBorder)
        }
    }

    private var folderField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Folder")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            if options.newFolderName != nil {
                HStack {
                    TextField("New folder name...", text: Binding(
                        get: { options.newFolderName ?? "" },
                        set: { options.newFolderName = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        options.commitNewFolder(in: state)
                    }
                    Button("Cancel") {
                        options.newFolderName = nil
                        options.folderId = nil
                    }
                    .controlSize(.small)
                }
            } else {
                Picker("Folder", selection: $options.folderId) {
                    Text("No Folder").tag(nil as UUID?)
                    ForEach(state.folders) { folder in
                        Text(folder.name).tag(folder.id as UUID?)
                    }
                    Divider()
                    Label("New Folder...", systemImage: "folder.badge.plus")
                        .tag(newFolderSentinel as UUID?)
                }
                .labelsHidden()
                .onChange(of: options.folderId) { _, newValue in
                    if newValue == newFolderSentinel {
                        options.folderId = nil
                        options.newFolderName = ""
                    }
                }
            }
        }
    }

    private var languageField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Language")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            Picker("Language", selection: Binding(
                get: { options.language ?? defaultLanguageSentinel },
                set: { options.language = $0 == defaultLanguageSentinel ? nil : $0 }
            )) {
                Text("Default (\(defaultLanguageName))")
                    .tag(defaultLanguageSentinel)
                Divider()
                ForEach(SupportedLanguage.all) { lang in
                    Text("\(lang.name) (\(lang.code))").tag(lang.code)
                }
            }
            .labelsHidden()
        }
    }

    private var recordingControls: some View {
        VStack(spacing: 16) {
            Text(recorder.formatTime(recorder.elapsedTime))
                .font(.system(size: 44, weight: .ultraLight, design: .monospaced))
                .foregroundStyle(recorder.isRecording ? .primary : .tertiary)

            if recorder.isRecording {
                LevelMeter(level: recorder.level)
            }

            ZStack {
                Circle()
                    .fill(recorder.isRecording ? .red.opacity(0.12) : .red.opacity(0.08))

                if recorder.isRecording {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(.red)
                        .frame(width: 24, height: 24)
                } else {
                    Circle()
                        .fill(.red)
                        .frame(width: 32, height: 32)
                }
            }
            .frame(width: 72, height: 72)
            .contentShape(Circle())
            .opacity(recorder.permissionDenied || recorder.isAwaitingPermission ? 0.45 : 1)
            .onTapGesture {
                capture.toggle()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(recorder.isRecording ? "Stop recording" : "Start recording")
            .accessibilityHint(
                recorder.isRecording
                    ? "Stops recording and begins transcription"
                    : "Starts audio recording"
            )
            .accessibilityAction {
                capture.toggle()
            }

            Text(controlHint)
                .font(.caption)
                .foregroundStyle(recorder.isQuiet ? .secondary : .tertiary)
        }
    }

    private var controlHint: String {
        if recorder.isAwaitingPermission { return "Allow the microphone to start recording." }
        if recorder.isQuiet { return "No sound detected. Check the input device in System Settings > Sound." }
        return recorder.isRecording ? "Click to stop" : "Click to record"
    }
}

/// The preview as a draft: secondary text that follows the latest words.
struct LivePreviewText: View {
    @ObservedObject var preview: LivePreview

    var body: some View {
        if !preview.text.isEmpty {
            draft(preview.text)
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
        }
    }

    private func draft(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Preview")
                .font(.caption)
                .foregroundStyle(.tertiary)
            ScrollViewReader { proxy in
                ScrollView {
                    Text(text)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id(0)
                }
                .onChange(of: text) { proxy.scrollTo(0, anchor: .bottom) }
            }
        }
        .padding(10)
        .frame(height: 110)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Transcription preview")
        .accessibilityValue(text)
    }
}

/// Five bars that light from -48 dBFS in 9 dB steps.
struct LevelMeter: View {
    let level: Float

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(0 ..< 5, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2)
                    .fill(level > 0.2 + Float(i) * 0.15 ? AnyShapeStyle(.red) : AnyShapeStyle(.quaternary))
                    .frame(width: 4, height: 8 + CGFloat(i) * 4)
            }
        }
        .frame(height: 24)
        .animation(.linear(duration: 0.1), value: level)
        .accessibilityElement()
        .accessibilityLabel("Input level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }
}
