import AVFoundation
import Foundation
import Testing
@testable import WhisperNotesLib

/// Pause detection on 16 kHz samples, with synthetic voice-level bursts and `say` speech.
struct SpeechSegmenterTests {
    private static let rate = 16000
    private static let frame = 4000

    // MARK: - Pauses

    @Test func aLongPauseClosesTheSegmentAndSilenceBetweenSegmentsIsDropped() {
        var segmenter = SpeechSegmenter()
        let input = silence(2) + voice(3) + silence(3) + voice(2) + silence(3)

        let segments = segmenter.append(input)

        #expect(segments.count == 2)
        // One quiet frame of lead-in and one of tail around each burst.
        #expect(segments.map(\.count) == [3 * Self.rate + 2 * Self.frame, 2 * Self.rate + 2 * Self.frame])
        #expect(segments[0] == Array(input[(2 * Self.rate - Self.frame) ..< (5 * Self.rate + Self.frame)]))
    }

    @Test func aPauseShorterThanTheClosingSilenceKeepsOneSegment() {
        var segmenter = SpeechSegmenter()
        let pause = SpeechSegmenter.closingSilence - 0.5

        let segments = segmenter.append(voice(2) + silence(pause) + voice(2) + silence(3))

        #expect(segments.count == 1)
    }

    @Test func nothingIsEmittedUntilThePauseIsLongEnough() {
        var segmenter = SpeechSegmenter()
        #expect(segmenter.append(voice(3) + silence(SpeechSegmenter.closingSilence - 0.25)).isEmpty)
        #expect(segmenter.append(silence(0.25)).count == 1)
    }

    @Test func speechShorterThanTheMinimumIsIgnored() {
        var segmenter = SpeechSegmenter()

        let segments = segmenter.append(silence(1) + voice(1) + silence(3) + voice(1.5) + silence(3))

        #expect(segments.map(\.count) == [Int(1.5 * Double(Self.rate)) + 2 * Self.frame])
    }

    @Test func chunkSizeDoesNotChangeTheSegments() {
        let input = silence(1) + voice(3) + silence(3) + voice(2) + silence(3)
        var whole = SpeechSegmenter()
        var chunked = SpeechSegmenter()

        let expected = whole.append(input)
        var segments: [[Float]] = []
        for start in stride(from: 0, to: input.count, by: 1365) {
            segments += chunked.append(Array(input[start ..< min(start + 1365, input.count)]))
        }

        #expect(segments == expected)
    }

    // MARK: - Long speech

    @Test func longSpeechIsCutAtTheQuietestRecentFrameWithoutLosingSamples() {
        var segmenter = SpeechSegmenter()
        // A short dip at 8 s, too short to close the segment, is where the 12 s cut belongs.
        let input = voice(8) + silence(0.25) + voice(6) + silence(3)

        let segments = segmenter.append(input)

        #expect(segments.count == 2)
        #expect(segments[0].count == 8 * Self.rate + Self.frame)
        #expect(Array(segments.joined()) == Array(input[0 ..< 14 * Self.rate + 2 * Self.frame]))
    }

    @Test func aSegmentNeverExceedsTheMaximum() {
        var segmenter = SpeechSegmenter()

        let segments = segmenter.append(voice(80))

        #expect(segments.count >= 3)
        #expect(segments.allSatisfy { $0.count <= Int(SpeechSegmenter.maxSegment) * Self.rate })
    }

    // MARK: - Noise floor

    @Test func aRoomLouderThanTheThresholdStillGetsEverySampleInLongCuts() {
        var segmenter = SpeechSegmenter()
        let input = mix(voice(3) + silence(3) + voice(2) + silence(50), noise: 0.03)

        let joined = Array(segmenter.append(input).joined())

        // The noise reads as speech, so only the length cuts close segments, and they lose nothing.
        #expect(joined.count >= input.count - Int(SpeechSegmenter.maxSegment) * Self.rate)
        #expect(joined == Array(input.prefix(joined.count)))
    }

    // MARK: - Real speech

    @Test func spokenSentencesSeparatedByPausesBecomeOneSegmentEach() throws {
        let temp = try TemporaryDirectory()
        let sentence = try say("Questa è una frase della nota, detta con calma e con una virgola.", in: temp)
        var segmenter = SpeechSegmenter()

        let segments = segmenter.append(silence(1) + sentence + silence(3) + sentence + silence(3))

        #expect(segments.count == 2)
        #expect(segments.allSatisfy { abs($0.count - sentence.count) < Self.rate })
    }

    // MARK: - Signals

    /// A 220 Hz tone at 0.2 amplitude: RMS 0.14, about -17 dBFS, a normal speaking level.
    private func voice(_ seconds: Double) -> [Float] {
        (0 ..< Int(seconds * Double(Self.rate))).map { Float(0.2 * sin(2 * .pi * 220 * Double($0) / Double(Self.rate))) }
    }

    private func silence(_ seconds: Double) -> [Float] {
        [Float](repeating: 0, count: Int(seconds * Double(Self.rate)))
    }

    /// Adds deterministic uniform noise of the given RMS.
    private func mix(_ samples: [Float], noise rms: Float) -> [Float] {
        var state: UInt32 = 12345
        return samples.map { sample in
            state = state &* 1_664_525 &+ 1_013_904_223
            let uniform = Float(state) / Float(UInt32.max) * 2 - 1
            return sample + uniform * rms * Float(3).squareRoot()
        }
    }

    private func say(_ phrase: String, in temp: TemporaryDirectory) throws -> [Float] {
        let url = temp.url.appendingPathComponent("\(UUID().uuidString).wav")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-v", "Alice", "--data-format=LEI16@16000", "-o", url.path, phrase]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let data = try #require(buffer.floatChannelData?[0])
        return Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
    }
}

extension SpeechSegmenter {
    mutating func append(_ samples: [Float]) -> [[Float]] {
        samples.withUnsafeBufferPointer { append($0) }
    }
}
