import AppKit
import SwiftUI
import Testing
@testable import WhisperNotesLib

/// The note editor is one text view that shows whichever note is selected. Undo must never carry an edit of one
/// note into the next: Cmd+Z right after switching would otherwise replay the old ranges on the new text.
@MainActor
@Suite(.serialized) // Running the run loop would interleave two window tests.
final class EditorUndoTests {
    let temp: TemporaryDirectory
    let appState: AppState
    let window: NSWindow

    init() throws {
        temp = try TemporaryDirectory()
        appState = AppState(
            db: Database(path: temp.path("test.db")), notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("notes"))
        )
        _ = NSApplication.shared
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(appState))
    }

    private func render() {
        RunLoop.main.run(until: Date())
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func editor() throws -> NSTextView {
        func find(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.isEditable, !text.isFieldEditor { return text }
            return view.subviews.lazy.compactMap(find).first
        }
        return try #require(window.contentView.flatMap(find))
    }

    private func type(_ text: String) throws {
        let editor = try editor()
        window.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        render()
    }

    @Test func undoRightAfterSwitchingNotesLeavesTheNewNoteAlone() throws {
        let first = try #require(appState.createTranscription(title: "A", content: "alpha", folderId: nil, duration: 0, audioFilename: nil))
        // Longer than the range typed in A, so a replayed undo would cut it rather than throw.
        let beta = "beta, a longer text than the typing"
        let second = try #require(appState.createTranscription(title: "B", content: beta, folderId: nil, duration: 0, audioFilename: nil))
        appState.selectedTranscriptionId = first
        render()
        try type(" typed in A")
        #expect(appState.draftContent == "alpha typed in A")
        #expect(try editor().undoManager?.canUndo == true)

        appState.selectedTranscriptionId = second
        render()
        try editor().undoManager?.undo()
        render()

        #expect(try editor().string == beta)
        #expect(appState.draftContent == beta)
        #expect(appState.transcriptions.first { $0.id == first }?.content == "alpha typed in A")
        #expect(appState.transcriptions.first { $0.id == second }?.content == beta)
    }

    /// Undo within one note still works. Only the text view is checked: off screen the window never becomes key,
    /// and there SwiftUI's binding does not hear of an undo, so the draft cannot be checked here.
    @Test func undoInTheSameNoteTakesBackTheTyping() throws {
        let id = try #require(appState.createTranscription(title: "A", content: "alpha", folderId: nil, duration: 0, audioFilename: nil))
        appState.selectedTranscriptionId = id
        render()
        try type(" typed")

        try editor().undoManager?.undo()
        render()

        #expect(try editor().string == "alpha")
    }
}
