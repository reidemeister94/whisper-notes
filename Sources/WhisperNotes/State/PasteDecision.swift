import Foundation

/// Whether macOS lets WhisperNotes post keys to other apps (the Accessibility permission).
enum PasteAccess: Equatable {
    case allowed
    case notAllowed
    /// It was allowed once and is not now. The app is signed ad hoc, so macOS sees every rebuild as a new app
    /// and keeps showing the old entry as on while refusing the new build.
    case lost
}

/// Why a quick capture's text was copied but not pasted, in the words the menu bar shows.
enum PasteSkip: Equatable {
    case notAllowed, accessLost, clipboardChanged, appChanged, secureInput

    var message: String {
        switch self {
        case .notAllowed:
            "Copied, not pasted: allow WhisperNotes in System Settings > Privacy & Security > Accessibility."
        case .accessLost:
            "Copied, not pasted: macOS reset the Accessibility access after the app was rebuilt. See Settings > Quick Capture."
        case .clipboardChanged:
            "Not pasted: something else was copied after Stop. The text is in the note."
        case .appChanged:
            "Copied, not pasted: another app came to the front after Stop."
        case .secureInput:
            "Copied, not pasted: a password field or secure keyboard entry was active."
        }
    }
}

/// What is known when a quick capture's text arrives.
struct PasteFacts {
    var isOn: Bool
    /// The text was just copied, so the clipboard holds it and nothing else was copied since Stop.
    var textOnClipboard: Bool
    var appAtStop: pid_t?
    var appNow: pid_t?
    var ownApp: pid_t
    var access: PasteAccess
    var secureInput: Bool
}

/// Paste the text with ⌘V, stay silent, or skip and say why. Pure, so every rule is tested without the permission.
enum PasteDecision: Equatable {
    case paste
    /// Nothing was expected: the setting is off, or WhisperNotes itself was in front, where the note already shows.
    case stay
    case skip(PasteSkip)

    init(_ facts: PasteFacts) {
        guard facts.isOn, let target = facts.appAtStop, target != facts.ownApp else {
            self = .stay
            return
        }
        self = switch facts.access {
        case .notAllowed: .skip(.notAllowed)
        case .lost: .skip(.accessLost)
        case .allowed:
            if !facts.textOnClipboard {
                .skip(.clipboardChanged)
            } else if facts.appNow != target {
                .skip(.appChanged)
            } else if facts.secureInput {
                .skip(.secureInput)
            } else {
                .paste
            }
        }
    }
}
