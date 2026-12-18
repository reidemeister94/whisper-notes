import AVFoundation
import Foundation
import Testing
@testable import WhisperNotesLib

/// What the live-preview segmentation adds to the tap thread, per minute of 48 kHz microphone input.
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
struct RecordingBenchmarks {
    @Test func segmentFanOut() throws {
        let temp = try TemporaryDirectory()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let buffers = try Self.speechLikeBuffers(format: format, seconds: 60)
        let rows = try [
            Benchmark.measure("RecordingWriter, 60 s, file only", runs: 5) {
                try Self.record(buffers, format: format, in: temp, onSegment: nil)
            },
            Benchmark.measure("RecordingWriter, 60 s, file + segment fan-out", runs: 5) {
                try Self.record(buffers, format: format, in: temp) { _ in }
            },
        ]
        Benchmark.report("Recording tap work per minute of audio", rows)
    }

    private static func record(
        _ buffers: [AVAudioPCMBuffer], format: AVAudioFormat, in temp: TemporaryDirectory, onSegment: (@Sendable ([Float]) -> Void)?
    ) throws {
        let url = temp.url.appendingPathComponent("\(UUID().uuidString).wav")
        let writer = try RecordingWriter(url: url, inputFormat: format, onSegment: onSegment)
        for buffer in buffers {
            _ = try writer.append(buffer)
        }
        _ = writer.finish()
        try FileManager.default.removeItem(at: url)
    }

    /// 4096-frame tap buffers of a tone that pauses 2 s in every 6, so segments close as in speech.
    private static func speechLikeBuffers(format: AVAudioFormat, seconds: Int) throws -> [AVAudioPCMBuffer] {
        let total = seconds * Int(format.sampleRate)
        return try stride(from: 0, to: total, by: 4096).map { start in
            let count = min(4096, total - start)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
            buffer.frameLength = AVAudioFrameCount(count)
            for i in 0 ..< count {
                let frame = start + i
                let gate: Float = frame / Int(format.sampleRate) % 6 >= 4 ? 0 : 1
                buffer.floatChannelData![0][i] = gate * Float(0.2 * sin(2 * .pi * 220 * Double(frame) / format.sampleRate))
            }
            return buffer
        }
    }
}
