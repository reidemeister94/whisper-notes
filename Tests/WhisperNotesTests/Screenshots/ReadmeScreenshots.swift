import AppKit
import SwiftUI
import Testing
@testable import WhisperNotesLib

/// The README images, rendered from the real views on fictional data. Run with `make screenshots`;
/// `make test` skips the suite.
@MainActor
@Suite(.enabled(if: Screenshot.outputDirectory != nil), .serialized)
struct ReadmeScreenshots {
    init() {
        _ = NSApplication.shared
    }

    @Test(arguments: Screenshot.Theme.allCases)
    func mainWindow(theme: Screenshot.Theme) async throws {
        let demo = try DemoLibrary()
        let state = demo.appState
        // The selected sidebar row is drawn with a material that the off-screen rendering shows as black.
        state.sidebarSelection = nil
        state.selectedTranscriptionId = DemoLibrary.meetingId
        let content = ContentView().environmentObject(state)
        let stage = Screenshot.Stage(content, size: CGSize(width: 1120, height: 620), theme: theme, title: "WhisperNotes")
        await stage.settle()
        // Without its scroll background the sidebar list draws no vibrancy, which the rendering would drop.
        let sidebar = SidebarView().environmentObject(state).listStyle(.sidebar).scrollContentBackground(.hidden)
        try await Screenshot.write("main-window", stage, sidebar: sidebar)
    }

    @Test(arguments: Screenshot.Theme.allCases)
    func markdownFile(theme: Screenshot.Theme) async throws {
        let demo = try DemoLibrary()
        let file = try demo.meetingMarkdown()
        let view = MarkdownFileView(text: file.text)
        let stage = Screenshot.Stage(view, size: CGSize(width: 760, height: 520), theme: theme, title: file.name)
        // Where the file lives with the default notes folder.
        stage.window.subtitle = "~/Documents/Whisper Notes/Work"
        await stage.settle()
        try await Screenshot.write("markdown-file", stage)
    }
}

/// The exported file as a plain text editor shows it: front matter dimmed, the title in bold.
private struct MarkdownFileView: View {
    let text: String

    var body: some View {
        Text(styled)
            .font(.system(size: 13, design: .monospaced))
            .lineSpacing(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
            .background(Color(nsColor: .textBackgroundColor))
    }

    private var styled: AttributedString {
        var result = AttributedString()
        var inFrontMatter = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var piece = AttributedString(line + "\n")
            if line == "---" {
                inFrontMatter.toggle()
                piece.foregroundColor = .secondary
            } else if inFrontMatter {
                piece.foregroundColor = .secondary
            } else if line.hasPrefix("# ") {
                piece.font = .system(size: 13, weight: .bold, design: .monospaced)
            }
            result += piece
        }
        return result
    }
}
