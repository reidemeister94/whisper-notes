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

/// Converts captured input buffers to 16 kHz mono and appends them to one 16-bit WAV file.
///
/// The tap thread appends while the main actor switches the input format or finishes,
/// so one lock guards every member; that is what makes the unchecked `Sendable` sound.
final class RecordingWriter: @unchecked Sendable {
    static let sampleRate = 16000.0

    let url: URL

    private let lock = NSLock()
    private let targetFormat: AVAudioFormat
    private let output: AVAudioPCMBuffer
    private var converter: AVAudioConverter
    private var file: AVAudioFile?
    private var framesWritten: AVAudioFramePosition = 0

    init(url: URL, inputFormat: AVAudioFormat) throws {
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: 1, interleaved: false
        ), let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: 4096) else {
            throw RecordingError.unsupportedInputFormat
        }
        self.url = url
        self.targetFormat = targetFormat
        self.output = output
        converter = try Self.makeConverter(from: inputFormat, to: targetFormat)
        file = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: Int(kAudioFormatLinearPCM),
                AVSampleRateKey: Self.sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
            ],
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
    }

    /// Appends one captured buffer; does nothing once the writer is finished.
    func append(_ buffer: AVAudioPCMBuffer) throws {
        lock.lock()
        defer { lock.unlock() }
        guard file != nil else { return }
        try convert(buffer)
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
                try file?.write(from: output)
                framesWritten += AVAudioFramePosition(output.frameLength)
            }
            guard status == .haveData else { return }
        }
    }
}
