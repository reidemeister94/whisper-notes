---
type: decision
description: Why quick capture uses one shared recorder and a Carbon hot key, why the live preview is a draft cut at pauses, and how import, recovery and the review fixes were decided.
status: active
archived: false
work_status: completed
---

# Quick capture, live preview, import and recovery

## Why this work mattered

The owner dictates many memos a day. Each one needed the app in front, Cmd+N and a click, and showed no text until after Stop. Voice Memos files could not be brought in, and a recording interrupted by a crash stayed on disk as a file that players read as empty.

## Decisions

**One recorder, owned by `QuickCapture`.** The recording sheet, the global shortcut and the menu-bar item record through the same object, so two recordings can never run together. A shortcut press while the sheet is open runs the sheet's own code, so its title, folder and language apply. Each take gets a new recorder, so an error from an earlier take does not carry over.

**Carbon `RegisterEventHotKey`, default Control+Shift+Space.** No third-party package. macOS reserves the obvious combinations: Control+Space and Control+Option+Space switch the input source, Command+Space is Spotlight. A shortcut must include Command or Control, because macOS 15 refuses shortcuts with only Option or Shift. Apple's documentation does not state that this API needs no Accessibility permission; a secondary source says it needs none, and this was not tried by hand.

**The app stays in the menu bar when the window closes**, and keeps its Dock icon. A quick-capture text is copied to the clipboard when it arrives, as a setting that is on by default, because such a text is often pasted at once.

**The live preview is a draft.** The recorder's 16 kHz samples go to a segmenter that cuts at pauses, and each segment goes to the same warm worker. The note's text still comes from one full pass after Stop, so a bad cut can never lower the saved quality. No streaming model is good enough for Italian.

**Segments close after 1.25 s of silence or at 12 s.** On a real 242 s Italian memo, compared with one full pass: 1.25 s with a 25 s cut differed in 8.8% of words, 2.0 s in 9.4%, and 1.25 s with a 12 s cut in 6.7%. The memo has no pause of 2 s, so the 2 s setting closed segments almost only by length. The 12 s cut also shows text every 6 to 12 s. This rests on one memo. No adaptive noise floor: the speaker talks from the first frame, so a floor measured at the start would drop the opening words.

**Stop never waits for the preview.** Unsent segments are dropped and the answer in flight is ignored. The worker has no cancel, so the final pass waits at most for one segment: 0.65 s against 0.41 to 0.51 s on a 19 s recording. The fan-out costs about 1 ms per minute of audio.

**Imported files become notes at once, with an "Importing" state.** The audio is attached only after conversion ends, so the database never points at a half-written file. A failed conversion removes the note.

**Interrupted recordings are recovered at launch.** AVAudioFile writes a 4,096-byte header and leaves its size fields stale until the file is closed, while the samples are on disk. The app repairs the sizes from the file length, creates a "Recovered recording" note and never deletes a file. A recording in another format is skipped.

**The draft has its own object.** With the draft published by `AppState`, one keystroke re-rendered the whole window: 17.9 ms at 5,000 notes, 48.8 ms with a search active. With `NoteDraft` observed only by the editor it takes about 2 ms.

**Fixes from the independent review.** The Markdown rebuild had recognised its files by the `id:` front-matter line and deleted a copy the user had renamed and edited; it now deletes only file names the app creates. `worker.log` is appended, so a retry keeps the crash trace, and starts over above 1 MB. After shutdown no worker starts. Setup removes the venv stamp before it replaces the environment and the app stops the worker first, so no transcription starts on a half-replaced environment.

**The VAD stays removed.** On the real model, 60 s of pink noise at -30 dBFS, 30 s at -50 dBFS and 30 s of digital silence each gave 0 words. The opt-in integration test now asserts all three.

## Not verified by hand

The global shortcut, the menu-bar item, the sounds, the preview in the sheet, import by drop and the player were checked by unit tests only.
