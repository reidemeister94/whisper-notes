---
paths:
  - "Sources/**"
  - "Tests/**"
---

# Architecture rules

Who owns each fact in the code, and the constraints a change must keep. The reasons and the measured numbers are in `docs/ARCHITECTURE.md` and the chronicles.

## Layout

- Targets: `WhisperNotesLib` (the code and the backend resources), `WhisperNotes` (a thin `@main`) and `WhisperNotesTests`.
- `Sources/WhisperNotes/` has `State/`, `Persistence/`, `Audio/`, `Transcription/`, `Views/` and `Resources/`.
- `Tests/WhisperNotesTests/` mirrors those folders and adds `Support/` (fakes and fixtures), `Benchmarks/` (the `make bench` suites) and `Screenshots/` (the `make screenshots` suite).

## State

- One `@MainActor AppState` is the source of truth for the UI. Views read it through `@EnvironmentObject`. Add no parallel view model for app state.
- Each feature is an extension file: `AppState+Audio`, `+Backend`, `+FolderNaming` (folder operations), `+Launch`, `+ListUpdates`, `+NotesFolder`, `+QuickCapture`, `+Search`, `+Selection`, `+Tags`, `+Transcription`, `+Vocabulary` and `+WordTimings`.
- Never store a copy of a note in a view to save it later. Store its id and read the note from the list.

### Note list

- A write puts the written notes into `transcriptions` in place (`AppState+ListUpdates`), with tags in the database's order. It reads the folders again only when a note changes folder. The list must stay equal to a full read, and tests compare the two.
- `reload()` reads everything. It runs only at launch and after folder and tag changes.
- `NoteFilter` reuses the list's last result while the notes, the sidebar choice and the search stay the same, because every change of `AppState` redraws the list. It never reuses Recent, which depends on the clock.
- `NoteFilter.generation` changes when the list may gain rows. The list view rebuilds on it.

### Selection

- `selectedNoteIds` is the one source of truth. `selectedTranscriptionId` is derived (the id when exactly one note is selected), and `selectedTranscription` is read fresh from the list.
- Changing the folder, tag or search drops hidden notes from the selection.
- `showNewNote` shows and selects a new note (sheet take, import, recovery): its folder when it has one, else All Notes when the sidebar hides it, and the search cleared when the search hides it. The selection never holds a note the list hides.
- A quick capture puts the list back afterwards (`listPosition`: sidebar, search and selection).
- Batch actions (`AppState+Selection`) write all the notes in one transaction (`updateTranscriptions`, `deleteTranscriptions`) with one list update. Single-note actions run the same code with one id.

### Search

- `NoteSearch`, `SearchIndex` and `AppState+Search` own search. A note matches when every query word appears in its title, a tag name or its text, ignoring case and accents.
- A match ranks by the weakest field any word needed (title, then tag, then text). The list keeps date order within each rank.
- `SearchIndex` keeps each note folded once (lower case, no accents, UTF-8). It folds a note again only when its `updatedAt`, title or text length, or tags change, so the index is never stale.
- `finishLaunch` folds every note in a detached task (`SearchIndex.prepare`) and merges the result on the main actor. The merge keeps any entry a search made meanwhile.
- Do not add a delay after a key: a key costs less than the gap between keys.
- `NoteSearch.passage(in:)` builds the row's passage and bold words from the original text, only for the rows on screen.

### Draft and editor

- `NoteDraft`, owned by `AppState` and observed only by the detail view, holds the edited title and text of the single selected note. `AppState.draftTitle` and `draftContent` pass through to it.
- The draft saves 3 s after the last edit. It is flushed when the single selected note changes (also when a second note joins the selection), when the editor disappears and at termination.
- A save writes only the title and text onto the current note. An unedited draft follows the stored note.
- The editor is `NoteTextEditor`, an AppKit text view (TextKit 1), because SwiftUI's `TextEditor` gives no access to clicks, the context menu or the layout manager. The view is `.id`'d by note, so each note has its own text view and undo manager. A shared one replayed the previous note's typing on Cmd+Z.

### Word timings

- `NoteDraft.words` holds the selected note's stored words. The draft reads them only when the note or its `transcribedAt` changes.
- `TranscriptSync`, a `@StateObject` of the detail view that never publishes, owns the note's `AudioPlayback` and joins it to the text view. It draws the word at the player's clock with a temporary attribute of the layout manager, so the highlight changes no text, undo or SwiftUI state.
- `TranscriptTimeline` places the stored words on the current text. Equal words keep their times. A run of changed words between two equal ones takes the span of the words it replaced, one to one when the counts agree. A typed word gets no time.
- The diff runs only when a tick or a click needs it after the text changed, never on a keystroke. Past 1,000 edits it shares the middle by length.

## Database

- `Database.swift` uses the raw SQLite3 C API, with WAL and foreign keys on.
- Writes throw `DatabaseError`. `AppState.persist { }` shows the error and returns false. A note and its tags are saved in one transaction.
- Schema changes are new entries in `Database.migrations`: entry n upgrades version n to n + 1 (`PRAGMA user_version`). Never edit a shipped entry.
- Each table other than the notes, folders and tags has its own extension file (`Database+Vocabulary.swift`, `Database+WordTimings.swift`). The SQL helpers are internal for that reason.
- `db.audioDirectory` is the only owner of the audio folder path. Deleting a note deletes its WAV. `orphanedAudioFiles()` lists recordings no note references.
- `word_timings` keeps one row per note, deleted with the note by its foreign key. `updateTranscription(_:words:)` replaces it in the same transaction as the new text. An edit, an empty answer and the Markdown export leave it alone.

## Folders and tags

- Two folders never have names with the same `NotesFolder.directoryKey`, because both would be one directory on disk. The key is the name after the export's character cleaning, compared ignoring case and Unicode normalization as APFS does, with accents kept.
- A rename to a clashing name is refused with the reason. Creating such a folder returns the existing one (the recording sheet's new-folder field).
- Keep duplicates from older databases as they are. Every note has its own directory, and every folder operation moves only that folder's notes, so they cannot lose files.
- Tag names are unique ignoring case. A tag's name is in its notes' front matter, so renaming or deleting a tag writes their Markdown again.

## Notes folder

- `NotesFolder.swift` is the one owner of the export layout. The export is one-way and written only after the database write succeeds. The app never reads it.
- Layout: one folder per note, `<folder>/<title> <first 8 id characters>/`, with `<title>.md` and, for a note with audio, `<title>.m4a`, which the front matter names in `audio:`.
- Bump `NotesFolder.layoutVersion` (now 3) when the layout changes. `rebuildIfOutdated` then moves the export at launch. It deletes layout 2's `<title> <id8>.md` and, only when no marker exists, layout 1's `<title>.md`.
- Every operation moves or deletes only the note's own two files, and removes a note folder only when it is empty, so a user's file in it stays.
- `AudioCompressor` makes the `.m4a` copy (AAC, mono, 32 kbit/s). The app plays and transcribes only the WAV. A copy that exists is up to date, because a note's audio never changes once attached.
- `AppState+NotesFolder` encodes on one serial dispatch queue, never on the main thread or the Swift concurrency pool, because encoding blocks. It writes into a temporary folder on the same volume, then renames the file into the note's current folder on the main actor.
- A batch of notes is one job on that queue, which works out and checks every path there. The main thread does nothing per note. `prepareNotesFolder()` queues the missing copies at launch.
- Show in Finder goes through `noteFolders(_:)`, which writes a deleted folder again.

## Transcription

- `SpeechModel` is the one place for the model facts the UI shows (name, id, size, languages, cache folder). It maps the backend status and the setup output to the states, install phases and failure causes of Settings.
- `CohereBackend` holds the paths and decides from files alone whether the backend is usable: the script, the venv Python, and a venv stamp equal to the hash of the bundled `requirements.txt`. `WHISPER_NOTES_COHERE_PYTHON` overrides the Python path for tests.
- `TranscriptionEngine` owns the worker (`cohere_transcribe.py --serve`, JSON Lines, protocol in the backend README). It starts the worker on first use and runs one request at a time.
- The engine fails a request on a crash or a timeout (120 s plus the audio length, none while the model downloads) and starts a fresh worker for the next one. It passes `progress` events to the caller of `transcribe`.
- The engine stops the worker after `idleShutdown` (5 minutes), before setup and at quit. While setup runs, the status is "setting up", and the setup script removes the venv stamp first.
- `LineProcess` is the process layer. Tests start in-memory workers from `FakeWorkers` instead. Worker stderr goes to `worker.log`, never to an unread pipe.
- The worker's `BatchedTranscriber` mirrors `generate` of the pinned mlx-audio and calls its internals. Check it against every new pin.
- The vocabulary is find-and-replace after the model (`applyVocabulary(to:)`). Decode-time boosting was tried and not adopted.

### Note flow

- On Stop, `AppState+Transcription` creates the note with its audio and empty text, then queues it.
- `.transcribing(progress:)` holds the share done, set only from `progress` events. Test "is transcribing" with `isTranscribing`, never by equality.
- The text editor of a note being transcribed is read-only.
- `transcript(...)` asks the worker for `timestamps` (a note's full pass). `transcribe(...)`, used by the live preview and the smoke test, does not.
- The result passes through `applyVocabulary(to:)`. Its word timings are stored as the model wrote them, and the timeline maps them onto the corrected text.

### Languages

- `SupportedLanguage.all` holds only the model's 14 languages, with no "automatic" entry. The app language defaults to Italian, and `SupportedLanguage.stored` reads an older saved "auto" as Italian.
- `Transcription.language` is the language the note was recorded in or last transcribed in, nil for typed and older notes. `transcriptionLanguage(of:)` returns it, else the app's language. Retry, Transcribe Again and the unattended passes use it.
- `transcribe(noteId:language:)` makes the given language the note's.

### Titles

- `NoteTitle` owns titles. A recording saved with no typed title gets `hasAutomaticTitle` and a dated title. When its text arrives, the title becomes the first sentence, cut at a word near 60 characters, without trailing punctuation. Transcribe Again retitles it too.
- Any title edit in the draft clears the flag, so a typed title is never replaced. Imports keep their file name as a typed title.
- The rename goes through `updateTranscription`, which moves the note's export folder.

### Unattended passes

- `Transcription.transcribedAt` (`transcribed_at`) is when the worker last gave a final answer for the note's audio, empty text included. `updateTranscription` clears it when the audio changes.
- `resumeTranscriptions()` queues every note that `isWaitingForText` (audio, no text, no `transcribedAt`), newest first, in its language. It runs at launch when the model is ready and after a successful setup, never after a failure.
- A note the worker found empty (`hasNoSpeech`) is never queued again. A failure without an answer (crash, timeout, missing model) leaves `transcribedAt` nil, so the next launch or install tries again.
- At quit, `stopBackgroundWork()` first calls `QuickCapture.saveRunningTake()`, which saves a running take synchronously with the sheet's options, as Stop does.

### Live preview

- `RecordingWriter` fans the converted samples out to `SpeechSegmenter`. `QuickCapture` creates a `LivePreview` only for a take a sheet shows, so a take with no sheet sends no preview request.
- `AppState` holds `QuickCapture`, which holds the preview, so the preview's transcriber captures its owner weakly.
- On Stop, unsent segments are dropped and the answer in flight is ignored.

## Audio and capture

- `AudioRecorder` taps the input node in the hardware format. `RecordingWriter` owns the converter and the WAV behind one lock and computes the level. The duration is the frames written.
- On `AVAudioEngineConfigurationChange` the recorder rebuilds the tap and continues in the same file. Each recording is `<UUID>.wav`, written straight into the audio folder.
- `QuickCapture`, held by `AppState`, runs every take on the app's one recorder: start, stop, an interruption, saving and the preview.
- The global shortcut (`HotKey`, Carbon `RegisterEventHotKey`), the menu bar item and Stop call `QuickCapture.toggle()`. Never route a press through a view.
- Record and Cmd+N call `AppState.startNewRecording()`. It starts a take only when none runs (`record()`) and shows the sheet. It does nothing while another sheet or alert keeps the sheet from appearing (`canShowRecordingSheet`, which also disables the menu item).
- The sheet's Cancel calls `discard()`, which stops and deletes the take without a note. The sheet registers its `TakeOptions` (title, folder, language) only while on screen.
- `AudioRecorder` alone owns the microphone prompt (`isAwaitingPermission`). It ignores starts while the prompt is open or while recording, and its callback holds it weakly.
- At launch `WAVRecovery` repairs the header of recordings no note references and creates a note for each, with an automatic title. It never deletes a file.
- `AudioImporter` converts any readable audio or movie file to the same format on a dispatch queue, never on the Swift concurrency pool, because `copyNextSampleBuffer` blocks.
- An import writes into the hidden `.import-<note id>.wav`, created with the note and renamed when complete, so recovery never takes a partial import. At launch a leftover one is deleted, together with its note when that note still has no audio and no text.

## Paste into the front app

- `AutoPaste` is opt-in and works only with the copy setting on. A quick capture records the front app's pid at Stop.
- When the text has been copied, `PasteDecision` (pure) decides from `PasteFacts`: paste, stay silent (setting off, or no app or WhisperNotes itself in front at Stop), or skip with a reason that becomes `captureProblem`.
- Skip reasons: no Accessibility, access lost, clipboard changed since Stop, another app in front, or secure input (`IsSecureEventInputEnabled` or a focused `AXSecureTextField`).
- The paste is one synthetic Cmd+V (`kVK_ANSI_V` with an explicit Command flag). The clipboard keeps the text, with no restore.
- Every system call goes through `PasteSystem`, closures that tests replace with `FakePasteSystem`. No test needs the permission or posts a key.
- Show macOS's Accessibility prompt only when the user turns the setting on, never at a paste.
- The app is signed ad hoc, so a rebuild loses the permission while System Settings still shows it on. `AutoPaste` remembers that access was allowed once and reports `lost` instead of `notAllowed`.

## Tests

- Use Swift Testing. Swift Testing exports its own `Tag`, so the test module aliases `Tag` to the app's type.
- Give each test its own instance and `TemporaryDirectory`, with no shared state. Never use the real `UserDefaults`: inject `temp.defaults()`, stored in the temp folder, or pass none.
- Wait for background work with `eventually { <the exact condition asserted> }`, which fails after 60 s because CI runners are slow. Never sleep to show that something did not happen.
- `#require` an array's count before indexing it. Capture the test weakly in closures that background work calls, so a failed test cannot crash the run.
- The engine integration test runs only when `WHISPER_NOTES_COHERE_PYTHON` is set.
- Benchmarks run only through `make bench`, one suite at a time, on a `SyntheticLibrary` in a temp folder (`BenchLibrary`, with a backend that is never ready) and the real window content off screen (`BenchWindow`). Claim a gain only against the same suite run on the code before the change.

## Profiling

- `Signposts.interval` marks the hot paths (launch, reload, filter, save, list update) for Instruments and `Tools/profile`.
- `--library <folder> [--notes <n>]` opens the app on a generated library there, with settings in memory and the worker log in that folder. `make library` and `make profile` use it, so profiling never opens the owner's data.
