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

    @Test func progressDrivesTimeLevelAndQuietHint() {
        let recorder = AudioRecorder()

        recorder.show(CaptureProgress(duration: 12.3, level: 0.6, quietDuration: 0))
        #expect(recorder.elapsedTime == 12.3)
        #expect(recorder.level == 0.6)
        #expect(!recorder.isQuiet)

        recorder.show(CaptureProgress(duration: 15.3, level: 0.05, quietDuration: 2.9))
        #expect(!recorder.isQuiet)

        recorder.show(CaptureProgress(duration: 15.4, level: 0.05, quietDuration: 3))
        #expect(recorder.isQuiet)
    }

    @Test func defaultsToTheTemporaryDirectory() {
        let url = AudioRecorder().makeRecordingURL()
        #expect(url.deletingLastPathComponent().standardizedFileURL == FileManager.default.temporaryDirectory.standardizedFileURL)
    }
}
