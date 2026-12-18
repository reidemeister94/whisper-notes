@preconcurrency import AVFoundation
import Foundation

@MainActor
final class AudioRecorder: ObservableObject {
    @Published var isRecording = false
    @Published var elapsedTime: TimeInterval = 0
    @Published var permissionDenied = false
    /// Why the last recording could not start or had to stop, for display.
    @Published private(set) var errorMessage: String?

    private var engine: AVAudioEngine?
    private var writer: RecordingWriter?
    private var timer: Timer?
    private var startTime: Date?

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

        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { buffer, _ in
            do {
                try writer.append(buffer)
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
        startTime = Date()
        elapsedTime = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                guard let start = self.startTime else { return }
                self.elapsedTime = Date().timeIntervalSince(start)
            }
        }
    }

    func stopRecording() -> URL? {
        timer?.invalidate()
        timer = nil

        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        let url = writer?.url
        _ = writer?.finish()
        writer = nil

        isRecording = false
        return url
    }

    func formatTime(_ interval: TimeInterval) -> String {
        let mins = Int(interval) / 60
        let secs = Int(interval) % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
