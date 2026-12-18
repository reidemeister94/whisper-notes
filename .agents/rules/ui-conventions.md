---
paths:
  - "Sources/**"
---

# SwiftUI / macOS UI conventions

TextField `.onSubmit` fires only on Enter, NOT on focus loss. Commit pending state (e.g. a new folder name) before any action the user can trigger by clicking a button (e.g. Start Recording), or the pending value is lost.

Sidebar `Section` must use an `isExpanded:` binding — required for reliable rendering when data changes dynamically (e.g. first folder creation transitions empty → non-empty).

Keyboard shortcuts (defined as `CommandGroup` in `WhisperNotesApp.swift`):
| Shortcut | Action |
|----------|--------|
| Cmd+N | New Recording (the default New Window command is removed) |
| Cmd+Shift+N | New Folder |
| Cmd+S | Save transcription edits |
| Cmd+Delete | Delete selected item (with confirmation) |
| Cmd+F | Focus search field |
| Cmd+D | Toggle favorite on selected transcription |
| Cmd+Shift+I | Import Audio |
| Control+Shift+Space (global, set in Settings) | Start or stop a quick capture |

Actions that modify `@FocusState` from menu commands use a counter-trigger (`searchFocusTrigger += 1`), never a boolean — avoids `@FocusState` race conditions.

Drag-and-drop:
- `Transcription` conforms to `Transferable` via `ProxyRepresentation(exporting: \.id.uuidString)`.
- Transcription rows use `.draggable(transcription)`; folder rows and "Uncategorized" use `.dropDestination(for: String.self)`.
- Drop handling is centralized in `AppState.handleDrop(uuidStrings:targetFolderId:)`.
- The notes list also accepts audio and movie files dropped from Finder (file URLs); they are imported, never confused with the note payload.
- The "Uncategorized" sentinel is `SidebarSelection.uncategorizedFolderID` — use this constant, never the raw UUID string.

Recording UI:
- The main record control uses a stable `ZStack` with tap handling on the whole control; keep the large hit target when changing styling.
- The record control calls `QuickCapture.toggle()`, like the shortcut and the menu bar. The sheet only supplies `TakeOptions` and shows the shared state; it never starts, stops or saves a take itself.
- A take is saved with the sheet's title, folder and language when a sheet is on screen at save time, whoever started or stopped it; a new-folder name still being typed is created then. With no sheet it gets a dated title, no folder and the default language.
- Everything after stop goes through `QuickCapture`'s one save, for Stop from any entry point and for an interrupted recording. The sheet closes at once; the note shows the transcription state.
- The sheet cannot be dismissed while recording; if it disappears anyway, `QuickCapture` stops and saves.
- While the microphone prompt is open the record control is dimmed, says so, and presses do nothing.
- The live preview text under the controls is a draft in secondary style; it must never delay Stop.
- When the backend is not ready the sheet says so with "Open Settings" and still records.

Transcription state UI: the list row and the detail view show a spinner, "Downloading the transcription model", or the error with Retry. The text editor is read-only while its note is transcribed. "Transcribe Again" asks before it replaces existing text.

Settings UI:
- Settings apply and persist on change; there is no Save button. The notes folder is chosen only with Browse, because `MarkdownSync` creates its folder and a typed path would create one per keystroke; a new folder receives every note.
- The backend section shows one status line, "Run Setup" with live output, and the copyable command as fallback.
- Vocabulary rows save on Enter, on focus change and when the row disappears; an invalid edit returns to the saved value with the reason below the row.

Player: `AudioPlayerBar` sits next to the editor and handles Space only when the bar has focus, so a typed space stays a space.

Menu bar: `MenuBarExtra` shows the capture state and problems (denied microphone, recorder error, backend not ready) with a warning icon; the app keeps its Dock icon and stays alive when the window closes. The main `WindowGroup` has the id `"main"` so "Open WhisperNotes" reopens it.

`TextEditor` exposes the selected text only from macOS 15; do not build features on the selection while the target is macOS 14.
