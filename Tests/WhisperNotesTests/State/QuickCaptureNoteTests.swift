import Foundation
import Testing
@testable import WhisperNotesLib

/// The note a take becomes: who gives it its title, and a take still running when the app quits.
@MainActor
final class QuickCaptureNoteTests {
    let temp: TemporaryDirectory
    let workers = FakeWorkers()
    let appState: AppState
    let capture: QuickCapture<FakeRecorder>

    init() throws {
        temp = try TemporaryDirectory()
        appState = try AppStateTranscriptionTests.makeAppState(in: temp, workers: workers, stamp: .matching)
        capture = QuickCapture(
            appState: appState, defaults: nil, recorder: FakeRecorder(directory: appState.db.audioDirectory),
            play: { _ in }, copy: { _ in }, clipboardChanges: { 0 }
        )
        // The text never arrives, so each test sees the note as saved.
        workers.respond = { worker, request in
            if request.op != "transcribe" { worker.answer(request, text: "") }
        }
    }

    @Test func aTakeWithoutASheetGetsAnAutomaticTitle() throws {
        capture.toggle()
        capture.toggle()

        let note = try #require(appState.transcriptions.first)
        #expect(note.title.hasPrefix("Recording "))
        #expect(note.hasAutomaticTitle)
    }

    /// The sheet's title field starts empty; left empty, it means "title from the first words".
    @Test func aSheetWithAnEmptyTitleLeavesTheTitleToTheApp() throws {
        let options = TakeOptions()
        #expect(options.title.isEmpty)
        capture.showSheet(options)
        capture.toggle()
        options.title = "   "

        capture.toggle()

        let note = try #require(appState.transcriptions.first)
        #expect(note.title.hasPrefix("Recording "))
        #expect(note.hasAutomaticTitle)
    }

    @Test func aTitleTypedInTheSheetIsTheUsers() throws {
        let options = TakeOptions()
        options.title = " Standup "
        capture.showSheet(options)
        capture.toggle()

        capture.toggle()

        let note = try #require(appState.transcriptions.first)
        #expect(note.title == "Standup")
        #expect(!note.hasAutomaticTitle)
    }
}
