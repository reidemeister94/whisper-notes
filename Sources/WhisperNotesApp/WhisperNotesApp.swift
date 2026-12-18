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
        // The smoke test never opens the owner's database, audio folder or settings.
        let initialAppState = isSmokeTest ? CohereRecordingSmokeTest.makeIsolatedAppState() : AppState()
        _appState = StateObject(wrappedValue: initialAppState)

        if isSmokeTest {
            Task { @MainActor in
                await Self.runSmokeTest(appState: initialAppState)
            }
        } else {
            initialAppState.activateQuickCapture()
        }
    }

    private var isFolderSelected: Bool {
        if case let .folder(id) = appState.sidebarSelection,
           id != SidebarSelection.uncategorizedFolderID
        {
            return appState.folders.contains { $0.id == id }
        }
        return false
    }

    private var favoriteMenuLabel: String {
        appState.selectedTranscription?.isFavorite == true
            ? "Remove from Favorites"
            : "Add to Favorites"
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
            CommandGroup(replacing: .newItem) {
                Button("New Recording") {
                    appState.showRecording = true
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("New Folder") {
                    appState.createFolder(name: "New Folder")
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("Import Audio…") {
                    appState.chooseAudioToImport()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            }

            CommandGroup(after: .pasteboard) {
                Button("Delete") {
                    appState.deleteSelectedItem()
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(appState.selectedTranscription == nil && !isFolderSelected)
            }

            CommandGroup(before: .textEditing) {
                Button("Find") {
                    appState.searchFocusTrigger += 1
                }
                .keyboardShortcut("f", modifiers: .command)
            }

            CommandGroup(after: .toolbar) {
                Button(favoriteMenuLabel) {
                    appState.toggleFavoriteSelected()
                }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(appState.selectedTranscription == nil)
            }
        }

        Settings {
            SettingsView()
                .environmentObject(appState)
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
