import Foundation
import Testing
@testable import WhisperNotesLib

/// Cmd+N records only when its sheet can appear: a window shows one sheet at a time, and a take whose sheet cannot
/// appear would run unseen, like a quick capture the user never asked for.
@MainActor
final class AppStateNewRecordingTests {
    let temp: TemporaryDirectory
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        appState = AppState(
            db: Database(path: temp.path("test.db")), notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("notes"))
        )
    }

    @Test func theSheetCanAppearWhenNothingElseIsOnScreen() {
        #expect(appState.canShowRecordingSheet)
    }

    @Test func theFirstLaunchSheetKeepsItAway() {
        let firstLaunch = AppState(
            db: Database(path: temp.path("first.db")), notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("first")),
            hasCompletedSetup: false
        )
        #expect(!firstLaunch.canShowRecordingSheet)
    }

    @Test func theTranscribeSheetKeepsItAway() throws {
        let id = try #require(appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: "a.wav"))
        appState.transcriptionRequestNoteId = id
        #expect(!appState.canShowRecordingSheet)
    }

    @Test func anAlertKeepsItAway() throws {
        let folder = appState.createFolder(name: "Work")
        let tag = appState.createTag(name: "Later", color: "#0A84FF")
        let id = try #require(appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil))
        let alerts: [(AppState) -> Void] = [
            { $0.confirmDeleteNotes([id]) }, { $0.confirmDeleteFolder(folder) }, { $0.confirmDeleteTag(tag) },
            { $0.errorMessage = "Could not save the change" },
        ]
        for show in alerts {
            show(appState)
            #expect(!appState.canShowRecordingSheet)
            (appState.notesToDelete, appState.folderToDelete, appState.tagToDelete, appState.errorMessage) = (nil, nil, nil, nil)
        }
    }

    /// The refusal touches neither the recorder nor the sheet.
    @Test func newRecordingDoesNothingWhileAnotherSheetIsOpen() {
        appState.errorMessage = "Could not save the change"
        appState.startNewRecording()
        #expect(!appState.showRecording)
    }
}
