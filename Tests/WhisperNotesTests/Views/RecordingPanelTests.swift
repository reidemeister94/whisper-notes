import SwiftUI
import Testing
@testable import WhisperNotesLib

struct RecordingPanelTests {
    /// Esc is pressed by reflex, to leave a field or close a sheet; while recording it must not discard the take.
    @Test func escapeDoesNotCancelARunningTake() {
        let recording = TakeDisplay(isRecording: true, elapsed: "00:05", level: 0.3)
        #expect(recording.cancelShortcut == nil)
    }

    @Test func escapeClosesTheSheetWhenNothingIsRecorded() {
        let idle = TakeDisplay(isRecording: false, elapsed: "00:00", level: 0)
        #expect(idle.cancelShortcut?.key == .escape)
    }
}
