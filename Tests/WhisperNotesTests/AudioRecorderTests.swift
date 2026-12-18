import Foundation
import Testing
@testable import WhisperNotesLib

/// Only microphone-free behaviour: starting the engine would need microphone permission.
@MainActor
struct AudioRecorderTests {
    @Test func eachRecordingGetsItsOwnWavFileInTheGivenDirectory() {
        let directory = URL(fileURLWithPath: "/tmp/recordings", isDirectory: true)
        let recorder = AudioRecorder(directory: directory)

        let first = recorder.makeRecordingURL()
        let second = recorder.makeRecordingURL()

        #expect(first != second)
        #expect(first.deletingLastPathComponent().path == directory.path)
        #expect(first.pathExtension == "wav")
    }

    @Test func defaultsToTheTemporaryDirectory() {
        let url = AudioRecorder().makeRecordingURL()
        #expect(url.deletingLastPathComponent().standardizedFileURL == FileManager.default.temporaryDirectory.standardizedFileURL)
    }
}
