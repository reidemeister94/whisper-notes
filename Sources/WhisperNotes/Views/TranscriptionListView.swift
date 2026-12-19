import AppKit
import SwiftUI

struct TranscriptionListView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let notes = state.filteredTranscriptions
        List(selection: $state.selectedNoteIds) {
            ForEach(notes) { note in
                TranscriptionRow(transcription: note)
                    .tag(note.id)
                    .draggable(state.dragPayload(for: note.id)) {
                        DragPreview(count: state.selectedNoteIds.contains(note.id) ? state.selectedNoteIds.count : 1)
                    }
            }
        }
        .listStyle(.inset)
        .contextMenu(forSelectionType: UUID.self) { ids in
            NoteActions(ids: ids)
        }
        .onDeleteCommand { state.confirmDeleteNotes(state.selectedNoteIds) }
        // Cmd+C with the list focused copies the selected notes' text; a focused field copies its own selection.
        .onCopyCommand {
            state.selectedNoteIds.isEmpty ? [] : [NSItemProvider(object: state.copiedText(of: state.selectedNoteIds) as NSString)]
        }
        // Cmd+A with the list focused; a focused text field or the editor handles it first and selects its text.
        .onCommand(#selector(NSResponder.selectAll(_:))) { state.selectAllNotes() }
        .overlay {
            if notes.isEmpty {
                emptyState
            }
        }
        .safeAreaInset(edge: .bottom) {
            RecordControl(capture: state.quickCapture)
                .padding(.bottom, 16)
        }
        // Finder files arrive as URLs; a note dragged onto its own list is a String and is not accepted here.
        .dropDestination(for: URL.self) { urls, _ in
            let audio = AppState.audioFiles(in: urls)
            state.importAudio(audio)
            return !audio.isEmpty
        }
        .navigationTitle(title)
    }

    @ViewBuilder private var emptyState: some View {
        if !state.searchText.isEmpty {
            ContentUnavailableView.search(text: state.searchText)
        } else if state.transcriptions.isEmpty {
            ContentUnavailableView {
                Label("No Notes Yet", systemImage: "waveform")
            } description: {
                Text("Press Record below, or \u{2318}N, and start speaking. The note is written down on this Mac.")
            }
        } else {
            ContentUnavailableView("No Notes Here", systemImage: "tray")
        }
    }

    private var title: String {
        switch state.sidebarSelection {
        case .all, nil: "All Notes"
        case .favorites: "Favorites"
        case .recent: "Recent"
        case let .folder(id): state.folderName(for: id) ?? "Uncategorized"
        case let .tag(id): state.tags.first { $0.id == id }?.name ?? "Tag"
        }
    }
}

private struct DragPreview: View {
    let count: Int

    var body: some View {
        Label(count == 1 ? "1 note" : "\(count) notes", systemImage: count == 1 ? "doc.text" : "doc.on.doc")
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
    }
}

struct TranscriptionRow: View {
    let transcription: Transcription
    @EnvironmentObject var state: AppState

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        return f
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(transcription.title.isEmpty ? "Untitled" : transcription.title)
                    .font(.headline)
                    .foregroundStyle(transcription.title.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                TranscriptionRowBadge(note: transcription)
                if transcription.isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                        .accessibilityLabel("Favorite")
                }
            }

            HStack(spacing: 6) {
                Text(date)
                    .monospacedDigit()
                Text(transcription.preview.isEmpty ? "No text" : transcription.preview)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .font(.subheadline)

            if !transcription.tags.isEmpty || showsFolder {
                details
            }
        }
        .padding(.vertical, 4)
    }

    /// Folder and tags, quiet; the folder only where the list mixes folders.
    private var details: some View {
        HStack(spacing: 8) {
            if showsFolder, let name = state.folderName(for: transcription.folderId) {
                Label(name, systemImage: "folder")
            }
            ForEach(transcription.tags.prefix(3)) { tag in
                HStack(spacing: 3) {
                    Circle().fill(Color(hex: tag.color)).frame(width: 7, height: 7)
                    Text(tag.name)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private var showsFolder: Bool {
        guard transcription.folderId != nil else { return false }
        if case .folder = state.sidebarSelection { return false }
        return true
    }

    private var date: String {
        Calendar.current.isDateInToday(transcription.createdAt)
            ? Self.timeFormatter.string(from: transcription.createdAt)
            : Self.dateFormatter.string(from: transcription.createdAt)
    }
}
