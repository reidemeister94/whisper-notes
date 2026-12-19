import Testing
@testable import WhisperNotesLib

struct SettingsWindowTests {
    @Test func closingTheLastMainWindowClosesSettings() {
        #expect(SettingsWindow.closesWithMainWindow(closing: "main-AppWindow-1", remaining: ["main-AppWindow-1", "settings"]))
    }

    @Test func anotherMainWindowKeepsSettingsOpen() {
        #expect(!SettingsWindow.closesWithMainWindow(
            closing: "main-AppWindow-1",
            remaining: ["main-AppWindow-1", "main-AppWindow-2", "settings"]
        ))
    }

    @Test func closingAnotherWindowKeepsSettingsOpen() {
        #expect(!SettingsWindow.closesWithMainWindow(closing: "settings", remaining: ["main-AppWindow-1", "settings"]))
    }
}
