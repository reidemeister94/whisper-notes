@preconcurrency import AVFoundation
import Foundation

/// The draft text the recording sheet shows while the user speaks, one finished speech segment at a time.
/// Only a preview: the note's text still comes from the pass over the whole file after Stop.
@MainActor
final class LivePreview: ObservableObject {
    typealias Transcriber = (URL) async throws -> String

    @Published private(set) var text = ""

    private let directory: URL
    private var transcriber: Transcriber?
    private(set) var pending: [[Float]] = []
    private(set) var isTranscribing = false

    init(directory: URL = FileManager.default.temporaryDirectory) {
        self.directory = directory
    }

    /// A preview that only shows `text`, for renders of the recording sheet.
    convenience init(showing text: String) {
        self.init()
        self.text = text
    }

    func start(_ transcriber: @escaping Transcriber) {
        self.transcriber = transcriber
    }

    func add(_ segment: [Float]) {
        guard transcriber != nil else { return }
        pending.append(segment)
        transcribeNext()
    }

    /// Drops the segments not sent yet and ignores the answer in flight. The worker runs one request at a time
    /// and has no cancel, so the note's own pass waits at most for that one segment (0.25 s for 12 s of audio).
    func stop() {
        transcriber = nil
        pending = []
    }

    private func transcribeNext() {
        guard !isTranscribing, let transcriber, !pending.isEmpty else { return }
        isTranscribing = true
        let segment = pending.removeFirst()
        Task {
            do {
                let piece = try await Self.transcribe(segment, in: directory, with: transcriber)
                if self.transcriber != nil, !piece.isEmpty {
                    text += text.isEmpty ? piece : " " + piece
                }
            } catch {
                // Without a working backend the sheet records exactly as it would without a preview.
                stop()
            }
            isTranscribing = false
            transcribeNext()
        }
    }

    private static func transcribe(_ segment: [Float], in directory: URL, with transcriber: Transcriber) async throws -> String {
        let url = directory.appendingPathComponent("preview-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try write(segment, to: url)
        return try await transcriber(url)
    }

    /// The file is complete only once `AVAudioFile` is released, which writes its header: hence its own function.
    private static func write(_ segment: [Float], to url: URL) throws {
        let file = try AVAudioFile(
            forWriting: url, settings: RecordingWriter.fileSettings, commonFormat: .pcmFormatFloat32, interleaved: false
        )
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(segment.count)),
              let channel = buffer.floatChannelData?[0]
        else { throw RecordingError.unsupportedInputFormat }
        buffer.frameLength = buffer.frameCapacity
        channel.update(from: segment, count: segment.count)
        try file.write(from: buffer)
    }
}
