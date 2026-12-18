@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import WhisperNotesLib

struct RecordingWriterTests {
    private static let frequency = 440.0
    private static let amplitude: Float = 0.5

    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RecordingWriterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: - Conversion

    @Test(arguments: [(44100.0, 1), (48000.0, 1), (44100.0, 2), (48000.0, 2)] as [(Double, AVAudioChannelCount)])
    func convertsSineToSixteenKilohertzMonoWithoutLosingSamples(sampleRate: Double, channels: AVAudioChannelCount) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels))
        let writer = try RecordingWriter(url: newURL(), inputFormat: format)

        try appendSine(to: writer, format: format, from: 0, seconds: 2)
        let duration = writer.finish()

        let samples = try readSamples(writer.url)
        #expect(abs(samples.count - 32000) <= 2)
        #expect(duration == Double(samples.count) / 16000)
        #expect(maxSineError(samples, excluding: []) < 0.02)
    }

    @Test func switchingInputSampleRateMidFileKeepsTheSignalContinuous() throws {
        let first = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let second = try #require(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let writer = try RecordingWriter(url: newURL(), inputFormat: first)

        try appendSine(to: writer, format: first, from: 0, seconds: 1)
        try writer.switchInput(to: second)
        try appendSine(to: writer, format: second, from: 1, seconds: 1)
        _ = writer.finish()

        let samples = try readSamples(writer.url)
        #expect(abs(samples.count - 32000) <= 4)
        // Each converter assumes silence beyond its own segment, so only the junction itself may deviate.
        #expect(maxSineError(samples, excluding: [15936 ..< 16064]) < 0.02)
    }

    @Test func writesSixteenBitMonoWav() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let writer = try RecordingWriter(url: newURL(), inputFormat: format)
        try appendSine(to: writer, format: format, from: 0, seconds: 0.5)
        _ = writer.finish()

        let settings = try AVAudioFile(forReading: writer.url).fileFormat.settings
        #expect(settings[AVSampleRateKey] as? Double == 16000)
        #expect(settings[AVNumberOfChannelsKey] as? Int == 1)
        #expect(settings[AVLinearPCMBitDepthKey] as? Int == 16)
        #expect(settings[AVLinearPCMIsFloatKey] as? Bool == false)
    }

    @Test func theSegmentFanOutGetsTheSamplesOfTheFileAndTheFileLosesNone() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let collected = SegmentCollector()
        let writer = try RecordingWriter(url: newURL(), inputFormat: format, onSegment: collected.add)

        // Steady sound is cut once it reaches the maximum segment length.
        try appendSine(to: writer, format: format, from: 0, seconds: 14)
        _ = writer.finish()

        let samples = try readSamples(writer.url)
        #expect(abs(samples.count - 14 * 16000) <= 2)
        #expect(maxSineError(samples, excluding: []) < 0.02)
        let segment = try #require(collected.segments.first)
        #expect(collected.segments.count == 1)
        #expect(segment.count >= Int(SpeechSegmenter.maxSegment / 2 * 16000))
        // The file holds the same samples rounded to 16 bits.
        #expect(zip(segment, samples).allSatisfy { abs($0 - $1) <= 1.0 / 32768 })
    }

    // MARK: - Progress

    @Test func reportsDurationAndLevelAboutTenTimesPerSecondOfAudio() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let writer = try RecordingWriter(url: newURL(), inputFormat: format)

        let reports = try appendSine(to: writer, format: format, from: 0, seconds: 1, chunk: 480)

        #expect((9 ... 10).contains(reports.count))
        let last = try #require(reports.last)
        #expect(abs(last.duration - 1) < 0.11)
        // RMS of a 0.5 sine is -9 dBFS, which maps to (60 - 9) / 60 on the -60...0 dBFS scale.
        #expect(abs(last.level - 0.85) < 0.02)
        #expect(last.quietDuration == 0)
    }

    @Test func silenceAccumulatesQuietDurationUntilSoundReturns() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        let writer = try RecordingWriter(url: newURL(), inputFormat: format)

        let silent = try appendSine(to: writer, format: format, from: 0, seconds: 5, amplitude: 0)
        let quiet = try #require(silent.last)
        #expect(quiet.level == 0)
        #expect(quiet.quietDuration > 4.5)

        let loud = try appendSine(to: writer, format: format, from: 5, seconds: 0.5)
        #expect(try #require(loud.last).quietDuration == 0)
    }

    @Test func finishReturnsTheDurationOfTheAudioInTheFile() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let writer = try RecordingWriter(url: newURL(), inputFormat: format)
        try appendSine(to: writer, format: format, from: 0, seconds: 1.5)

        let duration = writer.finish()

        #expect(try duration == Double(readSamples(writer.url).count) / 16000)
        #expect(abs(duration - 1.5) < 0.001)
    }

    // MARK: - Lifecycle

    @Test func appendAfterFinishIsIgnored() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let writer = try RecordingWriter(url: newURL(), inputFormat: format)
        try appendSine(to: writer, format: format, from: 0, seconds: 1)
        let duration = writer.finish()

        try appendSine(to: writer, format: format, from: 1, seconds: 1)

        #expect(writer.finish() == duration)
        #expect(try readSamples(writer.url).count == Int(duration * 16000))
    }

    @Test func unwritableLocationThrows() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let url = directory.appendingPathComponent("missing/recording.wav")
        #expect(throws: (any Error).self) { try RecordingWriter(url: url, inputFormat: format) }
    }

    @Test func inputWithoutChannelsIsRejected() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 0, channels: 1))
        #expect(throws: RecordingError.noInputDevice) { try RecordingWriter(url: newURL(), inputFormat: format) }
    }

    // MARK: - Helpers

    private func newURL() -> URL {
        directory.appendingPathComponent("\(UUID().uuidString).wav")
    }

    /// Feeds a sine that is continuous in time from `start`, in tap-sized chunks, and returns the progress reports.
    @discardableResult
    private func appendSine(
        to writer: RecordingWriter,
        format: AVAudioFormat,
        from start: Double,
        seconds: Double,
        amplitude: Float = amplitude,
        chunk: Int = 4096
    ) throws -> [CaptureProgress] {
        var reports: [CaptureProgress] = []
        let total = Int(seconds * format.sampleRate)
        let firstFrame = Int(start * format.sampleRate)
        var offset = 0
        while offset < total {
            let count = min(chunk, total - offset)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
            buffer.frameLength = AVAudioFrameCount(count)
            for channel in 0 ..< Int(format.channelCount) {
                let data = try #require(buffer.floatChannelData?[channel])
                for i in 0 ..< count {
                    let time = Double(firstFrame + offset + i) / format.sampleRate
                    data[i] = amplitude * Float(sin(2 * .pi * Self.frequency * time))
                }
            }
            if let report = try writer.append(buffer) {
                reports.append(report)
            }
            offset += count
        }
        return reports
    }

    private func readSamples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let data = try #require(buffer.floatChannelData?[0])
        return Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
    }

    /// Largest deviation from the ideal 16 kHz sine; a dropped or repeated sample shifts the phase and fails it.
    private func maxSineError(_ samples: [Float], excluding gaps: [Range<Int>]) -> Float {
        let edge = 64
        var worst: Float = 0
        for i in edge ..< samples.count - edge where !gaps.contains(where: { $0.contains(i) }) {
            let expected = Self.amplitude * Float(sin(2 * .pi * Self.frequency * Double(i) / 16000))
            worst = max(worst, abs(samples[i] - expected))
        }
        return worst
    }
}

/// Collects segments on the appending thread; the writer calls it under its own lock.
private final class SegmentCollector: @unchecked Sendable {
    private(set) var segments: [[Float]] = []

    func add(_ segment: [Float]) {
        segments.append(segment)
    }
}
