import Foundation
@testable import WhisperNotesLib

/// Stands in for the front app, the Accessibility permission, secure input and the ⌘V press.
@MainActor
final class FakePasteSystem {
    static let ownApp: pid_t = 300
    var frontApp: pid_t? = 100
    var allowed = true
    var secureInput = false
    private(set) var prompts = 0
    private(set) var presses = 0
    /// Runs at each press, so a test can record the order of copy and paste.
    var onPress: () -> Void = {}

    var system: PasteSystem {
        PasteSystem(
            frontApp: { [weak self] in self?.frontApp },
            ownApp: Self.ownApp,
            isAllowed: { [weak self] in self?.allowed ?? false },
            askForAccess: { [weak self] in self?.prompts += 1 },
            secureInput: { [weak self] in self?.secureInput ?? false },
            pressPaste: { [weak self] in
                self?.presses += 1
                self?.onPress()
            }
        )
    }
}
