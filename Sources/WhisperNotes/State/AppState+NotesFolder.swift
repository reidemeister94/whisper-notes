import Foundation

/// Encodes one audio copy at a time, off the main thread and off the Swift concurrency pool, because it blocks.
private let audioCopyQueue = DispatchQueue(label: "WhisperNotes.audio-copy", qos: .utility)

/// The notes folder's audio copies, its launch migration and the note folders that Show in Finder opens.
extension AppState {
    /// At launch: moves an older layout to the current one, then encodes the audio copies still missing, such as
    /// those of notes from before this layout or one a quit interrupted.
    func prepareNotesFolder() {
        notesFolder.rebuildIfOutdated(transcriptions: transcriptions, folders: folders)
        exportAudio(of: transcriptions)
    }

    /// Writes the compressed copy of each note's audio into its note folder, in the background. A copy that already
    /// exists is up to date, because a note's audio never changes once attached, so it is not encoded again.
    /// The paths are worked out and checked on the queue in one job: at launch that is every note, and doing it on
    /// the main thread, one task per note, held up the first list (see `make bench`).
    func exportAudio(of notes: [Transcription]) {
        let withAudio = notes.filter { $0.audioFilename != nil }
        guard !withAudio.isEmpty else { return }
        let folder = notesFolder
        let audioDirectory = db.audioDirectory
        let folderNames = Dictionary(folders.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        audioCopyQueue.async { [weak self] in
            for note in withAudio {
                guard let name = note.audioFilename else { continue }
                let destination = folder.audioURL(for: note, folderName: note.folderId.flatMap { folderNames[$0] })
                guard let encoded = Self.encode(audioDirectory.appendingPathComponent(name), skippingIfExists: destination, in: folder)
                else { continue }
                let id = note.id
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.placeAudio(encoded, of: id) } }
            }
        }
    }

    /// Returns once every copy queued so far is encoded and placed; for tests and benchmarks.
    func audioCopiesFinished() async {
        // The main queue runs in order, so the copies encoded before the call are placed when this resumes.
        await withCheckedContinuation { continuation in
            audioCopyQueue.async { DispatchQueue.main.async { continuation.resume() } }
        }
    }

    /// The encoder writes into a temporary folder on the notes folder's volume, so a quit mid-encode leaves no
    /// partial file under a final name, and the finished file moves in with a rename. Returns nil when skipped or
    /// failed. Runs on `audioCopyQueue`.
    private nonisolated static func encode(_ wav: URL, skippingIfExists destination: URL, in folder: NotesFolder) -> URL? {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: destination.path), fm.fileExists(atPath: wav.path),
              let temporary = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder.baseURL, create: true)
        else { return nil }
        let encoded = temporary.appendingPathComponent(destination.lastPathComponent)
        do {
            try folder.compressAudio(wav, encoded)
            return encoded
        } catch {
            try? fm.removeItem(at: temporary)
            print("NotesFolder: could not encode \(wav.lastPathComponent): \(error)")
            return nil
        }
    }

    /// The note's title or folder may have changed while it was encoded, so its path is read again now.
    private func placeAudio(_ encoded: URL, of id: UUID) {
        defer { try? FileManager.default.removeItem(at: encoded.deletingLastPathComponent()) }
        guard let note = transcriptions.first(where: { $0.id == id }) else { return } // deleted meanwhile
        do {
            try notesFolder.placeAudio(encoded, for: note, folderName: folderName(for: note.folderId))
        } catch {
            print("NotesFolder: could not store the audio copy of \(note.title): \(error)")
        }
    }

    /// The folder of each note, written again first when the user deleted it, for Show in Finder.
    func noteFolders(_ ids: Set<UUID>) -> [URL] {
        flushDraft()
        let notes = transcriptions.filter { ids.contains($0.id) }
        for note in notes where !FileManager.default.fileExists(atPath: markdownURL(of: note).path) {
            notesFolder.write(note, folderName: folderName(for: note.folderId))
        }
        exportAudio(of: notes)
        return notes.map { notesFolder.noteFolderURL(for: $0, folderName: folderName(for: $0.folderId)) }
    }

    func markdownURL(of note: Transcription) -> URL {
        notesFolder.markdownURL(for: note, folderName: folderName(for: note.folderId))
    }
}
