import AVFoundation
import Foundation

/// Builds audio and movie files at test time and measures converted output.
enum AudioFixtures {
    /// macOS has no MP3 encoder, so this one file is committed (lame: 440 Hz, amplitude 0.5, 2 s, mono).
    static let mp3Tone = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/tone-440hz-2s.mp3")

    static func pcmSettings(sampleRate: Double, channels: Int, bigEndian: Bool = false) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: bigEndian,
        ]
    }

    static func encodedSettings(_ format: AudioFormatID, sampleRate: Double, channels: Int) -> [String: Any] {
        [AVFormatIDKey: format, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels]
    }

    /// Writes a sine tone; `amplitudes` gives one amplitude per channel, so `[0, 0.5]` is a right-only tone.
    /// A whole-Hz tone repeats every second, so one second is computed and written again for longer files.
    static func writeTone(
        to url: URL,
        settings: [String: Any],
        frequency: Int = 440,
        seconds: Double = 2,
        amplitudes: [Float]
    ) throws {
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let sampleRate = file.processingFormat.sampleRate
        let second = Int(sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(second))!
        for frame in 0 ..< second {
            let sample = Float(sin(2 * .pi * Double(frequency * frame) / sampleRate))
            for (channel, amplitude) in amplitudes.enumerated() {
                buffer.floatChannelData![channel][frame] = sample * amplitude
            }
        }
        var remaining = Int(seconds * sampleRate)
        while remaining > 0 {
            buffer.frameLength = AVAudioFrameCount(min(second, remaining))
            try file.write(from: buffer)
            remaining -= second
        }
    }

    /// What a crash during recording leaves: a copy of a recorder-format WAV taken while AVAudioFile still has it
    /// open, so its samples are on disk and its header still says it is empty.
    static func writeInterruptedRecording(to url: URL, seconds: Double) throws {
        let open = url.deletingLastPathComponent().appendingPathComponent("open-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: open) }
        var settings = pcmSettings(sampleRate: 16000, channels: 1)
        settings.removeValue(forKey: AVLinearPCMIsBigEndianKey)
        let file = try AVAudioFile(forWriting: open, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        if seconds > 0 {
            let frames = AVAudioFrameCount(seconds * 16000)
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)!
            buffer.frameLength = frames
            for frame in 0 ..< Int(frames) {
                buffer.floatChannelData![0][frame] = Float(sin(2 * .pi * 440 * Double(frame) / 16000)) * 0.5
            }
            try file.write(from: buffer)
        }
        try FileManager.default.copyItem(at: open, to: url)
        withExtendedLifetime(file) {}
    }

    /// Writes a silent H.264 video-only QuickTime movie.
    static func writeVideoOnlyMovie(to url: URL, seconds: Int = 2) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        for second in 0 ..< seconds {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            adaptor.append(pixelBuffer!, withPresentationTime: CMTime(value: CMTimeValue(second), timescale: 1))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }

    /// Copies the given tracks, without re-encoding, into a new container (`.mov` also stands in for Voice Memos `.qta`).
    static func mux(video: URL?, audio: URL, to url: URL, fileType: AVFileType) async throws {
        let composition = AVMutableComposition()
        for (source, type) in [(video, AVMediaType.video), (audio, .audio)] {
            guard let source else { continue }
            let asset = AVURLAsset(url: source)
            let track = try await asset.loadTracks(withMediaType: type)[0]
            let range = try await track.load(.timeRange)
            let target = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)!
            try target.insertTimeRange(range, of: track, at: .zero)
        }
        let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)!
        export.outputURL = url
        export.outputFileType = fileType
        await export.export()
        if let error = export.error { throw error }
    }

    struct Analysis {
        let sampleRate: Double
        let channels: Int
        let bitDepth: Int?
        let isFloat: Bool?
        let isWave: Bool
        let duration: Double
        let peak: Float
        /// Zero crossings / 2 / time: enough to show a pure tone kept its pitch.
        let frequency: Double
        /// RMS after the first 0.1 s, which skips the onset click of an abruptly started tone.
        let steadyRMS: Float
    }

    static func analyze(_ url: URL) throws -> Analysis {
        let file = try AVAudioFile(forReading: url)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        let sampleRate = file.fileFormat.sampleRate
        let steady = samples.dropFirst(Int(sampleRate / 10))
        let crossings = zip(steady, steady.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
        let header = try FileHandle(forReadingFrom: url).read(upToCount: 12) ?? Data()
        let settings = file.fileFormat.settings
        return Analysis(
            sampleRate: sampleRate,
            channels: Int(file.fileFormat.channelCount),
            bitDepth: settings[AVLinearPCMBitDepthKey] as? Int,
            isFloat: settings[AVLinearPCMIsFloatKey] as? Bool,
            isWave: header.prefix(4) == Data("RIFF".utf8) && header.suffix(4) == Data("WAVE".utf8),
            duration: Double(file.length) / sampleRate,
            peak: samples.map(abs).max() ?? 0,
            frequency: Double(crossings) / 2 / (Double(steady.count) / sampleRate),
            steadyRMS: (steady.map { $0 * $0 }.reduce(0, +) / Float(max(steady.count, 1))).squareRoot()
        )
    }
}
