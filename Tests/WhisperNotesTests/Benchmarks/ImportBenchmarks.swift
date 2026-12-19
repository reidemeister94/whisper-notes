import AVFoundation
import Foundation
import Testing
@testable import WhisperNotesLib

/// Importing a one-hour stereo AAC file, as from a phone or a meeting recorder, into the app's 16 kHz mono WAV.
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
struct ImportBenchmarks {
    @Test func oneHour() async throws {
        let temp = try TemporaryDirectory()
        let source = temp.url.appendingPathComponent("meeting.m4a")
        try AudioFixtures.writeTone(
            to: source, settings: AudioFixtures.encodedSettings(kAudioFormatMPEG4AAC, sampleRate: 44100, channels: 2),
            seconds: 3600, amplitudes: [0.4, 0.3]
        )
        let wav = temp.url.appendingPathComponent("meeting.wav")
        let clock = ContinuousClock()
        var samples: [Duration] = []
        var duration: TimeInterval = 0
        for _ in 0 ..< 3 {
            try await samples.append(clock.measure { duration = try await AudioImporter.convert(source, to: wav) })
        }
        #expect(abs(duration - 3600) < 1)
        Benchmark.report("Import (1 h, 44.1 kHz stereo AAC)", [Benchmark.row("AudioImporter.convert", samples)])
    }
}
