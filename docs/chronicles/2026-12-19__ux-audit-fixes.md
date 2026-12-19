---
type: decision
description: What an audit from the owner's point of view found on 2026-12-19, and why each fix was shaped as it is.
status: active
archived: false
work_status: completed
---

# UX audit fixes

## Why this work mattered

The owner dictates Italian notes with English terms, often with the global shortcut while working in other apps, and imports long meeting recordings. On 2026-12-19 the app was read end to end from that point of view: first launch, recording from the sheet, the shortcut and the menu bar, waiting for text, editing, organizing, copying and Settings. Most of what came up was small, but three findings could lose work: a reflexive Esc deleted a short recording, a quick capture's text could replace what the user had just copied, and a tag or favorite change could revert text that had arrived a moment before.

## Decisions

**Esc does nothing while recording.** The sheet's Cancel button carried the Esc shortcut, and Cancel discards a take shorter than 30 seconds without asking. People press Esc by reflex to leave the title field, so one key deleted the audio. The design already said Esc does nothing while recording; now Cancel takes Esc only when no take runs, so Esc still closes an idle sheet. Rejected: asking for confirmation on Esc, because Esc followed by Return would still discard in two keystrokes the user never meant.

**⌘⌫ deletes text while typing.** A menu shortcut is matched before the focused field sees the key, so ⌘⌫ in the editor, the title or the search field opened "Delete this note?" instead of deleting to the start of the line, as it does in every Mac text field. The Delete command now checks how it was triggered: from the keyboard with a text view focused, it performs the text deletion; chosen in the Edit menu with the mouse, it still deletes the selected notes.

**A quick capture leaves the editor where it is.** Saving a take selects the new note. That is right after the sheet, where the user is looking at the app, but the shortcut is often pressed while typing in another note, and the editor jumped to an empty, read-only note. A take saved with no sheet now restores the selection; the note being edited was already saved by the selection change, so nothing is lost.

**The clipboard gets a quick capture's text only if nothing was copied since Stop.** A 25-minute meeting takes many seconds to transcribe, and the text used to replace whatever the user had copied meanwhile. The capture remembers the clipboard's change count at Stop and copies only if it is unchanged. The app's own copy counts as unchanged for other takes waiting since the same moment, so two takes in a row still both reach the clipboard. The text stays in the note and in the menu bar's Copy Text.

**Single-note actions change only their field of the stored note.** Add Tag, Remove Tag, Favorite and Move wrote back the whole note a view had rendered. When the view's copy was older than the stored note, for example because the transcript had just arrived, the write put the old text back, and a second stale write undid the first. These actions are now the batch actions with one id, which read the stored note, as the architecture rule already said.

**Folders are named in place, as in Finder.** The sidebar's + and ⌘⇧N now create "New Folder" at once with its name in a text field; before, ⌘⇧N created a folder that could only be renamed through its context menu, and + showed a field that had no focus. The sidebar's name fields take focus when they appear, save on Enter and on a click elsewhere, and drop the edit on Esc. The new-tag field does not save on a click elsewhere, because choosing its color takes the focus.

**The menu bar names the speech model's real state.** It said "Speech model not installed" also when the model only needed an update after an app update, or was being installed, which sent the user to download 4.3 GB again. It now says which of the four states applies, and its link reads "Open Speech Model Settings…" in all of them.

**Copy with ⌘C.** With notes selected in the list, ⌘C copies their text, newest first, with a blank line between notes, and the context menu and the multiple-selection pane gained Copy Text. The edited note is saved first, so the copied text is the one on screen.

**Smaller changes.** The player's buttons, slider and speed, the favorite toolbar button and the tag colors have VoiceOver labels; the color menu shows color names instead of empty items. A note with an empty title reads "Untitled" in the list. Settings and the welcome screen say that each note is a folder with its Markdown and a copy of its audio. The first-launch language list accepts the arrow keys.

## Not verified by hand

The fixes were checked by unit tests and by rendering the views off screen. Not tried in the running app: the focus of the sidebar name field when it appears, Esc in that field, ⌘⌫ reaching the menu before a text field (the reason for the fix comes from how AppKit dispatches key equivalents), and ⌘C in the list.
