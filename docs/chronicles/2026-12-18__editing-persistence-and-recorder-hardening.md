---
type: decision
description: Why the editor draft lives in AppState, why each note has its own Markdown file with an id suffix, why database writes throw, and how the recorder was hardened.
status: active
archived: false
work_status: completed
---

# Editing, persistence and recorder hardening

## Why this work mattered

A code audit on 2026-12-18, checked against the owner's data, found ways to lose work:

- A pending autosave wrote back the copy of the note that the view had captured. Fixing a word and then starring, tagging or moving the note within 3 s undid the second change.
- Quitting, closing the window or changing note cancelled the pending save, so the last 3 s of typing were lost.
- Saving a note always selected it, so a click on another note could bounce back.
- Six of the owner's 16 notes had the same title in the same folder and shared one Markdown file. Five notes had no file, and deleting one note deleted the file of another.
- No SQLite return code was checked, so a failed write was silent.
- A recording that failed to start only printed to the console. A change of input device stopped the audio while the timer kept counting.

## Decisions

**The draft lives in `AppState`.** The edited title and text of the selected note, the 3 s debounce and the flush have one owner that tests can reach. A save writes only title and text onto the current note. The draft is flushed when the selection changes, when the editor disappears and when the app terminates. An unedited draft follows the stored note, so text that arrives later from a transcription appears in the editor.

**Selection is stored as an id.** The selected note is read fresh from the list, so it can never hold stale tags or jump after a save. With that, `Transcription` uses synthesized equality, which includes the text.

**Search uses `localizedStandardContains`.** It ignores case and accents, so "perche" finds "perché", and it copies no text: 15 ms on 5,000 notes against 87 ms before.

**Settings persist on change.** The Save button is gone. The notes folder is chosen with Browse only, because a typed path would create a folder at each keystroke.

**One Markdown file per note: `<title> <first 8 id characters>.md`.** The id suffix is always present, so the name depends on the note alone and a rename touches only that note's file. Rejected: a suffix only on collision, because the name would depend on other notes; a stored path column, because it duplicates a derivable fact and can drift; the id alone, because the names would be unreadable. A marker file in the notes folder records the layout version, and the app rebuilds the export once when the version is older. The rebuild deletes only outdated copies of notes that still exist, recognised by the `id:` line of the front matter. Folder rename and delete move only that folder's notes and never delete other files.

**Database writes throw.** `AppState` shows the error in its existing alert and stops. A note and its tags are saved in one transaction. Markdown is written only after the database write succeeds.

**The schema has a version.** `PRAGMA user_version` with an ordered migration list; the schema of 2026-12-06 is version 1, and the vocabulary table is version 2.

**Dates are parsed with `ISO8601FormatStyle`.** Loading 5,000 notes took 424 ms, almost all in `ISO8601DateFormatter`; it now takes 11 ms. With that, `reload()` after each change stays, because making it incremental would save nothing visible.

**Deleting a note deletes its audio.** Recordings that no note references are listed, never deleted.

**The recorder writes through one lock-guarded writer.** The audio thread and the main actor no longer share the file. The converter is flushed at stop and at a device change; before, about 6 frames were lost per recording. On a device change the recorder rebuilds the tap for the new hardware format and continues in the same file; if that fails, it stops and keeps the audio recorded so far. The tap uses the hardware input format, because a tap with a different sample rate raises an exception. The elapsed time is the number of frames written, so the saved duration matches the audio. The level meter shows the real input level.

**The personal vocabulary is applied after transcription.** The model accepts no custom vocabulary, so a list of "heard, written" pairs corrects recurring mistakes such as "AVS" for "AWS". Matching is on whole words, ignores case and accents, prefers the longest phrase and never matches replaced text again. With 200 entries on 20,000 characters it takes 2 ms.

**Imported audio is converted with `AVAssetReader`, and the code averages the channels itself.** The reader's own stereo-to-mono mix adds 3 dB and clips loud stereo. The conversion runs on its own thread: `copyNextSampleBuffer` blocks, and several conversions on the Swift concurrency pool stopped every thread.

## Not verified by hand

The parts that need a microphone or the screen were checked by unit tests and against Apple's documentation only: device-change recovery, the Esc key in the recording sheet, and the look of the new controls. An unclosed WAV keeps stale size fields in its header while its samples are on disk.
