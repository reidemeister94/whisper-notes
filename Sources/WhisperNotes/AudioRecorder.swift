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

    private var engine: AVAudioEngine?
    private var writer: RecordingWriter?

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
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        // The writer validates the format first: installing a tap with a 0 Hz format (no input device) raises an exception.
        let writer: RecordingWriter
        do {
            writer = try RecordingWriter(url: makeRecordingURL(), inputFormat: inputFormat)
        } catch {
            errorMessage = "Could not start recording: \(error.localizedDescription)."
            return
        }

        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            do {
                guard let progress = try writer.append(buffer) else { return }
                Task { @MainActor in
                    // A report still in flight from an earlier recording must not reach this one.
                    guard let self, self.writer === writer else { return }
                    self.show(progress)
                }
            } catch {
                print("Audio write error: \(error)")
            }
        }

        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            _ = writer.finish()
            try? FileManager.default.removeItem(at: writer.url)
            errorMessage = "Could not start the microphone: \(error.localizedDescription)."
            return
        }

        self.engine = engine
        self.writer = writer
        isRecording = true
        show(CaptureProgress(duration: 0, level: 0, quietDuration: 0))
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
