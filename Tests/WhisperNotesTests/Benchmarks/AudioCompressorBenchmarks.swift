import AVFoundation
import Foundation
import Testing
@testable import WhisperNotesLib

/// The cost of the compressed copy of a one-hour recording: encode time and file size.
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
struct AudioCompressorBenchmarks {
    @Test func oneHour() throws {
        let temp = try TemporaryDirectory()
        let wav = temp.url.appendingPathComponent("hour.wav")
        try Self.writeNoisyTone(to: wav, seconds: 3600)
        let copy = temp.url.appendingPathComponent("hour.m4a")
        let row = try Benchmark.measure("AudioCompressor, 1 h of 16 kHz WAV", runs: 3) {
            try AudioCompressor.compress(wav, to: copy)
        }
        Benchmark.report("Compressed audio copy", [row])
        let size = { (url: URL) in (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0 }
        print("WAV \(size(wav) / 1_000_000) MB, m4a \(String(format: "%.1f", Double(size(copy)) / 1_000_000)) MB")
    }

    /// A tone under white noise, so the encoder cannot spend fewer bits than on speech.
    private static func writeNoisyTone(to url: URL, seconds: Int) throws {
        let file = try AVAudioFile(forWriting: url, settings: AudioFixtures.pcmSettings(sampleRate: 16000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16000))
        buffer.frameLength = 16000
        var seed: UInt32 = 1
        for frame in 0 ..< 16000 {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Float(seed >> 8) / Float(1 << 24) - 0.5
            buffer.floatChannelData![0][frame] = Float(sin(2 * .pi * 220 * Double(frame) / 16000)) * 0.3 + noise * 0.2
        }
        for _ in 0 ..< seconds {
            try file.write(from: buffer)
        }
    }
}
