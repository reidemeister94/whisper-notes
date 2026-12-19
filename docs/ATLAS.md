# Atlas

Where to find each kind of knowledge in this repository.

## Start here

| Read | When |
|------|------|
| [README](../README.md) | You want to know what the app does, install it and use it |
| [AGENTS.md](../AGENTS.md) | Before any change: commands, limits and the facts every change must respect |
| [Architecture](ARCHITECTURE.md) | You need the diagrams, the data model or a flow end to end |
| [Contributing](CONTRIBUTING.md) | You set up the project, add a test or a migration, or change the backend pin |
| [Backend README](../Sources/WhisperNotes/Resources/CohereBackend/README.md) | You touch the Python worker: its protocol, setup and benchmark |
| [Changelog](../CHANGELOG.md) | You want the released changes by version |

## Rules for code changes

| Read | When |
|------|------|
| [architecture](../.agents/rules/architecture.md) | You change `Sources/` or `Tests/`: owners and constraints of state, database, notes folder export, transcription and audio |
| [ui-conventions](../.agents/rules/ui-conventions.md) | You change a view: SwiftUI pitfalls, shortcuts, drag-and-drop, the recording sheet and Settings |

## Why a decision was made

Decision records are in [`chronicles/`](chronicles/), one file per decision, named `YYYY-MM-DD__<slug>.md` with no number. Read the newest record on a topic first: it links the older one it changes. The current engine, worker and note flow are in [2026-12-18 Transcribe 2](chronicles/2026-12-18__transcribe-2-worker-and-background-flow.md), with batched decoding and transcription progress in [2026-12-19 batched decoding](chronicles/2026-12-19__batched-decoding-and-progress.md); the build setup and folder layout in [2026-12-18 build and tests](chronicles/2026-12-18__command-line-tools-build-and-swift-testing.md); editing, Markdown naming, database and recorder in [2026-12-18 hardening](chronicles/2026-12-18__editing-persistence-and-recorder-hardening.md); quick capture, live preview, import and recovery in [2026-12-18 quick capture](chronicles/2026-12-18__quick-capture-live-preview-and-import.md); the notes folder with one folder per note and its audio copy in [2026-12-18 one folder per note](chronicles/2026-12-18__one-folder-per-note-export.md), which changes the Markdown naming of the hardening record. The fixes from the user-perspective audit (Esc in the recording sheet, ⌘⌫ while typing, quick capture and the clipboard, stale note copies, naming folders in place) are in [2026-12-19 UX audit](chronicles/2026-12-19__ux-audit-fixes.md); pasting a quick capture's text into the app in front, the Accessibility permission and why the clipboard keeps the text in [2026-12-19 paste into the front app](chronicles/2026-12-19__paste-into-frontmost-app.md). Search with ranked results and the passage around the match, managing tags, one directory per folder name, showing a new note the list would hide, ⌘N over another sheet and one editor per note are in [2026-12-19 search and library](chronicles/2026-12-19__search-and-library.md). Titles from the first words, the language each note keeps, transcriptions that finish at launch and after an install, a take saved at quit and the single language list are in [2026-12-19 note lifecycle](chronicles/2026-12-19__note-lifecycle.md). Word timings from the worker, how they follow the vocabulary and edits, playing from a word and the highlight, and the AppKit editor are in [2026-12-19 synced transcript](chronicles/2026-12-19__synced-transcript.md). The list updated in place after a write and rebuilt when it may gain rows, the audio copy check off the main thread, and the benchmarks and profiling tools at 5,000 and 20,000 notes are in [2026-12-19 performance](chronicles/2026-12-19__performance-and-profiling.md), which replaces the hardening record's full reload after each change.

## How a task was carried out

Plans are in [`plans/`](plans/) with the same naming; finished and dropped plans are in [`plans/archive/`](plans/archive/). No plan is active now.
