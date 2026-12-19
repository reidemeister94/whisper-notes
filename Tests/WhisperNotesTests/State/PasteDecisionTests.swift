import Foundation
import Testing
@testable import WhisperNotesLib

/// Every rule of pasting a quick capture's text, without the permission or a real key press.
struct PasteDecisionTests {
    let slack: pid_t = 100
    let mail: pid_t = 200
    let whisperNotes: pid_t = 300

    /// Everything allows the paste; each test changes one fact.
    private func facts() -> PasteFacts {
        PasteFacts(
            isOn: true, textOnClipboard: true, appAtStop: slack, appNow: slack, ownApp: whisperNotes,
            access: .allowed, secureInput: false
        )
    }

    @Test func pastesWhenTheSameAppIsInFrontAndTheClipboardHoldsTheText() {
        #expect(PasteDecision(facts()) == .paste)
    }

    @Test func staysSilentWhenTheSettingIsOff() {
        var facts = facts()
        facts.isOn = false
        #expect(PasteDecision(facts) == .stay)
    }

    /// The note already shows in the app; pasting would type the text into whatever field of the app has focus.
    @Test func neverPastesIntoWhisperNotesItself() {
        var facts = facts()
        facts.appAtStop = whisperNotes
        facts.appNow = whisperNotes
        #expect(PasteDecision(facts) == .stay)
    }

    @Test func staysSilentWhenNoAppWasInFrontAtStop() {
        var facts = facts()
        facts.appAtStop = nil
        #expect(PasteDecision(facts) == .stay)
    }

    @Test func skipsWhenAnotherAppCameToTheFront() {
        var facts = facts()
        facts.appNow = mail
        #expect(PasteDecision(facts) == .skip(.appChanged))
    }

    @Test func skipsWhenWhisperNotesCameToTheFront() {
        var facts = facts()
        facts.appNow = whisperNotes
        #expect(PasteDecision(facts) == .skip(.appChanged))
    }

    /// Without the copy the clipboard holds what the user copied after Stop, and ⌘V would paste that.
    @Test func skipsWhenTheTextWasNotCopied() {
        var facts = facts()
        facts.textOnClipboard = false
        #expect(PasteDecision(facts) == .skip(.clipboardChanged))
    }

    @Test func skipsWhenAPasswordFieldMayHaveFocus() {
        var facts = facts()
        facts.secureInput = true
        #expect(PasteDecision(facts) == .skip(.secureInput))
    }

    /// Without the permission nothing else can work, so that is what the user hears first.
    @Test(arguments: [(PasteAccess.notAllowed, PasteSkip.notAllowed), (.lost, .accessLost)])
    func withoutAccessSaysSoBeforeAnyOtherReason(access: PasteAccess, reason: PasteSkip) {
        var facts = facts()
        facts.access = access
        facts.appNow = mail
        facts.textOnClipboard = false
        #expect(PasteDecision(facts) == .skip(reason))
    }

    @Test func everyReasonHasItsOwnMessage() {
        let reasons: [PasteSkip] = [.notAllowed, .accessLost, .clipboardChanged, .appChanged, .secureInput]
        #expect(Set(reasons.map(\.message)).count == reasons.count)
    }
}
