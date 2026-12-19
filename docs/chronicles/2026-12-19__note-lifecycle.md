---
type: decision
description: Why recordings now get titles from their first words, keep their language, finish transcribing without the user, survive a quit mid-take, and why the language lists name each language once.
status: active
archived: false
work_status: completed
---

# Note lifecycle: titles, languages and unattended transcription

## Why this work mattered

The owner dictates notes in Italian with English terms, by global shortcut and from the recording sheet, and imports long meetings. The goal is that every recording ends up as a note that can be found and has the right text, without anyone looking after it. Five gaps stood in the way. Quick captures were all called "Recording 2026-12-18 15:30", so the list could not be scanned. A note recorded in English came back in Italian on Retry. A quit during transcription left "Not transcribed yet" until someone clicked, and a note that failed because the speech model was missing stayed failed after the install. A take running at quit came back as "Recovered recording …" without its title, folder or language. And the default language had three names across four screens.

## Decisions

**A stored flag says the title is the app's, not a match on its text.** A recording saved without a typed title gets a dated title and the flag `automatic_title`. When its text arrives, the title becomes the first sentence, cut at a word boundary near 60 characters, without trailing punctuation: "Comprare il latte. Poi chiamare Marco." becomes "Comprare il latte". Any edit of the title in the editor clears the flag, so a title the user typed or touched is never replaced, even one that looks exactly like "Recording 2026-12-18 15:30". Matching the dated pattern was rejected for that reason. While the flag is set the title follows the text, so Transcribe Again retitles the note too. A note with no speech keeps its dated title. Imports keep their file name, which the user chose. The rename goes through the ordinary note update, which already moves the note's folder and audio copy in the export.

**The sheet's title field starts empty.** It shows the hint "Title from the first words", and empty means automatic. Before, it was prefilled with the dated title, which the user had to delete to get anything better, and an emptied field saved "Untitled Recording".

**Each note stores its language.** The column `language` holds the language the note was recorded in, or the one it was last transcribed in: asking for a transcription in Spanish makes Spanish the note's language, even if that attempt fails, because it is the user's latest choice. Retry and Transcribe Again open their sheet on that language, and the automatic passes use it. A note from before this change has no language and uses the app's.

**Waiting notes are transcribed at launch and after an install, and never after a failure.** At launch, if the speech model is ready, and right after every successful install or update, the app queues each note that has audio and no text, newest first, in the note's language. That one rule covers a quit mid-transcription, a crash, a recovered recording and a note that failed for the missing model. The rule against loops is that a failure never queues a note again. A note with no speech is tried once per launch or install, and otherwise keeps its error and its Retry button. Per-note state stays in memory, as before: launches and installs are rare, so one more pass at most then costs little, and storing failures would add a state to keep in step with every write. While the model is not ready, a waiting note says "Transcribed once the speech model is ready" with Open Settings, because the install will do the rest.

**A take running at quit is saved at quit.** The app now stops the take and saves it synchronously while it terminates, as Stop would, with the options of the sheet on screen, in the same place where the editor's draft is saved. The text is not awaited, since the process is ending. It comes at the next launch through the waiting-notes pass, in the take's language. Recovery of orphan recordings stays for real crashes.

**One plain list of languages.** The model does not detect the language, so an "automatic" choice was a second name for Italian: Settings and first launch listed "Italian default" next to "Italian", the Transcribe sheet "Italian default (auto)" and the recording sheet "Default (Italian)". Every list now holds the 14 languages by name, the app language defaults to Italian, and the recording sheet starts on the app's language. A saved "auto" from an older version reads as Italian.

## Schema

One migration adds `transcriptions.language` (text, nullable) and `transcriptions.automatic_title` (integer, default 0). It marks as automatic only the notes still waiting for their first text whose title is the dated or recovered one, because only those can still take a title from their text; notes already transcribed keep their titles. The vocabulary table moved to its own file to keep `Database.swift` under the line limit, so the SQL helpers are no longer private.

## Not verified by hand

Tests cover each behavior with the fake worker and a fake recorder. Not tried in the running app: the save of a take during a real quit (the order of the two terminate observers does not matter, because saving a take saves the draft through the selection change), and the sheet's title hint in a grouped form.
