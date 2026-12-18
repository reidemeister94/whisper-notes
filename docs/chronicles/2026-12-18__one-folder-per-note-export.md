---
type: decision
description: Why the notes folder holds one folder per note with its Markdown and a compressed AAC copy of its audio, how the export migrates and encodes, and why Show in Finder replaced Export.
status: active
archived: false
work_status: completed
---

# One folder per note in the notes folder

## Why this work mattered

The notes folder held only text, one `<title> <id8>.md` per note, while the recordings stayed hidden in Application Support. To find a note's audio the owner needed a second menu item that opened another folder full of files named by UUID. The owner asked for one place: "Show in Finder should take you to a folder with the files of that note inside."

This record changes the Markdown naming of [2026-12-18 hardening](2026-12-18__editing-persistence-and-recorder-hardening.md).

## Decisions

**One folder per note: `<category folder>/<title> <id8>/`, with `<title>.md` and `<title>.m4a`.** The id stays in the folder name, because two notes may share a title. The files inside carry the clean title, so a file copied out of the folder still reads well. Every path is still a pure function of the note, so nothing about the export is stored. The type that owns the layout was renamed from `MarkdownSync` to `NotesFolder`, because it now exports audio too and never synchronises anything back.

**The audio in the folder is a compressed copy, not the original.** The 16 kHz WAV in Application Support stays the only file the app plays and transcribes. The export stays one-way: the app never reads the notes folder, so nothing breaks when the user deletes, moves or renames files there, or when iCloud evicts them. Moving the original into the notes folder would have made the app depend on a folder the user edits by hand. A plain copy of the WAV would have doubled the space, at 115 MB per hour.

**AAC in an `.m4a`, mono, at the WAV's 16 kHz, 32 kbit/s, written with AVFoundation only.** On a MacBook Pro M4 Pro, one hour of the owner's real speech, made by looping the owner's recordings, became 14.2 MB in 1.70 s. The `make bench` hour of tone under noise gives 14.5 MB in 1.64 s. The copy has the length of the WAV within one AAC frame of 1,024 samples. On a copy of the owner's data, 18 notes and 17.6 MB of WAV became 2.5 MB of `.m4a`, about 14% of the WAV.

**Encoded once, in the background, one note at a time.** Encoding blocks its thread, so it runs on one serial dispatch queue, never on the main thread and never on the Swift concurrency pool, like the importer. A note's audio never changes once attached, and Transcribe Again changes only the text, so the smallest fact that says "up to date" is that the copy exists at its path. A title edit or a move renames the copy and never encodes it again.

**A quit mid-encode leaves nothing under a final name.** The encoder writes into a temporary folder on the notes folder's volume, and the finished file is renamed into the note's folder. The note's path is read again at that moment, so a rename, move or delete during the encode is respected. At every launch the app queues the copies that are missing, which finishes an interrupted encode and the migration of older notes. The check costs two file lookups per note off the main thread.

**The migration deletes only what the app wrote.** Layout 3 moves layout 2's `<title> <id8>.md` and, only when no version marker exists, layout 1's `<title>.md`. A renamed copy, an unrelated file in a category folder and a file the user put inside a note folder all survive. A note folder is removed only when it is empty, so a delete, rename or move takes the app's two files and leaves the user's file in the old folder. On the copy of the owner's data the migration turned 18 Markdown files into 18 note folders with 18 `.md` and 18 `.m4a`, left no layout 2 file, and took 6 ms for the text and 3.9 s for all the audio. Rebuilding 5,000 notes without audio took 1,231 ms against 1,320 ms with the old layout.

**The front matter gains `audio: "<title>.m4a"`, only for a note with audio.** It names the copy by its relative name, so Obsidian or a script finds it. The other lines are unchanged.

**Show in Finder replaced Export.** Export wrote a different file, a title and the text without front matter or audio, through a save panel. Once the notes folder holds every note's complete folder, a second export format was the inconsistency, and writing audio to a second place would have needed a second encode queue. Show in Finder opens the note's folder, writing it again first if the user deleted it, and with several notes selected it selects their folders; from there the user copies them anywhere. It replaced the two items "Show Markdown File in Finder" and "Show Audio File in Finder", the Export toolbar button and the Export action of the context menu and the multiple-selection pane.

## Not verified by hand

Show in Finder in the real app, and a migration on an iCloud-synced or external notes folder, were checked by unit tests only. The real-data check ran on a copy, through the test injection points.
