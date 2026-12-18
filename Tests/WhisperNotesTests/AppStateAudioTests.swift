import Foundation
import Testing
@testable import WhisperNotesLib

/// Audio that reaches notes outside the recording sheet: playback, imported files and recovered recordings.
@MainActor
final class AppStateAudioTests {
    let temp: TemporaryDirectory
    let workers = FakeWorkers()
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        appState = try AppStateTranscriptionTests.makeAppState(in: temp, workers: workers, stamp: .matching)
    }

    private func note(_ id: UUID?) -> Transcription? {
        appState.transcriptions.first { $0.id == id }
    }

    // MARK: - Playback

    @Test func aNoteWithAudioPlaysItsFileFromTheAudioFolder() throws {
        let id = try #require(appState.createTranscription(
            title: "A", content: "", folderId: nil, duration: 1, audioFilename: "take.wav"
        ))
        let typed = try #require(appState.createTranscription(
            title: "B", content: "typed", folderId: nil, duration: 0, audioFilename: nil
        ))

        #expect(try appState.audioURL(for: #require(note(id))) == appState.db.audioDirectory.appendingPathComponent("take.wav"))
        #expect(try appState.audioURL(for: #require(note(typed))) == nil)
    }

    // MARK: - Import

    private var storedAudio: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: appState.db.audioDirectory.path)) ?? []
    }

    private func writeTone(_ name: String) throws -> URL {
        let url = temp.url.appendingPathComponent(name)
        try AudioFixtures.writeTone(
            to: url, settings: AudioFixtures.pcmSettings(sampleRate: 44100, channels: 2), amplitudes: [0.5, 0.5]
        )
        return url
    }

    @Test func anImportedFileBecomesANoteAtOnceAndIsTranscribed() async throws {
        let source = try writeTone("Team call.wav")

        appState.importAudio([source])

        let id = try #require(appState.selectedTranscriptionId)
        #expect(note(id)?.title == "Team call")
        #expect(note(id)?.content == "")
        #expect(appState.transcriptionStates[id] == .importing)
        #expect(appState.isAwaitingText(id))
        await eventually { appState.transcriptionStates[id] == nil }

        let saved = try #require(note(id))
        let stored = try #require(appState.audioURL(for: saved))
        #expect(saved.content == "text of \(stored.path)")
        #expect(abs(saved.duration - 2) < 0.01)
        #expect(try AudioFixtures.analyze(stored).sampleRate == 16000)
        #expect(FileManager.default.fileExists(atPath: source.path))
        #expect(workers.requests.map(\.language) == ["it"])
    }

    @Test func anImportGoesIntoTheSelectedFolder() async throws {
        let folder = appState.createFolder(name: "Calls")
        appState.sidebarSelection = .folder(folder.id)
        try appState.importAudio([writeTone("a.wav")])
        appState.sidebarSelection = .folder(SidebarSelection.uncategorizedFolderID)
        try appState.importAudio([writeTone("b.wav")])
        await eventually { appState.transcriptionStates.isEmpty }

        #expect(appState.transcriptions.first { $0.title == "a" }?.folderId == folder.id)
        #expect(appState.transcriptions.first { $0.title == "b" }?.folderId == nil)
    }

    @Test func aFailedImportLeavesNoNoteAndNoFile() async throws {
        let source = temp.url.appendingPathComponent("broken.m4a")
        try Data("not audio".utf8).write(to: source)

        appState.importAudio([source])
        #expect(appState.transcriptions.count == 1)
        await eventually { appState.transcriptionStates.isEmpty }

        #expect(appState.transcriptions.isEmpty)
        #expect(storedAudio.isEmpty)
        #expect(appState.errorMessage?.contains("broken.m4a") == true)
        #expect(appState.errorMessage?.contains(AudioImportError.unreadable.localizedDescription) == true)
    }

    @Test func aNoteDeletedDuringItsImportLeavesNoFile() async throws {
        try appState.importAudio([writeTone("a.wav")])
        let id = try #require(appState.selectedTranscriptionId)

        try appState.deleteTranscription(#require(note(id)))
        await eventually { appState.transcriptionStates.isEmpty }

        #expect(storedAudio.isEmpty)
        #expect(workers.requests.isEmpty)
    }

    // MARK: - Recovery

    @Test func anInterruptedRecordingBecomesANoteAndIsTranscribed() async throws {
        let folder = appState.db.audioDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try AudioFixtures.writeInterruptedRecording(to: folder.appendingPathComponent("crashed.wav"), seconds: 3)
        try AudioFixtures.writeInterruptedRecording(to: folder.appendingPathComponent("empty.wav"), seconds: 0)
        try AudioFixtures.writeInterruptedRecording(to: folder.appendingPathComponent("kept.wav"), seconds: 1)
        appState.createTranscription(title: "Kept", content: "text", folderId: nil, duration: 1, audioFilename: "kept.wav")

        appState.recoverInterruptedRecordings()
        await eventually { appState.transcriptionStates.isEmpty }

        let recovered = try #require(appState.transcriptions.first { $0.audioFilename == "crashed.wav" })
        #expect(recovered.title.hasPrefix("Recovered recording "))
        #expect(recovered.duration == 3)
        #expect(recovered.content == "text of \(folder.appendingPathComponent("crashed.wav").path)")
        #expect(appState.transcriptions.count == 2)
        #expect(Set(storedAudio) == ["crashed.wav", "empty.wav", "kept.wav"])
    }

    @Test func onlyAudioAndMovieFilesAreDropped() throws {
        let tone = try writeTone("a.wav")
        let text = temp.url.appendingPathComponent("notes.txt")
        try Data("x".utf8).write(to: text)
        let folder = temp.url.appendingPathComponent("folder.wav", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        #expect(AppState.audioFiles(in: [tone, text, folder, AudioFixtures.mp3Tone]) == [tone, AudioFixtures.mp3Tone])
    }
}
