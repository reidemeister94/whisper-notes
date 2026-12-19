import AppKit
import SwiftUI

/// The note's text view. SwiftUI's TextEditor gives no access to clicks, the context menu or the layout manager,
/// which playing from a word and highlighting it need; this is the same AppKit text view with those hooks.
/// Disable it with `.disabled(_:)`, like any control.
struct NoteTextEditor: NSViewRepresentable {
    @Binding var text: String
    let sync: TranscriptSync

    static let font = NSFont.preferredFont(forTextStyle: .body)

    static let attributes: [NSAttributedString.Key: Any] = {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3.5
        return [.font: font, .paragraphStyle: paragraph, .foregroundColor: NSColor.labelColor]
    }()

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1, for the layout manager's temporary attributes that draw the highlight.
        let textView = TranscriptTextView(usingTextLayoutManager: false)
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.typingAttributes = Self.attributes
        textView.setAccessibilityLabel("Note text")
        textView.delegate = context.coordinator
        textView.sync = sync
        Self.replaceText(of: textView, with: text)

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView
        sync.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? TranscriptTextView else { return }
        let isEnabled = context.environment.isEnabled
        if textView.isEditable != isEnabled {
            textView.isEditable = isEnabled
            textView.textColor = isEnabled ? .labelColor : .disabledControlTextColor
        }
        // Typed text comes back through the binding unchanged; only a change made elsewhere (the transcript
        // arriving, a test) replaces it. Never while the input method holds marked text.
        if textView.string != text, !textView.hasMarkedText() {
            Self.replaceText(of: textView, with: text)
            context.coordinator.undoManager.removeAllActions()
            sync.textDidChange()
        }
        if sync.textView !== textView {
            sync.textView = textView
        }
    }

    private static func replaceText(of textView: NSTextView, with text: String) {
        textView.string = text
        var attributes = Self.attributes
        attributes[.foregroundColor] = textView.isEditable ? NSColor.labelColor : NSColor.disabledControlTextColor
        textView.textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: (text as NSString).length))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteTextEditor
        /// One per text view, and the editor is one text view per note: Cmd+Z never reaches another note's edits.
        let undoManager = UndoManager()

        init(_ parent: NoteTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            parent.sync.textDidChange()
        }

        func undoManager(for _: NSTextView) -> UndoManager? {
            undoManager
        }
    }
}

/// Option-click and the context menu's "Play from Here" play the note's audio from the word under the pointer;
/// VoiceOver's actions and Play from Cursor (⌘↩) play from the insertion point. A plain click edits as always.
final class TranscriptTextView: NSTextView {
    weak var sync: TranscriptSync?

    /// The click places the insertion point first, as any click does, so ⌥-drag still selects a block.
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard event.modifierFlags.contains(.option), event.clickCount == 1, selectedRange().length == 0,
              let sync, sync.hasTimings
        else { return }
        sync.play(fromCharacter: selectedRange().location)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        guard let menu, let sync, sync.hasTimings else { return menu }
        let item = NSMenuItem(title: "Play from Here", action: #selector(playFromMenu(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        menu.insertItem(.separator(), at: 0)
        menu.insertItem(item, at: 0)
        return menu
    }

    @objc private func playFromMenu(_ item: NSMenuItem) {
        guard let index = item.representedObject as? Int else { return }
        sync?.play(fromCharacter: index)
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let sync, sync.hasTimings else { return super.accessibilityCustomActions() }
        let play = NSAccessibilityCustomAction(name: "Play from Here") { [weak self] in
            MainActor.assumeIsolated { self?.sync?.playFromCaret() }
            return true
        }
        return [play] + (super.accessibilityCustomActions() ?? [])
    }
}
