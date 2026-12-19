---
type: explanation
description: How WhisperNotes works inside, from the processes down to the classes, with the core flows, the data model and the files on disk.
---

# Architecture

WhisperNotes is two programs that talk through a pipe. The Swift app does everything the user sees: recording, notes, search, playback and the export to the notes folder. A Python worker does one job: it turns a WAV file into text with the Cohere Transcribe 2 model. This page follows the C4 model from the outside in, then walks through the core flows, the data model and the files on disk.

## How to read the diagrams

Every diagram uses the C4 colors. Dark blue is a person, mid blue is our system, blue is a container (a process or a store), light blue is a component inside the app, and grey is anything outside WhisperNotes. A box names what it is, then in brackets what it runs on, then what it does. An arrow says what flows. A dashed arrow happens only while the speech model is installed. The sequence diagrams color each participant the same way.

The diagrams are PlantUML sources in [`diagrams/`](diagrams/), drawn with the C4-PlantUML library. Each one is rendered to a light and a dark SVG, so it follows your GitHub theme. [CONTRIBUTING.md](CONTRIBUTING.md#how-to-change-a-diagram) explains how to change one.

## System context

At the widest level the app talks to you, the microphone and the notes folder. If you turn on the paste setting, it also types one ⌘V into the app you were using when a quick capture stopped. It reaches the internet only while it installs the speech model, to fetch the Python packages and the model weights.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/context-dark.svg">
  <img src="diagrams/context-light.svg" alt="System context: you use WhisperNotes, the microphone sends it audio, it writes the notes folder, which you open in Finder or Obsidian; Hugging Face Hub and the Python Package Index are used only during install">
</picture>

## Containers

Inside the Mac, WhisperNotes is three processes and four stores. The app process is the only one that runs all the time. It starts the worker when a take begins or a note needs text, and it runs the setup script only when you click Download Speech Model in Settings.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/containers-dark.svg">
  <img src="diagrams/containers-light.svg" alt="Containers: the Swift app reads and writes the database, writes the audio folder and exports the notes folder; it talks JSON Lines with the Python worker, which reads the WAV files and loads the model from the Hugging Face cache; the setup script builds the Python environment and fills the model cache">
</picture>

Why a separate Python process? The model runs on MLX-Audio, which exists only as a Python library. A long-lived worker loads the model once and then answers many requests. On a MacBook Pro M4 Pro (48 GB) on 2026-12-18, with the backend benchmark and medians of 3 runs, the worker was ready 0.38 s after launch with the model already cached, and a 6 s phrase took 0.13 s.

The model works on pieces of at most 35 s, so a 24-minute meeting is 45 pieces. MLX-Audio decodes them one after the other, one token at a time, and the GPU waits for Python at every token. The worker therefore decodes up to 8 pieces together, in step, and queues each step on the GPU before it checks whether the last one ended. The encoder still costs about 0.31 s per piece, batched or not, because it is limited by compute, and it is now most of the time: 7.8 s of the 9 s a 13-minute file takes. That is why long audio got about 1.5 times faster and not more. Measured on the same M4 Pro on 2026-12-19, model loaded, medians of 3 runs, before and after batching:

| Audio | Pieces | Before | After |
|---|---|---|---|
| 23.5 s recording | 1 | 0.35 s | 0.33 s |
| 113 s recording | 4 | 1.83 s | 1.43 s |
| 243 s voice memo | 8 | 4.45 s | 2.95 s |
| 13 minutes of recordings joined | 25 | 13.1 s | 8.9 s |
| 24 minutes of recordings joined | 45 | 23.7 s | 16.5 s |

Audio of one piece gives exactly the text MLX-Audio gives. With several pieces in a batch, the GPU rounds the bf16 numbers differently, and a near tie can flip. In long recordings a few pieces then differ in punctuation or a word: on the 13-minute file, 1 word in about 1,350 changed, for example "mancano due settimane allo stipendio" for "manca due settimane lo stipendio". Exact equality would mean decoding one piece at a time, the speed we started from. Batches of 8 are the sweet spot: 16 were no faster and raised the GPU peak from 5.35 GB to 6.05 GB.

The app always asks for the time of each word, so you can play a note from any word. The times come from MLX-Audio's aligner, which reads two of the encoder's layers and the pauses in the audio. Reading those layers leaves the encoder's output unchanged, so the text is the same with and without timings. The worker aligns each batch of 8 pieces on a second thread while the GPU encodes the next batch. Measured the same day against a run without timings, they add 3% on 23 s, 9% on 113 s (1.57 s), 12% on 243 s (3.30 s), 2.5% on 13 minutes (9.34 s) and 5% on 24 minutes (17.20 s). Audio of one batch, up to about 4.7 minutes, pays the alignment at the end, which is why the memo costs the most.

The model is also accurate on real Italian speech. The accuracy evaluation in `Tools/cohere-backend` scores 150 recordings of the FLEURS Italian test set (read Wikipedia sentences, CC BY 4.0, about 37 minutes) and three longer clips of 2, 5 and 8 minutes. The long clips matter because the model decodes 35 s pieces, so they check that no words are lost where two pieces meet. On an M4 Pro on 2026-12-19, with mlx-audio 0.6.12 in clean mode:

| Weights | Word error rate | Character error rate | Real-time factor | Peak memory |
|---|---|---|---|---|
| bf16, the ones the app uses | 1.05% | 0.34% | 0.019 | 4.72 GB |
| 8-bit | 1.08% | not reported | the same | 3.01 GB |

A real-time factor of 0.019 means 52 minutes of audio took 59 s. The word error rate is 0.78% on the short recordings and 1.75% on the long clips, and no error in the long clips falls where two pieces meet. Most errors are foreign names, such as "Martelly" written "Martelli". The 8-bit weights save 1.7 GB but are no faster and change 3 of 153 texts, so the app keeps bf16. Read speech near 1% is close to the ceiling: this set catches regressions, but it does not stand for dictation full of English technical terms. The baseline is `Tools/cohere-backend/baselines/fleurs-it-v1-clean.json`. These numbers predate batched decoding and word timings; with them, the word error rate stays at 1.05% and none of the 153 texts changes.

The worker holds about 5 GB of memory while it is alive, and its GPU memory peaks at about 5.35 GB on long audio, against 4.6 GB before batching. With word timings, the peak on the 24-minute file is 5.41 GB. That is why the app stops it after 5 idle minutes instead of keeping it forever.

The worker protocol is one JSON object per line in each direction. The app sends `{"id":2,"op":"transcribe","audio":"/…/Audio/3F2A….wav","language":"it","verbatim":false}` and reads back `{"id":2,"ok":true,"text":"…","seconds":1.43}`. The note's full pass adds `"timestamps":true`, and the answer then also carries `"words":[{"w":"Ciao,","s":0.12,"e":0.5},…]`: each word of the text with its start and end in seconds, rounded to the millisecond. The live preview asks for no timings, because the full pass replaces its draft. For audio longer than one piece, the worker first sends `{"id":2,"event":"progress","done":16,"total":45}` after each batch: 16 of 45 pieces are done. Audio of one piece sends no progress, so the worker alone decides when progress exists. The full protocol is in [the backend README](../Sources/WhisperNotes/Resources/CohereBackend/README.md).

The app knows whether the worker can run from three files alone, so the check costs nothing at launch. The bundled script must exist, the venv's Python must exist, and the stamp file in the venv must hold the SHA-256 of the bundled `requirements.txt`. A missing or different stamp means "needs an update". That is how an app update that changes the backend pin asks you to click Update Speech Model, while the 4.3 GB model already downloaded is kept.

## Components of the app

The app is one library target, `WhisperNotesLib`, and a thin executable, `WhisperNotes`, that holds only the entry point and the declaration of the windows, the Settings window and the menu bar item. Everything else, menu commands included, is in the library. All state lives in one main-actor object, `AppState`, which every view reads. Each feature adds an extension file to it: `AppState+Transcription`, `+Audio`, `+Backend`, `+FolderNaming` (the folder operations), `+Launch`, `+ListUpdates`, `+NotesFolder`, `+QuickCapture`, `+Search`, `+Selection`, `+Tags`, `+Vocabulary` and `+WordTimings`.

The library's sources are grouped by area, and the tests in `Tests/WhisperNotesTests` mirror the same folders:

| Folder in `Sources/WhisperNotes` | What it holds |
|---|---|
| `State` | `AppState` and its extensions, the models, `NoteDraft`, `QuickCapture` and the global shortcut |
| `Persistence` | `Database` and `NotesFolder` |
| `Audio` | Recording, conversion, speech segments, import, compression, playback and WAV recovery |
| `Transcription` | The engine, the backend paths, the process layer, the live preview, the vocabulary and the model facts Settings shows |
| `Views` | Every SwiftUI view, the menu commands, the menu bar menu and the shortcut recorder |
| `Resources` | The bundled Python backend, `CohereBackend` |

The tests add two folders of their own: `Support` for the fakes and fixtures, and `Benchmarks` for the `make bench` suites.

The app's components fill four views, each grouped around one job: recording a take, turning audio into text, storing and exporting notes, and editing, searching and playing them.

### Capture

The capture view shows how a take is recorded, from the first press to the saved note.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/components-capture-dark.svg">
  <img src="diagrams/components-capture-light.svg" alt="Capture components: views start and stop QuickCapture; QuickCapture runs the one AudioRecorder, whose RecordingWriter writes the WAV to the audio folder and hands speech segments back; QuickCapture feeds the segments to LivePreview, saves the take through AppState, and asks AutoPaste to send one Command-V to the app you were using">
</picture>

`QuickCapture` runs every take, from the first press to the saved note, on the app's one `AudioRecorder`. So two recordings can never run at once. The recording sheet, the global shortcut and the menu bar item all start and stop a take the same way. The sheet only adds the options of the take: while it is on screen it lends its title, folder and language, and it shows the shared state. The recorder alone knows whether the first-use microphone prompt is open. It ignores every start until you answer, so a second press can never turn the microphone on behind your back. The shortcut uses a Carbon hot key, which sees only its own key combination, so macOS asks for neither Accessibility nor Input Monitoring access.

The app asks for two permissions, each only when a feature needs it. Microphone access is asked the first time you record. Accessibility access is asked only when you turn on "Paste the text into the app you were using", because posting a key to another app needs it. The global shortcut needs neither.

`AudioRecorder` taps the microphone in its own hardware format, often 48 kHz. `RecordingWriter` converts each buffer to 16 kHz mono and appends it to one 16-bit WAV, about 32 KB per second, or 115 MB per hour. It computes the level meter from the same samples and hands them to `SpeechSegmenter` for the live preview. When the input device changes, for example when AirPods connect, the recorder rebuilds the tap for the new format and keeps writing to the same file. All this work on the tap's thread costs 6.5 ms per minute of audio, about 0.01% of one core (`make bench`, M4 Pro, 2026-12-19), so recording never stutters.

`AutoPaste` is the optional last step of a quick capture, described with the recording flow below. Its rules live in `PasteDecision`, a small type with no system calls, so each rule is tested without the permission.

### Transcription

The transcription view shows how audio becomes a note's text.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/components-transcription-dark.svg">
  <img src="diagrams/components-transcription-light.svg" alt="Transcription components: a saved take or a preview segment reaches AppState, which imports files through AudioImporter, applies the Vocabulary and sends audio to the TranscriptionEngine; the engine reaches the Python worker through CohereBackend and LineProcess, which also run the setup script while the speech model is installed">
</picture>

`AudioImporter` converts any file AVFoundation can decode, including the first audio track of a movie, into the same WAV format. It runs on a Grand Central Dispatch queue, never on the Swift concurrency pool, because its reader blocks a thread per file. A one-hour stereo AAC file takes 1.9 s to import (`make bench`, M4 Pro, 2026-12-19).

`TranscriptionEngine` owns the worker. It sends one request at a time and queues the rest. It does not know how a process starts: it is handed a function that starts one. In the app that function comes from `CohereBackend` and starts a real process through `LineProcess`. In the tests it starts an in-memory worker that answers like the real one, so `make test` needs no model.

### Storage and export

The storage view shows the order of every write, and the background work that keeps the notes folder complete.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/components-storage-dark.svg">
  <img src="diagrams/components-storage-light.svg" alt="Storage components: AppState writes the Database first and puts the written notes into its list in place, then NotesFolder exports the note's files, then AudioCompressor encodes the missing audio copies and hands each finished .m4a to NotesFolder; at launch WAVRecovery repairs the WAV files no note references">
</picture>

Every write goes to SQLite first. Only when it succeeds does `NotesFolder` write the note's folder. A database write that fails shows an alert, "Could not save the change: …", and nothing is exported.

A write does not read the notes back. The notes it wrote are what the database now holds, so `AppState+ListUpdates` puts them into the list in place, and reads the folder counts again only when a note changed folder. Saving one note, as the autosave does every 3 s while you type, takes 0.7 ms at 5,000 notes and 1.6 ms at 20,000, against 11.6 ms and 49 ms when every save reloaded. A full reload still runs at launch and after a folder or tag change, which are rare. Launch also got faster: the window shows the list after 169 ms at 5,000 notes and 268 ms at 20,000, against 291 ms and 778 ms before. Most of the old time went to checking the audio copies on the main thread. That check now runs as one background job on the copy queue, after the window is on screen. These numbers are `make bench` medians on an M4 Pro with 48 GB, 2026-12-19.

The audio copy in a note's folder is written later, in the background. `AudioCompressor` encodes the WAV into AAC on one serial queue, one note at a time. It never runs on the main thread or on the Swift concurrency pool, because encoding blocks its thread. On an M4 Pro, an hour of real speech took 1.7 s and became a 14.2 MB `.m4a` (2026-12-18), and the copy of a one-hour import took 1.8 s (`make bench`, 2026-12-19). Each note is encoded once: its audio never changes after it is attached, so a copy that exists is up to date. The encoder writes into a temporary folder on the same volume. The finished file is then renamed into the note's folder, whose path is read again at that moment in case the note was renamed, moved or deleted meanwhile.

`WAVRecovery` exists because the system's audio file writer fills in the WAV sizes only when the file is closed. A crash or a force-quit during a recording, unlike a normal quit, leaves every sample on disk behind a header that says "no audio". At launch the app looks for WAV files that no note references, repairs their headers and turns each one into a note titled "Recovered recording …". The waiting-notes pass described with the recording flow then transcribes it, and its title follows its first words.

### Editing, search and playback

The editing view shows what happens while you read, type, search and listen.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/components-editing-dark.svg">
  <img src="diagrams/components-editing-light.svg" alt="Editing components: views read AppState, bind the AppKit editor to NoteDraft and play audio through AudioPlayback; Option-click, Play from Here and Command-Return go to TranscriptSync and TranscriptTimeline, which match the text to the stored words and seek the player; each edit in NoteDraft restarts the autosave in AppState, which saves through the Database and NotesFolder, reads the selected note's word timings and passes the notes, the sidebar choice and the search to NoteFilter, which runs NoteSearch and SearchIndex only when one of them changed">
</picture>

`NoteDraft` holds the title and text of the selected note while you type. It is a separate object so that a keystroke redraws only the editor, not every view that watches `AppState`. With 5,000 notes a keystroke costs about 2 ms to render this way, against 17.9 ms when every view redrew (`make bench`, editor typing suite, M4 Pro, 2026-12-18).

The note editor is an AppKit text view, `NoteTextEditor`, because SwiftUI's text editor offers no click handling, context menu or access to its layout. Each note gets a fresh one with its own undo history. A single view reused across notes kept the previous note's history, so ⌘Z right after switching cut text out of the new note. The AppKit view also made typing cheaper: a keystroke at 5,000 notes went from 2.44 ms to 2.12 ms, and in a 25-minute note of 4,000 words from 12.4 ms to 6 to 10 ms (`make bench`, M4 Pro, 2026-12-19).

The transcript is synced to its audio. A plain click places the cursor as always. Option-click on a word plays from it, "Play from Here" at the top of the context menu does the same, and Play from Cursor (⌘↩, Edit menu) plays from the cursor. VoiceOver gets a "Play from Here" action. While the audio is loaded, the word at the playhead has a yellow background, the system's find highlight. The view follows the word off screen only when the previous word was visible and nothing was typed for 3 s, so it never pulls the text away from where you type. A note without timings shows none of this, and Transcribe Again gives it timings.

The stored words stay the model's, but the text changes: the vocabulary rewrites words and you edit freely. `TranscriptTimeline` matches the current text to the stored words with a word-level diff instead of rewriting the times at every change. An unchanged word keeps its time. A run of changed words takes the span of the words it replaced, so "avs" corrected to "AWS" keeps its exact time and "chat gpt" written as "ChatGPT" covers both words. A typed word that replaced nothing has no time, and a click on it plays the next timed word. On 4,000 words the match takes 0.19 ms on the text as transcribed and 1.54 ms when every word changed. It runs only when a click or the playing clock needs it after an edit, never on a keystroke. `TranscriptSync` reads the player's clock 30 times a second while playing and redraws only when the word changes. It draws the highlight as a temporary attribute of the text layout, so no text, undo step or published state changes.

Search works on words. Every word you type must appear somewhere in the note's title, its tag names or its text, in any order, so "budget riunione" finds "la riunione sul budget". Case and accents are ignored both ways: "perche" finds "perché". Results come in three groups: notes whose titles hold every word, then notes whose titles and tags together hold them, then the rest, each group newest first. While searching, a row's second line is the passage around the first match, with the searched words in bold, because a 25-minute meeting rarely has the word in its opening line.

`SearchIndex` keeps each note folded once, lower case with no accents, as bytes. A keystroke is then a plain byte search over the library, and a note is folded again only when it changes. `NoteSearch` ranks the matches and builds the passages, only for the rows on screen. Measured with `make bench` (`NoteSearchBenchmarks`, medians, M4 Pro, 2026-12-19):

| Search | 5,000 notes | 20,000 notes |
|---|---|---|
| Before, Foundation string search on every note | 15 to 44 ms | 63 to 178 ms |
| Now, a keystroke | 2 to 4 ms | 10 to 17 ms |

A SQLite full-text index was rejected: it matches the start of words, so "unione" would stop finding "riunione", and it is one more table to keep in step with every write.

The note list was the slow part at scale, not the search. Every change of `AppState`, even a click on a note, redraws the list, which asks for its notes again. `NoteFilter` keeps the last notes until the notes, the sidebar choice or the search change, so a click does not search the library again. SwiftUI's list also works out the difference between its old and new rows, and adding thousands of rows to a list that already shows some takes it seconds. Clearing a search, or going from Favorites to All Notes, froze the window for 10 to 15 s at 5,000 notes and never finished at 20,000. `NoteFilter` now has the list built anew whenever it may gain rows: another sidebar choice, a shorter search, or a word removed. A new list costs about 65 ms at any size, because only the rows on screen are drawn, so those two actions now take 64 to 72 ms. A change that can only remove rows, such as one more letter in the search, still goes through SwiftUI's difference, which is then faster than a rebuild (`make bench`, M4 Pro, 2026-12-19).

The app marks these hot paths with signposts: launch, loading the notes, filtering the list and saving. They cost nothing measurable when nothing records. `SyntheticLibrary` generates a library of up to 20,000 notes in a temporary folder for the benchmarks and for profiling, never in your data folders. [CONTRIBUTING.md](CONTRIBUTING.md#profiling) shows how to use them.

## Core flows

### From recording to text

A take starts from the recording sheet, from the global shortcut or from the menu bar, with or without a window. All three go through `QuickCapture`, which runs the same steps on the same recorder. The note exists as soon as you stop, with its audio and empty text. Transcription happens afterwards, in the background. Quitting in the middle loses nothing: the next launch transcribes the note by itself.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/flow-recording-dark.svg">
  <img src="diagrams/flow-recording-light.svg" alt="Sequence from recording to text: a press starts the take and loads the model; Stop saves the note with empty text and its folder at once; the worker returns the text with the time of each word; the text gets the vocabulary, gives the note its title when the title is still automatic, and updates the note; a quick capture also copies the text to the clipboard">
</picture>

Takes differ only in the options they are saved with. That depends on one thing: whether a sheet is on screen when the take is saved, not on who started or stopped it. With a sheet, the take gets the title, folder and language chosen there. They are read at save time, so edits made while recording count, and a new folder name typed but not confirmed is created then. With no sheet, the take is a quick capture: no title of its own, no folder and the app's language. Saving it does not move the list or the editor: the folder, the search and the note you had open stay as they were, because the shortcut is often pressed while you type in another note. Its text goes to the clipboard when it arrives, but only if nothing else was copied since Stop. A 25-minute meeting takes many seconds to transcribe, and the text must not replace what you copied meanwhile. It stays in the note and in the menu bar's Copy Text. So a take started by the shortcut and stopped in the sheet gets the sheet's choices, and so does a take started in the sheet and stopped by the shortcut. A recording the recorder had to stop on its own, for example because the input device went away, is saved the same way, once. So is a take still running when you quit: the app stops it and saves it as a note while it terminates, with the sheet's title, folder and language, and its text comes at the next launch. Presses never go through the sheet, so they work with the main window closed.

A take saved without a typed title takes its title from its first words. That is every quick capture, and a sheet take whose title field was left empty. The sheet's title field starts empty with the hint "Title from the first words". Until the text arrives the note has a dated title, such as "Recording 2026-12-18 15:30". Then the title becomes the first sentence, cut at a word boundary near 60 characters, without trailing punctuation: "Comprare il latte. Poi chiamare Marco." becomes "Comprare il latte". A stored flag, `automatic_title`, says the title is still the app's. Any edit of the title clears it, so a title you typed or touched is never replaced, even one that looks dated. While the flag is set the title follows the text, so Transcribe Again retitles the note too. A note with no speech keeps its dated title, and an import keeps its file name.

A new note from the sheet or an import is always visible and selected. The list moves to the note's folder when it has one, to All Notes when the sidebar would hide it, and clears the search when the search would hide it. A quick capture is the exception: it puts back the sidebar, the search and the selection you had. ⌘N is disabled while another sheet or alert is on the main window, such as the Transcribe sheet or a delete confirmation, because a window shows one sheet at a time and the take would run unseen. The global shortcut still records, as a quick capture.

With the paste setting on, the copy of a quick capture is followed by one synthetic ⌘V. When you stop, the app notes which app is in front, say Slack. When the text arrives and has been copied, it presses ⌘V only if Slack is still in front, Slack is not WhisperNotes itself, and no password field or secure keyboard entry is active. Otherwise the text stays on the clipboard, and the menu bar icon turns to a warning that says why, for example "Copied, not pasted: another app came to the front after Stop." The clipboard is not restored afterwards: the other app reads the ⌘V when it gets to it, at a moment the app cannot see, and restoring after a guessed delay is how dictation tools end up pasting the old clipboard. Stop never waits for the paste, which happens only when the text arrives. The app is signed ad hoc, so macOS sees each rebuild as a new app and drops the permission; Settings says so when it happens.

Per-note transcription progress lives in memory only: importing, transcribing, or failed with a message. While transcribing, the state also holds the share done once the worker reports progress, and the note's banner and its row's tooltip read "Transcribing… 36%". A 4-minute memo is one batch, so it shows no percentage before its text arrives about 3 s later; a 24-minute meeting gets 6 updates about 2.5 s apart. While a note waits for its text, its editor is read-only, so the result cannot overwrite what you type.

Two facts about a note's transcription are stored, because they must survive a relaunch. The column `language` holds the language the note was recorded in, or the one it was last transcribed in, and Retry and Transcribe Again open their sheet on it. The column `transcribed_at` records when the worker last gave a final answer for the note's audio, empty text included. An empty answer shows "No speech detected in the recording." with Retry, and it still does after a relaunch.

A note with audio, no text and no final answer is waiting. At launch, if the speech model is ready, and right after every successful install or update, the app queues each waiting note, newest first, in the note's language. That one rule finishes a quit mid-transcription, a crash, a recovered recording and a note that failed because the model was missing. A failure never queues a note again, and a note the worker found empty is not tried again, so a muted recording does not load the 5 GB model at every launch. While the model is not ready, a waiting note reads "Transcribed once the speech model is ready" with Open Settings, because the install does the rest. Retry and Transcribe Again both open a sheet that lets you pick a language and asks before it replaces existing text.

An imported file follows the same path with one extra step at the start. The note is created at once in the "importing" state, without audio. The file is converted in the background into a hidden `.import-<note id>.wav` in the audio folder, which recovery never picks up. It is renamed to an ordinary recording name only when complete. Only that complete WAV is attached to the note, so the database never points at a partial file. If the app quits mid-import, the next launch deletes the hidden file and the empty note it left, as a failed import would, and asks you to import the file again. The source file was never touched.

### Live preview while recording

While the sheet shows a take, it shows a draft of the text. The draft comes from short pieces of the recording, sent to the same warm worker as they finish.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/flow-live-preview-dark.svg">
  <img src="diagrams/flow-live-preview-light.svg" alt="Sequence of the live preview: the writer feeds the same samples to the segmenter; a finished segment goes to the preview only while a sheet shows the take; the preview transcribes it and the draft grows; Stop drops unsent segments">
</picture>

`SpeechSegmenter` looks at the samples in frames of 0.25 s. A frame is speech when its loudness (RMS) is above 0.008, about -42 dBFS. A segment closes after 1.25 s of silence. Continuous speech is cut at 12 s, at the quietest frame of the last 6 s, so the draft keeps moving. A segment with less than 1.2 s of speech, such as a cough, is dropped.

The draft is only a preview. The note's text always comes from one full pass over the whole file after Stop, so a word cut at a segment edge never reaches the note. The worker has no cancel, so Stop waits at most for the one segment in flight. Measured on an M4 Pro on 2026-12-18, a 6 s segment became text in 0.20 s, and segmenting cost about 1 ms per minute of audio. The preview exists only for a take a sheet shows, including one the shortcut started before the sheet opened. A take with no sheet still cuts segments but sends no request to the worker. Without a ready speech model the sheet records as before, with no preview.

### Worker lifecycle

The worker starts lazily and stops on its own. Nothing runs at launch, so an app that is only used to read notes never loads the model.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/flow-worker-lifecycle-dark.svg">
  <img src="diagrams/flow-worker-lifecycle-light.svg" alt="Sequence of the worker lifecycle: no worker at launch; a take starts the process and loads the model, with no timeout while it downloads; requests run one at a time; the worker stops after 5 idle minutes, on a crash, on a timeout, before setup and at quit">
</picture>

Every new worker gets a generation number. Lines and exit codes from an older worker are ignored, so a late message from a stopped process can never complete a newer request. The worker's error output is appended to `CohereBackend/worker.log`, which starts over when a worker starts and the file is above 1 MB. A file never fills up and blocks the child the way an unread pipe does, and a retry keeps the crashed worker's traceback. The worker also exits by itself when its input closes, so it cannot outlive the app.

The timeout is generous on purpose. A 243 s memo transcribes in 3.30 s, so 120 s plus the audio length only catches a hung worker. A model download has no predictable length, so the worker's `downloading` event lifts the timeout for that request.

### Editing, autosave and playing from a word

The editor binds to the draft, never to the stored note. `AppState` decides when the draft is saved. Playing from a word goes through `TranscriptSync`, which never touches the stored note.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/flow-editing-dark.svg">
  <img src="diagrams/flow-editing-light.svg" alt="Sequence of editing: selecting a note saves the previous draft and loads this one; each keystroke restarts a 3 s timer; after 3 s without typing the title and text are written and the note's folder is renamed if the title changed; Option-click, Play from Here or Command-Return matches the text to the stored words when it changed, seeks the player to the word and plays, and while playing the word at the playhead is highlighted">
</picture>

A save writes only the edited title and text onto the current version of the note. A favorite, tag or folder change made in between is kept. When the draft has no edits, it follows the stored note, so a transcription result that arrives later is not reverted. The save at quit runs synchronously while the app terminates, because work scheduled for later would run after the process is gone.

### First-run setup

At first launch a welcome sheet asks for your main language, because the model does not detect it. Every language list names the 14 languages once, and the app's language starts as Italian. There is no automatic entry, which would only be a second name for Italian, and an "auto" saved by an older version reads as Italian. Then Settings > Speech Model shows "Not installed yet" and one button, Download Speech Model. The same install runs from Update Speech Model after an app update, from Try Again after a failure, and from Reinstall Speech Model under Troubleshooting. Its output is shown live under Troubleshooting.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/flow-setup-dark.svg">
  <img src="diagrams/flow-setup-light.svg" alt="Sequence of the setup: the app looks for uv and stops the worker; the setup script removes the stamp, builds the venv from the Python Package Index, writes the stamp and loads the model once from Hugging Face; Settings follows its output and ends at Installed, ready to transcribe, and the app queues the notes waiting for their text">
</picture>

An app started from Finder gets no shell `PATH`, which is why the app looks for uv in the four places its installers use. If uv is missing, Settings says so and shows the one command that installs it. `uv pip sync` makes the venv match `requirements.txt` exactly, so an install after an upgrade also removes packages the new pin no longer needs. Settings turns the script's output into plain phases: preparing, installing the components, downloading the model, almost done. A failed install is read the same way, as no internet, no disk space or another cause, each with its next step.

While setup replaces the venv, nothing may transcribe with it. The app stops the worker, which would otherwise hold a second copy of the model next to the one setup loads. A transcription asked for meanwhile fails with "The speech model is being installed. Transcription works once it finishes." The script also removes the venv stamp first, so a setup that stops halfway reads as "needs an update" and is never used half replaced.

## Data model

SQLite is the only source of truth. The database uses WAL journaling and enforces foreign keys. Ids are UUID strings and dates are ISO 8601 text with fractional seconds.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/data-model-dark.svg">
  <img src="diagrams/data-model-light.svg" alt="Data model: folders hold transcriptions, which link to tags through transcription_tags and have at most one word_timings row; vocabulary stands alone">
</picture>

Deleting a folder sets `folder_id` to NULL, so its notes move to Uncategorized. Deleting a note or a tag deletes its rows in `transcription_tags`. Deleting a note also deletes its WAV file and its row in `word_timings`. A note and its tags are always saved in one transaction. The note list loads every note's tags in one query, not one query per note. Loading every note takes 11 ms at 5,000 notes and 49 ms at 20,000, but only at launch and after a folder or tag change. Saving one note puts it into the list in place, in 0.7 ms at 5,000 notes and 1.6 ms at 20,000 (`make bench`, M4 Pro, 2026-12-19). Search does not query the database; it is measured in the search section above.

Two naming rules are kept by the app rather than the schema. Tag names are unique ignoring case, as in Obsidian: creating "AWS" when "aws" exists returns the existing tag, and a rename to a taken name is refused. A tag's name is in the front matter of each of its notes, so renaming or deleting a tag rewrites those notes' Markdown, and deleting asks first with the number of notes that carry it. Folder names must not share a directory on disk. The notes folder drops the characters `/ \ : * ? " < > |` from names, and the Mac's default volume ignores case, so "Work", "work" and "Wo/rk" would be one directory and mix their notes. Such a rename is refused with the reason. Accents still count, so "Citta" and "Città" are two folders. New Folder numbers itself like Finder: "New Folder 2" when "New Folder" exists. Duplicates in a database from before this rule are left as they are, because every note has its own directory with its id in the name, so nothing is overwritten.

The `word_timings` table holds one row per note transcribed with timings: the words joined by line breaks, and a blob with each word's start and end as two 32-bit milliseconds. A 25-minute note of about 4,000 words is one row of about 60 KB that loads in 0.37 ms. A separate table keeps the list's full scan of the notes away from it, and only the selected note's row is read. A new transcription replaces the row in the same transaction as the new text. The Markdown export does not change.

The `vocabulary` table stands alone. Each row says: when a transcript contains `heard`, write `written`. Matching works on whole words, ignores case and accents, and prefers the longest phrase. So with the pair "dublato" to "deployed", "dublato" becomes "deployed" but "dublatore" stays.

Settings are not in the database. They live in the app's user defaults under `language`, `notesPath`, `transcriptStyle`, `hasCompletedSetup`, `quickCaptureShortcut` and `copyQuickCaptureText`. The shortcut is stored as JSON, where `null` means you turned it off and a missing key means the default, Control-Shift-Space.

### Migrations

The schema version is SQLite's `PRAGMA user_version`. The app holds a list of SQL scripts, and entry n upgrades a database from version n to version n + 1. At open, the app runs every entry above the stored version, each in its own transaction together with its version bump. There are four entries. Version 1 creates the original four tables, version 2 adds `vocabulary`, version 3 adds `language`, `automatic_title` and `transcribed_at` to `transcriptions`, and version 4 adds `word_timings`. Version 3 marks as automatic only the notes still waiting for their first text whose title is the dated or recovered one, and existing notes start without `transcribed_at`, so a note an older version left empty is tried once more.

The rule is simple: append a new entry, never edit a shipped one. A shipped entry has already run on users' databases, so editing it changes nothing for them and makes new databases differ from old ones. Version 1 uses `CREATE TABLE IF NOT EXISTS` because databases created before versioning already hold those tables. A migration that fails stops the app at launch, rather than letting it run on a half-upgraded schema.

## Files on disk

The app keeps its data in three places. Application Support holds what only the app reads: the database, the recordings and the Python environment. The notes folder holds the export, which is yours to browse. The Hugging Face cache holds the model.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/files-on-disk-dark.svg">
  <img src="diagrams/files-on-disk-light.svg" alt="Files on disk: Application Support holds whisper-notes.db, the Audio folder with one WAV per note, and CohereBackend with the venv and worker.log; the notes folder holds the layout marker and one folder per note with its .md and .m4a; the Hugging Face cache holds the model">
</picture>

The worker opens the model with no network call when it is complete. The live preview writes each segment to a WAV in the system temporary folder and deletes it once the segment is transcribed.

A note's folder is `<folder>/<title> <first 8 id characters>/`. The id suffix makes the name unique, so two notes with the same title never share a folder, and the files inside carry the clean title. Characters that macOS, Windows or Obsidian refuse are removed, which is why the dated title "Recording 2026-12-18 15:30" becomes `Recording 2026-12-18 1530` in the names. The `.m4a` is a copy: the WAV in Application Support stays the only file the app plays and transcribes. So nothing breaks when you delete, move or rename files in the notes folder, or when iCloud evicts them. The copy costs about 14 MB per hour of speech, against 115 MB for the WAV. A Markdown file looks like this:

```markdown
---
id: 3F2A9C1E-5B6D-4E8F-9A0B-1C2D3E4F5A6B
date: 2026-12-18T14:30:00Z
tags: ["work", "aws"]
favorite: true
duration: 113
audio: "Comprare il latte.m4a"
---

# Comprare il latte

Comprare il latte. Poi chiamare Marco.
```

The `audio` line appears only for a note with audio and names the copy next to the file, so Obsidian or a script can find it.

The export is one-way: the app writes these files and never reads them. Each change of a note moves its own two files. A title edit renames the folder and both files, a move takes them to the other category folder, and a delete removes them. A note folder is removed only once nothing else is left in it, so a file you put there stays, in the old folder.

A rebuild makes the folder match the database. It writes every note at its current path and deletes only names the app itself created. Those are the files of a note folder found at another path, whose audio copy moves to the current path, and the files of an older layout it migrates. Layout 2 wrote `<folder>/<title> <first 8 id characters>.md`, and layout 1, which wrote no version file, `<folder>/<title>.md`. Any other file stays, even one that carries a note's id, because you may have renamed it, and another tool may share the vault. A folder you copied without renaming keeps the app's name, so the rebuild cannot tell it from a stale export and removes the app's files in it. The app rebuilds at launch when `.whisper-notes-export` holds another layout version, and whenever you pick a new notes folder. At every launch it also queues the audio copies that are missing, such as those of an older layout or one a quit interrupted.

Show in Finder, in a note's More menu or the list's context menu, opens the note's folder, writing it again first if you deleted it. With several notes selected it selects their folders in Finder.
