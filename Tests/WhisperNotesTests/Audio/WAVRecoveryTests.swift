import AVFoundation
import Foundation
import Testing
@testable import WhisperNotesLib

final class WAVRecoveryTests {
    let temp: TemporaryDirectory
    let url: URL

    init() throws {
        temp = try TemporaryDirectory()
        url = temp.url.appendingPathComponent("take.wav")
    }

    @Test func anInterruptedRecordingGetsItsSamplesBack() throws {
        try AudioFixtures.writeInterruptedRecording(to: url, seconds: 3)
        #expect(try AVAudioFile(forReading: url).length == 0)

        let duration = try WAVRecovery.repair(url)

        #expect(duration == 3)
        let analysis = try AudioFixtures.analyze(url)
        #expect(analysis.duration == 3)
        #expect(abs(analysis.frequency - 440) < 5)
    }

    @Test func aClosedRecordingIsLeftAsItWas() throws {
        try AudioFixtures.writeTone(to: url, settings: AudioFixtures.pcmSettings(sampleRate: 16000, channels: 1), amplitudes: [0.5])
        let before = try Data(contentsOf: url)

        #expect(try WAVRecovery.repair(url) == 2)
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func aFileWithoutAudioIsSkippedUntouched() throws {
        try AudioFixtures.writeInterruptedRecording(to: url, seconds: 0)
        let header = try Data(contentsOf: url)

        #expect(try WAVRecovery.repair(url) == nil)
        #expect(try Data(contentsOf: url) == header)
    }

    @Test func otherFormatsAreSkippedUntouched() throws {
        try AudioFixtures.writeTone(to: url, settings: AudioFixtures.pcmSettings(sampleRate: 44100, channels: 2), amplitudes: [0.5, 0.5])
        let stereo = try Data(contentsOf: url)
        let text = temp.url.appendingPathComponent("notes.wav")
        try Data("not a wave file".utf8).write(to: text)

        #expect(try WAVRecovery.repair(url) == nil)
        #expect(try WAVRecovery.repair(text) == nil)
        #expect(try Data(contentsOf: url) == stereo)
    }
}
