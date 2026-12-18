import AVFoundation
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import WhisperNotesLib

/// Swift Testing creates one instance per test, so init/deinit are the per-test setUp/tearDown.
final class AudioImporterTests {
    enum Source: String, CaseIterable {
        case wav44kStereo, wav48kMono, aiff, cafAAC, m4aAAC, flac, mp3, qta, movWithVideo, mp4WithVideo
    }

    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("whisper-import-test-\(UUID().uuidString)")
    lazy var destination = tempDir.appendingPathComponent("out.wav")

    init() throws {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func url(_ name: String) -> URL {
        tempDir.appendingPathComponent(name)
    }

    /// Every source holds the same 2 s, 440 Hz tone at amplitude 0.5.
    private func makeSource(_ source: Source) async throws -> URL {
        let both: [Float] = [0.5, 0.5]
        switch source {
        case .wav44kStereo:
            try AudioFixtures.writeTone(
                to: url("a.wav"),
                settings: AudioFixtures.pcmSettings(sampleRate: 44100, channels: 2),
                amplitudes: both
            )
            return url("a.wav")
        case .wav48kMono:
            try AudioFixtures.writeTone(
                to: url("a.wav"),
                settings: AudioFixtures.pcmSettings(sampleRate: 48000, channels: 1),
                amplitudes: [0.5]
            )
            return url("a.wav")
        case .aiff:
            let settings = AudioFixtures.pcmSettings(sampleRate: 48000, channels: 1, bigEndian: true)
            try AudioFixtures.writeTone(to: url("a.aiff"), settings: settings, amplitudes: [0.5])
            return url("a.aiff")
        case .cafAAC:
            let settings = AudioFixtures.encodedSettings(kAudioFormatMPEG4AAC, sampleRate: 44100, channels: 1)
            try AudioFixtures.writeTone(to: url("a.caf"), settings: settings, amplitudes: [0.5])
            return url("a.caf")
        case .m4aAAC:
            let settings = AudioFixtures.encodedSettings(kAudioFormatMPEG4AAC, sampleRate: 48000, channels: 2)
            try AudioFixtures.writeTone(to: url("a.m4a"), settings: settings, amplitudes: both)
            return url("a.m4a")
        case .flac:
            let settings = AudioFixtures.encodedSettings(kAudioFormatFLAC, sampleRate: 48000, channels: 2)
            try AudioFixtures.writeTone(to: url("a.flac"), settings: settings, amplitudes: both)
            return url("a.flac")
        case .mp3:
            return AudioFixtures.mp3Tone
        case .qta:
            // Voice Memos `.qta` is a QuickTime container holding only audio.
            try await AudioFixtures.mux(video: nil, audio: makeSource(.m4aAAC), to: url("v.mov"), fileType: .mov)
            try FileManager.default.moveItem(at: url("v.mov"), to: url("a.qta"))
            return url("a.qta")
        case .movWithVideo, .mp4WithVideo:
            let isMov = source == .movWithVideo
            try await AudioFixtures.writeVideoOnlyMovie(to: url("video.mov"))
            let target = url(isMov ? "a.mov" : "a.mp4")
            try await AudioFixtures.mux(video: url("video.mov"), audio: makeSource(.m4aAAC), to: target, fileType: isMov ? .mov : .mp4)
            return target
        }
    }

    @Test(arguments: Source.allCases)
    func convertsToStorageFormatKeepingDurationAndPitch(_ source: Source) async throws {
        let duration = try await AudioImporter.convert(makeSource(source), to: destination)

        let output = try AudioFixtures.analyze(destination)
        #expect(output.isWave)
        #expect(output.sampleRate == 16000)
        #expect(output.channels == 1)
        #expect(output.bitDepth == 16)
        #expect(output.isFloat == false)
        #expect(abs(duration - 2) < 0.06)
        #expect(abs(output.duration - duration) < 0.001)
        #expect(abs(output.frequency - 440) < 4.4)
    }

    @Test func downmixAveragesChannelsWithoutClipping() async throws {
        let settings = AudioFixtures.pcmSettings(sampleRate: 48000, channels: 2)
        try AudioFixtures.writeTone(to: url("loud.wav"), settings: settings, amplitudes: [0.9, 0.9])

        _ = try await AudioImporter.convert(url("loud.wav"), to: destination)

        #expect(try abs(AudioFixtures.analyze(destination).peak - 0.9) < 0.03)
    }

    @Test func downmixKeepsAToneFromOneChannelOnly() async throws {
        let settings = AudioFixtures.pcmSettings(sampleRate: 48000, channels: 2)
        try AudioFixtures.writeTone(to: url("right.wav"), settings: settings, amplitudes: [0, 0.5])

        _ = try await AudioImporter.convert(url("right.wav"), to: destination)

        let output = try AudioFixtures.analyze(destination)
        #expect(abs(output.peak - 0.25) < 0.02)
        #expect(abs(output.frequency - 440) < 4.4)
    }

    @Test func downmixAveragesMoreThanTwoChannels() async throws {
        let settings = AudioFixtures.pcmSettings(sampleRate: 48000, channels: 6)
        try AudioFixtures.writeTone(to: url("six.wav"), settings: settings, amplitudes: [0.6, 0.6, 0.6, 0, 0, 0])

        _ = try await AudioImporter.convert(url("six.wav"), to: destination)

        #expect(try abs(AudioFixtures.analyze(destination).peak - 0.3) < 0.02)
    }

    @Test func resamplingFiltersToneAboveNewNyquist() async throws {
        let settings = AudioFixtures.pcmSettings(sampleRate: 48000, channels: 1)
        try AudioFixtures.writeTone(to: url("high.wav"), settings: settings, frequency: 10000, amplitudes: [0.5])

        _ = try await AudioImporter.convert(url("high.wav"), to: destination)

        // An in-band tone at amplitude 0.5 has RMS 0.35; 10 kHz must not fold back to 6 kHz.
        #expect(try AudioFixtures.analyze(destination).steadyRMS < 0.02)
    }

    @Test func garbageFileIsUnreadable() async throws {
        try Data("not audio".utf8).write(to: url("fake.m4a"))

        await #expect(throws: AudioImportError.unreadable) {
            try await AudioImporter.convert(self.url("fake.m4a"), to: self.destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func missingFileIsUnreadable() async {
        await #expect(throws: AudioImportError.unreadable) {
            try await AudioImporter.convert(self.url("missing.m4a"), to: self.destination)
        }
    }

    @Test func movieWithoutAudioHasNoAudioTrack() async throws {
        try await AudioFixtures.writeVideoOnlyMovie(to: url("video.mov"))

        await #expect(throws: AudioImportError.noAudioTrack) {
            try await AudioImporter.convert(self.url("video.mov"), to: self.destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func cancelMidwayLeavesNoFile() async throws {
        let settings = AudioFixtures.pcmSettings(sampleRate: 48000, channels: 2)
        try AudioFixtures.writeTone(to: url("long.wav"), settings: settings, seconds: 600, amplitudes: [0.5, 0.5])
        let source = url("long.wav")
        let destination = destination
        let task = Task { try await AudioImporter.convert(source, to: destination) }
        while !FileManager.default.fileExists(atPath: destination.path) {
            try await Task.sleep(for: .milliseconds(1))
        }

        task.cancel()

        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func supportedTypesCoverEveryListedFormat() throws {
        let types = AudioImporter.supportedContentTypes
        for ext in ["m4a", "qta", "mp3", "wav", "aiff", "caf", "flac", "mov", "mp4"] {
            let type = try #require(UTType(filenameExtension: ext))
            #expect(types.contains { type.conforms(to: $0) }, "\(ext)")
        }
        #expect(!types.contains { UTType.plainText.conforms(to: $0) })
    }
}
