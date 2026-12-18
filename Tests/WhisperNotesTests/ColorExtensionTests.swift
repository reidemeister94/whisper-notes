import SwiftUI
import Testing
@testable import WhisperNotesLib

struct ColorExtensionTests {
    @Test func hexWithHash() {
        let color = Color(hex: "#FF0000")
        _ = color // No crash = success
    }

    @Test func hexWithoutHash() {
        let color = Color(hex: "00FF00")
        _ = color
    }

    @Test func shortHexDoesNotCrash() {
        let color = Color(hex: "FFF")
        _ = color
    }

    @Test func emptyStringDoesNotCrash() {
        let color = Color(hex: "")
        _ = color
    }

    @Test func allPresetColorsParseWithoutCrash() {
        for hex in Tag.presetColors {
            _ = Color(hex: hex)
        }
    }
}
