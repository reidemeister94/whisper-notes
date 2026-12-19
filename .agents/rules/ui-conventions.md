---
paths:
  - "Sources/**"
---

# SwiftUI / macOS UI conventions

TextField `.onSubmit` fires only on Enter, NOT on focus loss. Commit pending state (e.g. a new folder name) before any action the user can trigger by clicking a button (e.g. Start Recording), or the pending value is lost.

Names typed in the sidebar (a folder's name, a tag's name, a new tag) use `InlineNameField`: focused when it appears, saved on Enter and on focus loss, dropped on Esc. The new-tag field does not save on focus loss, because choosing its color takes the focus. The folder being named is `AppState.folderBeingRenamed`, so a menu command can start it. A tag's context menu offers Rename, Color (the preset colors, `TagColorChoices`, shared with the new-tag field) and Delete…, which asks first and says how many notes carry the tag. A refused name (a folder name that would share a directory on disk, a tag name that exists) shows the reason in the error alert and keeps the old name.

Sidebar `Section` must use an `isExpanded:` binding — required for reliable rendering when data changes dynamically (e.g. first folder creation transitions empty → non-empty).

Keyboard shortcuts (defined in `AppCommands.swift`):
| Shortcut | Action |
|----------|--------|
| Cmd+N | New Recording: starts a take and shows the sheet, reopening the main window if it is closed (the default New Window command is removed). Disabled while another sheet or alert is on the main window (first launch, Transcribe, a delete confirmation, an error), because its sheet could not appear and the take would run unseen |
| Cmd+Shift+N | New Folder: like Finder, the folder is created at once with its name in a text field in the sidebar; the sidebar's + does the same |
| Cmd+S | Save the note's edits now (File > Save) |
| Cmd+A | Select every note in the list; in a text field it selects text, because the field answers first |
| Cmd+Delete, Delete in the list | Delete the selected notes, else the folder, after one confirmation with the count. Pressed while a text field or the editor has focus, Cmd+Delete deletes to the start of the line instead (`DeleteCommand`), because a menu shortcut runs before the field sees the key |
| Cmd+C in the list | Copy the selected notes' text, in list order with a blank line between (also Copy Text in the context menu and the multiple-selection pane); a focused field copies its own selection |
| Cmd+F | Focus the toolbar search field (macOS 15+; on 14 it does nothing) |
| Cmd+Return | Play from Cursor: plays the note's audio from the word at the insertion point (Edit menu, a focused scene value from the detail view); disabled for a note without word timings or audio |
| Cmd+D | Favorite the selected notes; unfavorite only when all are favorites |
| Cmd+Shift+I | Import Audio |
| Control+Shift+Space (global, set in Settings) | Start or stop a quick capture |

Actions that modify `@FocusState` from menu commands use a counter-trigger (`searchFocusTrigger += 1`), never a boolean — avoids `@FocusState` race conditions.

Search: while the toolbar search is active, each row's second line is the passage around the first match in the text, starting a few words before it, with the matched words in bold (`inlinePresentationIntent = .stronglyEmphasized`), and tag names in the row are bold where they match. The title is not marked, because it is bold already; title matches come first in the list instead.

Notes list at scale: SwiftUI's `List` diffs every row on each change, and diffing many rows into a list that already shows some froze the window for seconds at 5,000 notes (Favorites to All Notes took 10 s). So the list takes `.id(state.noteFilter.generation)` and is built anew, about 65 ms at any size, when it may gain rows (another sidebar choice, a shorter search); a change that only removes rows diffs. Keep the `ForEach` content as it is: moving its `.draggable` into `TranscriptionRow` made every selection 8 ms slower.

Selection: the notes list is `List(selection: $state.selectedNoteIds)`, so Shift-click, Cmd-click and Cmd+A come from the system table; `onCommand(selectAll)` is the fallback. The context menu acts on the clicked selection (`contextMenu(forSelectionType:)`), and the detail pane shows `MultipleSelectionView` with the batch actions when more than one note is selected. Note actions (`NoteActions`) take a set of ids, so one menu serves one note and many. `ShowInFinderButton` is the one way to a note's files, in the More menu, the context menu and the multiple-selection pane: one note opens its folder, several are selected in Finder. There is no separate Export: the notes folder is the export.

Liquid Glass (`GlassStyle.swift`): the only place that calls glass APIs, each behind `if #available(macOS 26, *)` with a material fallback on 14 and 15. Glass goes only on controls that float over content (the Record button, the player bar), never on content and never glass on glass. Only the Record button is tinted (red). `withoutGlass()` forces the fallback; the screenshot suite uses it, because glass draws nothing off screen. Do not use APIs that exist only in the macOS 27 SDK while the build uses the 26.5 SDK.

Drag-and-drop:
- Rows use `.draggable(state.dragPayload(for:))`: the dragged note's id, or every selected id joined by newlines when the dragged note is selected. Folder rows and "Uncategorized" use `.dropDestination(for: String.self)`.
- Drop handling is centralized in `AppState.handleDrop(uuidStrings:targetFolderId:)`.
- The notes list also accepts audio and movie files dropped from Finder (file URLs); they are imported, never confused with the note payload.
- The "Uncategorized" sentinel is `SidebarSelection.uncategorizedFolderID` — use this constant, never the raw UUID string.

Recording UI:
- The Record button floats at the foot of the notes list, large and red; while any take runs, from any entry point, it reads Stop with the elapsed time.
- Record and Cmd+N start the take and show the sheet (`startNewRecording`); Stop calls `QuickCapture.toggle()`, like the shortcut and the menu bar. The sheet only supplies `TakeOptions`, shows the shared state and offers Stop and Save or Cancel; Cancel discards the take, after a confirmation from 30 s on.
- `RecordingPanel` draws the sheet from plain values (`TakeDisplay`), so the screenshot suite can show it mid-take without a microphone.
- A take is saved with the sheet's title, folder and language when a sheet is on screen at save time, whoever started or stopped it; a new-folder name still being typed is created then. The title field starts empty with the hint "Title from the first words", and the language picker starts on the app's language and lists the same plain names as Settings. An empty title leaves it to the app: dated until the text arrives, then its first words. With no sheet it gets that automatic title, no folder and the app's language, its text is copied when it arrives only if the clipboard has not changed since Stop (a long take's text comes many seconds later, and the user's own copy must not be replaced), and the selection stays on the note the user had, because the shortcut is often pressed while typing in another note; a take saved from the sheet is selected. With "Paste the text into the app you were using" on, that copied text is also pasted with ⌘V into the app that was in front at Stop, if it is still in front; a take from the sheet is never pasted. A paste never delays the save: it runs only when the text arrives.
- Everything after stop goes through `QuickCapture`'s one save, for Stop from any entry point and for an interrupted recording. The sheet closes at once; the note shows the transcription state.
- The sheet cannot be dismissed while recording, and Esc does nothing then (Cancel takes Esc only when idle), because Esc is pressed by reflex and would discard a short take; if the sheet disappears anyway, `QuickCapture` stops and saves.
- While the microphone prompt is open the record control is dimmed, says so, and presses do nothing.
- The live preview text under the controls is a draft in secondary style; it must never delay Stop.
- When the speech model is not ready the sheet says so with "Open Settings" and still records.

Transcription state UI: the list row and the detail view show a spinner (with the percentage done, "Transcribing… 40%", once the worker reports progress on audio longer than one 35 s piece), "Downloading the speech model", or the error with Retry (Open Settings when the speech model is not ready). A note whose audio the worker found empty reads "No speech detected in the recording." with Retry, also after a relaunch. A note with audio and no text that the worker has not answered reads "Not transcribed yet" with Transcribe…, or, while the model is not ready, "Transcribed once the speech model is ready" with Open Settings, because the install transcribes it by itself. The text editor is read-only while its note is transcribed. Retry and Transcribe Again open one sheet whose language starts on the note's own; it asks before it replaces existing text.

Settings UI:
- Settings apply and persist on change; there is no Save button. The notes folder is chosen only with Browse, because `NotesFolder` creates its folder and a typed path would create one per keystroke; a new folder receives every note.
- The Speech Model section speaks plain words and says "speech model", never backend, venv or setup: one status line with one action per state (Download, Update, Try Again), the install phase taken from the real output, a failure cause with its single next step (the uv command with Copy only when uv is missing), then the model facts from `SpeechModel`. Reinstall, the logs and the Terminal command sit under Troubleshooting, collapsed unless the install failed.
- Quick Capture: the paste toggle sits under the copy toggle and is disabled while copy is off, because it pastes from the clipboard. While it is on, the section shows the Accessibility state (allowed, not allowed, or lost after a rebuild with the remove-and-add-again steps) with "Open Accessibility Settings…", which opens Privacy & Security > Accessibility. The state is read again on appear and when the app becomes active, because macOS sends no notice when it changes.
- Vocabulary rows save on Enter, on focus change and when the row disappears; an invalid edit returns to the saved value with the reason below the row.

Player: `AudioPlayerBar` floats on glass at the foot of the note and handles Space only when the bar has focus, so a typed space stays a space. The note's view owns its `AudioPlayback` through `TranscriptSync`, so the text can drive it.

Playing from the text (notes transcribed with word timings): a plain click places the insertion point as always. Option-click places it and plays from that word (after the click, so Option-drag still selects a block); the context menu's first item is "Play from Here" for the word under the pointer; Cmd+Return and the text view's VoiceOver action "Play from Here" play from the insertion point. A click just after a word plays that word; a typed word with no time plays the next timed word. While audio is loaded, the word at the playhead has a yellow background (the find highlight color), also when paused or scrubbed. The view scrolls to keep it visible only when the previous word was visible and nothing was typed for 3 s, so it never pulls the text away from the caret. The play button's tooltip mentions Option-click. A note without timings shows none of these and behaves as before.

Menu bar: `MenuBarExtra` shows the capture state and problems (denied microphone, recorder error, backend not ready, a quick capture's text copied but not pasted and why) with a warning icon; the app keeps its Dock icon and stays alive when the window closes. The main `WindowGroup` has the id `"main"` so "Open WhisperNotes" reopens it.

The note editor is an AppKit text view (`NoteTextEditor`), so its selection and clicks are available on macOS 14; SwiftUI's `TextEditor` exposes the selection only from macOS 15, so do not use it for features that need them.
