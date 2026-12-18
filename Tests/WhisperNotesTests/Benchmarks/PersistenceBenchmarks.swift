import Foundation
import Testing
@testable import WhisperNotesLib

/// Persistence and state costs at 5,000 notes: median 500 characters, 2% at 20,000.
@MainActor
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
final class PersistenceBenchmarks {
    let temp: TemporaryDirectory
    let db: Database
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        db = Database(path: temp.path("bench.db"))
        try Self.fill(db, notes: 5000)
        appState = AppState(db: db, notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("notes")))
    }

    @Test func persistence() throws {
        var note = try #require(appState.transcriptions.first)
        var rows = [
            Benchmark.measure("fetchTranscriptions, 5,000 notes") { _ = db.fetchTranscriptions() },
            Benchmark.measure("AppState.reload") { appState.reload() },
        ]
        rows.append(Benchmark.measure("AppState.updateTranscription (one note, with reload)") {
            note.content += " x"
            appState.updateTranscription(note)
        })
        appState.searchText = "preventivo"
        rows.append(Benchmark.measure("filteredTranscriptions, search") { _ = appState.filteredTranscriptions })
        let notesFolder = appState.notesFolder
        let (notes, folders) = (appState.transcriptions, appState.folders)
        rows.append(Benchmark.measure("NotesFolder.rebuild, 5,000 notes", runs: 3) {
            notesFolder.rebuild(transcriptions: notes, folders: folders)
        })
        Benchmark.report("Persistence (5,000 notes)", rows)
    }

    private static let words = "la riunione di oggi sul budget del progetto ha deciso che il preventivo va rivisto entro venerdì"
        .split(separator: " ").map(String.init)

    /// Deterministic data, so runs compare: a linear congruential generator instead of the system random source.
    static func fill(_ db: Database, notes count: Int) throws {
        var seed: UInt64 = 42
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }
        let folders = (0 ..< 20).map { Folder(id: UUID(), name: "Folder \($0)", sortOrder: $0, createdAt: Date()) }
        let tags = (0 ..< 10).map { Tag(id: UUID(), name: "tag\($0)", color: "#0A84FF") }
        try folders.forEach(db.insertFolder)
        try tags.forEach(db.insertTag)
        for index in 0 ..< count {
            let length = index % 50 == 0 ? 20000 : 100 + next(800)
            var content = ""
            while content.count < length {
                content += words[next(words.count)] + " "
            }
            let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 3600)
            try db.insertTranscription(Transcription(
                id: UUID(), title: "Nota \(index)", content: content, folderId: next(3) == 0 ? nil : folders[next(20)].id,
                isFavorite: next(10) == 0, duration: Double(next(120)), audioFilename: "\(index).wav",
                createdAt: date, updatedAt: date, tags: next(3) == 0 ? [tags[next(10)]] : []
            ))
        }
    }
}
