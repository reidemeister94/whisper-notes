import AppKit
import Testing
@testable import WhisperNotesLib

@MainActor
final class DeleteCommandTests {
    let temp: TemporaryDirectory
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        appState = AppState(
            db: Database(path: temp.path("test.db")), notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("notes"))
        )
        appState.createTranscription(title: "Standup", content: "Ship it", folderId: nil, duration: 0, audioFilename: nil)
    }

    private func editor(_ text: String) -> NSTextView {
        let view = NSTextView(frame: CGRect(x: 0, y: 0, width: 400, height: 100))
        view.string = text
        view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        return view
    }

    private func commandDelete() throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
            characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51
        ))
    }

    /// ⌘⌫ in the editor, the title or the search field deletes to the start of the line, as everywhere on macOS.
    @Test func commandDeleteWhileTypingDeletesTextNotTheNote() throws {
        let text = editor("Ship it on Monday")
        try DeleteCommand.perform(on: appState, event: commandDelete(), responder: text)
        #expect(text.string.isEmpty)
        #expect(appState.notesToDelete == nil)
    }

    @Test func commandDeleteInTheListAsksToDeleteTheNote() throws {
        try DeleteCommand.perform(on: appState, event: commandDelete(), responder: nil)
        #expect(appState.notesToDelete == appState.selectedNoteIds)
    }

    /// Choosing Delete in the Edit menu with the mouse means the note, even while the editor has focus.
    @Test func theMenuItemClickedWhileTypingAsksToDeleteTheNote() {
        let text = editor("Ship it")
        DeleteCommand.perform(on: appState, event: nil, responder: text)
        #expect(text.string == "Ship it")
        #expect(appState.notesToDelete == appState.selectedNoteIds)
    }
}
