---
paths:
  - "Sources/**"
  - "Tests/**"
---

# Architecture and constraints

Layout: `Sources/WhisperNotes/` has `State/` (AppState and its extensions, models, draft, quick capture), `Persistence/`, `Audio/`, `Transcription/`, `Views/` and `Resources/`. `Tests/WhisperNotesTests/` mirrors it, with `Support/` for fixtures and fakes and `Benchmarks/` for the `make bench` suites.

State: one `@MainActor AppState` is the source of truth for the UI; views read it through `@EnvironmentObject`. Add no parallel view model for app state. Features live in extension files (`AppState+Transcription`, `+Audio`, `+Backend`, `+QuickCapture`, `+Vocabulary`).

Selection is an id (`selectedTranscriptionId`); `selectedTranscription` is read fresh from the list. Never store a copy of a note in a view and save it later.

Draft: the edited title and text of the selected note live in `NoteDraft`, a small object that `AppState` owns and only the detail view observes, so typing re-renders only the editor (`AppState.draftTitle` and `draftContent` pass through to it). They are saved 3 s after the last edit and flushed on selection change, when the editor disappears and at termination. A save writes only title and text onto the current note. An unedited draft follows the stored note.

Database (`Database.swift`): raw SQLite3 C API, WAL, foreign keys on. Writes throw `DatabaseError`; `AppState.persist { }` shows the error and returns false. A note and its tags are saved in one transaction. Schema changes are new entries in `Database.migrations` (entry n upgrades version n to n+1, `PRAGMA user_version`). New tables go in an extension at the end of `Database.swift`, because the SQL helpers are private. `db.audioDirectory` is the only owner of the audio folder path. Deleting a note deletes its WAV; `orphanedAudioFiles()` lists recordings that no note references.

Markdown (`MarkdownSync.swift`): one-way export, written only after the database write succeeds. One file per note, `<folder>/<title> <first 8 id characters>.md`. Bump `MarkdownSync.layoutVersion` when naming changes; `rebuildIfOutdated` then regenerates the export at launch. The rebuild deletes only file names the app creates: a note's current name at another path and, when migrating an older layout, the note's old `<title>.md`. A copy the user renamed is kept even if it carries a note id; a copy that keeps the app's name at another path cannot be told from a stale export and is removed. Folder operations never delete files the app did not write.

Transcription:
- `CohereBackend` holds the paths and decides from files alone whether the backend is usable: script, venv Python, and the venv stamp equal to the hash of the bundled `requirements.txt`. `WHISPER_NOTES_COHERE_PYTHON` overrides the Python path for tests.
- `TranscriptionEngine` owns the worker (`cohere_transcribe.py --serve`, JSON Lines; the protocol is in the backend README). It starts on first use, runs one request at a time, fails a request on crash or timeout (120 s plus the audio length; none while the model downloads) and starts a fresh worker for the next one. It stops the worker after `idleShutdown` (5 minutes), before setup and at quit; while setup runs the status is "setting up" and the setup script removes the venv stamp first.
- `LineProcess` is the process layer; tests replace it with `FakeWorker`. Worker stderr goes to `worker.log`, never to an unread pipe.
- Flow (`AppState+Transcription`): on Stop the note is created with its audio and empty text, then queued. Per-note state is in memory. The text editor of a note being transcribed is read-only. The result passes through `applyVocabulary(to:)`.
- "auto" language resolves to Italian.
- Live preview: `RecordingWriter` fans the converted samples out to `SpeechSegmenter`, which closes a segment after 1.25 s of silence or at 12 s; `QuickCapture` creates a `LivePreview` only for a take a sheet shows, so a take with no sheet sends no preview request; it sends each segment to the same engine and the sheet shows the draft. `AppState` holds `QuickCapture`, which holds the preview, so the preview's transcriber captures its owner weakly. It is a preview only: the note text always comes from one full pass after Stop. On Stop, unsent segments are dropped and the in-flight answer is ignored.

Audio: `AudioRecorder` taps the input node in the hardware format; `RecordingWriter` owns the converter and the WAV behind one lock and computes the level. Duration is the frames written. On `AVAudioEngineConfigurationChange` the recorder rebuilds the tap and continues in the same file. Each recording is `<UUID>.wav`, written straight into the audio folder. `QuickCapture`, held by `AppState`, runs every take on the app's one recorder: start, stop, an interruption, saving and the preview. The sheet, the global shortcut (`HotKey`, Carbon `RegisterEventHotKey`) and the menu-bar item all call its `toggle()`; never route a press to a view. The sheet only registers its `TakeOptions` (title, folder, language) while on screen. `AudioRecorder` alone owns the microphone prompt (`isAwaitingPermission`): it ignores starts while the prompt is open or while recording, and its callback holds it weakly. At launch `WAVRecovery` repairs the header of recordings that no note references (AVAudioFile writes a 4,096-byte header and leaves stale sizes until the file is closed) and creates a note for each; it never deletes a file. `AudioImporter` converts any readable audio or movie file to the same format on its own thread (never on the Swift concurrency pool: `copyNextSampleBuffer` blocks). An import writes into the hidden `.import-<note id>.wav`, created with the note and renamed when complete, so recovery never takes a partial import; at launch a leftover one is deleted together with its note when that note still has no audio and no text.

Tests: Swift Testing. One instance and one temp folder per test (`TemporaryDirectory`), no shared state, no real `UserDefaults` (inject `temp.defaults()`, stored in the temp folder, or pass none). Swift Testing exports its own `Tag`: the test module aliases `Tag` to the app's type. The engine integration test runs only when `WHISPER_NOTES_COHERE_PYTHON` is set. Benchmarks run only through `make bench`.

Targets: `WhisperNotesLib` (library and backend resources), `WhisperNotes` (thin `@main`), `WhisperNotesTests`.
