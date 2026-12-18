import Foundation
import Testing
@testable import WhisperNotesLib

@MainActor
final class AppStateVocabularyTests {
    let temp: TemporaryDirectory
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        appState = AppState(
            db: Database(path: temp.path("test.db")),
            notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("notes"))
        )
    }

    @Test func loadsTheStoredVocabulary() throws {
        let db = Database(path: temp.path("stored.db"))
        try db.insertVocabularyEntry(VocabularyEntry(id: UUID(), heard: "avs", written: "AWS"))
        let state = AppState(db: db, notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("stored")))
        #expect(state.vocabulary.map(\.written) == ["AWS"])
    }

    @Test func addSavesTrimmedValues() {
        #expect(appState.addVocabularyEntry(heard: "  avs ", written: " AWS\n"))
        #expect(appState.vocabulary.map(\.heard) == ["avs"])
        #expect(appState.vocabulary.map(\.written) == ["AWS"])
    }

    @Test func addRejectsAnInvalidOrDuplicateEntry() {
        appState.addVocabularyEntry(heard: "Caffè", written: "caffè")
        #expect(!appState.addVocabularyEntry(heard: "CAFFE", written: "x"))
        #expect(!appState.addVocabularyEntry(heard: " ", written: "x"))
        #expect(appState.vocabulary.count == 1)
        #expect(appState.errorMessage == nil)
    }

    @Test func updateSavesAndRejectsADuplicate() {
        appState.addVocabularyEntry(heard: "avs", written: "AWS")
        appState.addVocabularyEntry(heard: "dublato", written: "deployato")
        var entry = appState.vocabulary[1]
        entry.written = "deployed"
        #expect(appState.updateVocabularyEntry(entry))
        entry.heard = "AVS"
        #expect(!appState.updateVocabularyEntry(entry))
        #expect(appState.vocabulary.map(\.written) == ["AWS", "deployed"])
        #expect(appState.vocabulary.map(\.heard) == ["avs", "dublato"])
    }

    @Test func deleteRemovesTheEntry() {
        appState.addVocabularyEntry(heard: "avs", written: "AWS")
        appState.deleteVocabularyEntry(appState.vocabulary[0])
        #expect(appState.vocabulary.isEmpty)
    }

    @Test func failedWriteShowsTheError() throws {
        try executeRawSQL(
            at: temp.path("test.db"),
            "CREATE TRIGGER refuse BEFORE INSERT ON vocabulary BEGIN SELECT RAISE(ABORT, 'disk refused'); END"
        )
        #expect(!appState.addVocabularyEntry(heard: "avs", written: "AWS"))
        #expect(appState.errorMessage?.contains("disk refused") == true)
        #expect(appState.vocabulary.isEmpty)
    }

    @Test func appliesTheVocabularyToATranscript() {
        appState.addVocabularyEntry(heard: "avs", written: "AWS")
        #expect(appState.applyVocabulary(to: "Su l'AVS.") == "Su l'AWS.")
    }
}
