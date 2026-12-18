import SwiftUI

/// Settings section for the personal vocabulary. Edits save on Enter and when a field loses focus,
/// because `onSubmit` alone misses a click elsewhere.
struct VocabularySettingsView: View {
    @EnvironmentObject var state: AppState
    @State private var heard = ""
    @State private var written = ""
    @FocusState private var isHeardFocused: Bool

    var body: some View {
        Section("Vocabulary") {
            Text("Words the transcriber gets wrong the same way each time. Every new transcription writes them your way.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                TextField("Heard", text: $heard)
                    .focused($isHeardFocused)
                Image(systemName: "arrow.right")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Written", text: $written)
                Button("Add", action: add)
                    .disabled(newEntryProblem != nil)
            }
            .labelsHidden()
            .onSubmit(add)

            if !heard.isEmpty, !written.isEmpty, let newEntryProblem {
                problemText(newEntryProblem)
            }

            if state.vocabulary.isEmpty {
                Text("No entries yet. Example: heard “AVS”, written “AWS”.")
                    .foregroundStyle(.secondary)
            }

            ForEach(state.vocabulary) { entry in
                VocabularyRow(entry: entry)
            }
        }
        // Closing Settings with both fields filled is taken as Add, since nothing in Settings needs a Save.
        .onDisappear(perform: add)
    }

    private var newEntryProblem: String? {
        state.vocabularyProblem(heard: heard, written: written)
    }

    private func add() {
        guard state.addVocabularyEntry(heard: heard, written: written) else { return }
        heard = ""
        written = ""
        isHeardFocused = true
    }
}

private struct VocabularyRow: View {
    private enum Field { case heard, written }

    let entry: VocabularyEntry
    @EnvironmentObject var state: AppState
    @State private var heard: String
    @State private var written: String
    @State private var problem: String?
    @FocusState private var focus: Field?

    init(entry: VocabularyEntry) {
        self.entry = entry
        _heard = State(initialValue: entry.heard)
        _written = State(initialValue: entry.written)
    }

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                TextField("Heard", text: $heard)
                    .focused($focus, equals: .heard)
                Image(systemName: "arrow.right")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Written", text: $written)
                    .focused($focus, equals: .written)
                Button {
                    state.deleteVocabularyEntry(entry)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Remove")
                .accessibilityLabel("Remove \(entry.heard)")
            }
            .labelsHidden()
            .onSubmit(commit)
            .onChange(of: focus) { commit() }

            if let problem {
                problemText(problem)
            }
        }
        // The stored entry is trimmed, so the fields show what was saved.
        .onChange(of: entry) {
            heard = entry.heard
            written = entry.written
        }
        .onDisappear(perform: commit)
    }

    /// Saves changed values; invalid ones go back to the stored entry, with the reason below the row.
    private func commit() {
        problem = nil
        guard heard != entry.heard || written != entry.written else { return }
        problem = state.vocabularyProblem(heard: heard, written: written, excluding: entry.id)
        if problem != nil || !state.updateVocabularyEntry(VocabularyEntry(id: entry.id, heard: heard, written: written)) {
            heard = entry.heard
            written = entry.written
        }
    }
}

private func problemText(_ problem: String) -> some View {
    Text(problem)
        .font(.caption)
        .foregroundStyle(.red)
}
