---
paths:
  - "Sources/**"
---

# UI conventions

SwiftUI pitfalls and the behavior each view must keep. The README lists the shortcuts and features for users, and `docs/ARCHITECTURE.md` explains the flows behind them.

## SwiftUI pitfalls

- A TextField's `.onSubmit` fires only on Enter, never on focus loss. Commit a pending value (a new folder name, for example) before any action a button can trigger, such as Start Recording, or the value is lost.
- A sidebar `Section` must use an `isExpanded:` binding. Without it, a section that goes from empty to non-empty (the first folder) may not render.
- A menu command that moves `@FocusState` increments a counter (`searchFocusTrigger += 1`), never sets a boolean, which races with SwiftUI's observation.
- Use `NoteTextEditor`, never SwiftUI's `TextEditor`, for features that need the selection or clicks. `TextEditor` exposes the selection only from macOS 15.
- Do not use APIs that exist only in the macOS 27 SDK while the build uses the 26.5 SDK.

## Shortcuts

Shortcuts live in `AppCommands.swift`, except Cmd+A and Cmd+C, which the notes list handles. Each shortcut calls a method on `AppState`.

- Cmd+N (New Recording) starts a take and shows the sheet, reopening the main window if it is closed. The default New Window command is removed.
- Cmd+N is disabled while another sheet or alert is on the main window (first launch, Transcribe, a delete confirmation, an error), because its sheet could not appear and the take would run unseen.
- Cmd+Shift+N creates a folder at once, with its name in a text field in the sidebar, as Finder does. The sidebar's + does the same.
- Cmd+A selects every note in the list. In a text field it selects text, because the field answers first. `onCommand(selectAll)` is the fallback.
- Cmd+Delete, and Delete in the list, delete the selected notes, else the folder, after one confirmation with the count. In a text field or the editor, Cmd+Delete deletes to the start of the line (`DeleteCommand`), because a menu shortcut runs before the field sees the key.
- Cmd+C in the list copies the selected notes' text, in list order with a blank line between. Copy Text in the context menu and in the multiple-selection pane does the same. A focused field copies its own selection.
- Cmd+F focuses the toolbar search field on macOS 15 and later. On macOS 14 it does nothing.
- Cmd+Return (Play from Cursor, Edit menu) plays from the word at the insertion point, through a focused scene value of the detail view. It is disabled for a note without word timings or audio.
- Cmd+D favorites the selected notes. It unfavorites only when all of them are favorites.
- Control+Shift+Space is the default global shortcut, set in Settings. It starts or stops a quick capture.

## Sidebar names

- Names typed in the sidebar (a folder's name, a tag's name, a new tag) use `InlineNameField`. It is focused when it appears, saves on Enter and on focus loss, and drops the edit on Esc.
- The new-tag field does not save on focus loss, because choosing its color takes the focus.
- `AppState.folderBeingRenamed` is the folder being named, so a menu command can start it.
- A tag's context menu offers Rename, Color (the preset colors in `TagColorChoices`, shared with the new-tag field) and Delete…, which asks first and says how many notes carry the tag.
- A refused name (a folder name that would share a directory on disk, a tag name that exists) shows the reason in the error alert and keeps the old name.

## Notes list

- The list is `List(selection: $state.selectedNoteIds)`, so Shift-click, Cmd-click and Cmd+A come from the system table.
- The list takes `.id(state.noteFilter.generation)`, so it is built anew when it may gain rows (another sidebar choice, a shorter search). A change that only removes rows diffs.
- Keep the `ForEach` content as it is: moving its `.draggable` into `TranscriptionRow` made every selection 8 ms slower.
- The context menu acts on the clicked selection (`contextMenu(forSelectionType:)`). With more than one note selected, the detail pane shows `MultipleSelectionView` with the batch actions.
- `NoteActions` take a set of ids, so one menu serves one note and many.
- `ShowInFinderButton` is the one way to a note's files, in the More menu, the context menu and the multiple-selection pane. One note opens its folder, and several are selected in Finder. There is no separate Export: the notes folder is the export.
- While the toolbar search is active, each row's second line is the passage around the first match in the text, starting a few words before it. The matched words are bold (`inlinePresentationIntent = .stronglyEmphasized`), and so are matching tag names in the row. The title is not marked, because it is bold already.

## Drag and drop

- Rows use `.draggable(state.dragPayload(for:))`: the dragged note's id, or every selected id joined by newlines when the dragged note is selected.
- Folder rows and "Uncategorized" use `.dropDestination(for: String.self)`. `AppState.handleDrop(uuidStrings:targetFolderId:)` handles every drop.
- The notes list also accepts audio and movie files from Finder (file URLs) and imports them. Never confuse them with the note payload.
- The "Uncategorized" sentinel is `SidebarSelection.uncategorizedFolderID`. Never write the raw UUID string.

## Liquid Glass

- `GlassStyle.swift` is the only place that calls glass APIs, each behind `if #available(macOS 26, *)` with a material fallback on macOS 14 and 15.
- Glass goes only on controls that float over content (the Record button, the player bar). Never put glass on content or glass on glass. Only the Record button is tinted (red).
- `withoutGlass()` forces the fallback. The screenshot suite uses it, because glass draws nothing off screen.

## Recording UI

- The Record button floats at the foot of the notes list, large and red. While any take runs, from any entry point, it reads Stop with the elapsed time.
- Record and Cmd+N start the take and show the sheet (`startNewRecording`). Stop calls `QuickCapture.toggle()`, like the shortcut and the menu bar.
- The sheet only supplies `TakeOptions`, shows the shared state and offers Stop and Save or Cancel. Cancel discards the take, after a confirmation once the take reaches 30 s.
- `RecordingPanel` draws the sheet from plain values (`TakeDisplay`), so the screenshot suite can show it mid-take without a microphone.
- A take is saved with the sheet's title, folder and language when a sheet is on screen at save time, whoever started or stopped it. A new-folder name still being typed is created then.
- The title field starts empty with the hint "Title from the first words". The language picker starts on the app's language and lists the same names as Settings.
- A take with no sheet gets the automatic title, no folder and the app's language. The selection stays on the note the user had, because the shortcut is often pressed while typing in another note. A take saved from the sheet is selected.
- A take with no sheet copies its text when it arrives, only if the clipboard has not changed since Stop. With the paste setting on, that copied text is also pasted into the app that was in front at Stop, if it is still in front. A take from the sheet is never pasted, and a paste never delays the save.
- Everything after Stop goes through `QuickCapture`'s one save, for Stop from any entry point and for an interrupted recording. The sheet closes at once, and the note shows the transcription state.
- The sheet cannot be dismissed while recording, and Esc does nothing then, because Esc is pressed by reflex and would discard a short take. Cancel takes Esc only when no take runs. If the sheet disappears anyway, `QuickCapture` stops and saves.
- While the microphone prompt is open, the record control is dimmed, says so, and ignores presses.
- The live preview text under the controls is a draft in secondary style. It must never delay Stop.
- When the speech model is not ready, the sheet says so with "Open Settings" and still records.

## Transcription state

The list row and the detail view show the same state:

| State | Text and action |
|---|---|
| Transcribing | A spinner, with "Transcribing… 40%" once the worker reports progress (audio longer than one 35 s piece) |
| Model downloading | "Downloading the speech model" |
| Failed | The error with Retry, or Open Settings when the speech model is not ready |
| Worker found no speech | "No speech detected in the recording." with Retry, also after a relaunch |
| Waiting, model ready | "Not transcribed yet" with Transcribe… |
| Waiting, model not ready | "Transcribed once the speech model is ready" with Open Settings, because the install transcribes it |

- The text editor is read-only while its note is transcribed.
- Retry and Transcribe Again open one sheet whose language starts on the note's own. It asks before it replaces existing text.

## Settings

- Settings apply and persist on change, with no Save button.
- The notes folder is chosen only with Browse, because `NotesFolder` creates its folder and a typed path would create one per keystroke. A new folder receives every note.
- The Speech Model section says "speech model", never backend, venv or setup. It shows one status line with one action per state (Download, Update, Try Again), the install phase from the real output, and a failure cause with its single next step. The uv command with Copy appears only when uv is missing. The model facts come from `SpeechModel`.
- Reinstall, the logs and the Terminal command sit under Troubleshooting, collapsed unless the install failed.
- In Quick Capture, the paste toggle sits under the copy toggle and is disabled while copy is off, because it pastes from the clipboard.
- While paste is on, the section shows the Accessibility state (allowed, not allowed, or lost after a rebuild, with the remove-and-add-again steps) and "Open Accessibility Settings…". The state is read again on appear and when the app becomes active, because macOS sends no notice when it changes.
- Vocabulary rows save on Enter, on focus change and when the row disappears. An invalid edit returns to the saved value with the reason below the row.

## Player and playing from the text

- `AudioPlayerBar` floats on glass at the foot of the note. It handles Space only when the bar has focus, so a typed space stays a space.
- The note's view owns its `AudioPlayback` through `TranscriptSync`, so the text can drive it.
- For a note with word timings, a plain click places the insertion point as always. Option-click places it and plays from that word, after the click, so Option-drag still selects a block.
- The context menu's first item is "Play from Here" for the word under the pointer. Cmd+Return and the text view's VoiceOver action "Play from Here" play from the insertion point.
- A click just after a word plays that word. A typed word with no time plays the next timed word.
- While audio is loaded, the word at the playhead has a yellow background (the find highlight color), also when paused or scrubbed.
- The view scrolls to keep that word visible only when the previous word was visible and nothing was typed for 3 s, so it never pulls the text away from the caret.
- The play button's tooltip mentions Option-click. A note without timings shows none of this.

## Menu bar

- `MenuBarExtra` shows the capture state and problems with a warning icon: denied microphone, recorder error, backend not ready, and a quick capture's text copied but not pasted, with the reason.
- The app keeps its Dock icon and stays alive when the window closes. The main `WindowGroup` has the id `"main"` (`mainWindowID`), so "Open WhisperNotes" reopens it.
