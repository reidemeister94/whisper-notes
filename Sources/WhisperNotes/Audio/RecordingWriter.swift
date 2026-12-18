@preconcurrency import AVFoundation
import Foundation

enum RecordingError: LocalizedError, Equatable {
    case noInputDevice
    case unsupportedInputFormat

    var errorDescription: String? {
        switch self {
        case .noInputDevice: "no microphone is available"
        case .unsupportedInputFormat: "the microphone format is not supported"
        }
    }
}

/// What the recording sheet shows while capturing.
struct CaptureProgress: Equatable {
    /// Seconds of audio in the file.
    var duration: TimeInterval
    /// RMS of the last report window on a -60...0 dBFS scale, from 0 to 1.
    var level: Float
    /// Seconds since the input was last louder than `RecordingWriter.quietLevel`.
    var quietDuration: TimeInterval
}

/// Converts captured input buffers to 16 kHz mono and appends them to one 16-bit WAV file,
/// optionally cutting the same samples into speech segments for the live preview.
///
/// The tap thread appends while the main actor switches the input format or finishes,
/// so one lock guards every member; that is what makes the unchecked `Sendable` sound.
final class RecordingWriter: @unchecked Sendable {
    static let sampleRate = 16000.0
    /// -50 dBFS on the level scale: below it the input is room noise, not a voice.
    static let quietLevel: Float = 1 / 6
    /// 0.1 s at 16 kHz: about ten UI updates per second, however the tap sizes its buffers.
    private static let reportFrames: AVAudioFrameCount = 1600
    /// 16 kHz mono 16-bit PCM, written from Float32 buffers.
    static var fileSettings: [String: Any] {
        [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
        ]
    }

    let url: URL

    private let lock = NSLock()
    private let targetFormat: AVAudioFormat
    private let output: AVAudioPCMBuffer
    private var converter: AVAudioConverter
    private var file: AVAudioFile?
    private var framesWritten: AVAudioFramePosition = 0
    private var windowFrames: AVAudioFrameCount = 0
    private var windowSumOfSquares: Float = 0
    private var quietFrames: AVAudioFrameCount = 0
    private var segmenter = SpeechSegmenter()
    private let onSegment: (@Sendable ([Float]) -> Void)?

    /// `onSegment` runs on the appending thread, under the writer's lock, so it must only hand the segment on.
    init(url: URL, inputFormat: AVAudioFormat, onSegment: (@Sendable ([Float]) -> Void)? = nil) throws {
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: 1, interleaved: false
        ), let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: 4096) else {
            throw RecordingError.unsupportedInputFormat
        }
        self.url = url
        self.onSegment = onSegment
        self.targetFormat = targetFormat
        self.output = output
        converter = try Self.makeConverter(from: inputFormat, to: targetFormat)
        file = try AVAudioFile(forWriting: url, settings: Self.fileSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    /// Appends one captured buffer and returns a progress report once per report window.
    /// Does nothing once the writer is finished.
    func append(_ buffer: AVAudioPCMBuffer) throws -> CaptureProgress? {
        lock.lock()
        defer { lock.unlock() }
        guard file != nil else { return nil }
        try convert(buffer)
        guard windowFrames >= Self.reportFrames else { return nil }
        let rms = (windowSumOfSquares / Float(windowFrames)).squareRoot()
        let level = min(max((20 * log10(max(rms, 1e-6)) + 60) / 60, 0), 1)
        quietFrames = level < Self.quietLevel ? quietFrames + windowFrames : 0
        windowFrames = 0
        windowSumOfSquares = 0
        return CaptureProgress(
            duration: Double(framesWritten) / Self.sampleRate,
            level: level,
            quietDuration: Double(quietFrames) / Self.sampleRate
        )
    }

    /// Drains the current converter so its buffered tail stays in the file, then converts from `format`.
    func switchInput(to format: AVAudioFormat) throws {
        lock.lock()
        defer { lock.unlock() }
        guard file != nil else { return }
        try convert(nil)
        converter = try Self.makeConverter(from: format, to: targetFormat)
    }

    /// Drains the converter and closes the file, which writes the final WAV header. Returns the audio duration.
    func finish() -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        if file != nil {
            // A failed drain loses at most the converter's few buffered frames; the file is still closed.
            try? convert(nil)
            file = nil
        }
        return Double(framesWritten) / Self.sampleRate
    }

    private static func makeConverter(from format: AVAudioFormat, to target: AVAudioFormat) throws -> AVAudioConverter {
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecordingError.noInputDevice }
        guard let converter = AVAudioConverter(from: format, to: target) else { throw RecordingError.unsupportedInputFormat }
        return converter
    }

    /// Converts `input`, or drains the converter when `input` is nil, writing every produced frame.
    /// It loops while the output buffer comes back full, so no capacity guess can drop samples.
    private func convert(_ input: AVAudioPCMBuffer?) throws {
        var inputGiven = false
        while true {
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, inputStatus in
                guard let input else {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                if inputGiven {
                    inputStatus.pointee = .noDataNow
                    return nil
                }
                inputGiven = true
                inputStatus.pointee = .haveData
                return input
            }
            if status == .error {
                throw error ?? RecordingError.unsupportedInputFormat
            }
            if output.frameLength > 0 {
                try write(output)
            }
            guard status == .haveData else { return }
        }
    }

    private func write(_ buffer: AVAudioPCMBuffer) throws {
        try file?.write(from: buffer)
        framesWritten += AVAudioFramePosition(buffer.frameLength)
        if let data = buffer.floatChannelData?[0] {
            let samples = UnsafeBufferPointer(start: data, count: Int(buffer.frameLength))
            for sample in samples {
                windowSumOfSquares += sample * sample
            }
            if let onSegment {
                segmenter.append(samples).forEach(onSegment)
            }
        }
        windowFrames += buffer.frameLength
    }
}
