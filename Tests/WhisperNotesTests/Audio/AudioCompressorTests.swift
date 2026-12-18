import AVFoundation
import Foundation
import Testing
@testable import WhisperNotesLib

/// The compressed copy of a recording that the notes folder holds.
final class AudioCompressorTests {
    let temp: TemporaryDirectory

    init() throws {
        temp = try TemporaryDirectory()
    }

    /// A recording as the app stores it: 16 kHz mono 16-bit WAV, here 3.3 s, which is no whole number of AAC frames.
    private func recording(seconds: Double = 3.3) throws -> URL {
        let url = temp.url.appendingPathComponent("take.wav")
        try AudioFixtures.writeTone(
            to: url, settings: AudioFixtures.pcmSettings(sampleRate: 16000, channels: 1), seconds: seconds, amplitudes: [0.5]
        )
        return url
    }

    @Test func theCopyIsMonoAACWithTheLengthOfTheRecording() async throws {
        let wav = try recording()
        let copy = temp.url.appendingPathComponent("take.m4a")

        try AudioCompressor.compress(wav, to: copy)

        let file = try AVAudioFile(forReading: copy)
        #expect(file.fileFormat.channelCount == 1)
        #expect(file.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC)
        let original = try AVAudioFile(forReading: wav)
        let oneFrame = 1024.0 / 16000
        #expect(abs(Double(file.length) / file.fileFormat.sampleRate - 3.3) <= oneFrame)
        #expect(abs(Double(original.length) / 16000 - 3.3) < 0.001)
        let duration = try await AVURLAsset(url: copy).load(.duration).seconds
        #expect(abs(duration - 3.3) <= oneFrame)
        let decoded = try AudioFixtures.analyze(copy)
        #expect(abs(decoded.frequency - 440) < 5)
    }

    @Test func theCopyIsAboutThirtyTwoKilobitsPerSecond() throws {
        let wav = try recording(seconds: 20)
        let copy = temp.url.appendingPathComponent("take.m4a")

        try AudioCompressor.compress(wav, to: copy)

        let bytes = try #require(try FileManager.default.attributesOfItem(atPath: copy.path)[.size] as? Int)
        let expected = 20 * AudioCompressor.bitRate / 8
        #expect(bytes < expected * 3 / 2)
        #expect(bytes < 641_000 / 4, "at most a quarter of the 640 KB WAV")
    }

    @Test func aFileThatIsNotAudioThrowsAndLeavesNoCopy() throws {
        let wav = temp.url.appendingPathComponent("broken.wav")
        try Data("RIFF".utf8).write(to: wav)
        let copy = temp.url.appendingPathComponent("broken.m4a")

        #expect(throws: (any Error).self) { try AudioCompressor.compress(wav, to: copy) }
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }
}
