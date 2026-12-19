import AppKit
import Darwin
import SwiftUI
import WhisperNotesLib

@main
struct WhisperNotesApp: App {
    @StateObject private var appState: AppState

    init() {
        if !Database.preflightCheck() {
            let alert = NSAlert()
            alert.messageText = "Cannot Initialize Database"
            alert.informativeText = "WhisperNotes cannot access its data directory in Application Support. "
                + "Please check disk permissions and available storage, then relaunch."
            alert.alertStyle = .critical
            alert.addButton(withTitle: "Quit")
            alert.runModal()
            NSApp.terminate(nil)
        }
        let isSmokeTest = CommandLine.arguments.contains("--cohere-recording-smoke-test")
        // The smoke test and a synthetic library never open the owner's database, audio folder or settings.
        let initialAppState = if isSmokeTest {
            CohereRecordingSmokeTest.makeIsolatedAppState()
        } else if let library = Self.syntheticLibrary() {
            SyntheticLibrary.makeAppState(root: library.root, notes: library.notes)
        } else {
            AppState()
        }
        _appState = StateObject(wrappedValue: initialAppState)

        if isSmokeTest {
            Task { @MainActor in
                await Self.runSmokeTest(appState: initialAppState)
            }
        } else {
            initialAppState.activateQuickCapture()
            SettingsWindow.closeWithMainWindow()
        }
    }

    var body: some Scene {
        WindowGroup(id: QuickCaptureMenu.mainWindowID) {
            ContentView()
                .environmentObject(appState)
                .frame(minWidth: 800, minHeight: 500)
                .sheet(isPresented: Binding(
                    get: { !appState.hasCompletedSetup },
                    set: { _ in }
                )) {
                    LanguageSetupView()
                        .environmentObject(appState)
                        .interactiveDismissDisabled()
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1100, height: 700)
        .commands {
            AppCommands(state: appState)
        }

        Settings {
            SettingsView()
                .environmentObject(appState)
                .background(SettingsWindow.Tracker())
        }

        // A WindowGroup app keeps running when its last window closes, so the shortcut and this item stay available.
        MenuBarExtra {
            QuickCaptureMenu()
                .environmentObject(appState)
        } label: {
            QuickCaptureMenuBarIcon()
                .environmentObject(appState)
        }
    }

    /// `--library <folder> [--notes <count>]` opens a generated library in that folder, for profiling and for trying
    /// the app at scale (see docs/CONTRIBUTING.md).
    private static func syntheticLibrary() -> (root: URL, notes: Int)? {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--library"), flag + 1 < arguments.count else { return nil }
        let notes = arguments.firstIndex(of: "--notes").flatMap { $0 + 1 < arguments.count ? Int(arguments[$0 + 1]) : nil }
        return (URL(fileURLWithPath: arguments[flag + 1], isDirectory: true), notes ?? 5000)
    }

    @MainActor
    private static func runSmokeTest(appState: AppState) async {
        do {
            let result = try await CohereRecordingSmokeTest.run(appState: appState)
            print("SMOKE_TEST_SUCCESS")
            print("markdown=\(result.markdownURL.path)")
            print("transcription=\(result.transcription)")
            fflush(stdout)
            Darwin.exit(0)
        } catch {
            fputs("SMOKE_TEST_FAILURE: \(error.localizedDescription)\n", stderr)
            fflush(stderr)
            Darwin.exit(1)
        }
    }
}
