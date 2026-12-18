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
        // Glass cannot sample a backdrop off screen, so the floating controls draw their pre-glass look.
        // An off-screen window is never key, which would draw the tinted Record button gray.
        let content = ContentView().environmentObject(state).withoutGlass().environment(\.controlActiveState, .key)
        let stage = Screenshot.Stage(content, size: CGSize(width: 1120, height: 620), theme: theme, title: "WhisperNotes")
        await stage.settle()
        // Without its scroll background the sidebar list draws no vibrancy, which the rendering would drop.
        let sidebar = SidebarView().environmentObject(state).listStyle(.sidebar).scrollContentBackground(.hidden)
            .environment(\.controlActiveState, .key)
        try await Screenshot.write("main-window", stage, sidebar: sidebar)
    }

    /// The sheet mid-take, drawn from fixed values: no microphone, no model.
    @Test(arguments: Screenshot.Theme.allCases)
    func recording(theme: Screenshot.Theme) async throws {
        let demo = try DemoLibrary()
        let options = TakeOptions()
        options.title = "Platform sync: deploy plan"
        options.folderId = demo.appState.folders.first { $0.name == "Work" }?.id
        let panel = RecordingPanel(
            take: TakeDisplay(isRecording: true, elapsed: "01:27", level: 0.62),
            options: options,
            preview: LivePreview(showing: "We move the staging deploy to Thursday, so QA gets two full days on the new build."),
            onToggle: {}, onCancel: {}
        )
        .environmentObject(demo.appState)
        .environment(\.controlActiveState, .key)
        .background(Color(nsColor: .windowBackgroundColor))
        let stage = Screenshot.Stage(panel, size: CGSize(width: 440, height: 450), theme: theme)
        await stage.settle()
        try await Screenshot.write("recording", stage)
    }

    @Test(arguments: Screenshot.Theme.allCases)
    func markdownFile(theme: Screenshot.Theme) async throws {
        let demo = try DemoLibrary()
        let file = try demo.meetingMarkdown()
        let view = MarkdownFileView(text: file.text)
        let path = file.path as NSString
        let stage = Screenshot.Stage(view, size: CGSize(width: 760, height: 520), theme: theme, title: path.lastPathComponent)
        // Where the file lives with the default notes folder: the note's own folder.
        stage.window.subtitle = "~/Documents/Whisper Notes/" + path.deletingLastPathComponent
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
