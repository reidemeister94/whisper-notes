---
type: decision
description: Why notes keep the time of each word, how the times survive the vocabulary and edits, and why the editor became an AppKit text view to play from a word and highlight it.
status: active
archived: false
work_status: completed
---

# Synced transcript

## The request

The owner records meetings and long notes. When a word in the transcript looks wrong, or a passage is worth hearing again, finding it meant scrubbing the player by hand. The request: keep the time of each word with the note, play from a word with a click that does not get in the way of editing, and highlight the word being played.

## Decisions

**The worker returns the words with their times, only when asked.** A request with `"timestamps":true` gets `"words":[{"w":"Ciao,","s":0.12,"e":0.5},...]` next to the text. Keys are one letter because a 25-minute meeting has about 4,000 words. The words are the text split on whitespace, punctuation attached, so in the owner's recordings they matched the text word for word (0 differences in 4,513 words). The note's full pass asks for them; the live preview does not, because it is a draft that the full pass replaces.

**The times come from upstream's aligner, one batch at a time.** The model has a CTC head and a word-boundary head on two encoder layers; MLX-Audio's `ReferenceAligner` turns their output and the pauses in the audio into word times. Capturing those two layers does not change the encoder's output, so the text is the same with and without timestamps: the FLEURS evaluation gave the same 153 texts. The batched worker computes each row's head output from the batch it already decodes, then aligns the batch's 8 pieces together. Upstream aligns a whole recording at once, and per piece only above 4 GB of logits; per batch keeps them near 210 MB and gave the same times as upstream for every word up to 8 pieces, and for all but 2 of 1,340 and 8 of 2,422 words (moved by more than 100 ms) on 13 and 24 minutes.

**The aligner runs while the GPU works.** Aligning is numpy on the CPU, about 0.04 s per piece. On a second thread it overlaps the next batch's encoding: the 13-minute file went from 12% extra to 2.5%. Audio of one batch, up to 4.7 minutes, still pays it at the end (12% on a 4-minute memo, 0.35 s). MLX kept the heads' 26 MB buffers in its cache, 1.9 GB more on 13 minutes, so the worker empties the cache after each batch's heads; the process's peak on 24 minutes is 0.7 GB above the run without timestamps.

| Audio | Without | With |
|---|---|---|
| 23 s | 0.337 s | 0.348 s |
| 113 s | 1.44 s | 1.57 s |
| 243 s | 2.95 s | 3.30 s |
| 13 min | 9.11 s | 9.34 s |
| 24 min | 16.38 s | 17.20 s |

**One row per note, words as text and times as a blob.** The `word_timings` table holds, for each note, its words joined by line breaks and a blob of two Int32 milliseconds per word. A 25-minute note is one row of about 60 KB that loads in 0.4 ms, against 4,000 rows for a row per word. It lives in its own table rather than a column of the notes, so the list's full scan of the notes never touches it. Only the selected note's words are read, with its draft, and again only when its last transcription changes (`transcribedAt`). The row goes with the note by its foreign key, a new transcription replaces it in the same transaction as the new text, and the Markdown export does not change.

**The stored words stay the model's; the text is matched to them when needed.** The vocabulary rewrites words after the model, and the owner edits freely, so the text drifts from the words. Rather than rewrite the stored times at every change, the app matches the current text to the stored words with a word-level diff. An unchanged word keeps its time. A run of changed words between two unchanged ones takes the span of the words it replaced: one to one when the counts agree, so a fixed typo or "avs" corrected to "AWS" keeps its exact time, else shared by length, so "chat gpt" written as "ChatGPT" covers both words. A typed word that replaced nothing has no time; a click on it plays the next timed word. The diff trims the common start and end, then runs Myers' algorithm on the middle, capped at 1,000 inserted and deleted words, past which the middle is shared by length. On 4,000 words it takes 0.2 ms on the text as transcribed, 0.7 ms with the vocabulary and 30 scattered edits, and 1.5 ms when every word changed. It runs only when a click or the playing clock needs it after an edit, never on a keystroke.

**Option-click plays; a plain click edits.** A plain click must keep placing the insertion point, so playing takes Option-click, which also places the insertion point first (Option-drag still selects a block). For the keyboard, Play from Cursor (Cmd+Return, Edit menu) plays from the insertion point; the context menu offers "Play from Here" for the word under the pointer, and VoiceOver gets the same as an action of the text. The play button's tooltip names Option-click. A note without timings shows none of it.

**The editor became an AppKit text view.** SwiftUI's TextEditor offers no click handling, context menu or layout manager. `NoteTextEditor` wraps the same AppKit text view with TextKit 1, the font and line spacing of before, and one undo manager per text view, so the per-note undo rule still holds (its tests pass unchanged). The screenshot suite renders the note as before, one pixel apart per paragraph at 2x.

**The highlight touches nothing SwiftUI sees.** The word at the playhead is drawn with a temporary attribute of the layout manager: no text, undo or published state changes. `TranscriptSync`, owned by the detail view as a `@StateObject` that never publishes, reads the player's clock 30 times a second while playing and redraws only when the word changes. The player bar keeps its own 200 ms clock. Typing still re-renders only the editor: a keystroke at 5,000 notes measured 2.1 to 2.4 ms before and after, and a keystroke in a 25-minute note 12.4 ms with TextEditor and 6 to 10 ms now. The view follows the word as it moves off screen only when the previous word was visible and nothing was typed for 3 s, so it never pulls the text away from the caret.

## Left open

Notes transcribed before this change have no timings; Transcribe Again gives them. A note whose middle was rewritten past 1,000 changed words gets times shared by length in that middle, which is approximate.
