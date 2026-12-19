---
type: decision
description: Search that shows where it matched, tags you can manage, one directory per folder name, and three selection and editor bugs, with the reasons for each choice.
status: active
archived: false
work_status: completed
---

# Search and library

## Why this work mattered

The owner dictates many short notes in Italian with English terms and imports long meetings. Finding a note again is one of the things they care about most, and with hundreds of notes a list of titles is not enough: a search for "preventivo" used to show rows that began "Allora, oggi abbiamo parlato di…", and nothing said where the word was. The library also had loose ends: a tag could be created but never renamed or recolored, deleting a tag happened without a question, two folders could be called "Work" and "work", and two bugs could leave the selection and the list disagreeing.

## Decisions

**Every word counts, anywhere, and title matches come first.** The search is split into words and a note matches when each word appears in its title, in one of its tag names or in its text. "budget riunione" now finds "la riunione sul budget", which the old whole-phrase search missed; the price is that a phrase no longer has to be contiguous, which for finding a note again is what people expect from Mail or Finder. Notes are ranked by the weakest place any word needed: all words in the title first, then notes where the title and the tags together hold them, then the rest, each group newest first. Case and accents are still ignored in both directions: "perche" finds "perché" and "perché" finds "perche".

**The row shows the passage around the match.** While searching, the second line of a row is the text from a few words before the first match, cut at a word, prefixed with an ellipsis, with every searched word in bold. A 25-minute meeting is one long line, so its opening would rarely contain the word. The title is not marked, because the headline font is bold already and a bold word in it is invisible; title matches sit at the top instead. Matching tag names in the row are bold.

**Search compares bytes, not strings.** The old search asked Foundation for a case- and accent-insensitive match on every note at every keystroke, about 170 ms at 20,000 notes, and with a note selected it ran twice per keystroke (once to drop hidden notes from the selection, once for the list). Each note is now folded once (lower case, accents removed, as UTF-8) and kept between keystrokes; a note is folded again only when its update time, the length of its title or text, or its tags change, which every write and a tag rename do. A keystroke is then a plain byte search over the library. The passage and the bold words still come from Foundation on the original text, but only for the rows on screen, under 1 ms for twenty rows.

| Search, median ms | 5,000 notes before | after | 20,000 notes before | after |
|---|---:|---:|---:|---:|
| a common word ("preventivo") | 15.1 | 2.0 | 62.7 | 9.6 |
| a title ("Nota 1234") | 44.2 | 3.7 | 178.1 | 15.1 |
| no note matches ("ciaone") | 42.2 | 4.3 | 171.6 | 17.2 |
| an accent left out ("venerdi") | 15.7 | 2.1 | 66.1 | 9.6 |

The first search after launch folds every note: 39 ms at 5,000 notes, 156 ms at 20,000, once. A SQLite full-text index was considered and rejected: it matches word starts, so "unione" would no longer find "riunione", and it adds a table to keep in step with every write, while the in-memory search is already within a frame at 5,000 notes. Measured with `make bench` (`NoteSearchBenchmarks`, the same generated library before and after).

**Tags are managed from the sidebar.** A tag's context menu has Rename (in place, like a folder), Color (the same preset menu as the new-tag field) and Delete…, which asks first and says how many notes carry the tag ("It is removed from 12 notes. The notes stay."). A tag's name is written in the front matter of each of its notes, so a rename or a delete writes those notes' Markdown again; before, a deleted tag stayed in the files. Tag names are unique ignoring case, as in Obsidian: a rename to a taken name is refused with the reason, and creating a tag that exists returns the existing one. Before, the database silently ignored the second insert and the app went on using a tag that did not exist, so adding it to a note failed.

**A folder name may not share a directory on disk.** Each folder is a directory in the notes folder, named after the folder with the characters `/ \ : * ? " < > |` removed, and the Mac's default volume ignores letter case. "Work", "work", "Wo/rk" and ".Work" are therefore one directory, and two such folders would mix their notes on disk. A rename to such a name is refused with a message that says why; accents still make a different name, so "Citta" and "Città" are two folders, as they are two directories. The sidebar's New Folder picks "New Folder 2" when "New Folder" exists, as Finder does. Typing an existing name in the recording sheet's new-folder field puts the take in that folder instead of failing at save time.

**Existing duplicates stay as they are.** A database from before this change may already hold "Work" and "work". Renaming one of them automatically would change the user's data without asking, and it is not needed for safety: every note has its own directory with its id in the name, and renaming or deleting a folder moves only that folder's notes, so nothing is overwritten or lost. A test keeps this true. The user can rename either folder to split them; the other one keeps its name.

**A new note the list would hide is shown, not selected out of sight.** Saving a take or an import selects the new note, but an import while a tag was selected, a take while a search was active, or anything made under Favorites left the editor on a note the list did not show, and Delete or ⌘C then acted on it. From the user's side the new note is what they just asked for, so the list now moves to it: to its folder when it has one (as before), else to All Notes when the sidebar hides it, and the search is cleared when the search hides it. The alternative, not selecting it, would make an imported file seem to vanish. A quick capture is the exception, as before: it puts back the sidebar, the search and the selection the user had, because the shortcut is often pressed while working elsewhere.

**⌘N is off while another sheet is up.** A window shows one sheet at a time, so ⌘N during the Transcribe sheet or the first-launch language sheet started a take whose sheet could not appear, and the take ran unseen like a quick capture. New Recording is now disabled while the first-launch sheet, the Transcribe sheet, a delete confirmation or an error is on the main window, and the system beeps as for any disabled shortcut. Closing the other sheet for the user was rejected: leaving a half-chosen Transcribe language or the first-launch choice behind is more surprising than a beep. The global shortcut still records, as a quick capture should.

**One editor per note.** The note editor was one text view whose text changed with the selection, so its undo stack still held the previous note's typing: ⌘Z right after switching replayed those character ranges on the new note, cutting text out of it, or throwing a range error when the new note was shorter. The editor now has the note's id as its identity, so each note gets a fresh text view. Typing is unaffected (2.4 ms a keystroke before, 2.8 ms after at 5,000 notes, within run-to-run noise), since the identity only changes when the note does.

## Typing a search at 20,000 notes

**The first key no longer folds the library.** The first search after launch used to fold every note (lower case, accents removed) on the main thread, inside the first key: 50 ms at 5,000 notes and 176 ms at 20,000. Launch now folds them on a background task while the window draws, and hands the result back to the main actor in one step, so the first key finds the index ready. The folded notes are plain values, so the handover is a value sent from one task to the other with nothing shared while it is built; it compiles clean in Swift 6 language mode. If the user types before the background work ends, which at 20,000 notes means within about 160 ms of launch, the search folds what it needs itself, as before, and the merge keeps those fresher entries. A note edited after launch took its copy no longer matches its entry (update time, lengths, tags), so it is folded again when searched: the index is never stale. Tests cover both cases.

**No pause before filtering.** Filtering 100 ms after the last key was measured against the per-key cost and left out. A key costs 20 to 60 ms at 5,000 notes and 35 to 85 ms at 20,000, the list included, which is less than the gap between keys of a person typing (150 to 250 ms), so the keys never queue up and there is nothing for a pause to save; it would only make the result of the last key arrive 100 ms later. A pause would pay off only for someone typing faster than twelve keys a second on a 20,000-note library. It would also need the search field to keep its own text apart from the app state, because every change of the app state redraws the list anyway.

**The no-match search did not get slower.** The earlier record noted that typing "ciao" went from 29 to 45 ms a key at 5,000 notes after the list started rebuilding when it may gain rows. Timing each key on its own, on the code before that change and on today's, shows no key got slower: "c" 77 then 53 to 60 ms, "ci" 81 then 45 to 51, "cia" 28 then 31 to 38, "ciao" 18 then 19 to 21. The older median was low because some runs of the sequence happened to be fast. Each key's cost is SwiftUI's list working on the rows that are left (almost all of them after "c", none after "ciao"); the search itself is 3 ms of the 60 ms of "c". The fix is the AppKit table described in the performance record, not the search.

| Workload, median ms | 5,000 notes before | after | 20,000 notes before | after |
|---|---:|---:|---:|---:|
| First key after launch ("N"), list redrawn | 83 | 42 | 241 | 73 |
| First search after launch, search only | 50 | 3.4 | 176 | 16 |
| Folding every note (main thread before, background after) | 50 | 36 | 176 | 158 |
| Type "ciao", key 1 / 4, list redrawn | 53 / 19 | 60 / 21 | 71 / 36 | 65 / 34 |

Measured with `make bench BENCH=SearchBenchmarks` (which also runs `NoteSearchBenchmarks`), before and after back to back on the same MacBook Pro M4 Pro with other work running, so differences under about 15% are noise. The per-key rows and the first key after launch are new in the suites, added before the change so both sides run them.

## Not verified by hand

The changes were checked by unit tests and by rendering the window off screen. Not tried in the running app: the tag context menu and the inline tag rename, the beep of a disabled ⌘N, and undo in the editor. Off screen, an undo restores the text view but SwiftUI's binding does not hear of it, so the draft keeps the typed text; this could be an artifact of a window that never becomes key, but if the running app does the same, the undone text would come back after the autosave. Type in a note, press ⌘Z, switch to another note and back, and check the text.
