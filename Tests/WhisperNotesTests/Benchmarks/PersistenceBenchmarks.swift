import Foundation
import Testing
@testable import WhisperNotesLib

/// Persistence and state costs at 5,000 and 20,000 notes; `NoteSearchBenchmarks` times the search itself.
@MainActor
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
final class PersistenceBenchmarks {
    @Test(arguments: [5000, 20000]) func persistence(notes: Int) throws {
        let library = try BenchLibrary(notes: notes)
        let db = library.db
        let appState = library.makeAppState()
        var note = try #require(appState.transcriptions.first)
        let count = notes.formatted()
        var rows = [
            Benchmark.measure("fetchTranscriptions") { _ = db.fetchTranscriptions() },
            Benchmark.measure("AppState.reload") { appState.reload() },
        ]
        rows.append(Benchmark.measure("AppState.updateTranscription (one note)") {
            note.content += " x"
            appState.updateTranscription(note)
        })
        rows.append(Benchmark.measure("toggle favorite on 50 notes (one batch)") {
            appState.toggleFavorite(Set(appState.transcriptions.prefix(50).map(\.id)))
        })
        if notes <= 5000 {
            let notesFolder = appState.notesFolder
            let (all, folders) = (appState.transcriptions, appState.folders)
            rows.append(Benchmark.measure("NotesFolder.rebuild", runs: 3) {
                notesFolder.rebuild(transcriptions: all, folders: folders)
            })
        }
        Benchmark.report("Persistence (\(count) notes)", rows)
    }
}
