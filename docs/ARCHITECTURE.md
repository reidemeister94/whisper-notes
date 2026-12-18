---
type: explanation
description: How WhisperNotes works inside, from the processes down to the classes, with the core flows, the data model and the files on disk.
---

# Architecture

WhisperNotes is two programs that talk through a pipe. The Swift app does everything the user sees: recording, notes, search, playback and the export to the notes folder. A Python worker does one job: it turns a WAV file into text with the Cohere Transcribe 2 model. This page follows the C4 model from the outside in, then walks through the core flows, the data model and the files on disk.

The diagrams are Mermaid flowcharts drawn with C4 conventions. Each box names what it is, in brackets what it runs on, and what it does. Each arrow says what flows. Mermaid also has a native C4 syntax, but its colors are fixed and its layout is manual, so it reads poorly in GitHub's dark theme.

## System context

At the widest level the app talks to the user, the microphone and the file system. It reaches the internet only during setup, to fetch the Python packages and the model. A dashed arrow means "during setup only".

```mermaid
flowchart LR
    user["<b>You</b><br/>[Person]<br/>Records, reads and edits notes"]
    app["<b>WhisperNotes</b><br/>[Mac app]<br/>Records, transcribes and keeps voice notes"]
    mic["<b>Microphone</b><br/>[Device]<br/>Built-in, USB or Bluetooth input"]
    notes["<b>Notes folder</b><br/>[File system]<br/>One folder per note with its text and audio, usable as an Obsidian vault"]
    hf["<b>Hugging Face Hub</b><br/>[External system]<br/>Hosts the model weights"]
    pypi["<b>Python Package Index</b><br/>[External system]<br/>Hosts MLX-Audio and its dependencies"]

    user -->|"records, also by shortcut; edits, searches"| app
    mic -->|"audio"| app
    app -->|"writes one folder per note: .md and .m4a"| notes
    hf -.->|"model, about 4.3 GB, once"| app
    pypi -.->|"packages, through uv"| app

    classDef person fill:#08427b,stroke:#052e56,color:#ffffff
    classDef system fill:#1168bd,stroke:#0b4884,color:#ffffff
    classDef external fill:#6b6b6b,stroke:#4d4d4d,color:#ffffff
    class user person
    class app system
    class mic,notes,hf,pypi external
```

## Containers

Inside the Mac, WhisperNotes is three processes and four stores. The app process is the only one that is always running. It starts the worker on demand and the setup script only when the user clicks Run Setup.

```mermaid
flowchart TB
    user["<b>You</b><br/>[Person]"]
    mic["<b>Microphone</b><br/>[Device]"]

    subgraph mac["WhisperNotes on your Mac"]
        app["<b>App</b><br/>[Process: Swift, SwiftUI, AVFoundation]<br/>UI, menu bar, recording, notes, export"]
        db[("<b>Database</b><br/>[SQLite, WAL]<br/>whisper-notes.db")]
        md[("<b>Notes folder</b><br/>[.md and .m4a files]<br/>one folder per note")]
        audio[("<b>Audio folder</b><br/>[WAV, 16 kHz mono]<br/>one file per note")]
        worker["<b>Transcription worker</b><br/>[Process: Python 3.12, MLX-Audio]<br/>cohere_transcribe.py --serve"]
        setup["<b>Setup script</b><br/>[Process: bash, uv]<br/>Builds the venv, loads the model once"]
        cache[("<b>Model cache</b><br/>[Hugging Face cache]<br/>about 4.3 GB")]
    end

    hf["<b>Hugging Face Hub</b><br/>[External system]"]

    user -->|"uses"| app
    mic -->|"audio buffers"| app
    app -->|"reads and writes notes"| db
    app -->|"writes text and compressed audio copies"| md
    app -->|"writes recordings"| audio
    app <-->|"JSON Lines on stdin and stdout"| worker
    app -->|"runs on Run Setup"| setup
    worker -->|"reads WAV"| audio
    worker -->|"loads model"| cache
    setup -->|"first load fills"| cache
    hf -.->|"downloaded once"| cache

    classDef person fill:#08427b,stroke:#052e56,color:#ffffff
    classDef container fill:#438dd5,stroke:#2e6295,color:#ffffff
    classDef external fill:#6b6b6b,stroke:#4d4d4d,color:#ffffff
    class user person
    class app,setup,worker,db,audio,md,cache container
    class mic,hf external
```

Why a separate Python process? The model runs on MLX-Audio, which exists only as a Python library. A long-lived worker loads the 4.5 GB model once and then answers many requests. Measured on a MacBook Pro M4 Pro (48 GB) on 2026-12-18 with the backend benchmark, medians of 3 runs:

| Step | Time |
|---|---|
| Worker ready after launch, model already cached | 0.38 s |
| Transcribe a 6 s phrase, model loaded | 0.13 s |
| Transcribe a 113 s recording, model loaded | 1.87 s |
| Transcribe a 243 s memo, model loaded | 4.65 s |

The worker holds about 4.5 GB of memory while it is alive. That is why the app stops it after 5 idle minutes instead of keeping it forever.

The worker protocol is one JSON object per line in each direction. The app sends `{"id":2,"op":"transcribe","audio":"/…/Audio/3F2A….wav","language":"it","verbatim":false}` and reads back `{"id":2,"ok":true,"text":"…","seconds":1.87}`. The full protocol is in [the backend README](../Sources/WhisperNotes/Resources/CohereBackend/README.md).

## Components of the app

The app is one library target, `WhisperNotesLib`, and a thin executable, `WhisperNotes`, that holds only `@main`, the menu commands and the menu bar item. All state lives in one `@MainActor` object, `AppState`, which the views read through `@EnvironmentObject`. Each feature adds an extension file to it: `AppState+Transcription`, `AppState+Audio`, `AppState+Backend`, `AppState+QuickCapture` and `AppState+Vocabulary`.

The library's sources are grouped by area, and the tests in `Tests/WhisperNotesTests` mirror the same folders:

| Folder in `Sources/WhisperNotes` | What it holds |
|---|---|
| `State` | `AppState` and its extensions, the models, `NoteDraft`, `QuickCapture` and the global shortcut |
| `Persistence` | `Database` and `NotesFolder` |
| `Audio` | Recording, conversion, speech segments, import, compression, playback and WAV recovery |
| `Transcription` | The engine, the backend paths, the process layer, the live preview and the vocabulary |
| `Views` | Every SwiftUI view, the menu bar menu and the shortcut recorder |
| `Resources` | The bundled Python backend, `CohereBackend` |

The tests add two folders of their own: `Support` for the fakes and fixtures, and `Benchmarks` for the `make bench` suites.

The first diagram shows how audio becomes text.

```mermaid
flowchart TB
    views["<b>Views</b><br/>[SwiftUI]<br/>RecordingView, menu bar menu, status banners"]
    state["<b>AppState</b><br/>[ObservableObject, main actor]<br/>+Transcription, +Audio, +Vocabulary"]
    capture["<b>QuickCapture</b><br/>[ObservableObject, Carbon hot key]<br/>Runs every take, global shortcut"]
    recorder["<b>AudioRecorder</b><br/>[AVAudioEngine]<br/>Input tap, device changes"]
    writer["<b>RecordingWriter + SpeechSegmenter</b><br/>[AVAudioConverter, Accelerate]<br/>16 kHz WAV, level, speech segments"]
    preview["<b>LivePreview</b><br/>[ObservableObject]<br/>Draft text while recording"]
    importer["<b>AudioImporter</b><br/>[AVAssetReader]<br/>Any audio or video file to WAV"]
    vocab["<b>Vocabulary</b><br/>[Swift]<br/>Find and replace in a transcript"]
    engine["<b>TranscriptionEngine</b><br/>[Swift]<br/>Queue, timeouts, idle stop"]
    backend["<b>CohereBackend + LineProcess</b><br/>[Foundation Process]<br/>Readiness, worker launch, lines"]
    worker["<b>Transcription worker</b><br/>[Python process]"]

    views -->|"actions"| state
    views -->|"start, stop"| capture
    state -->|"holds"| capture
    capture -->|"one recorder for the app"| recorder
    capture -->|"a preview for a take the sheet shows"| preview
    recorder -->|"input buffers"| writer
    writer -->|"speech segments"| preview
    preview -->|"each segment, through AppState"| engine
    state -->|"imports files with"| importer
    state -->|"transcribe(audio, language)"| engine
    state -->|"applies to new text"| vocab
    engine -->|"launches through"| backend
    backend <-->|"stdin, stdout"| worker

    classDef component fill:#85bbf0,stroke:#5d82a8,color:#000000
    classDef external fill:#6b6b6b,stroke:#4d4d4d,color:#ffffff
    class views,state,capture,recorder,writer,preview,importer,vocab,engine,backend component
    class worker external
```

`QuickCapture` runs every take, from start to saved note, on the app's one `AudioRecorder`, so two recordings can never run at once. The recording sheet, the global shortcut and the menu bar item all call the same `toggle()`. The sheet adds only the options of the take: while it is on screen it registers its title, folder and language, and it displays the shared state. The recorder alone knows whether the first-use microphone prompt is open, and it ignores every start until the user answers, so no second answer can turn on the microphone behind the user's back. The shortcut uses Carbon's `RegisterEventHotKey`, which sees only its own key combination, so macOS asks for neither Accessibility nor Input Monitoring access.

`AudioRecorder` taps the microphone in its own hardware format, often 48 kHz. `RecordingWriter` converts each buffer to 16 kHz mono and appends it to one 16-bit WAV, about 32 KB per second. It also computes the level meter from the same samples and hands them to `SpeechSegmenter` for the live preview. When the input device changes, for example when AirPods connect, the recorder rebuilds the tap for the new format and keeps writing to the same file.

`AudioImporter` converts any file AVFoundation can decode, including the first audio track of a movie, into the same WAV format. It runs on a Grand Central Dispatch queue, never on the Swift concurrency pool, because its reader blocks a thread per file.

`TranscriptionEngine` owns the worker. It sends one request at a time and queues the rest. It does not know how a process is started: it receives a `WorkerLauncher` closure. In the app, `CohereBackend.makeLauncher()` returns one that starts a `LineProcess`. In the tests, `FakeWorkers` returns an in-memory worker that answers like the real one.

`CohereBackend` decides from files alone whether transcription can run, so the check costs nothing at launch. The bundled script must exist, the venv Python must exist, and the venv stamp must equal the SHA-256 of the bundled `requirements.txt`. A missing stamp or a different one means "out of date", which is how an app update that changes the backend pin asks the user to run setup again.

The second diagram shows how notes are stored, edited and played.

```mermaid
flowchart TB
    views["<b>Views</b><br/>[SwiftUI]<br/>Sidebar, note list, note detail, Settings"]
    state["<b>AppState</b><br/>[ObservableObject, main actor]<br/>Notes, folders, tags, settings"]
    draft["<b>NoteDraft</b><br/>[ObservableObject]<br/>Title and text being edited"]
    player["<b>AudioPlayerBar + AudioPlayback</b><br/>[AVAudioPlayer]<br/>Play, seek, speed"]
    database["<b>Database</b><br/>[SQLite C API]<br/>Tables, migrations, audio folder path"]
    mdsync["<b>NotesFolder + AudioCompressor</b><br/>[Foundation, AVFoundation]<br/>One folder per note, audio copies, rebuild"]
    recovery["<b>WAVRecovery</b><br/>[Foundation]<br/>Repairs unclosed WAV headers"]
    sqlite[("<b>whisper-notes.db</b>")]
    audio[("<b>Audio folder</b>")]
    mdfolder[("<b>Notes folder</b>")]

    views -->|"reads, calls"| state
    views -->|"binds the editor to"| draft
    views -->|"shows"| player
    draft -->|"edits schedule autosave"| state
    state -->|"writes first"| database
    state -->|"then exports"| mdsync
    state -->|"at launch"| recovery
    database --> sqlite
    mdsync --> mdfolder
    mdsync -->|"reads WAV to compress"| audio
    player -->|"reads"| audio

    classDef component fill:#85bbf0,stroke:#5d82a8,color:#000000
    classDef store fill:#438dd5,stroke:#2e6295,color:#ffffff
    class views,state,draft,player,database,mdsync,recovery component
    class sqlite,audio,mdfolder store
```

Every write goes to SQLite first. Only when it succeeds does `NotesFolder` write the note's folder. A database write that fails throws `DatabaseError`; `AppState.persist` shows it in an alert, "Could not save the change: …", and nothing is exported.

The audio copy in a note's folder is written later, in the background. `AudioCompressor` encodes the WAV into AAC on one serial dispatch queue, one note at a time, never on the main thread and never on the Swift concurrency pool, because encoding blocks its thread. An hour of speech takes 1.7 s and becomes a 14 MB `.m4a`. Each note is encoded once: its audio never changes after it is attached, so a copy that exists is up to date. The encoder writes into a temporary folder on the same volume, and the finished file is renamed into the note's folder, read again at that moment in case the note was renamed, moved or deleted meanwhile.

`NoteDraft` holds the title and text of the selected note while the user types. It is a separate object so that a keystroke re-renders only the editor, not every view that observes `AppState`. With 5,000 notes, a keystroke costs about 2 ms to render this way (`make bench`, editor typing suite).

`WAVRecovery` exists because `AVAudioFile` writes the WAV sizes only when the file is closed. A crash or a force-quit during a recording leaves every sample on disk behind a header that says "no audio". At launch, `AppState` looks for WAV files that no note references, repairs their headers and turns each one into a note titled "Recovered recording …", which is then transcribed.

## Core flows

### From recording to text

A recording starts from the recording sheet, from the global shortcut or from the menu bar, with or without a window. All three call `QuickCapture`, which runs the same steps on the same recorder. The note exists as soon as the user stops, with its audio and empty text. Transcription happens afterwards, in the background. Quitting in the middle loses nothing: the next launch shows the note as "Not transcribed yet" with a Transcribe button.

```mermaid
sequenceDiagram
    actor User
    participant Start as Sheet, shortcut or menu bar
    participant Capture as QuickCapture
    participant Rec as AudioRecorder
    participant State as AppState
    participant Store as Database + NotesFolder
    participant Engine as TranscriptionEngine
    participant Worker as Python worker

    User->>Start: ⌘N and Record, or ⌃⇧Space in any app
    Start->>Capture: toggle()
    Capture->>State: recordingSheetOpened()
    State->>Engine: prepare(): load the model while the user speaks
    Capture->>Rec: startRecording(), with a start sound
    Note over Rec: writes a new WAV in the Audio folder as it records
    User->>Start: Stop, or the shortcut again
    Start->>Capture: toggle()
    Capture->>Rec: stopRecording()
    Rec-->>Capture: Recording(url, duration)
    Capture->>State: saveRecording(title, folder, language): the sheet closes
    State->>Store: insert note with empty text, write its folder, encode .m4a in the background
    State->>Engine: transcribe(audio, language, verbatim)
    Engine->>Worker: {"op":"transcribe", ...}
    Worker-->>Engine: {"ok":true, "text":"..."}
    Engine-->>State: text
    State->>Store: apply the vocabulary, update the note, rewrite .md
    opt no sheet on screen, clipboard setting on
        State-->>Capture: the note's state clears: copy its text
    end
```

Takes differ only in what `QuickCapture` passes to `saveRecording`, and that depends only on whether a sheet is on screen when the take is saved, not on who started or stopped it. With a sheet, the take gets the title, folder and language the user chose there, read at save time so edits made while recording count; a new folder name typed but not yet confirmed is created then. With no sheet, the take is a quick capture: a title such as "Recording 2026-12-18 15:30", no folder, the default language, and its text goes to the clipboard. So a take started by the shortcut and stopped in the sheet gets the sheet's choices, and a take started in the sheet and stopped by the shortcut does too. A recording the recorder had to stop on its own, for example because the input device went away, is saved the same way, once. Presses never go through the sheet, so they work with the main window closed.

Per-note transcription state lives in memory only, in `AppState.transcriptionStates`: importing, transcribing, or failed with a message. A note with audio and empty text and no state is by definition "not transcribed". While a note waits for its text, its editor is read-only, so no typing can be overwritten by the result. An empty result becomes the failure "No speech detected in the recording." The Retry and Transcribe Again buttons both open `TranscribeSheet`, which lets the user pick a language and confirms before it replaces existing text.

An imported file follows the same path with one extra step at the start. The note is created at once in the "importing" state, without audio. The file is converted in the background into a hidden `.import-<note id>.wav` in the audio folder, which recovery never picks up, and renamed to an ordinary recording name only when complete. Only that complete WAV is attached to the note, so the database never points at a partial file. If the app quits mid-import, the next launch deletes the hidden file and the note it left with no audio and no text, as a failed import would, and asks the user to import the file again: the source file was never touched.

### Live preview while recording

While the sheet shows a take, it shows a draft of the text. The draft comes from short pieces of the recording, sent to the same warm worker as they finish.

```mermaid
sequenceDiagram
    participant Writer as RecordingWriter
    participant Seg as SpeechSegmenter
    participant Capture as QuickCapture
    participant Preview as LivePreview
    participant Engine as TranscriptionEngine
    participant Sheet as RecordingView

    Writer->>Writer: convert a buffer to 16 kHz, append it to the WAV
    Writer->>Seg: the same samples
    Seg-->>Capture: a segment, after 1.25 s of silence or at 12 s
    Capture->>Preview: the segment, only while a sheet shows the take
    Preview->>Engine: the segment as a temporary WAV, through AppState
    Engine-->>Preview: text, with the vocabulary applied
    Preview-->>Sheet: the draft grows
    Note over Preview,Engine: on Stop: unsent segments are dropped, the answer in flight is ignored
```

`SpeechSegmenter` looks at the samples in frames of 0.25 s. A frame is speech when its RMS is above 0.008, about -42 dBFS. A segment closes after 1.25 s of silence. Continuous speech is cut at 12 s, at the quietest frame of the last 6 s, so the draft keeps moving. A segment with less than 1.2 s of speech, such as a cough, is dropped.

The draft is only a preview. The note's text always comes from one full pass over the whole file after Stop, so a word cut at a segment edge never reaches the note. The worker has no cancel, so Stop waits at most for the one segment in flight. Measured on an M4 Pro on 2026-12-18, a 6 s segment became text in 0.20 s, and the segmenting cost under 1 ms per minute of audio. `QuickCapture` creates the preview only for a take a sheet shows, including one the shortcut started before the sheet opened. A take with no sheet still cuts segments, but has no preview, so it sends no request to the worker. The preview holds its owner weakly: `AppState` holds `QuickCapture`, which holds the preview, so a strong reference back would keep all three alive. Without a ready backend the sheet records as before, with no preview.

### Worker lifecycle

The worker starts lazily and stops on its own. Nothing runs at launch, so an app that is only used to read notes never loads the model.

```mermaid
sequenceDiagram
    participant State as AppState
    participant Engine as TranscriptionEngine
    participant Worker as Python worker

    Note over State,Worker: app launch: no worker yet
    State->>Engine: prepare(), when the sheet opens or a quick capture starts
    Engine->>Worker: start the process, then {"op":"load"}
    opt model not in the cache
        Worker-->>Engine: {"event":"downloading"}
        Note over Engine,Worker: no timeout while the model downloads
    end
    Worker-->>Engine: {"ok":true}
    State->>Engine: transcribe(...), one request at a time
    Worker-->>Engine: {"ok":true, "text":"..."}
    alt no request for 5 minutes
        Engine->>Worker: terminate: frees about 4.5 GB
    else the worker crashes
        Worker-->>Engine: exit code
        Engine-->>State: the request fails, see worker.log
    else no answer within 120 s plus the audio length
        Engine->>Worker: terminate
        Engine-->>State: the request fails with a timeout
    else the user runs setup
        State->>Engine: stop(): terminate until setup ends
    else the app quits
        State->>Engine: shutdown(): terminate, never start again
    end
    Note over State,Worker: after a stop, the next request starts a fresh worker
```

Every new worker gets a generation number. Lines and exit codes from an older worker are ignored, so a late message from a stopped process can never complete a newer request. The worker's stderr is appended to `CohereBackend/worker.log`, which starts over when a worker starts and the file is above 1 MB. A file never fills up and blocks the child the way an unread pipe does, and a retry keeps the crashed worker's traceback. The worker also exits by itself when its stdin closes, so it cannot outlive the app.

The timeout is generous on purpose. A 243 s memo transcribes in 4.65 s, so the 120 s floor plus the audio length only catches a hung worker. A model download has no predictable length, so the `downloading` event lifts the timeout for that request.

### Editing and autosave

The editor binds to `NoteDraft`, never to the stored note. `AppState` decides when the draft is saved.

```mermaid
sequenceDiagram
    actor User
    participant Editor as TranscriptionDetailView
    participant Draft as NoteDraft
    participant State as AppState
    participant Store as Database + NotesFolder

    User->>Editor: selects a note
    Editor->>State: selectedTranscriptionId = id
    State->>State: flush the previous draft, load this note
    User->>Editor: types
    Editor->>Draft: content changes
    Draft->>State: onEdit: restart the 3 s autosave timer
    Note over State: 3 s without typing
    State->>Store: update title and text, rename the note's folder and files if the title changed
    Note over State,Store: also saved at once on ⌘S, Enter in the title,<br/>selection change, editor closing and app quit
```

A save writes only the edited title and text onto the current version of the note. A favorite, tag or folder change made in between is kept. When the draft has no edits, it follows the stored note, so a transcription result that arrives later is not reverted. The quit save runs synchronously inside the `willTerminate` notification, because an asynchronous hop would run after the process is gone.

### First-run backend setup

Setup runs inside the app, with its output shown live in Settings.

```mermaid
sequenceDiagram
    actor User
    participant Settings as Settings window
    participant State as AppState
    participant Script as setup_cohere_backend.sh
    participant HF as Hugging Face Hub

    User->>Settings: Run Setup
    Settings->>State: runBackendSetup()
    State->>State: find uv in /opt/homebrew/bin, /usr/local/bin, ~/.local/bin, ~/.cargo/bin
    State->>State: stop the worker, status "setting up"
    State->>Script: start with bash, stdout and stderr merged
    Script->>Script: remove the venv stamp
    Script->>Script: uv venv --python 3.12, uv pip sync requirements.txt
    Script->>Script: write venv/requirements.sha256
    Script->>HF: first model load downloads about 4.3 GB
    Script-->>Settings: every output line, the last 500 kept
    Script-->>State: exit code
    State->>State: check the files again: "Ready to transcribe."
```

A GUI app started from Finder gets no shell `PATH`, which is why the app looks for uv in the places its installers use. `uv pip sync` makes the venv match `requirements.txt` exactly, so running setup again after an upgrade also removes packages the new pin no longer needs.

While setup replaces the venv, nothing may transcribe with it. The app stops the worker, which would otherwise hold a second copy of the model next to the one setup loads. Its status reads "Setting up the transcription backend", and a transcription asked for meanwhile fails with that message. The script also removes the venv stamp first, so a setup that stops halfway reads as "out of date" and is never used half replaced.

## Data model

SQLite is the only source of truth. The database uses WAL journaling and enforces foreign keys. Ids are UUID strings and dates are ISO 8601 text with fractional seconds.

```mermaid
erDiagram
    folders {
        TEXT id PK
        TEXT name
        INTEGER sort_order
        TEXT created_at
    }
    transcriptions {
        TEXT id PK
        TEXT title
        TEXT content "empty until transcribed"
        TEXT folder_id FK "NULL means Uncategorized"
        INTEGER is_favorite "0 or 1"
        REAL duration "seconds of audio"
        TEXT audio_filename "UUID.wav in the Audio folder"
        TEXT created_at
        TEXT updated_at
    }
    tags {
        TEXT id PK
        TEXT name UK
        TEXT color "hex, such as #0A84FF"
    }
    transcription_tags {
        TEXT transcription_id PK, FK
        TEXT tag_id PK, FK
    }
    vocabulary {
        TEXT id PK
        TEXT heard "what the model writes"
        TEXT written "what the user wants"
    }

    folders |o--o{ transcriptions : "holds"
    transcriptions ||--o{ transcription_tags : "has"
    tags ||--o{ transcription_tags : "labels"
```

Deleting a folder sets `folder_id` to NULL, so its notes move to Uncategorized. Deleting a note or a tag deletes its rows in `transcription_tags`. Deleting a note also deletes its WAV file. A note and its tags are always saved in one transaction. The note list loads every note's tags in one query, not one query per note. With 5,000 notes, `make bench` measures 11 ms to load all notes, 13 ms to update one note and reload, and 15 ms to search.

The `vocabulary` table stands alone. Each row says: when a transcript contains `heard`, write `written`. Matching works on whole words, ignores case and accents, and prefers the longest phrase, so "dublato" becomes "deployed" but "dublatore" stays.

Settings are not in the database. They live in `UserDefaults` under `language`, `notesPath`, `transcriptStyle`, `hasCompletedSetup`, `quickCaptureShortcut` and `copyQuickCaptureText`. The shortcut is stored as JSON, where `null` means the user turned it off and a missing key means the default, ⌃⇧Space.

### Migrations

The schema version is SQLite's `PRAGMA user_version`. `Database.migrations` is an array of SQL scripts, and entry n upgrades a database from version n to version n + 1. At open, the app runs every entry above the stored version, each in its own transaction together with its version bump. Today there are two entries: version 1 creates the original four tables, and version 2 adds `vocabulary`.

The rule is simple: append a new entry, never edit a shipped one. A shipped entry has already run on users' databases, so editing it changes nothing for them and makes new databases differ from old ones. Version 1 uses `CREATE TABLE IF NOT EXISTS` because databases created before versioning already hold those tables. A migration that fails stops the app at launch, rather than letting it run on a half-upgraded schema.

## Files on disk

Application data lives in Application Support:

```text
~/Library/Application Support/WhisperNotes/
├── whisper-notes.db           # the database, plus -wal and -shm files while open
├── Audio/
│   └── 3F2A9C1E-….wav         # one recording per note, named by a fresh UUID
└── CohereBackend/
    ├── venv/                  # made by the setup script
    │   ├── bin/python
    │   └── requirements.sha256
    └── worker.log             # worker stderr, appended, starts over above 1 MB
```

The model is in the Hugging Face cache, `~/.cache/huggingface/hub/models--CohereLabs--cohere-transcribe-2.0/` by default. The worker opens it with no network call when it is complete. The live preview writes each segment to a WAV in the system temporary folder and deletes it once the segment is transcribed.

The notes folder holds the export, one folder per note:

```text
~/Documents/Whisper Notes/
├── .whisper-notes-export                  # export layout version, today "3"
├── Grocery list 0B7D41A2/                 # a note in Uncategorized, typed, with no audio
│   └── Grocery list.md
└── Work/
    └── Recording 2026-12-18 1530 3F2A9C1E/
        ├── Recording 2026-12-18 1530.md
        └── Recording 2026-12-18 1530.m4a  # AAC copy of the recording, mono, 32 kbit/s
```

A note's folder is `<folder>/<title> <first 8 id characters>/`. The id suffix makes the name unique, so two notes with the same title never share a folder, and the files inside carry the clean title. Characters that macOS, Windows or Obsidian refuse are removed, which is why the title "Recording 2026-12-18 15:30" becomes `1530` in the names. The `.m4a` is a copy: the WAV in Application Support stays the only file the app plays and transcribes, so nothing breaks when the user deletes, moves or renames files in the notes folder, or iCloud evicts them. It costs about 14 MB per hour of speech against 115 MB for the WAV. A Markdown file looks like this:

```markdown
---
id: 3F2A9C1E-5B6D-4E8F-9A0B-1C2D3E4F5A6B
date: 2026-12-18T14:30:00Z
tags: ["work", "aws"]
favorite: true
duration: 113
audio: "Recording 2026-12-18 1530.m4a"
---

# Recording 2026-12-18 15:30

The transcribed text.
```

The `audio` line appears only for a note with audio and names the copy next to the file, so Obsidian or a script can find it.

The export is one-way: the app writes these files and never reads them. Each change of a note moves its own two files: a title edit renames the folder and both files, a move takes them to the other category folder, and a delete removes them. A note folder is removed only once nothing else is left in it, so a file the user put there stays, in the old folder.

A rebuild makes the folder match the database. It writes every note at its current path and deletes only names the app itself created: the files of a note folder found at another path, whose audio copy moves to the current path, and, when it migrates an older layout, that layout's files. Layout 2 wrote `<folder>/<title> <first 8 id characters>.md`, and layout 1, which wrote no version file, `<folder>/<title>.md`. Any other file stays, even one that carries a note's id, because the user may have renamed it, and another tool may share the vault. A folder the user copied without renaming keeps the app's name, so the rebuild cannot tell it from a stale export and removes the app's files in it. The app rebuilds at launch when `.whisper-notes-export` holds another layout version, and whenever the user picks a new notes folder. At every launch it also queues the audio copies that are missing, such as those of an older layout or one a quit interrupted.

Show in Finder, in a note's More menu or the list's context menu, opens the note's folder, writing it again first if the user deleted it. With several notes selected it selects their folders in Finder.
