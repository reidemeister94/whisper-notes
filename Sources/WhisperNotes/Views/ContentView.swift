import SwiftUI

public struct ContentView: View {
    @EnvironmentObject var state: AppState

    public init() {}

    public var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } content: {
            TranscriptionListView()
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 420)
        } detail: {
            detail
        }
        .searchable(text: $state.searchText, placement: .toolbar, prompt: "Search")
        .searchFocus(trigger: state.searchFocusTrigger)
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
        .alert(deleteTitle, isPresented: isAsking(\.notesToDelete)) {
            Button("Delete", role: .destructive) { state.executeDeleteNotes() }
            Button("Cancel", role: .cancel) { state.notesToDelete = nil }
        } message: {
            Text("This cannot be undone.")
        }
        .alert(
            "Delete the folder \u{201C}\(state.folderToDelete?.name ?? "")\u{201D}?",
            isPresented: isAsking(\.folderToDelete)
        ) {
            Button("Delete", role: .destructive) { state.executeDeleteFolder() }
            Button("Cancel", role: .cancel) { state.folderToDelete = nil }
        } message: {
            Text("Its notes move to Uncategorized.")
        }
        .alert(
            "Delete the tag \u{201C}\(state.tagToDelete?.name ?? "")\u{201D}?",
            isPresented: isAsking(\.tagToDelete)
        ) {
            Button("Delete", role: .destructive) { state.executeDeleteTag() }
            Button("Cancel", role: .cancel) { state.tagToDelete = nil }
        } message: {
            Text(Self.tagDeleteMessage(notes: state.tagToDelete.map { state.noteCount(withTag: $0.id) } ?? 0))
        }
        .alert("Something Went Wrong", isPresented: isAsking(\.errorMessage)) {
            Button("OK") { state.errorMessage = nil }
        } message: {
            Text(state.errorMessage ?? "")
        }
    }

    @ViewBuilder private var detail: some View {
        if state.selectedNoteIds.count > 1 {
            MultipleSelectionView()
        } else if let selected = state.selectedTranscription {
            TranscriptionDetailView(transcription: selected, draft: state.draft)
        } else {
            EmptyDetailView()
        }
    }

    static func tagDeleteMessage(notes: Int) -> String {
        switch notes {
        case 0: "No note carries it."
        case 1: "It is removed from 1 note. The note stays."
        default: "It is removed from \(notes) notes. The notes stay."
        }
    }

    private var deleteTitle: String {
        let ids = state.notesToDelete ?? []
        if ids.count == 1, let note = state.transcriptions.first(where: { ids.contains($0.id) }) {
            return "Delete \u{201C}\(note.title)\u{201D}?"
        }
        return "Delete \(ids.count) notes?"
    }

    /// An alert shown while the optional is set; dismissing it clears the value.
    private func isAsking(_ keyPath: ReferenceWritableKeyPath<AppState, (some Any)?>) -> Binding<Bool> {
        Binding(
            get: { state[keyPath: keyPath] != nil },
            set: { if !$0 { state[keyPath: keyPath] = nil } }
        )
    }
}

/// Nothing selected. A new install has no notes: the list column then points at the Record button below it.
struct EmptyDetailView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        if !state.transcriptions.isEmpty {
            ContentUnavailableView("No Note Selected", systemImage: "doc.text", description: Text("Choose a note in the list."))
        }
    }
}
