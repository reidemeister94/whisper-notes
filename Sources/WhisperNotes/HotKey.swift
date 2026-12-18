import AppKit
import Carbon.HIToolbox

/// A key with modifiers that works from any app. The key name is kept from the press that recorded it,
/// so it shows as the user's keyboard layout labels it.
struct HotKeyShortcut: Codable, Equatable {
    let keyCode: UInt16
    let modifierFlags: UInt
    let key: String

    /// Not a macOS default: Control-Space and Control-Option-Space switch input sources, Command-Space is Spotlight,
    /// Option-Command-Space is Finder search and Control-Command-Space is the Character Viewer.
    static let `default` = HotKeyShortcut(
        keyCode: UInt16(kVK_Space), modifierFlags: NSEvent.ModifierFlags([.control, .shift]).rawValue, key: "Space"
    )

    private static let keyNames: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Delete: "Delete", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    private init(keyCode: UInt16, modifierFlags: UInt, key: String) {
        self.keyCode = keyCode
        self.modifierFlags = modifierFlags
        self.key = key
    }

    /// Nil without Command or Control: such a hot key would swallow typed characters (Option and Shift make
    /// letters such as Ø), and macOS 15 refuses to register one that has only Option or Shift.
    init?(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String?) {
        let flags = modifiers.intersection([.command, .control, .option, .shift])
        guard !flags.isDisjoint(with: [.command, .control]) else { return nil }
        let name = Self.keyNames[Int(keyCode)] ?? characters?.uppercased() ?? ""
        self.init(keyCode: keyCode, modifierFlags: flags.rawValue, key: name.isEmpty ? "Key \(keyCode)" : name)
    }

    private var flags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifierFlags)
    }

    var displayString: String {
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.filter { flags.contains($0.0) }.map(\.1).joined() + key
    }

    var carbonModifiers: UInt32 {
        let pairs: [(NSEvent.ModifierFlags, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        return UInt32(pairs.filter { flags.contains($0.0) }.reduce(0) { $0 | $1.1 })
    }

    /// Stored as JSON, where `null` means the user turned the shortcut off and no value means the default.
    static func encode(_ shortcut: HotKeyShortcut?) -> Data {
        (try? JSONEncoder().encode(shortcut)) ?? Data()
    }

    static func decode(_ data: Data?) -> HotKeyShortcut? {
        guard let data else { return .default }
        // Not `try?`: it would flatten a stored `null` into the same nil as unreadable data.
        do {
            return try JSONDecoder().decode(HotKeyShortcut?.self, from: data)
        } catch {
            return .default
        }
    }
}

/// A system-wide hot key through Carbon's `RegisterEventHotKey`. Unlike an event tap or a global `NSEvent`
/// monitor it observes no other keys, so macOS asks for neither Accessibility nor Input Monitoring.
final class GlobalHotKey {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: @MainActor () -> Void

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // Application-target handlers run on the main thread.
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { hotKey.action() }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    deinit {
        unregister()
        if let handler {
            RemoveEventHandler(handler)
        }
    }

    /// Replaces the registered shortcut; nil turns it off. Returns false when macOS refuses the combination,
    /// for example because another app already holds it.
    func register(_ shortcut: HotKeyShortcut?) -> Bool {
        unregister()
        guard let shortcut else { return true }
        let id = EventHotKeyID(signature: OSType(0x574E_5143), id: 1) // "WNQC"
        return RegisterEventHotKey(
            UInt32(shortcut.keyCode), shortcut.carbonModifiers, id, GetApplicationEventTarget(), 0, &hotKey
        ) == noErr
    }

    private func unregister() {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
        }
        hotKey = nil
    }
}
