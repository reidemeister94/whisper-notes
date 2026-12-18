import AVFoundation

/// Encodes a note's WAV into the copy that its folder in the notes folder holds: AAC in an `.m4a`, mono like every
/// recording and import, at the WAV's 16 kHz, 32 kbit/s, about 14 MB per hour of speech.
/// The WAV stays the only file the app plays and transcribes. Encoding blocks its thread, so callers run it on a
/// dispatch queue, never on the Swift concurrency pool.
enum AudioCompressor {
    static let bitRate = 32000
    private static let chunkFrames: AVAudioFrameCount = 1 << 16

    /// Writes `destination` (an `.m4a` path, overwritten); on any error it is removed.
    static func compress(_ wav: URL, to destination: URL) throws {
        do {
            try encode(wav, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    /// The output file is closed when this function returns, which writes the AAC priming and length information.
    private static func encode(_ wav: URL, to destination: URL) throws {
        let input = try AVAudioFile(forReading: wav)
        let format = input.processingFormat
        let output = try AVAudioFile(
            forWriting: destination,
            settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount,
                AVEncoderBitRateKey: bitRate,
            ],
            commonFormat: format.commonFormat,
            interleaved: format.isInterleaved
        )
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else {
            throw AudioImportError.unreadable
        }
        while input.framePosition < input.length {
            try input.read(into: buffer, frameCount: chunkFrames)
            try output.write(from: buffer)
        }
    }
}
