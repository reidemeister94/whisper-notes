import Foundation
import os
import Testing
@testable import WhisperNotesLib

/// Every operation keeps a note's text and its audio copy together in the note's folder.
@MainActor
final class AppStateNotesFolderTests {
    let temp: TemporaryDirectory
    let workers = FakeWorkers()
    let notesDir: URL
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        notesDir = temp.url.appendingPathComponent("Notes")
        appState = try Self.makeAppState(in: temp, notesFolder: NotesFolder(baseURL: notesDir), workers: workers)
    }

    static func makeAppState(in temp: TemporaryDirectory, notesFolder: NotesFolder, workers: FakeWorkers) throws -> AppState {
        try AppState(
            db: Database(path: temp.path("notes.db")),
            notesFolder: notesFolder,
            backend: TestBackend.make(in: temp.url.appendingPathComponent("backend"), stamp: .matching),
            engine: TranscriptionEngine(launcher: workers.launcher, audioDuration: { _ in 0 })
        )
    }

    // MARK: - Helpers

    private func note(_ id: UUID) throws -> Transcription {
        try #require(appState.transcriptions.first { $0.id == id })
    }

    /// A 16 kHz mono recording of one second in the audio folder, as the recorder leaves it.
    private func recording(_ name: String = "\(UUID().uuidString).wav") throws -> URL {
        let url = appState.db.audioDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: appState.db.audioDirectory, withIntermediateDirectories: true)
        try AudioFixtures.writeTone(
            to: url,
            settings: AudioFixtures.pcmSettings(sampleRate: 16000, channels: 1),
            seconds: 1,
            amplitudes: [0.5]
        )
        return url
    }

    /// A note with audio whose copy is already in its folder.
    private func noteWithAudioCopy(_ title: String, folder: UUID? = nil) async throws -> UUID {
        let wav = try recording()
        let id = try #require(appState.createTranscription(
            title: title, content: "text", folderId: folder, duration: 1, audioFilename: wav.lastPathComponent
        ))
        await eventually { self.audioCopyExists(id) }
        return id
    }

    private func audioCopyExists(_ id: UUID) -> Bool {
        guard let note = appState.transcriptions.first(where: { $0.id == id }) else { return false }
        return FileManager.default.fileExists(atPath: audioCopy(of: note).path)
    }

    private func audioCopy(of note: Transcription) -> URL {
        appState.notesFolder.audioURL(for: note, folderName: appState.folderName(for: note.folderId))
    }

    /// The file's inode: the same number after an operation means the copy was moved or kept, never encoded again.
    private func inode(_ url: URL) throws -> Int {
        try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? Int)
    }

    /// Every visible file under `dir`, as sorted relative paths.
    private func files(in dir: URL? = nil) -> [String] {
        let root = dir ?? notesDir
        let all = (try? FileManager.default.subpathsOfDirectory(atPath: root.path)) ?? []
        return all.filter { path in
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path, isDirectory: &isDir)
            return !isDir.boolValue && !(path as NSString).lastPathComponent.hasPrefix(".")
        }.sorted()
    }

    // MARK: - Stop, transcription and Transcribe Again

    @Test func stopWritesTheFolderWithEmptyTextThenTheAudioThenTheText() async throws {
        var held: [FakeRequest] = []
        workers.respond = { _, request in held.append(request) }
        let wav = try recording()

        appState.saveRecording(Recording(url: wav, duration: 1), title: "Memo", folderId: nil, language: nil)

        let id = try #require(appState.selectedTranscriptionId)
        let md = try appState.markdownURL(of: note(id))
        #expect(try String(contentsOf: md, encoding: .utf8).contains(#"audio: "Memo.m4a""#))
        await eventually { self.audioCopyExists(id) }
        let copy = try audioCopy(of: note(id))
        let encoded = try inode(copy)

        await eventually { held.count == 1 }
        try #require(!held.isEmpty)
        try #require(workers.launched.first).answer(held[0], text: "ciao")
        await eventually { (try? String(contentsOf: md, encoding: .utf8))?.contains("ciao") == true }

        #expect(files() == ["Memo \(id.uuidString.prefix(8))/Memo.m4a", "Memo \(id.uuidString.prefix(8))/Memo.md"])
        #expect(try inode(copy) == encoded)
    }

    @Test func transcribeAgainChangesTheTextAndKeepsTheAudioCopy() async throws {
        let id = try await noteWithAudioCopy("Memo")
        let copy = try audioCopy(of: note(id))
        let encoded = try inode(copy)

        appState.transcribe(noteId: id, language: "it")
        await eventually { (try? self.note(id).content.hasPrefix("text of ")) == true }

        #expect(try String(contentsOf: appState.markdownURL(of: note(id)), encoding: .utf8).contains("text of "))
        #expect(try inode(copy) == encoded)
    }

    // MARK: - Title, folder and delete

    @Test func aTitleEditRenamesTheFolderAndBothFilesWithoutEncodingAgain() async throws {
        let id = try await noteWithAudioCopy("Draft")
        let encoded = try inode(audioCopy(of: note(id)))
        var edited = try note(id)
        edited.title = "Final"

        appState.updateTranscription(edited)

        let folder = "Final \(id.uuidString.prefix(8))"
        #expect(files() == ["\(folder)/Final.m4a", "\(folder)/Final.md"])
        #expect(try inode(audioCopy(of: note(id))) == encoded)
    }

    @Test func movingNotesToAFolderTakesTheirAudio() async throws {
        let folder = appState.createFolder(name: "Work")
        let a = try await noteWithAudioCopy("A")
        let b = try await noteWithAudioCopy("B")

        appState.moveNotes([a, b], toFolder: folder.id)

        #expect(files() == [
            "Work/A \(a.uuidString.prefix(8))/A.m4a", "Work/A \(a.uuidString.prefix(8))/A.md",
            "Work/B \(b.uuidString.prefix(8))/B.m4a", "Work/B \(b.uuidString.prefix(8))/B.md",
        ])
    }

    @Test func deletingNotesRemovesTheirFoldersAndKeepsAUsersFile() async throws {
        let single = try await noteWithAudioCopy("Single")
        let a = try await noteWithAudioCopy("A")
        let b = try await noteWithAudioCopy("B")
        let kept = try appState.notesFolder.noteFolderURL(for: note(b), folderName: nil)
        try Data([1]).write(to: kept.appendingPathComponent("photo.png"))

        try appState.deleteTranscription(note(single))
        appState.deleteNotes([a, b])

        #expect(files() == ["B \(b.uuidString.prefix(8))/photo.png"])
    }

    @Test func renamingAndDeletingACategoryMovesItsNoteFolders() async throws {
        let folder = appState.createFolder(name: "Work")
        let id = try await noteWithAudioCopy("Plan", folder: folder.id)
        let name = "Plan \(id.uuidString.prefix(8))"

        appState.renameFolder(folder, to: "Job")
        #expect(files() == ["Job/\(name)/Plan.m4a", "Job/\(name)/Plan.md"])

        try appState.deleteFolder(#require(appState.folders.first))
        #expect(files() == ["\(name)/Plan.m4a", "\(name)/Plan.md"])
    }

    // MARK: - Settings, import and recovery

    @Test func aNewNotesFolderReceivesEveryNoteWithItsAudio() async throws {
        let id = try await noteWithAudioCopy("Memo")
        let moved = temp.url.appendingPathComponent("Moved")

        appState.notesPath = moved.path

        await eventually { self.audioCopyExists(id) }
        let name = "Memo \(id.uuidString.prefix(8))"
        #expect(files(in: moved) == ["\(name)/Memo.m4a", "\(name)/Memo.md"])
        #expect(files() == ["\(name)/Memo.m4a", "\(name)/Memo.md"], "the old folder's files stay where they are")
    }

    @Test func anImportedFileGetsItsAudioCopyOnceConverted() async throws {
        let source = temp.url.appendingPathComponent("Call.wav")
        try AudioFixtures.writeTone(to: source, settings: AudioFixtures.pcmSettings(sampleRate: 44100, channels: 2), amplitudes: [0.5, 0.5])

        appState.importAudio([source])

        let id = try #require(appState.selectedTranscriptionId)
        await eventually { self.audioCopyExists(id) }
        #expect(try String(contentsOf: appState.markdownURL(of: note(id)), encoding: .utf8).contains(#"audio: "Call.m4a""#))
    }

    @Test func aRecoveredRecordingGetsItsAudioCopy() async throws {
        try FileManager.default.createDirectory(at: appState.db.audioDirectory, withIntermediateDirectories: true)
        try AudioFixtures.writeInterruptedRecording(to: appState.db.audioDirectory.appendingPathComponent("crashed.wav"), seconds: 2)

        appState.recoverInterruptedRecordings()

        let id = try #require(appState.transcriptions.first?.id)
        await eventually { self.audioCopyExists(id) }
    }

    // MARK: - Launch and quit

    /// A quit mid-encode leaves at most a temporary file outside the notes folder; the next launch encodes again.
    @Test func aQuitMidEncodeLeavesNoCopyUnderAFinalNameAndTheNextLaunchFinishesIt() async throws {
        let outputs = OSAllocatedUnfairLock(initialState: [URL]())
        let interrupted = NotesFolder(baseURL: notesDir) { _, output in
            try Data(repeating: 0, count: 1000).write(to: output)
            outputs.withLock { $0.append(output) }
            throw CocoaError(.fileWriteUnknown)
        }
        let first = try Self.makeAppState(in: temp, notesFolder: interrupted, workers: workers)
        let wav = try recording()
        let id = try #require(first.createTranscription(
            title: "Memo", content: "x", folderId: nil, duration: 1, audioFilename: wav.lastPathComponent
        ))
        await eventually { outputs.withLock { !$0.isEmpty } }

        let output = try #require(outputs.withLock { $0.first })
        #expect(!output.path.hasPrefix(notesDir.path))
        #expect(files().allSatisfy { !$0.hasSuffix(".m4a") })

        let relaunched = try Self.makeAppState(in: temp, notesFolder: NotesFolder(baseURL: notesDir), workers: workers)
        relaunched.prepareNotesFolder()
        let note = try #require(relaunched.transcriptions.first { $0.id == id })
        await eventually { FileManager.default.fileExists(atPath: relaunched.notesFolder.audioURL(for: note, folderName: nil).path) }
    }

    @Test func launchEncodesOnlyTheCopiesThatAreMissing() async throws {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let counting = NotesFolder(baseURL: notesDir) { wav, output in
            calls.withLock { $0 += 1 }
            try AudioCompressor.compress(wav, to: output)
        }
        let state = try Self.makeAppState(in: temp, notesFolder: counting, workers: workers)
        let first = try #require(state.createTranscription(
            title: "First", content: "x", folderId: nil, duration: 1, audioFilename: recording().lastPathComponent
        ))
        let firstCopy = try state.notesFolder.audioURL(for: #require(state.transcriptions.first { $0.id == first }), folderName: nil)
        await eventually { FileManager.default.fileExists(atPath: firstCopy.path) }
        let second = try #require(state.createTranscription(
            title: "Second", content: "x", folderId: nil, duration: 1, audioFilename: nil
        ))
        try state.db.updateTranscription(Transcription(
            id: second, title: "Second", content: "x", folderId: nil, isFavorite: false, duration: 1,
            audioFilename: recording().lastPathComponent, createdAt: Date(), updatedAt: Date(), tags: []
        ))
        state.reload()

        state.prepareNotesFolder()

        let secondCopy = try state.notesFolder.audioURL(for: #require(state.transcriptions.first { $0.id == second }), folderName: nil)
        await eventually { FileManager.default.fileExists(atPath: secondCopy.path) }
        #expect(calls.withLock { $0 } == 2, "the first note's copy existed, so only the second was encoded")
    }

    @Test func launchMovesAVersion2FolderToOneFolderPerNoteWithAudio() async throws {
        let wav = try recording()
        let id = UUID()
        try appState.db.insertTranscription(Transcription(
            id: id, title: "Old memo", content: "x", folderId: nil, isFavorite: false, duration: 1,
            audioFilename: wav.lastPathComponent, createdAt: Date(), updatedAt: Date(), tags: []
        ))
        appState.reload()
        try "2\n".write(to: notesDir.appendingPathComponent(".whisper-notes-export"), atomically: true, encoding: .utf8)
        try "old".write(to: notesDir.appendingPathComponent("Old memo \(id.uuidString.prefix(8)).md"), atomically: true, encoding: .utf8)

        appState.prepareNotesFolder()

        await eventually { self.audioCopyExists(id) }
        let name = "Old memo \(id.uuidString.prefix(8))"
        #expect(files() == ["\(name)/Old memo.m4a", "\(name)/Old memo.md"])
    }

    // MARK: - Show in Finder

    @Test func showInFinderWritesADeletedNoteFolderAgain() async throws {
        let id = try await noteWithAudioCopy("Memo")
        let folder = try appState.notesFolder.noteFolderURL(for: note(id), folderName: nil)
        try FileManager.default.removeItem(at: folder)

        #expect(appState.noteFolders([id]) == [folder])

        #expect(try FileManager.default.fileExists(atPath: appState.markdownURL(of: note(id)).path))
        await eventually { self.audioCopyExists(id) }
    }

    @Test func showInFinderSavesAPendingTitleEditFirst() throws {
        let id = try #require(appState.createTranscription(title: "Draft", content: "x", folderId: nil, duration: 0, audioFilename: nil))
        appState.selectedTranscriptionId = id
        appState.draftTitle = "Final"

        let folders = appState.noteFolders([id])

        #expect(folders.map(\.lastPathComponent) == ["Final \(id.uuidString.prefix(8))"])
        #expect(files() == ["Final \(id.uuidString.prefix(8))/Final.md"])
    }
}
