import Foundation
import Testing
@testable import WhisperNotesLib

/// Which note the editor shows after a take is saved.
@MainActor
final class QuickCaptureSelectionTests {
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
    }

    /// The shortcut is pressed from anywhere, also while typing in a note: the editor stays on that note.
    @Test func aQuickCaptureLeavesTheNoteBeingEditedOnScreen() throws {
        let edited = try #require(appState.createTranscription(
            title: "Plan", content: "Draft", folderId: nil, duration: 0, audioFilename: nil
        ))
        appState.draftContent = "Draft, still typing"

        capture.toggle()
        capture.toggle()

        #expect(appState.transcriptions.count == 2)
        #expect(appState.selectedNoteIds == [edited])
        #expect(appState.draftContent == "Draft, still typing")
    }

    @Test func aTakeSavedFromTheSheetIsSelected() {
        appState.createTranscription(title: "Plan", content: "Draft", folderId: nil, duration: 0, audioFilename: nil)
        let options = TakeOptions()
        options.title = "Call"
        capture.showSheet(options)

        capture.toggle()
        capture.toggle()

        #expect(appState.selectedTranscription?.title == "Call")
    }

    /// A quick capture while a tag and a search narrow the list leaves them as they are, though the list hides it.
    @Test func aQuickCaptureLeavesTheListAsItWas() throws {
        let tag = appState.createTag(name: "Work", color: "#0A84FF")
        let edited = try #require(appState.createTranscription(
            title: "Plan", content: "Draft", folderId: nil, duration: 0, audioFilename: nil
        ))
        appState.addTag(tag, toNotes: [edited])
        appState.sidebarSelection = .tag(tag.id)
        appState.searchText = "plan"
        appState.selectedNoteIds = [edited]

        capture.toggle()
        capture.toggle()

        #expect(appState.transcriptions.count == 2)
        #expect(appState.sidebarSelection == .tag(tag.id))
        #expect(appState.searchText == "plan")
        #expect(appState.selectedNoteIds == [edited])
    }
}
