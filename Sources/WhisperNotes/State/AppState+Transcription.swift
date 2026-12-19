import AppKit

enum NoteTranscriptionState: Equatable {
    /// An imported file is being converted; the note has no audio yet.
    case importing
    /// `progress` is the share of the audio done, from 0 to 1; the worker reports it only for audio longer than one piece.
    case transcribing(progress: Double?)
    case failed(String)

    var isTranscribing: Bool {
        if case .transcribing = self { true } else { false }
    }
}

enum TranscriptStyle: String, CaseIterable, Identifiable {
    case clean
    case verbatim

    var id: String {
        rawValue
    }

    var label: String {
        switch self {
        case .clean: "Clean"
        case .verbatim: "Verbatim"
        }
    }
}

extension AppState {
    static let noSpeechMessage = "No speech detected in the recording."

    func observeEngine() {
        engine.onDownloadingChange = { [weak self] in self?.isDownloadingModel = $0 }
    }

    /// Only the app's own state registers: a test posting the notification must not stop the workers of
    /// other tests. Synchronous on the posting (main) thread, like the draft flush: an async hop would
    /// never run. The center keeps a block observer registered without its token.
    func stopBackgroundWorkOnTermination() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopBackgroundWork() }
        }
    }

    /// The model loads while the user speaks, so the text is ready moments after Stop.
    func recordingSheetOpened() {
        try? FileManager.default.createDirectory(at: db.audioDirectory, withIntermediateDirectories: true)
        refreshBackendStatus()
        if backendStatus.isReady {
            engine.prepare()
        }
    }

    /// Saves the recording as a note at once, closes the sheet, and transcribes in the background.
    /// Quitting meanwhile loses nothing: the note and its audio already exist and can be transcribed later.
    /// A nil title is left to the app: dated now, the first words of the text once it arrives.
    func saveRecording(_ recording: Recording, title: String?, folderId: UUID?, language: String?) {
        showRecording = false
        let language = language ?? self.language
        guard let filename = storeAudio(recording.url),
              let id = createTranscription(
                  title: title ?? NoteTitle.dated(at: Date()), content: "", folderId: folderId,
                  duration: recording.duration, audioFilename: filename, language: language, hasAutomaticTitle: title == nil
              )
        else { return }
        transcribe(noteId: id, language: language)
    }

    /// The language Retry, Transcribe Again and the automatic passes use: the note's own, else the app's.
    func transcriptionLanguage(of note: Transcription) -> String {
        note.language ?? language
    }

    /// Transcribes the note's stored audio; the text replaces the note's content when it arrives. The language
    /// becomes the note's, so a later retry uses it too.
    func transcribe(noteId: UUID, language: String) {
        guard !isAwaitingText(noteId) else { return }
        // Pending edits are saved now; the editor stays read-only until the text arrives.
        if selectedTranscriptionId == noteId {
            flushDraft()
        }
        guard var note = transcriptions.first(where: { $0.id == noteId }), let audio = audioURL(for: note) else { return }
        if note.language != language {
            note.language = language
            updateTranscription(note)
        }
        refreshBackendStatus()
        guard backendStatus.isReady else {
            transcriptionStates[noteId] = .failed(backendStatus.message)
            return
        }
        transcriptionStates[noteId] = .transcribing(progress: nil)
        let verbatim = transcriptStyle == .verbatim
        Task {
            do {
                let transcript = try await engine.transcript(audioURL: audio, language: language, verbatim: verbatim) {
                    self.showProgress(done: $0, of: $1, for: noteId)
                }
                applyTranscript(transcript, to: noteId)
            } catch {
                transcriptionStates[noteId] = noteExists(noteId) ? .failed(error.localizedDescription) : nil
            }
        }
    }

    /// Finishes what a quit, a crash or a missing speech model left: every note whose audio the worker has not
    /// answered for is queued, newest first, in its own language. It runs at launch and after an install, never after
    /// a failure. A note the worker found empty keeps its "no speech" message and Retry and is not queued again.
    func resumeTranscriptions() {
        refreshBackendStatus()
        guard backendStatus.isReady else { return }
        for note in transcriptions where note.isWaitingForText {
            transcribe(noteId: note.id, language: transcriptionLanguage(of: note))
        }
    }

    /// Transcribes a segment for the recording sheet's preview, like the note's own pass will: same queue,
    /// language and style, vocabulary applied.
    func transcribePreview(of url: URL, language: String?) async throws -> String {
        let text = try await engine.transcribe(
            audioURL: url, language: language ?? self.language, verbatim: transcriptStyle == .verbatim
        )
        return applyVocabulary(to: text)
    }

    /// The note's text is about to be replaced, so the editor stays read-only.
    func isAwaitingText(_ noteId: UUID) -> Bool {
        switch transcriptionStates[noteId] {
        case .importing, .transcribing: true
        case .failed, nil: false
        }
    }

    /// At quit. The take is saved first, synchronously, so it becomes a note with its title, folder and language
    /// rather than an orphan WAV. The worker would also exit when the app's end closes its stdin; this stops it at once.
    func stopBackgroundWork() {
        quickCapture.saveRunningTake()
        engine.shutdown()
        setupProcess?.terminate()
    }

    private func showProgress(done: Int, of total: Int, for noteId: UUID) {
        guard transcriptionStates[noteId]?.isTranscribing == true, total > 0 else { return }
        transcriptionStates[noteId] = .transcribing(progress: Double(done) / Double(total))
    }

    /// The timings are stored as the model wrote the words; the editor maps them onto the text after the
    /// vocabulary and every later edit.
    private func applyTranscript(_ transcript: Transcript, to noteId: UUID) {
        let text = transcript.text
        guard noteExists(noteId) else {
            transcriptionStates[noteId] = nil
            return
        }
        // The editor was read-only, so a pending draft holds at most a title edit. Save it first, or its
        // stale content would overwrite the text at the next autosave.
        if selectedTranscriptionId == noteId {
            flushDraft()
        }
        guard var note = transcriptions.first(where: { $0.id == noteId }) else { return }
        // An empty answer is final too, so a note with no speech is not transcribed again at every launch.
        note.transcribedAt = Date()
        guard !text.isEmpty else {
            updateTranscription(note)
            transcriptionStates[noteId] = .failed(Self.noSpeechMessage)
            return
        }
        note.content = applyVocabulary(to: text)
        if note.hasAutomaticTitle, let title = NoteTitle.fromText(note.content) {
            note.title = title
        }
        updateTranscription(note, words: transcript.words)
        transcriptionStates[noteId] = nil
    }

    /// Recordings are made in the audio folder; one made elsewhere is moved in, never copied.
    private func storeAudio(_ url: URL) -> String? {
        let folder = db.audioDirectory
        let name = url.lastPathComponent
        if url.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path {
            return name
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url, to: folder.appendingPathComponent(name))
            return name
        } catch {
            errorMessage = "Could not store the recording: \(error.localizedDescription) It is still at \(url.path)."
            return nil
        }
    }

    private func noteExists(_ id: UUID) -> Bool {
        transcriptions.contains { $0.id == id }
    }
}
