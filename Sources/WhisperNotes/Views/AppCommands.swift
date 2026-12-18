import SwiftUI

/// The menu bar commands of the main window. Every toolbar and list action is also here.
public struct AppCommands: Commands {
    let state: AppState
    @Environment(\.openWindow) private var openWindow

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

            Button("New Folder") {
                state.createFolder(name: "New Folder")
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
                state.deleteSelectedItem()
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
