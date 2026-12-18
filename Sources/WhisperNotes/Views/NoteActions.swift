import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The actions for one or several notes, shared by the list's context menu and the multiple-selection pane.
struct NoteActions: View {
    let ids: Set<UUID>
    @EnvironmentObject var state: AppState

    var body: some View {
        if !ids.isEmpty {
            FavoriteButton(ids: ids)
            MoveToFolderMenu(ids: ids)
            AddTagMenu(ids: ids)
            Button("Export\u{2026}") { NoteExport.run(ids, state: state) }
            Divider()
            Button(ids.count == 1 ? "Delete\u{2026}" : "Delete \(ids.count) Notes\u{2026}", role: .destructive) {
                state.confirmDeleteNotes(ids)
            }
        }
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

/// One note is saved where the user names it; several go as one file each into a chosen folder.
enum NoteExport {
    @MainActor
    static func run(_ ids: Set<UUID>, state: AppState) {
        if ids.count == 1, let note = state.transcriptions.first(where: { ids.contains($0.id) }) {
            let isOpen = state.selectedTranscriptionId == note.id
            save(title: isOpen ? state.draftTitle : note.title, content: isOpen ? state.draftContent : note.content)
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Export \(ids.count) Notes"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try state.exportNotes(ids, to: url)
            } catch {
                state.errorMessage = "Could not export the notes: \(error.localizedDescription)"
            }
        }
    }

    private static func save(title: String, content: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(title).md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.begin { response in
            if response == .OK, let url = panel.url {
                try? AppState.markdown(title: title, content: content).write(to: url, atomically: true, encoding: .utf8)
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
                FavoriteButton(ids: ids)
                Button("Export\u{2026}") { NoteExport.run(ids, state: state) }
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
        let words = notes.reduce(0) { $0 + $1.content.split(whereSeparator: \.isWhitespace).count }
        return "\(AudioPlayback.timeLabel(seconds)) of audio, \(words.formatted()) words."
    }
}
