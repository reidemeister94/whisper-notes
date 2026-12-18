import SwiftUI

struct RecordingView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var capture: LiveQuickCapture
    @StateObject private var preview = LivePreview()
    @State private var title = ""
    @State private var selectedFolderId: UUID?
    @State private var isCreatingFolder = false
    @State private var newFolderName = ""
    @State private var languageOverride: String?
    @State private var errorMessage: String?
    @Environment(\.dismiss) private var dismiss

    private let newFolderSentinel = UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
    private let defaultLanguageSentinel = ""

    /// The sheet shows the app's one recorder, so it and the global shortcut never record at once.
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
            // Header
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

            if !state.backendStatus.isReady {
                BackendNotReadyBanner(status: state.backendStatus)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }

            // Form
            VStack(spacing: 20) {
                // Title
                VStack(alignment: .leading, spacing: 6) {
                    Text("Title")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("Enter a title...", text: $title)
                        .textFieldStyle(.roundedBorder)
                }

                // Folder
                VStack(alignment: .leading, spacing: 6) {
                    Text("Folder")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)

                    if isCreatingFolder {
                        HStack {
                            TextField("New folder name...", text: $newFolderName)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit {
                                    commitPendingFolderCreation()
                                }
                            Button("Cancel") {
                                isCreatingFolder = false
                                selectedFolderId = nil
                            }
                            .controlSize(.small)
                        }
                    } else {
                        Picker("Folder", selection: $selectedFolderId) {
                            Text("No Folder").tag(nil as UUID?)
                            ForEach(state.folders) { folder in
                                Text(folder.name).tag(folder.id as UUID?)
                            }
                            Divider()
                            Label("New Folder...", systemImage: "folder.badge.plus")
                                .tag(newFolderSentinel as UUID?)
                        }
                        .labelsHidden()
                        .onChange(of: selectedFolderId) { _, newValue in
                            if newValue == newFolderSentinel {
                                selectedFolderId = nil
                                isCreatingFolder = true
                            }
                        }
                    }
                }
                // Language override
                VStack(alignment: .leading, spacing: 6) {
                    Text("Language")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)

                    Picker("Language", selection: Binding(
                        get: { languageOverride ?? defaultLanguageSentinel },
                        set: { newValue in
                            languageOverride = newValue == defaultLanguageSentinel ? nil : newValue
                        }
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
            .padding(.horizontal, 24)

            Spacer()

            recordingControls

            Spacer()

            if !preview.text.isEmpty {
                LivePreviewText(text: preview.text)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }

            // Errors
            if recorder.permissionDenied {
                Label(
                    "Microphone access denied. Check System Settings.",
                    systemImage: "mic.slash"
                )
                .font(.caption)
                .foregroundStyle(.red)
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
            } else if let error = recorder.errorMessage ?? errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }
        }
        .frame(width: 420, height: 620)
        // Esc and the close button do nothing while recording; Stop is the one way out, and it saves.
        .interactiveDismissDisabled(recorder.isRecording)
        .onDisappear {
            // Any other way the sheet closes must neither leave the microphone on nor drop the audio.
            if recorder.isRecording {
                stopAndTranscribe()
            }
        }
        .onChange(of: recorder.interruptedRecording) { _, recording in
            if let recording {
                commitPendingFolderCreation()
                transcribe(recording)
            }
        }
        // The global shortcut, pressed while the sheet is open, works like the record button.
        .onChange(of: capture.sheetToggleRequests) {
            toggleRecording()
        }
        .onAppear {
            state.recordingSheetOpened()
            startPreview()
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd HH:mm"
            title = "Recording \(df.string(from: Date()))"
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
            .opacity(recorder.permissionDenied ? 0.45 : 1)
            .onTapGesture {
                guard !recorder.permissionDenied else { return }
                toggleRecording()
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
                toggleRecording()
            }

            if recorder.isQuiet {
                Text("No sound detected. Check the input device in System Settings > Sound.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(recorder.isRecording ? "Click to stop" : "Click to record")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    /// Without a ready backend there is no preview, and the sheet records exactly as before.
    private func startPreview() {
        if state.backendStatus.isReady {
            let state = state
            preview.start { url in try await state.transcribePreview(of: url, language: languageOverride) }
        }
        attachPreview()
    }

    /// Quick capture gives each take a fresh recorder, so the preview attaches to the one about to record, and
    /// to a take the global shortcut started before the sheet opened.
    private func attachPreview() {
        recorder.onSegment = preview.add
    }

    private func commitPendingFolderCreation() {
        guard isCreatingFolder, !newFolderName.isEmpty else { return }
        let folder = state.createFolder(name: newFolderName)
        selectedFolderId = folder.id
        newFolderName = ""
        isCreatingFolder = false
    }

    private func toggleRecording() {
        if recorder.isRecording {
            stopAndTranscribe()
        } else {
            commitPendingFolderCreation()
            attachPreview()
            recorder.startRecording()
        }
    }

    private func stopAndTranscribe() {
        commitPendingFolderCreation()

        guard let recording = recorder.stopRecording() else {
            errorMessage = "No audio recorded"
            return
        }
        transcribe(recording)
    }

    /// Saves the note and closes the sheet at once; the text follows in the background.
    private func transcribe(_ recording: Recording) {
        preview.stop()
        let finalTitle = title.isEmpty ? "Untitled Recording" : title
        state.saveRecording(recording, title: finalTitle, folderId: selectedFolderId, language: languageOverride)
    }
}

/// The preview as a draft: secondary text that follows the latest words.
struct LivePreviewText: View {
    let text: String

    var body: some View {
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
