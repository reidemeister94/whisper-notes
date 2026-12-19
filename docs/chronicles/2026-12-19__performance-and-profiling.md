---
type: decision
description: Why the list is updated in place after a write and rebuilt when it may gain rows, why the audio copy check left the main thread, and how the app is measured and profiled at 5,000 and 20,000 notes.
status: active
archived: false
work_status: completed
---

# Performance at 20,000 notes, and the tools to measure it

## The request

The app must feel instant with thousands of notes and hours of audio, and never stutter while recording. The work was to find where it does not, prove it with numbers, fix it, and leave the team tools to keep measuring.

## How it was measured

Every number here comes from `make bench` on a MacBook Pro M4 Pro with 48 GB, on a generated library: 20 folders, 10 tags, notes of 100 to 900 characters and one in fifty of 20,000, each with a short recording, the same data on every run. The suites drive the real window content off screen, so a number includes SwiftUI drawing the list and not only the state code. Each row is the median of several runs, next to the slowest run, because a stutter is the slowest frame, not the typical one. Before and after were run back to back on the same machine, the "before" being the same branch with only the benchmarks added. Other work ran on the Mac at the same time, so differences under about 15% are noise.

## What the numbers showed

Recording was never a problem. The microphone tap converts, measures the level, feeds the live preview and writes the WAV in 6.5 ms per minute of audio, about 0.01% of one core, and each level report costs the main thread 0.4 ms, ten times a second. Importing a one-hour stereo AAC file takes 1.9 s on its own thread, and its compressed copy 1.8 s on the copy queue. Typing in the editor costs 2.5 ms a keystroke. None of these needed a change.

The note list was the problem, in four places.

**Clearing a search, or going from Favorites to All Notes, froze the window for 10 to 15 seconds at 5,000 notes.** SwiftUI's list on macOS works out the difference between the old rows and the new ones, and adding thousands of rows to a list that already shows some takes it seconds; it gets worse with every row, so at 20,000 notes it did not finish in minutes. Adding rows to an empty list, or removing rows, is fast. The list is now built anew when it may gain rows: another sidebar choice, a shorter search, or a search with a word removed. A new list costs about 65 ms at any size, because only the rows on screen are drawn. A change that only removes rows, such as typing one more letter, still goes through the difference, which is then faster than a rebuild. An earlier version rebuilt the list at every keystroke and made typing slower (107 ms a key instead of 85), which is why the rule looks at whether rows can appear.

**Every save read all the notes back.** The autosave, a favorite, a move to a folder or a tag all ended with a full read of the database: 11 ms at 5,000 notes and 49 ms at 20,000, on the main thread, every 3 s while typing. A write now puts the written notes into the list it already has, with tags in the same order as the database returns them and the folder counts read again only when a note changes folder. Tests compare the list after each kind of write with a full read. This replaces the decision of the [2026-12-18 hardening](2026-12-18__editing-persistence-and-recorder-hardening.md) record to keep a full reload after each change: at 5,000 notes it was invisible, at 20,000 it is not. A full read still happens at launch and after folder and tag changes, which are rare.

**Launch spent most of its time checking the audio copies on the main thread.** For each note with audio, launch created a task that worked out the copy's path and asked the file system whether it existed: 140 ms at 5,000 notes and 580 ms at 20,000, before the window could draw. Launch now hands the whole list to the copy queue as one job, which does the paths and the checks there and encodes what is missing. The check itself takes 240 ms at 20,000 notes, after the window is on screen.

**Every selection searched the library again, and selecting all notes split every note into words.** Every change of the app state redraws the list, which asks for its notes again, so a click on a note during a search ran the search again (15 ms at 20,000 notes). The list's last notes are now kept until the notes, the sidebar choice or the search change. The pane for a multiple selection counted words by building a substring for every word of every note, 230 ms with 5,000 notes selected and 830 ms with 20,000; it now counts word starts without building anything.

## Results

| Workload, median ms | 5,000 notes before | after | 20,000 notes before | after |
|---|---:|---:|---:|---:|
| Launch to the first list | 291 | 169 | 778 | 268 |
| Main-thread launch work after loading the notes | 140 | 18 | 582 | 77 |
| Save one note (the autosave) | 11.6 | 0.7 | 49 | 1.6 |
| Favorite 50 notes | 25 | 14 | 66 | 17 |
| Clear a search with one match | 14,867 | 64 | did not finish | 72 |
| Favorites, then All Notes | 9,671 | 64 | did not finish | 66 |
| A search keystroke, title query, with the list redrawn | 77 | 48 | did not finish | 66 |
| Select the next note | 21 | 19 | 42 | 26 |
| Select the next note after an edit | 35 | 21 | 87 | 28 |
| Select all, then one note | 237 | 60 | 830 | 79 |

The 20,000-note search rows could not be measured before: the first search that cleared ran for more than twenty minutes. One row got slower in the suite, a search for a word no note contains (29 ms a key before, 45 after at 5,000 notes). Timing each key on its own showed why: before, each key took 23 to 128 ms depending on how the list had been changed last, and after, 18 to 60 ms whatever came before, so the slowest key is half as slow and the median of that short sequence moved up.

## Tools left behind

The benchmarks cover launch, search, selection, recording, import, the audio copy and persistence, at 5,000 and 20,000 notes, and run one suite at a time so no suite times its work while another loads the machine. The app marks its hot paths with signposts (launch, reload, filtering the list, saving one or many notes, the list update), which cost nothing measurable when nothing records. `make library` opens the app on a generated library in a temporary folder, never on the owner's notes, and `make profile` runs it under Instruments when Xcode is installed, or, with only the Command Line Tools, prints each signposted interval with its duration and writes a call-tree sample. How to use them is in [CONTRIBUTING](../CONTRIBUTING.md#profiling).

## What is still slow

Each list change still costs 20 to 70 ms at 20,000 notes, because SwiftUI's list does work for every row, on screen or not, whenever it is built or its rows change; a selection is 26 ms of that. Going further means replacing the list with an AppKit table that loads rows on demand, which would also give the first window 140 ms back. That is a large change to the most used view, and nothing at 5,000 notes calls for it today.

The first search after launch folded every note, 155 ms at 20,000 notes, on the first key. A later change prepares the index in the background at launch, so the first search now takes 16 ms; see [search and library](2026-12-19__search-and-library.md).

Typing a search at 20,000 notes has a slow first key (about 230 ms, the fold above plus the first difference). Waiting 100 ms after the last key before filtering would make the rest of a fast-typed word free.
