import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine

/// The system calls behind pasting into another app. The app uses `live`; tests pass closures, so they need no
/// permission and post no key.
struct PasteSystem {
    var frontApp: @MainActor () -> pid_t?
    var ownApp: pid_t
    var isAllowed: @MainActor () -> Bool
    /// Shows macOS's own Accessibility prompt, which also adds the app to the list in System Settings.
    var askForAccess: @MainActor () -> Void
    var secureInput: @MainActor () -> Bool
    var pressPaste: @MainActor () -> Void

    static var live: PasteSystem {
        PasteSystem(
            frontApp: { NSWorkspace.shared.frontmostApplication?.processIdentifier },
            ownApp: ProcessInfo.processInfo.processIdentifier,
            isAllowed: { AXIsProcessTrusted() },
            // The literal value of `kAXTrustedCheckOptionPrompt`, a C global that Swift 6 refuses to read.
            askForAccess: { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) },
            secureInput: { IsSecureEventInputEnabled() || focusedFieldIsSecure() },
            pressPaste: pressCommandV
        )
    }

    static let accessibilitySettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")

    /// Most password fields turn on secure input, which `IsSecureEventInputEnabled` reports; this catches the rest
    /// when the app exposes its focused element. The timeout bounds the wait on an app that does not answer.
    private static func focusedFieldIsSecure() -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return false }
        var subrole: CFTypeRef?
        // The type ID was checked above, so the cast cannot fail.
        // swiftlint:disable:next force_cast
        AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXSubroleAttribute as CFString, &subrole)
        return subrole as? String == kAXSecureTextFieldSubrole
    }

    /// The flags are set on the events, so a modifier the user still holds does not turn ⌘V into another command.
    private static func pressCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let key = CGKeyCode(kVK_ANSI_V)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            event?.flags = .maskCommand
            event?.post(tap: .cgSessionEventTap)
        }
    }
}

/// The opt-in "paste into the app you were using" of quick capture: its setting, the Accessibility state Settings
/// shows, and the paste itself. `QuickCapture` owns it and calls it after copying a quick capture's text.
@MainActor
final class AutoPaste: ObservableObject {
    @Published var isOn: Bool {
        didSet {
            defaults?.set(isOn, forKey: Self.onKey)
            // Asked only here, when the user turns the setting on, never at a paste.
            if isOn, !system.isAllowed() {
                system.askForAccess()
            }
            refreshAccess()
        }
    }

    @Published private(set) var access = PasteAccess.notAllowed

    private static let onKey = "pasteQuickCaptureText"
    private static let allowedBeforeKey = "pasteAccessWasAllowed"
    private let defaults: UserDefaults?
    private let system: PasteSystem

    init(defaults: UserDefaults?, system: PasteSystem) {
        self.defaults = defaults
        self.system = system
        isOn = defaults?.bool(forKey: Self.onKey) ?? false
    }

    /// Read again whenever Settings appears or the app comes back from System Settings: macOS sends no notice.
    func refreshAccess() {
        if system.isAllowed() {
            defaults?.set(true, forKey: Self.allowedBeforeKey)
            access = .allowed
        } else {
            access = defaults?.bool(forKey: Self.allowedBeforeKey) == true ? .lost : .notAllowed
        }
    }

    /// The app in front at Stop, the one the text will go to; nil while the setting is off.
    func target() -> pid_t? {
        isOn ? system.frontApp() : nil
    }

    /// Called right after the text was copied (or not, when the clipboard changed since Stop). Pastes when every
    /// rule allows it and returns why not when the user expected a paste.
    func paste(textOnClipboard: Bool, target: pid_t?) -> String? {
        guard isOn, target != nil else { return nil }
        refreshAccess()
        let facts = PasteFacts(
            isOn: isOn, textOnClipboard: textOnClipboard, appAtStop: target, appNow: system.frontApp(),
            ownApp: system.ownApp, access: access, secureInput: access == .allowed && system.secureInput()
        )
        switch PasteDecision(facts) {
        case .paste:
            system.pressPaste()
            return nil
        case .stay:
            return nil
        case let .skip(reason):
            return reason.message
        }
    }
}
