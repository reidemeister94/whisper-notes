# Atlas

Where to find each kind of knowledge in this repository, and when to read it.

## Start here

| Read | When |
|------|------|
| [README](../README.md) | You want to know what the app does, install it and use it |
| [AGENTS.md](../AGENTS.md) | Before any change: the commands and the facts every change must respect |
| [Architecture](ARCHITECTURE.md) | You need the diagrams, the data model, a flow end to end or a measured number |
| [Contributing](CONTRIBUTING.md) | You set up the project, add a test, a benchmark or a migration, change the backend pin or a diagram |
| [Backend README](../Sources/WhisperNotes/Resources/CohereBackend/README.md) | You change the Python worker: its protocol, batching, word timings and accuracy evaluation |
| [Changelog](../CHANGELOG.md) | You want the released changes by version |

## Rules for code changes

| Read | When |
|------|------|
| [architecture](../.agents/rules/architecture.md) | You change `Sources/` or `Tests/`: the owners and constraints of state, database, notes folder, transcription, audio, paste and tests |
| [ui-conventions](../.agents/rules/ui-conventions.md) | You change a view: SwiftUI pitfalls, shortcuts, drag-and-drop, the recording sheet, the transcription states and Settings |

## Why a decision was made

Decision records are in [`chronicles/`](chronicles/), one file per task, named `YYYY-MM-DD__<slug>.md` with no number. Read the newest record on a topic first: it links the older one it changes. The newest record per topic:

| Topic | Newest record |
|---|---|
| The engine, the long-lived worker, no VAD, and the note created before it is transcribed | [2026-12-18 Transcribe 2](chronicles/2026-12-18__transcribe-2-worker-and-background-flow.md) |
| Batched decoding of long audio and transcription progress | [2026-12-19 batched decoding](chronicles/2026-12-19__batched-decoding-and-progress.md) |
| Word timings, playing from a word, the highlight and the AppKit editor | [2026-12-19 synced transcript](chronicles/2026-12-19__synced-transcript.md) |
| Titles from the first words, the language each note keeps, transcriptions that finish without the user, a take saved at quit, the language list | [2026-12-19 note lifecycle](chronicles/2026-12-19__note-lifecycle.md) |
| Search with ranked results and passages, managing tags, one directory per folder name, showing a new note, ⌘N over another sheet, one editor per note | [2026-12-19 search and library](chronicles/2026-12-19__search-and-library.md) |
| The list updated in place and rebuilt when it may gain rows, the audio copy check off the main thread, benchmarks and profiling | [2026-12-19 performance](chronicles/2026-12-19__performance-and-profiling.md) |
| Pasting a quick capture into the app in front, the Accessibility permission, the clipboard kept | [2026-12-19 paste into the front app](chronicles/2026-12-19__paste-into-frontmost-app.md) |
| The audit from the owner's point of view: Esc in the sheet, ⌘⌫ while typing, the clipboard, stale note copies, naming folders in place | [2026-12-19 UX audit](chronicles/2026-12-19__ux-audit-fixes.md) |
| Quick capture with one recorder and a Carbon hot key, the live preview, import and recovery | [2026-12-18 quick capture](chronicles/2026-12-18__quick-capture-live-preview-and-import.md) |
| The notes folder with one folder per note and an audio copy, Show in Finder | [2026-12-18 one folder per note](chronicles/2026-12-18__one-folder-per-note-export.md) |
| The draft in `AppState`, database writes that throw, schema versions, the vocabulary, the recorder hardening | [2026-12-18 hardening](chronicles/2026-12-18__editing-persistence-and-recorder-hardening.md) |
| Builds without Xcode, Swift Testing, CI on `macos-26`, the folder layout | [2026-12-18 build and tests](chronicles/2026-12-18__command-line-tools-build-and-swift-testing.md) |
| `AppState` split into extensions, SwiftLint strict in pre-commit | [2026-07-06 lint split](chronicles/2026-07-06__appstate-lint-split-and-strict-precommit.md) |

The 2026-02-22 records explain the first developer tooling, the shortcuts and drag-and-drop, the sidebar folder fix, the welcome sheet, and the split into a library and an executable for tests. Newer records change parts of them, as the table shows.

[`chronicles/archive/`](chronicles/archive/) keeps records whose decisions no longer hold. Each one names its successor or the dated reason it became obsolete. The two older engine records led to the Transcribe 2 record. The vocabulary boosting experiment was not adopted, and its record says what a new attempt needs.

## How a task was carried out

Plans are in [`plans/`](plans/), with the same naming rule. Finished and dropped plans are in [`plans/archive/`](plans/archive/). No plan is active now.
