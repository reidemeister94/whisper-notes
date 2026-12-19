import AppKit
import Foundation
import Testing
@testable import WhisperNotesLib

/// Launch to the first list on a library in use: every note has a recording, its Markdown and its audio copy, so
/// launch only checks them. Each step runs on the main thread, before the window can draw.
@MainActor
@Suite(.enabled(if: Benchmark.isEnabled), .serialized)
final class LaunchBenchmarks {
    @Test(arguments: [5000, 20000]) func launch(notes: Int) async throws {
        let library = try BenchLibrary(notes: notes, audio: true)
        try await Self.exportEverything(library)
        let clock = ContinuousClock()
        var samples: [String: [Duration]] = [:]
        for _ in 0 ..< 5 {
            var db: Database?
            var appState: AppState?
            let open = clock.measure { db = Database(path: library.db.path) }
            let load = try clock.measure { appState = try AppState(
                db: #require(db),
                notesFolder: library.notesFolder,
                backend: library.backend
            ) }
            let finish = try clock.measure { try #require(appState).finishLaunch() }
            let render = try clock.measure { _ = try BenchWindow(#require(appState)) }
            for (name, sample) in [
                ("open database", open),
                ("first load of the notes", load),
                ("finish launch", finish),
                ("first render of the window", render),
                ("launch to first list", open + load + finish + render),
            ] {
                samples[name, default: []].append(sample)
            }
            // Lets the background export check of this launch finish before the next one.
            let drain = try await clock.measure { try await Self.drainExportQueue(of: #require(appState)) }
            samples["export check, after the list", default: []].append(drain)
        }
        let names = [
            "open database",
            "first load of the notes",
            "finish launch",
            "first render of the window",
            "launch to first list",
            "export check, after the list",
        ]
        Benchmark.report("Launch (\(notes.formatted()) notes, export up to date)", names.map { Benchmark.row($0, samples[$0] ?? []) })
    }

    /// The first launch writes every note's Markdown and audio copy, as a library in use already has them.
    private static func exportEverything(_ library: BenchLibrary) async throws {
        let appState = library.makeAppState()
        appState.finishLaunch()
        try await drainExportQueue(of: appState)
        let last = try #require(appState.transcriptions.last)
        #expect(FileManager.default.fileExists(atPath: appState.notesFolder.audioURL(
            for: last,
            folderName: appState.folderName(for: last.folderId)
        ).path))
    }

    private static func drainExportQueue(of appState: AppState) async throws {
        await appState.audioCopiesFinished()
    }
}
