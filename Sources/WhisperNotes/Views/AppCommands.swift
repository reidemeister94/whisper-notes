import AppKit
import SwiftUI

/// The menu bar commands of the main window. Every toolbar and list action is also here.
public struct AppCommands: Commands {
    let state: AppState
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.playFromCursor) private var playFromCursor

    public init(state: AppState) {
        self.state = state
    }

    public var body: some Commands {
        CommandGroup(replacing: .newItem) {
            // The window may be closed: it opens first, then shows the take in its sheet.
            Button("New Recording") {
                MainWindow.show(openWindow)
                state.startNewRecording()
            }
            .keyboardShortcut("n", modifiers: [.command])
            // Its sheet cannot appear over another one; a take without it would run unseen.
            .disabled(!state.canShowRecordingSheet)

            Button("New Folder") {
                MainWindow.show(openWindow)
                state.newFolder()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button("Import Audio\u{2026}") {
                state.chooseAudioToImport()
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .saveItem) {
            Button("Save") { state.flushDraft() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(state.selectedTranscription == nil)
        }

        CommandGroup(after: .pasteboard) {
            Button(deleteLabel) {
                DeleteCommand.perform(on: state)
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(state.selectedNoteIds.isEmpty && !isFolderSelected)
        }

        CommandGroup(before: .textEditing) {
            Button("Find") {
                state.searchFocusTrigger += 1
            }
            .keyboardShortcut("f", modifiers: .command)
        }

        // Plays the note's audio from the word at the insertion point; enabled for a note with word timings.
        CommandGroup(after: .textEditing) {
            Button("Play from Cursor") { playFromCursor?() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(playFromCursor == nil)
        }

        CommandGroup(after: .toolbar) {
            Button(
                state.areAllFavorites(state.selectedNoteIds) && !state.selectedNoteIds.isEmpty
                    ? "Remove from Favorites" : "Add to Favorites"
            ) {
                state.toggleFavoriteSelected()
            }
            .keyboardShortcut("d", modifiers: .command)
            .disabled(state.selectedNoteIds.isEmpty)
        }
    }

    private var deleteLabel: String {
        let count = state.selectedNoteIds.count
        return count > 1 ? "Delete \(count) Notes\u{2026}" : "Delete\u{2026}"
    }

    private var isFolderSelected: Bool {
        if case let .folder(id) = state.sidebarSelection, id != SidebarSelection.uncategorizedFolderID {
            return state.folders.contains { $0.id == id }
        }
        return false
    }
}

/// ⌘⌫ is also the text system's "delete to the beginning of the line", and a menu shortcut runs before the focused
/// field sees the key. Pressed while typing it edits the text; chosen in the menu it deletes the selected notes.
@MainActor
enum DeleteCommand {
    static func perform(
        on state: AppState,
        event: NSEvent? = NSApp.currentEvent,
        responder: NSResponder? = NSApp.keyWindow?.firstResponder
    ) {
        // The field editor of a text field and the note editor are both text views.
        if event?.type == .keyDown, let text = responder as? NSTextView, text.isEditable {
            text.deleteToBeginningOfLine(nil)
        } else {
            state.deleteSelectedItem()
        }
    }
}
