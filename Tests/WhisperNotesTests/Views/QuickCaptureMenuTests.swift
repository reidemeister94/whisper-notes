import Testing
@testable import WhisperNotesLib

struct QuickCaptureMenuTests {
    /// After an app update the model is still on disk; "not installed" sent the user to download 4 GB again.
    @Test(arguments: [
        (BackendStatus.ready, "Ready"),
        (.notInstalled, "Speech model not installed"),
        (.outdated, "Speech model needs an update"),
        (.settingUp, "Installing the speech model\u{2026}"),
        (.scriptMissing, "Speech components missing"),
    ])
    func theMenuSaysWhatTheSpeechModelNeeds(status: BackendStatus, label: String) {
        #expect(status.menuLabel == label)
    }
}
