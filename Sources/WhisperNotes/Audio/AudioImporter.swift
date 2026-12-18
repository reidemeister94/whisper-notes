import AVFoundation
import os
import UniformTypeIdentifiers

enum AudioImportError: LocalizedError, Equatable {
    case unreadable
    case noAudioTrack
    case protectedContent

    var errorDescription: String? {
        switch self {
        case .unreadable: "The file could not be read as audio."
        case .noAudioTrack: "The file has no audio track."
        case .protectedContent: "The file is copy-protected and cannot be imported."
        }
    }
}

/// Converts any file AVFoundation can decode (audio, or the first audio track of a movie) into the app's storage
/// format, 16 kHz mono 16-bit PCM WAV. AVFoundation is the only decoder: a Finder-launched app has no ffmpeg, and
/// the transcription backend cannot read compressed formats without it.
enum AudioImporter {
    static let sampleRate = 16000.0

    /// For open panels and drop targets.
    static let supportedContentTypes = AVURLAsset.audiovisualTypes().compactMap { UTType($0.rawValue) }

    /// Streams `source` into `destination` (a `.wav` path, overwritten) and returns the duration in seconds.
    /// On any error or cancellation `destination` is removed.
    static func convert(_ source: URL, to destination: URL) async throws -> TimeInterval {
        let asset = AVURLAsset(url: source)
        let (track, channels) = try await firstAudioTrack(of: asset)
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        do {
            return try await withTaskCancellationHandler {
                // `copyNextSampleBuffer` blocks its thread, and the reader then needs threads of its own. On the
                // Swift concurrency pool several conversions at once fill every thread and none can finish.
                try await withCheckedThrowingContinuation { continuation in
                    DispatchQueue.global(qos: .userInitiated).async {
                        continuation.resume(with: Result {
                            try transcode(track, of: asset, channels: channels, to: destination) {
                                cancelled.withLock { $0 }
                            }
                        })
                    }
                }
            } onCancel: {
                cancelled.withLock { $0 = true }
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private static func firstAudioTrack(of asset: AVURLAsset) async throws -> (AVAssetTrack, Int) {
        let isProtected: Bool
        let tracks: [AVAssetTrack]
        do {
            isProtected = try await asset.load(.hasProtectedContent)
            tracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            try Task.checkCancellation()
            throw AudioImportError.unreadable
        }
        guard !isProtected else { throw AudioImportError.protectedContent }
        guard let track = tracks.first else { throw AudioImportError.noAudioTrack }
        let description = try await track.load(.formatDescriptions).first
        guard let format = description.flatMap({ CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }) else {
            throw AudioImportError.unreadable
        }
        return (track, Int(format.mChannelsPerFrame))
    }

    private static func transcode(
        _ track: AVAssetTrack, of asset: AVAsset, channels: Int, to destination: URL, isCancelled: () -> Bool
    ) throws -> TimeInterval {
        let reader = try AVAssetReader(asset: asset)
        // The reader resamples but keeps every channel: its own downmix adds 3 dB and clips loud stereo, so the
        // channels are averaged below instead.
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        guard reader.startReading() else { throw AudioImportError.unreadable }
        let file = try AVAudioFile(
            forWriting: destination,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
            ],
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        var frames = 0
        while let sampleBuffer = output.copyNextSampleBuffer() {
            if isCancelled() { throw CancellationError() }
            let mono = try averaged(sampleBuffer, channels: channels, format: file.processingFormat)
            try file.write(from: mono)
            frames += Int(mono.frameLength)
        }
        guard reader.status == .completed else { throw AudioImportError.unreadable }
        return Double(frames) / sampleRate
    }

    private static func averaged(_ sampleBuffer: CMSampleBuffer, channels: Int, format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        var interleaved = [Float](repeating: 0, count: frames * channels)
        let status = interleaved.withUnsafeMutableBytes { bytes in
            CMSampleBufferGetDataBuffer(sampleBuffer).map {
                CMBlockBufferCopyDataBytes($0, atOffset: 0, dataLength: bytes.count, destination: bytes.baseAddress!)
            }
        }
        guard status == kCMBlockBufferNoErr, let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))
        else { throw AudioImportError.unreadable }
        let samples = mono.floatChannelData![0]
        for frame in 0 ..< frames {
            samples[frame] = interleaved[frame * channels ..< (frame + 1) * channels].reduce(0, +) / Float(channels)
        }
        mono.frameLength = AVAudioFrameCount(frames)
        return mono
    }
}
