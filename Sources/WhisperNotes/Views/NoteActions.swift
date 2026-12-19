import AppKit
import SwiftUI

/// The actions for one or several notes, shared by the list's context menu and the multiple-selection pane.
struct NoteActions: View {
    let ids: Set<UUID>
    @EnvironmentObject var state: AppState

    var body: some View {
        if !ids.isEmpty {
            Button("Copy Text") { NoteActions.copy(state.copiedText(of: ids)) }
            FavoriteButton(ids: ids)
            MoveToFolderMenu(ids: ids)
            AddTagMenu(ids: ids)
            ShowInFinderButton(ids: ids)
            Divider()
            Button(ids.count == 1 ? "Delete\u{2026}" : "Delete \(ids.count) Notes\u{2026}", role: .destructive) {
                state.confirmDeleteNotes(ids)
            }
        }
    }
}

extension NoteActions {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct FavoriteButton: View {
    let ids: Set<UUID>
    @EnvironmentObject var state: AppState

    var body: some View {
        Button(state.areAllFavorites(ids) ? "Remove from Favorites" : "Add to Favorites") {
            state.toggleFavorite(ids)
        }
    }
}

struct MoveToFolderMenu: View {
    let ids: Set<UUID>
    @EnvironmentObject var state: AppState

    var body: some View {
        Menu("Move to Folder") {
            Button("Uncategorized") { state.moveNotes(ids, toFolder: nil) }
            if !state.folders.isEmpty {
                Divider()
            }
            ForEach(state.folders) { folder in
                Button(folder.name) { state.moveNotes(ids, toFolder: folder.id) }
            }
        }
    }
}

struct AddTagMenu: View {
    let ids: Set<UUID>
    @EnvironmentObject var state: AppState

    var body: some View {
        Menu("Add Tag") {
            ForEach(state.tags) { tag in
                Button(tag.name) { state.addTag(tag, toNotes: ids) }
            }
        }
        .disabled(state.tags.isEmpty)
    }
}

/// Opens the note's folder in the notes folder, with its text and audio inside; several notes are selected in Finder.
struct ShowInFinderButton: View {
    let ids: Set<UUID>
    @EnvironmentObject var state: AppState

    var body: some View {
        Button("Show in Finder") {
            let folders = state.noteFolders(ids)
            if folders.count == 1 {
                NSWorkspace.shared.open(folders[0])
            } else {
                NSWorkspace.shared.activateFileViewerSelecting(folders)
            }
        }
    }
}

/// Several notes selected: a quiet summary with the actions that apply to all of them, never an editor.
struct MultipleSelectionView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let ids = state.selectedNoteIds
        VStack(spacing: 12) {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("\(ids.count) Notes Selected")
                .font(.title2.weight(.semibold))
            Text(summary)
                .foregroundStyle(.secondary)
            HStack {
                MoveToFolderMenu(ids: ids)
                AddTagMenu(ids: ids)
            }
            .menuStyle(.button)
            .fixedSize()
            .padding(.top, 8)
            HStack {
                Button("Copy Text") { NoteActions.copy(state.copiedText(of: ids)) }
                FavoriteButton(ids: ids)
                ShowInFinderButton(ids: ids)
                Button("Delete\u{2026}", role: .destructive) { state.confirmDeleteNotes(ids) }
            }
            .fixedSize()
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var summary: String {
        let notes = state.selectedNotes
        let seconds = notes.reduce(0) { $0 + $1.duration }
        let words = notes.reduce(0) { $0 + Self.wordCount($1.content) }
        return "\(AudioPlayback.timeLabel(seconds)) of audio, \(words.formatted()) words."
    }

    /// Counts without making a substring per word: splitting every note took 200 ms with all 5,000 selected.
    private static func wordCount(_ text: String) -> Int {
        var count = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            // The Unicode property lookup is slow, and nearly every character is ASCII.
            let isSpace = scalar.isASCII ? scalar == " " || (9 ... 13).contains(scalar.value) : scalar.properties.isWhitespace
            if !isSpace, !inWord { count += 1 }
            inWord = !isSpace
        }
        return count
    }
}
