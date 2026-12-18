import SwiftUI

public struct ContentView: View {
    @EnvironmentObject var state: AppState

    public init() {}

    private var deleteTitle: String {
        let ids = state.notesToDelete ?? []
        if ids.count == 1, let note = state.transcriptions.first(where: { ids.contains($0.id) }) {
            return "Delete \u{201C}\(note.title)\u{201D}?"
        }
        return "Delete \(ids.count) notes?"
    }

    public var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } content: {
            TranscriptionListView()
                .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 400)
        } detail: {
            if let selected = state.selectedTranscription {
                TranscriptionDetailView(transcription: selected, draft: state.draft)
            } else {
                EmptyDetailView()
            }
        }
        .sheet(isPresented: $state.showRecording, onDismiss: {
            state.reload()
        }, content: {
            RecordingView(capture: state.quickCapture)
        })
        .sheet(isPresented: Binding(
            get: { state.transcriptionRequestNoteId != nil },
            set: { if !$0 { state.transcriptionRequestNoteId = nil } }
        )) {
            if let note = state.transcriptions.first(where: { $0.id == state.transcriptionRequestNoteId }) {
                TranscribeSheet(note: note)
            }
        }
        .alert(
            deleteTitle,
            isPresented: Binding(
                get: { state.notesToDelete != nil },
                set: { if !$0 { state.notesToDelete = nil } }
            )
        ) {
            Button("Delete", role: .destructive) {
                state.executeDeleteNotes()
            }
            Button("Cancel", role: .cancel) {
                state.notesToDelete = nil
            }
        } message: {
            Text("This cannot be undone.")
        }
        .alert(
            "Delete Folder",
            isPresented: Binding(
                get: { state.folderToDelete != nil },
                set: { if !$0 { state.folderToDelete = nil } }
            ),
            presenting: state.folderToDelete
        ) { _ in
            Button("Delete", role: .destructive) {
                state.executeDeleteFolder()
            }
            Button("Cancel", role: .cancel) {
                state.folderToDelete = nil
            }
        } message: { folder in
            Text("Delete folder \"\(folder.name)\"? Transcriptions will be moved to Uncategorized.")
        }
        .alert(
            "Error",
            isPresented: Binding(
                get: { state.errorMessage != nil },
                set: { if !$0 { state.errorMessage = nil } }
            )
        ) {
            Button("OK") { state.errorMessage = nil }
        } message: {
            if let msg = state.errorMessage {
                Text(msg)
            }
        }
    }
}

struct EmptyDetailView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "waveform.circle")
                .font(.system(size: 80))
                .foregroundStyle(.quaternary)

            VStack(spacing: 8) {
                Text("Select a transcription")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(.secondary)
                Text("Or start a new recording to transcribe audio with Whisper")
                    .font(.body)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }

            Button {
                state.showRecording = true
            } label: {
                Label("New Recording", systemImage: "mic.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
            .padding(.top, 4)
            .accessibilityHint("Opens the recording dialog to capture and transcribe audio")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
