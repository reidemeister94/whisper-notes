import AVFoundation
import Foundation

public struct CohereRecordingSmokeTestResult {
    public let markdownURL: URL
    public let transcription: String
}

enum CohereRecordingSmokeTestError: LocalizedError {
    case microphonePermissionDenied
    case recordingDidNotStart
    case recordedAudioMissing
    case transcriptionTimedOut
    case transcriptionFailed(String)
    case markdownMissing
    case phraseNotTranscribed(String)

    var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            "Microphone permission denied for WhisperNotes."
        case .recordingDidNotStart:
            "Recording did not start."
        case .recordedAudioMissing:
            "Recording stopped without producing an audio file."
        case .transcriptionTimedOut:
            "Cohere transcription did not finish before the smoke-test timeout."
        case let .transcriptionFailed(message):
            "Cohere transcription failed: \(message)"
        case .markdownMissing:
            "No Markdown file was created for the smoke-test recording."
        case let .phraseNotTranscribed(text):
            "The transcription does not contain the spoken phrase. Is the microphone hearing the speakers? Got: \(text)"
        }
    }
}

@MainActor
public enum CohereRecordingSmokeTest {
    /// A throwaway database, audio folder, notes folder and worker log, with settings kept in memory:
    /// the smoke test once wrote its notes into the owner's database and replaced the owner's notes folder.
    public static func makeIsolatedAppState(
        root: URL = FileManager.default.temporaryDirectory.appendingPathComponent("whisper-notes-smoke-\(UUID().uuidString)")
    ) -> AppState {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var backend = CohereBackend.live()
        backend.workerLogURL = root.appendingPathComponent("worker.log")
        return AppState(
            db: Database(path: root.appendingPathComponent("whisper-notes.db").path),
            notesFolder: NotesFolder(baseURL: root.appendingPathComponent("Notes", isDirectory: true)),
            backend: backend
        )
    }

    /// Records the spoken phrase through the real recorder, worker and Markdown export of `appState`,
    /// which must come from `makeIsolatedAppState`.
    public static func run(appState: AppState) async throws -> CohereRecordingSmokeTestResult {
        printStage("configure")
        let env = ProcessInfo.processInfo.environment
        let phrase = env["WHISPER_NOTES_SMOKE_TEST_PHRASE"]
            ?? "Questa e' una prova di registrazione con il motore Cohere in WhisperNotes."
        let title = env["WHISPER_NOTES_SMOKE_TEST_TITLE"] ?? "Cohere Recording Smoke Test"
        print("SMOKE_TEST_DATA \(appState.db.audioDirectory.deletingLastPathComponent().path)")
        appState.recordingSheetOpened()

        let recording = try await record(phrase, voice: env["WHISPER_NOTES_SMOKE_TEST_VOICE"], into: appState.db.audioDirectory)

        printStage("transcribing")
        appState.saveRecording(recording, title: title, folderId: nil, language: "it")
        guard let noteId = appState.selectedTranscriptionId else {
            throw CohereRecordingSmokeTestError.transcriptionFailed(appState.errorMessage ?? "The note was not created.")
        }
        try await waitForTranscript(appState: appState, noteId: noteId)

        printStage("markdown_created")
        guard let markdownURL = newestFile(in: markdownFiles(in: URL(fileURLWithPath: appState.notesPath))) else {
            throw CohereRecordingSmokeTestError.markdownMissing
        }
        let transcription = try extractTranscription(from: markdownURL)
        guard Self.transcription(transcription, matches: phrase) else {
            throw CohereRecordingSmokeTestError.phraseNotTranscribed(transcription)
        }
        return CohereRecordingSmokeTestResult(markdownURL: markdownURL, transcription: transcription)
    }

    /// True when at least half of the phrase's longer words appear in the transcription.
    /// Cohere can invent fluent text from a silent recording, so "not empty" proves nothing.
    nonisolated static func transcription(_ text: String, matches phrase: String) -> Bool {
        let heard = Set(words(in: text))
        let expected = words(in: phrase).filter { $0.count >= 5 }
        guard !expected.isEmpty else { return false }
        let found = expected.filter { heard.contains($0) }.count
        return found * 2 >= expected.count
    }

    private nonisolated static func words(in text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func record(_ phrase: String, voice: String?, into directory: URL) async throws -> Recording {
        printStage("recording_start")
        let recorder = AudioRecorder(directory: directory)
        recorder.startRecording()
        try await sleep(seconds: 1.0)

        if recorder.permissionDenied {
            throw CohereRecordingSmokeTestError.microphonePermissionDenied
        }
        guard recorder.isRecording else {
            throw CohereRecordingSmokeTestError.recordingDidNotStart
        }

        printStage("speaking")
        try await speak(phrase, voice: voice)
        try await sleep(seconds: 1.0)

        printStage("recording_stop")
        guard let recording = recorder.stopRecording() else {
            throw CohereRecordingSmokeTestError.recordedAudioMissing
        }
        return recording
    }

    private static func speak(_ phrase: String, voice: String?) async throws {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                if let voice, !voice.isEmpty {
                    process.arguments = ["-v", voice, phrase]
                } else {
                    process.arguments = [phrase]
                }
                do {
                    try process.run()
                    process.waitUntilExit()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func waitForTranscript(appState: AppState, noteId: UUID) async throws {
        let timeout = Date().addingTimeInterval(180)
        while Date() < timeout {
            switch appState.transcriptionStates[noteId] {
            case nil:
                return
            case let .failed(message):
                throw CohereRecordingSmokeTestError.transcriptionFailed(message)
            case .importing, .transcribing:
                try await sleep(seconds: 0.5)
            }
        }
        throw CohereRecordingSmokeTestError.transcriptionTimedOut
    }

    private static func markdownFiles(in directory: URL) -> Set<URL> {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var files = Set<URL>()
        for case let fileURL as URL in enumerator where fileURL.pathExtension == "md" {
            files.insert(fileURL)
        }
        return files
    }

    private static func newestFile(in files: Set<URL>) -> URL? {
        files.max { lhs, rhs in
            modificationDate(lhs) < modificationDate(rhs)
        }
    }

    private static func modificationDate(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            ?? .distantPast
    }

    private static func extractTranscription(from markdownURL: URL) throws -> String {
        let raw = try String(contentsOf: markdownURL, encoding: .utf8)
        let parts = raw.components(separatedBy: "---")
        if parts.count >= 3 {
            return parts.dropFirst(2).joined(separator: "---")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func sleep(seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private static func printStage(_ stage: String) {
        print("SMOKE_TEST_STAGE \(stage)")
        fflush(stdout)
    }
}
