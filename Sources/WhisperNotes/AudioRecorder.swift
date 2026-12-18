@preconcurrency import AVFoundation
import Foundation

/// A finished recording: its WAV file and the duration of the audio in it.
struct Recording: Equatable {
    let url: URL
    let duration: TimeInterval
}

@MainActor
final class AudioRecorder: ObservableObject {
    /// Seconds of silence after which the sheet suggests checking the microphone.
    static let quietHintDelay: TimeInterval = 3

    @Published private(set) var isRecording = false
    /// Seconds of audio written so far, so it matches the saved duration.
    @Published private(set) var elapsedTime: TimeInterval = 0
    /// Input level from 0 (silence) to 1 (full scale).
    @Published private(set) var level: Float = 0
    /// The input has been near silence for `quietHintDelay` seconds.
    @Published private(set) var isQuiet = false
    @Published private(set) var permissionDenied = false
    /// Why the last recording could not start or had to stop, for display.
    @Published private(set) var errorMessage: String?
    /// Set when capture had to stop on its own; holds the audio recorded until then.
    @Published private(set) var interruptedRecording: Recording?
    /// Gets each finished speech segment (16 kHz mono) while recording; nil, the default, records without
    /// segmenting. Set it before starting.
    var onSegment: (@MainActor ([Float]) -> Void)?

    private var engine: AVAudioEngine?
    private var writer: RecordingWriter?
    private var configurationObserver: NSObjectProtocol?

    private let directory: URL

    /// Recordings are written to `directory`, one uniquely named WAV each.
    init(directory: URL = FileManager.default.temporaryDirectory) {
        self.directory = directory
    }

    func makeRecordingURL() -> URL {
        directory.appendingPathComponent("\(UUID().uuidString).wav")
    }

    func startRecording() {
        errorMessage = nil
        interruptedRecording = nil
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            beginRecording()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                Task { @MainActor in
                    if granted {
                        self.beginRecording()
                    } else {
                        self.permissionDenied = true
                    }
                }
            }
        case .denied, .restricted:
            permissionDenied = true
        @unknown default:
            permissionDenied = true
        }
    }

    private func beginRecording() {
        let engine = AVAudioEngine()
        let format: AVAudioFormat
        let writer: RecordingWriter
        do {
            format = try Self.hardwareFormat(of: engine)
            writer = try RecordingWriter(url: makeRecordingURL(), inputFormat: format, onSegment: segmentHandler())
        } catch {
            errorMessage = "Could not start recording: \(error.localizedDescription)."
            return
        }
        installTap(on: engine, format: format, writer: writer)
        do {
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            _ = writer.finish()
            try? FileManager.default.removeItem(at: writer.url)
            errorMessage = "Could not start the microphone: \(error.localizedDescription)."
            return
        }
        self.engine = engine
        self.writer = writer
        // Posted on the engine's internal queue, which waits for observers: hop asynchronously so restarting or
        // releasing the engine cannot deadlock against it.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in self?.resumeAfterConfigurationChange() }
        }
        isRecording = true
        show(CaptureProgress(duration: 0, level: 0, quietDuration: 0))
    }

    private func segmentHandler() -> (@Sendable ([Float]) -> Void)? {
        guard onSegment != nil else { return nil }
        return { [weak self] segment in
            Task { @MainActor in self?.onSegment?(segment) }
        }
    }

    /// The input node's input bus carries the hardware format. A tap whose sample rate differs from the hardware
    /// raises an exception, and after a device change the node's output bus still holds the old format.
    private static func hardwareFormat(of engine: AVAudioEngine) throws -> AVAudioFormat {
        let format = engine.inputNode.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecordingError.noInputDevice }
        return format
    }

    private func installTap(on engine: AVAudioEngine, format: AVAudioFormat, writer: RecordingWriter) {
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            do {
                guard let progress = try writer.append(buffer) else { return }
                Task { @MainActor in
                    // A report still in flight from an earlier recording must not reach this one.
                    guard let self, self.writer === writer else { return }
                    self.show(progress)
                }
            } catch {
                Task { @MainActor in self?.interrupt(because: error) }
            }
        }
    }

    /// A device or format change (plugging in AirPods, say) stops the engine and leaves the tap on the old format.
    /// Rebuild the tap for the new hardware format and keep appending to the same file.
    private func resumeAfterConfigurationChange() {
        guard let engine, let writer else { return }
        engine.inputNode.removeTap(onBus: 0)
        do {
            let format = try Self.hardwareFormat(of: engine)
            try writer.switchInput(to: format)
            installTap(on: engine, format: format, writer: writer)
            try engine.start()
        } catch {
            interrupt(because: error)
        }
    }

    private func interrupt(because error: Error) {
        guard isRecording else { return }
        interruptedRecording = stopRecording()
        let kept = interruptedRecording == nil ? "" : " The audio recorded until then was kept."
        errorMessage = "Recording stopped: \(error.localizedDescription).\(kept)"
    }

    func show(_ progress: CaptureProgress) {
        elapsedTime = progress.duration
        level = progress.level
        isQuiet = progress.quietDuration >= Self.quietHintDelay
    }

    /// Stops capturing and closes the file. Returns nil when nothing was recorded.
    func stopRecording() -> Recording? {
        guard let engine, let writer else { return nil }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        configurationObserver.map(NotificationCenter.default.removeObserver)
        configurationObserver = nil
        self.engine = nil
        self.writer = nil
        let duration = writer.finish()
        isRecording = false
        show(CaptureProgress(duration: duration, level: 0, quietDuration: 0))
        guard duration > 0 else {
            try? FileManager.default.removeItem(at: writer.url)
            return nil
        }
        return Recording(url: writer.url, duration: duration)
    }

    func formatTime(_ interval: TimeInterval) -> String {
        let mins = Int(interval) / 60
        let secs = Int(interval) % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
