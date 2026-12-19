import Foundation

/// Encodes one audio copy at a time, off the main thread and off the Swift concurrency pool, because it blocks.
private let audioCopyQueue = DispatchQueue(label: "WhisperNotes.audio-copy", qos: .utility)

/// Copies queued and not yet encoded or skipped, so tests and benchmarks can wait for them.
@MainActor private var pendingAudioCopies = 0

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
    func exportAudio(of notes: [Transcription]) {
        let folder = notesFolder
        for note in notes {
            guard let wav = audioURL(for: note) else { continue }
            let destination = folder.audioURL(for: note, folderName: folderName(for: note.folderId))
            let id = note.id
            pendingAudioCopies += 1
            Task { [weak self] in
                defer { pendingAudioCopies -= 1 }
                guard let encoded = await Self.encode(wav, skippingIfExists: destination, in: folder) else { return }
                self?.placeAudio(encoded, of: id)
            }
        }
    }

    /// Returns once every copy queued so far is encoded and placed; for tests and benchmarks.
    func audioCopiesFinished() async {
        while pendingAudioCopies > 0 {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// The encoder writes into a temporary folder on the notes folder's volume, so a quit mid-encode leaves no
    /// partial file under a final name, and the finished file moves in with a rename. Returns nil when skipped or failed.
    private nonisolated static func encode(_ wav: URL, skippingIfExists destination: URL, in folder: NotesFolder) async -> URL? {
        await withCheckedContinuation { continuation in
            audioCopyQueue.async {
                let fm = FileManager.default
                guard !fm.fileExists(atPath: destination.path), fm.fileExists(atPath: wav.path),
                      let temporary = try? fm.url(
                          for: .itemReplacementDirectory,
                          in: .userDomainMask,
                          appropriateFor: folder.baseURL,
                          create: true
                      )
                else { return continuation.resume(returning: nil) }
                let encoded = temporary.appendingPathComponent(destination.lastPathComponent)
                do {
                    try folder.compressAudio(wav, encoded)
                    continuation.resume(returning: encoded)
                } catch {
                    try? fm.removeItem(at: temporary)
                    print("NotesFolder: could not encode \(wav.lastPathComponent): \(error)")
                    continuation.resume(returning: nil)
                }
            }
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
