---
type: decision
description: Why a quick capture can paste its text into the app that was in front at Stop, when it refuses to, and why the clipboard keeps the text afterwards.
status: active
archived: false
work_status: completed
---

# Paste a quick capture's text into the app in front

## Why this work mattered

The owner dictates with Control+Shift+Space from Slack, Mail, a terminal or an editor. When the text arrived it was saved as a note and copied to the clipboard, and the owner still had to press ⌘V by hand, every time, in the same place where the dictation started. The new setting "Paste the text into the app you were using", off by default, does that last step.

## How it behaves

When the owner presses the shortcut to stop, the app notes which app is in front, say Slack. The note is saved at once, exactly as before, and transcription runs in the background. When the text arrives it is copied as before, and then, if Slack is still the app in front, WhisperNotes presses ⌘V for the owner, and the text lands in whatever Slack field has the cursor. If anything is off, the text is only copied, and the menu bar icon turns to a warning that says why, for example "Copied, not pasted: another app came to the front after Stop". The owner can then press ⌘V by hand, or open the menu's Copy Text, and the note always has the text.

## Decisions

**The paste goes through the copy, and the clipboard keeps the text.** We considered putting the owner's previous clipboard back after the paste, and chose not to. First, the copy setting already puts the text on the clipboard today, and the rule from the UX audit already protects what matters: the text is copied only when nothing was copied since Stop, so the paste can only ever replace something copied before the dictation began, which the copy alone replaces too. Second, a synthetic ⌘V is read by the other app whenever it handles the key, not at a moment we can observe; restoring after a guessed delay is the classic cause of dictation tools pasting the old clipboard instead of the text. Third, a clipboard can hold images, files, rich text and data that an app provides only on request, which cannot be copied back faithfully. Fourth, if the paste lands in the wrong field or the app ignores it, ⌘V by hand still works. The note always keeps the text, so nothing is lost either way. For the same reason the paste toggle is disabled while the copy toggle is off: without the copy there is nothing to paste.

**When it refuses to paste.** The decision is a small pure type, so each rule has a unit test without the permission. It stays silent when the setting is off and when WhisperNotes itself was in front at Stop, because the note appears in the app and pasting would type the text into whatever field of WhisperNotes had focus. It refuses, and says why, when the Accessibility permission is missing or was lost, when the text could not be copied because something else was copied after Stop (⌘V would paste that), when another app is in front now, and when a password field might have focus. The front app is compared by process, so switching from Slack to Mail and back to Slack still pastes into Slack, which is what the owner was dictating for.

**Password fields.** `IsSecureEventInputEnabled()` is true whenever an app has secure keyboard entry on, which Cocoa and browser password fields do while focused, and so does Terminal's Secure Keyboard Entry. On top of that, with the permission already granted, the app asks the focused element whether it is a secure text field, with a 0.2 second limit so an app that does not answer cannot hold the main thread. An app that does not expose its focused element, as many Electron apps do, falls back to the first check alone.

**Not checked: the focused field inside the same app.** A paste lands in the field that has the cursor when the text arrives. If the owner moves to another Slack channel during a long transcription, the text goes there. Comparing the focused element at Stop and on arrival would catch it, but Electron apps such as Slack often report no element, and web views can rebuild their elements, so the check would either do nothing or refuse good pastes. This is the case to revisit if it bites.

**The Accessibility permission is asked only when the setting is turned on.** Posting a key to another app needs it; macOS has no Info.plist usage text for it, so the request is macOS's own prompt, which also adds WhisperNotes to the list in System Settings. Settings explains in plain words what it is for, shows the current state, and has "Open Accessibility Settings…". A paste never shows the prompt: without the permission it falls back to the clipboard and says so in the menu bar. macOS sends no notice when the permission changes, so Settings reads it again when it appears and when the app comes back to the front, which is what happens on returning from System Settings.

**A rebuild loses the permission, and the app says so.** The app is signed ad hoc, and macOS ties the permission to the signature, which changes with every build. After a rebuild System Settings still shows WhisperNotes as allowed while macOS refuses the new build, which looks like a bug. The app remembers that access was allowed once; when it is refused later, Settings says that this happens after a rebuild and that WhisperNotes must be removed from the list with − and added again, and `Tools/build-app` prints the same hint with `tccutil reset Accessibility com.local.whisper-notes`. We rejected signing with a requirement that names only the bundle identifier, which would keep the permission across builds, because any program claiming that identifier would then get Accessibility, that is, control of the keyboard.

**The key press.** One ⌘V, down and up, with the Command flag set on the events themselves, so a modifier the owner still holds does not turn it into another shortcut. The key is the one labelled V on US and Italian keyboards; on a layout that moves V, such as Dvorak, the same key code is another letter, which is a known limit.

**Stop never waits for the paste.** The note is created and the take ends exactly as before; the paste runs only when the text arrives, after the copy, in the same step.

## Not verified by hand

All of this was checked with unit tests that replace the front app, the permission, secure input and the key press. Not tried in the running app, because it needs the Accessibility permission granted for real: that macOS's prompt appears when the setting is turned on, that the posted ⌘V reaches Slack, Mail, Terminal and an editor, that `AXIsProcessTrusted` turns true without relaunching the app after the permission is granted, that a rebuilt app is refused while System Settings shows it on, that the focused-element check sees a secure field, and that the System Settings link opens the Accessibility pane on macOS 14, 15 and 26.
