import AppKit
import Carbon.HIToolbox
import Testing
@testable import WhisperNotesLib

struct HotKeyShortcutTests {
    @Test func theDefaultIsControlShiftSpace() {
        let shortcut = HotKeyShortcut.default
        #expect(shortcut.keyCode == UInt16(kVK_Space))
        #expect(shortcut.displayString == "⌃⇧Space")
        #expect(shortcut.carbonModifiers == UInt32(controlKey | shiftKey))
    }

    @Test func aKeyPressBecomesAShortcutWithItsKeyName() throws {
        let shortcut = try #require(HotKeyShortcut(keyCode: UInt16(kVK_ANSI_R), modifiers: [.command, .option], characters: "r"))
        #expect(shortcut.displayString == "⌥⌘R")
        #expect(shortcut.carbonModifiers == UInt32(cmdKey | optionKey))
    }

    @Test func modifiersAreShownInApplesOrder() throws {
        let shortcut = try #require(HotKeyShortcut(
            keyCode: UInt16(kVK_ANSI_M), modifiers: [.command, .shift, .option, .control], characters: "m"
        ))
        #expect(shortcut.displayString == "⌃⌥⇧⌘M")
    }

    @Test func specialKeysHaveNames() throws {
        let f5 = try #require(HotKeyShortcut(keyCode: UInt16(kVK_F5), modifiers: .control, characters: "\u{F708}"))
        let left = try #require(HotKeyShortcut(keyCode: UInt16(kVK_LeftArrow), modifiers: .command, characters: "\u{F702}"))
        #expect(f5.displayString == "⌃F5")
        #expect(left.displayString == "⌘←")
    }

    /// Without Command or Control a hot key would steal typed characters, and macOS 15 refuses Option or
    /// Shift alone.
    @Test func aShortcutNeedsCommandOrControl() {
        #expect(HotKeyShortcut(keyCode: UInt16(kVK_ANSI_A), modifiers: [], characters: "a") == nil)
        #expect(HotKeyShortcut(keyCode: UInt16(kVK_ANSI_A), modifiers: [.option, .shift], characters: "a") == nil)
        #expect(HotKeyShortcut(keyCode: UInt16(kVK_ANSI_A), modifiers: .control, characters: "a") != nil)
    }

    @Test func deviceDependentFlagsAreIgnored() throws {
        let shortcut = try #require(HotKeyShortcut(
            keyCode: UInt16(kVK_Space), modifiers: [.control, .shift, .capsLock, .numericPad], characters: " "
        ))
        #expect(shortcut == .default)
    }

    @Test func survivesAStoreAndLoadAndCanBeTurnedOff() throws {
        let shortcut = try #require(HotKeyShortcut(keyCode: UInt16(kVK_ANSI_R), modifiers: .command, characters: "r"))
        #expect(HotKeyShortcut.decode(HotKeyShortcut.encode(shortcut)) == shortcut)
        #expect(HotKeyShortcut.decode(HotKeyShortcut.encode(nil)) == nil)
        #expect(HotKeyShortcut.decode(nil) == .default)
        #expect(HotKeyShortcut.decode(Data("garbage".utf8)) == .default)
    }
}
