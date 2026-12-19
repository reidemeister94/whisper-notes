import AVFoundation
import Foundation

/// A generated library for the benchmarks, for profiling and for trying the app at scale: 20 folders, 10 tags and
/// notes of 100 to 900 characters, one in 50 of 20,000. The data is deterministic, so two runs measure the same work.
/// It lives only in the folder it is given, never in the owner's data folders.
public enum SyntheticLibrary {
    private static let words = "la riunione di oggi sul budget del progetto ha deciso che il preventivo va rivisto entro venerdì"
        .split(separator: " ").map(String.init)

    /// Inserts `count` notes. With `audio`, each note gets a half-second WAV, an APFS clone of one file, so 20,000
    /// recordings take almost no disk space.
    static func fill(_ db: Database, notes count: Int, audio: Bool = false) throws {
        // A linear congruential generator instead of the system random source, so runs compare.
        var seed: UInt64 = 42
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }
        let folders = (0 ..< 20).map { Folder(id: UUID(), name: "Folder \($0)", sortOrder: $0, createdAt: Date()) }
        let tags = (0 ..< 10).map { Tag(id: UUID(), name: "tag\($0)", color: "#0A84FF") }
        try folders.forEach(db.insertFolder)
        try tags.forEach(db.insertTag)
        let template = audio ? try writeTemplateWAV(in: db.audioDirectory) : nil
        defer { template.map { try? FileManager.default.removeItem(at: $0) } }
        for index in 0 ..< count {
            let length = index % 50 == 0 ? 20000 : 100 + next(800)
            var content = ""
            while content.utf8.count < length {
                content += words[next(words.count)] + " "
            }
            let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 3600)
            let audioName = "\(index).wav"
            if let template {
                try FileManager.default.copyItem(at: template, to: db.audioDirectory.appendingPathComponent(audioName))
            }
            try db.insertTranscription(Transcription(
                id: UUID(), title: "Nota \(index)", content: content, folderId: next(3) == 0 ? nil : folders[next(20)].id,
                isFavorite: next(10) == 0, duration: Double(next(120)), audioFilename: audioName,
                createdAt: date, updatedAt: date, tags: next(3) == 0 ? [tags[next(10)]] : []
            ))
        }
    }

    /// Hidden, so the recovery scan never takes it for an interrupted recording.
    private static func writeTemplateWAV(in directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(".synthetic-template.wav")
        let file = try AVAudioFile(
            forWriting: url, settings: RecordingWriter.fileSettings, commonFormat: .pcmFormatFloat32, interleaved: false
        )
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8000) else {
            throw RecordingError.unsupportedInputFormat
        }
        buffer.frameLength = 8000
        try file.write(from: buffer)
        return url
    }

    /// The app on a synthetic library in `root`, generated there on first use, with settings in memory and the
    /// worker log in `root`, as the smoke test does: nothing touches the owner's database, audio, notes or settings.
    @MainActor
    public static func makeAppState(root: URL, notes: Int) -> AppState {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let databasePath = root.appendingPathComponent("whisper-notes.db").path
        let isNew = !FileManager.default.fileExists(atPath: databasePath)
        let db = Database(path: databasePath)
        if isNew {
            do {
                try fill(db, notes: notes, audio: true)
            } catch {
                print("SyntheticLibrary: could not fill \(root.path): \(error)")
            }
        }
        var backend = CohereBackend.live()
        backend.workerLogURL = root.appendingPathComponent("worker.log")
        let appState = AppState(
            db: db, notesFolder: NotesFolder(baseURL: root.appendingPathComponent("Notes", isDirectory: true)), backend: backend
        )
        appState.finishLaunch()
        appState.stopBackgroundWorkOnTermination()
        return appState
    }
}
