import AppKit
import UniformTypeIdentifiers

extension AppState {
    /// Where the note's recording is stored, or nil for a note without audio.
    func audioURL(for note: Transcription) -> URL? {
        note.audioFilename.map { db.audioDirectory.appendingPathComponent($0) }
    }

    /// The folder selected in the sidebar, which receives new notes; nil for the smart lists and Uncategorized.
    var selectedFolderId: UUID? {
        guard case let .folder(id) = sidebarSelection, folders.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    // MARK: - Recovery

    /// Runs at launch, before any recording starts: a WAV no note references was left by a crash or a force-quit.
    /// Each one with audio becomes a note and is transcribed. Nothing is deleted: a file that cannot be read stays.
    func recoverInterruptedRecordings() {
        removeInterruptedImports()
        for name in db.orphanedAudioFiles() {
            let url = db.audioDirectory.appendingPathComponent(name)
            guard let duration = try? WAVRecovery.repair(url) else { continue }
            let recorded = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            guard let id = createTranscription(
                title: "Recovered recording \(recorded.formatted(date: .abbreviated, time: .shortened))",
                content: "", folderId: nil, duration: duration, audioFilename: name, language: language,
                hasAutomaticTitle: true
            ) else { continue }
            transcribe(noteId: id, language: language)
        }
    }

    /// A quit during an import leaves its partial file and its note with no audio and no text. Both go, as after a
    /// failed import; the source file is untouched, so the message asks to import it again.
    private func removeInterruptedImports() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: db.audioDirectory.path)) ?? []
        var titles: [String] = []
        for name in names where name.hasPrefix(".import-") {
            try? FileManager.default.removeItem(at: db.audioDirectory.appendingPathComponent(name))
            let id = UUID(uuidString: String(name.dropFirst(".import-".count).dropLast(".wav".count)))
            guard let note = transcriptions.first(where: { $0.id == id }), note.audioFilename == nil, note.content.isEmpty
            else { continue }
            deleteTranscription(note)
            titles.append(note.title)
        }
        guard !titles.isEmpty else { return }
        errorMessage = "The app quit while importing \(titles.joined(separator: ", ")). Import the files again."
    }

    // MARK: - Import

    /// An import converts into this hidden file, which recovery skips, and renames it once complete. The name holds
    /// the note's id, so a launch after a quit finds both the partial file and the note it left empty.
    func partialImportURL(for id: UUID) -> URL {
        db.audioDirectory.appendingPathComponent(".import-\(id.uuidString).wav")
    }

    public func chooseAudioToImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = AudioImporter.supportedContentTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose audio or video files to transcribe."
        guard panel.runModal() == .OK else { return }
        importAudio(panel.urls)
    }

    /// The dropped files the importer can read; folders and other files are ignored.
    static func audioFiles(in urls: [URL]) -> [URL] {
        urls.filter { url in
            guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else { return false }
            return AudioImporter.supportedContentTypes.contains { type.conforms(to: $0) }
        }
    }

    /// Each file becomes a note at once. Its audio is attached only once fully converted, so the database never
    /// references a partial file; then the note is transcribed in the background.
    func importAudio(_ urls: [URL]) {
        try? FileManager.default.createDirectory(at: db.audioDirectory, withIntermediateDirectories: true)
        for source in urls {
            guard let id = createTranscription(
                title: source.deletingPathExtension().lastPathComponent,
                content: "", folderId: selectedFolderId, duration: 0, audioFilename: nil, language: language
            ) else { continue }
            // At once, not when the conversion starts writing: a quit before then must also be found at launch.
            FileManager.default.createFile(atPath: partialImportURL(for: id).path, contents: nil)
            transcriptionStates[id] = .importing
            Task { await finishImport(of: source, into: id) }
        }
    }

    private func finishImport(of source: URL, into id: UUID) async {
        let partial = partialImportURL(for: id)
        let filename = "\(UUID().uuidString).wav"
        let duration: TimeInterval
        do {
            duration = try await AudioImporter.convert(source, to: partial)
            try FileManager.default.moveItem(at: partial, to: db.audioDirectory.appendingPathComponent(filename))
        } catch {
            try? FileManager.default.removeItem(at: partial)
            transcriptionStates[id] = nil
            if let note = transcriptions.first(where: { $0.id == id }) {
                deleteTranscription(note)
            }
            let message = "Could not import \(source.lastPathComponent): \(error.localizedDescription)"
            errorMessage = [errorMessage, message].compactMap(\.self).joined(separator: "\n")
            return
        }
        transcriptionStates[id] = nil
        guard var note = transcriptions.first(where: { $0.id == id }) else {
            // Deleted while converting.
            try? FileManager.default.removeItem(at: db.audioDirectory.appendingPathComponent(filename))
            return
        }
        note.duration = duration
        note.audioFilename = filename
        updateTranscription(note)
        transcribe(noteId: id, language: transcriptionLanguage(of: note))
    }
}
