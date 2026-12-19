import SwiftUI

/// A name typed in place in the sidebar: focused when it appears, saved on Enter (and, by default, when focus leaves
/// it, since `onSubmit` alone misses a click elsewhere), dropped on Esc. `onDone` gets nil when dropped.
struct InlineNameField: View {
    let placeholder: String
    var savesOnFocusLoss = true
    let onDone: (String?) -> Void
    @State private var text: String
    @State private var isDone = false
    @FocusState private var isFocused: Bool

    init(_ placeholder: String, text: String = "", savesOnFocusLoss: Bool = true, onDone: @escaping (String?) -> Void) {
        self.placeholder = placeholder
        self.savesOnFocusLoss = savesOnFocusLoss
        self.onDone = onDone
        _text = State(initialValue: text)
    }

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.roundedBorder)
            .focused($isFocused)
            .task { isFocused = true }
            .onSubmit { finish(text) }
            .onExitCommand { finish(nil) }
            .onChange(of: isFocused) { _, focused in
                if !focused, savesOnFocusLoss {
                    finish(text)
                }
            }
    }

    /// Once: Enter also moves the focus away, which would report the name a second time.
    private func finish(_ value: String?) {
        guard !isDone else { return }
        isDone = true
        onDone(value)
    }
}
