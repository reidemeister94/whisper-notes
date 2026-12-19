import Foundation
import Testing
@testable import WhisperNotesLib

/// A note's word timings: saved with its transcription, loaded with its draft, replaced by the next one.
@MainActor
final class AppStateWordTimingsTests {
    let temp: TemporaryDirectory
    let workers = FakeWorkers()
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        appState = try AppStateTranscriptionTests.makeAppState(in: temp, workers: workers, stamp: .matching)
    }

    /// The fake worker times word i of its answer at i ... i + 0.5 s.
    private func transcribedNote(answer: String) async throws -> UUID {
        workers.respond = { worker, request in worker.answer(request, text: answer) }
        let folder = appState.db.audioDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(UUID().uuidString).wav")
        try Data("RIFF".utf8).write(to: url)
        appState.showRecording = true
        appState.saveRecording(Recording(url: url, duration: 4), title: "Memo", folderId: nil, language: nil)
        let id = try #require(appState.selectedTranscriptionId)
        await eventually { appState.transcriptionStates[id] == nil }
        return id
    }

    @Test func theFullPassSavesTheModelsWordsAndTheDraftHasThem() async throws {
        let id = try await transcribedNote(answer: "chiedi a chat gpt")

        let expected = ["chiedi", "a", "chat", "gpt"].enumerated().map {
            TimedWord(text: $1, start: Double($0), end: Double($0) + 0.5)
        }
        #expect(appState.db.wordTimings(noteId: id) == expected)
        #expect(appState.draft.words == expected)
        #expect(workers.requests.last?.timestamps == true)
    }

    /// The stored words stay the model's; the timeline maps them onto the text the vocabulary wrote.
    @Test func theVocabularyChangesTheTextNotTheStoredWords() async throws {
        appState.addVocabularyEntry(heard: "chat gpt", written: "ChatGPT")
        let id = try await transcribedNote(answer: "chiedi a chat gpt")

        #expect(appState.draftContent == "chiedi a ChatGPT")
        #expect(appState.db.wordTimings(noteId: id).map(\.text) == ["chiedi", "a", "chat", "gpt"])
        let timeline = TranscriptTimeline(text: appState.draftContent, words: appState.draft.words)
        #expect(timeline.entries.map(\.start) == [0, 1, 2])
        #expect(timeline.entries.last?.end == 3.5)
    }

    @Test func transcribingAgainReplacesTheTimings() async throws {
        let id = try await transcribedNote(answer: "prima versione")
        workers.respond = { worker, request in worker.answer(request, text: "seconda versione del testo") }

        appState.transcribe(noteId: id, language: "it")
        await eventually { appState.draftContent == "seconda versione del testo" }

        #expect(appState.db.wordTimings(noteId: id).map(\.text) == ["seconda", "versione", "del", "testo"])
        #expect(appState.draft.words.map(\.text) == ["seconda", "versione", "del", "testo"])
    }

    @Test func savingAnEditKeepsTheTimingsAndSelectionLoadsEachNotesOwn() async throws {
        let first = try await transcribedNote(answer: "uno due")
        let second = try await transcribedNote(answer: "tre quattro cinque")
        #expect(appState.draft.words.map(\.text) == ["tre", "quattro", "cinque"])

        appState.selectedTranscriptionId = first
        appState.draftContent = "uno e due"
        appState.flushDraft()

        #expect(appState.draft.words.map(\.text) == ["uno", "due"])
        #expect(appState.db.wordTimings(noteId: first).count == 2)
        appState.selectedTranscriptionId = second
        #expect(appState.draft.words.count == 3)
        appState.selectedNoteIds = []
        #expect(appState.draft.words.isEmpty)
    }

    @Test func deletingTheNoteDeletesItsTimings() async throws {
        let id = try await transcribedNote(answer: "da cancellare")
        appState.deleteNotes([id])
        #expect(appState.db.wordTimings(noteId: id).isEmpty)
        #expect(appState.draft.words.isEmpty)
    }

    @Test func aTypedNoteHasNoTimings() throws {
        let id = try #require(appState.createTranscription(title: "T", content: "scritto", folderId: nil, duration: 0, audioFilename: nil))
        appState.selectedTranscriptionId = id
        #expect(appState.draft.words.isEmpty)
    }
}
