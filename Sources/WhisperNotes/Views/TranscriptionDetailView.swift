import AppKit
import SwiftUI

/// One note: title and text first, quiet facts under the title, the player floating at the foot, actions in the toolbar.
struct TranscriptionDetailView: View {
    let transcription: Transcription
    @ObservedObject var draft: NoteDraft
    @EnvironmentObject var state: AppState
    @State private var showTagPicker = false
    /// Never publishes, so the player's clock and the highlight re-render nothing here.
    @StateObject private var sync = TranscriptSync()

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
            NoteTextEditor(text: $draft.content, sync: sync)
                .padding(.horizontal, 19)
                .padding(.top, 8)
                // Read-only until the text arrives, so no typing can be overwritten by it.
                .disabled(state.isAwaitingText(transcription.id))
                // One text view per note: a shared one kept the last note's typing in its undo stack, and Cmd+Z after
                // switching replayed it on the new note's text.
                .id(transcription.id)
        }
        // A sibling of the editor, never its ancestor: the bar handles Space only while it has focus itself.
        .safeAreaInset(edge: .bottom) {
            if let audio = state.audioURL(for: transcription) {
                AudioPlayerBar(url: audio, playback: sync.playback, hasWordTimings: !draft.words.isEmpty)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .floatingGlass()
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
            }
        }
        .toolbar { toolbar }
        .onChange(of: draft.words, initial: true) { sync.words = draft.words }
        .focusedSceneValue(\.playFromCursor, canPlayFromText ? { sync.playFromCaret() } : nil)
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
                Label(
                    transcription.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                    systemImage: transcription.isFavorite ? "star.fill" : "star"
                )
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

            moreMenu
        }
    }

    private var moreMenu: some View {
        Menu {
            Button("Copy Text") { NoteActions.copy(draft.content) }
            MoveToFolderMenu(ids: [transcription.id])
            ShowInFinderButton(ids: [transcription.id])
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

    private var canPlayFromText: Bool {
        !draft.words.isEmpty && transcription.audioFilename != nil
    }

    private var wordCount: Int {
        draft.content.split(whereSeparator: \.isWhitespace).count
    }
}
