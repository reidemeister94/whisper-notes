import AVFoundation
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

    // MARK: - Microphone prompt

    /// The system prompt, answered by the test. A granted answer to a live recorder would start the real
    /// microphone, so only denials and answers to a dropped recorder are given here.
    final class Prompt {
        var status = AVAuthorizationStatus.notDetermined
        var answers: [@Sendable (Bool) -> Void] = []

        var access: MicrophoneAccess {
            MicrophoneAccess(status: { self.status }, request: { self.answers.append($0) })
        }
    }

    @Test func startsWhileThePromptIsOpenAreIgnored() {
        let prompt = Prompt()
        let recorder = AudioRecorder(access: prompt.access)

        recorder.startRecording()
        recorder.startRecording()

        #expect(recorder.isAwaitingPermission)
        #expect(prompt.answers.count == 1)
        #expect(!recorder.isRecording)
    }

    @Test func aDeniedAnswerEndsTheWaitAndIsShown() async throws {
        let prompt = Prompt()
        let recorder = AudioRecorder(access: prompt.access)
        recorder.startRecording()

        let answer = try #require(prompt.answers.first)
        answer(false)
        await eventually { !recorder.isAwaitingPermission }

        #expect(!recorder.isAwaitingPermission)
        #expect(recorder.permissionDenied)
        #expect(!recorder.isRecording)
    }

    /// Otherwise the answer would start a recorder no view and no capture shows, with no Stop.
    @Test func aRecorderDroppedWhileThePromptIsOpenIsFreedAndNeverStarts() throws {
        let prompt = Prompt()
        var recorder: AudioRecorder? = AudioRecorder(access: prompt.access)
        weak var dropped = recorder
        recorder?.startRecording()

        recorder = nil

        #expect(dropped == nil)
        let answer = try #require(prompt.answers.first)
        answer(true)
    }

    @Test func aStartAfterADenialAsksAgainWithoutTheOldDenial() {
        let prompt = Prompt()
        prompt.status = .denied
        let recorder = AudioRecorder(access: prompt.access)
        recorder.startRecording()
        #expect(recorder.permissionDenied)

        prompt.status = .notDetermined
        recorder.startRecording()

        #expect(!recorder.permissionDenied)
        #expect(recorder.isAwaitingPermission)
    }
}
