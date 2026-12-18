@preconcurrency import AVFoundation
import Foundation

@MainActor
final class AudioRecorder: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var elapsedTime: TimeInterval = 0
    @Published var permissionDenied = false

    private var engine: AVAudioEngine?
    private var writer: RecordingWriter?
    private var timer: Timer?
    private var startTime: Date?

    var recordingURL: URL {
        let tmp = FileManager.default.temporaryDirectory
        return tmp.appendingPathComponent("whisper-note-recording.wav")
    }

    func startRecording() {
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

        try? FileManager.default.removeItem(at: recordingURL)

        let writer: RecordingWriter
        do {
            writer = try RecordingWriter(url: recordingURL, inputFormat: inputFormat)
        } catch {
            print("Failed to create recording writer: \(error)")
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
            print("Audio engine start error: \(error)")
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
        _ = writer?.finish()
        writer = nil

        isRecording = false

        let url = recordingURL
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func formatTime(_ interval: TimeInterval) -> String {
        let mins = Int(interval) / 60
        let secs = Int(interval) % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
