import AppKit
import SwiftUI

/// One note: title and text first, quiet facts under the title, the player floating at the foot, actions in the toolbar.
struct TranscriptionDetailView: View {
    let transcription: Transcription
    @ObservedObject var draft: NoteDraft
    @EnvironmentObject var state: AppState
    @State private var showTagPicker = false

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .long
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            TranscriptionStatusBanner(note: transcription)
            TextEditor(text: $draft.content)
                .font(.body)
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 19)
                .padding(.top, 8)
                // Read-only until the text arrives, so no typing can be overwritten by it.
                .disabled(state.isAwaitingText(transcription.id))
        }
        // A sibling of the editor, never its ancestor: the bar handles Space only while it has focus itself.
        .safeAreaInset(edge: .bottom) {
            if let audio = state.audioURL(for: transcription) {
                AudioPlayerBar(url: audio)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .floatingGlass()
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
            }
        }
        .toolbar { toolbar }
        .onDisappear { state.flushDraft() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Title", text: $draft.title)
                .font(.title.weight(.semibold))
                .textFieldStyle(.plain)
                .onSubmit { state.flushDraft() }
            facts
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 8)
    }

    /// Date, length, words and tags on one quiet line.
    private var facts: some View {
        HStack(spacing: 6) {
            Text(Self.dateFormatter.string(from: transcription.createdAt))
            if transcription.duration > 0 {
                Text("\u{00B7}")
                Text(AudioPlayback.timeLabel(transcription.duration)).monospacedDigit()
            }
            Text("\u{00B7}")
            Text(wordCount == 1 ? "1 word" : "\(wordCount) words")
            ForEach(transcription.tags) { tag in
                HStack(spacing: 3) {
                    Circle().fill(Color(hex: tag.color)).frame(width: 7, height: 7)
                    Text(tag.name)
                }
                .padding(.leading, 6)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button {
                state.toggleFavorite(transcription)
            } label: {
                Label("Favorite", systemImage: transcription.isFavorite ? "star.fill" : "star")
            }
            .help(transcription.isFavorite ? "Remove from Favorites (\u{2318}D)" : "Add to Favorites (\u{2318}D)")

            Button {
                showTagPicker.toggle()
            } label: {
                Label("Tags", systemImage: "tag")
            }
            .help("Tags")
            .popover(isPresented: $showTagPicker, arrowEdge: .bottom) {
                TagPickerView(transcription: transcription)
                    .frame(width: 280, height: 300)
            }

            Button {
                NoteExport.run([transcription.id], state: state)
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .help("Export as Markdown")

            moreMenu
        }
    }

    private var moreMenu: some View {
        Menu {
            Button("Copy Text") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(draft.content, forType: .string)
            }
            MoveToFolderMenu(ids: [transcription.id])
            Button("Show Markdown File in Finder") { reveal(markdownURL) }
            Button("Show Audio File in Finder") { reveal(state.audioURL(for: transcription)) }
                .disabled(state.audioURL(for: transcription) == nil)
            Button("Transcribe Again\u{2026}") {
                state.transcriptionRequestNoteId = transcription.id
            }
            .disabled(transcription.audioFilename == nil || state.isAwaitingText(transcription.id))
            Divider()
            Button("Delete\u{2026}", role: .destructive) {
                state.confirmDeleteNotes([transcription.id])
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .menuIndicator(.hidden)
        .help("More")
    }

    private var wordCount: Int {
        draft.content.split(whereSeparator: \.isWhitespace).count
    }

    private var markdownURL: URL {
        state.notesFolder.fileURL(for: transcription, folderName: state.folderName(for: transcription.folderId))
    }

    /// Selects the file itself in Finder, so the user lands on this note and not on a folder of files.
    private func reveal(_ url: URL?) {
        guard let url else { return }
        state.flushDraft()
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
