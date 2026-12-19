import Foundation
import Testing
@testable import WhisperNotesLib

/// The setting, the Accessibility state Settings shows, and when macOS's prompt is shown.
@MainActor
final class AutoPasteTests {
    let temp: TemporaryDirectory
    let defaults: UserDefaults
    let fake = FakePasteSystem()

    init() throws {
        temp = try TemporaryDirectory()
        defaults = try temp.defaults()
    }

    private func makeAutoPaste() -> AutoPaste {
        AutoPaste(defaults: defaults, system: fake.system)
    }

    @Test func isOffByDefaultAndPastesNothing() {
        let autoPaste = makeAutoPaste()

        #expect(!autoPaste.isOn)
        #expect(autoPaste.target() == nil)
        #expect(autoPaste.paste(textOnClipboard: true, target: 100) == nil)
        #expect(fake.presses == 0)
    }

    @Test func turningItOnAsksForAccessOnlyWhenNotAllowed() {
        fake.allowed = false
        let autoPaste = makeAutoPaste()

        autoPaste.isOn = true
        #expect(fake.prompts == 1)
        #expect(autoPaste.access == .notAllowed)

        autoPaste.isOn = false
        fake.allowed = true
        autoPaste.isOn = true
        #expect(fake.prompts == 1)
        #expect(autoPaste.access == .allowed)
    }

    @Test func theSettingPersists() {
        makeAutoPaste().isOn = true
        #expect(makeAutoPaste().isOn)
    }

    /// An ad hoc signed rebuild looks like a new app to macOS, which then refuses it while showing the old entry on.
    @Test func accessThatWasAllowedAndIsNotAnyMoreIsReportedAsLost() {
        let autoPaste = makeAutoPaste()
        autoPaste.refreshAccess()
        #expect(autoPaste.access == .allowed)

        fake.allowed = false
        let rebuilt = makeAutoPaste()
        rebuilt.refreshAccess()
        #expect(rebuilt.access == .lost)
    }

    /// A paste never shows macOS's prompt: it falls back to the clipboard and says why.
    @Test func aPasteWithoutAccessNeverAsksAndExplains() {
        let autoPaste = makeAutoPaste()
        autoPaste.isOn = true
        fake.allowed = false

        let reason = autoPaste.paste(textOnClipboard: true, target: 100)

        #expect(reason == PasteSkip.accessLost.message)
        #expect(fake.prompts == 0)
        #expect(fake.presses == 0)
    }

    @Test func theTargetIsTheAppInFrontWhenAsked() {
        let autoPaste = makeAutoPaste()
        autoPaste.isOn = true
        fake.frontApp = 42
        #expect(autoPaste.target() == 42)
    }
}
