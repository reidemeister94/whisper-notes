# WhisperNotes

A Mac app that turns your voice into clean text notes, entirely on your Mac. Each note is saved in its own folder, as a Markdown file next to a compressed copy of its audio.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/main-window-dark.png">
  <img src="docs/images/main-window-light.png" alt="WhisperNotes with folders and tags in the sidebar, the note list, and a transcribed meeting note with its audio player">
</picture>

- A 6-second phrase becomes text in 0.13 s once the model is loaded, and a 24-minute meeting in 17.2 s.<sup>1</sup>
- The model, Cohere Transcribe 2, has a 2.33% word error rate on Italian, the best of any open model on the [Open ASR Leaderboard](https://huggingface.co/spaces/hf-audio/open_asr_leaderboard). Only one cloud service, Azure Speech at 2.26%, does better.<sup>2</sup> On Italian mixed with English it scores 3.45%, against 6.80% for Nemotron-30B.<sup>3</sup> It covers [14 languages](https://huggingface.co/CohereLabs/cohere-transcribe-2.0).
- No account, no cloud, no telemetry. The network is used only to install the transcription engine and download the model.
- Each note is a folder you can browse in Finder: plain Markdown, readable by Obsidian or any editor, and the audio as a small `.m4a`.

<sub>1. MacBook Pro M4 Pro, 48 GB, model loaded, median of 3 runs: the phrase on 2026-12-18, the meeting on 2026-12-19 ([details](docs/ARCHITECTURE.md#containers)). 2. Italian table, version of 2026-12-18, read on 2026-12-19: the average of FLEURS 1.07, Common Voice 1.94 and MLS 3.98. 3. SwitchLingua code-switching test, in the model's [technical report](https://arxiv.org/abs/2612.19230).</sub>

## Install

There is no download yet: you build the app from source, in about 30 s on an M4 Pro. It needs macOS 14 or later on Apple Silicon, Swift 6.1 or later, and [uv](https://docs.astral.sh/uv/). The model needs about 5 GB of disk and about 5.4 GB of free memory while it transcribes.

```bash
xcode-select --install   # skip if Xcode or the Command Line Tools are installed
brew install uv
git clone https://github.com/reidemeister94/whisper-notes.git
cd whisper-notes
make app-bundle
cp -R WhisperNotes.app /Applications/
open /Applications/WhisperNotes.app
```

At first launch, pick your main language. Then open Settings with ⌘, and click **Download Speech Model**: it installs Cohere Transcribe 2, about 4.3 GB, once. The app is signed ad hoc, so macOS may block the first launch: click Open Anyway in System Settings > Privacy & Security.

## How it works

The app records on your Mac, transcribes on your Mac and writes plain files you own.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/how-it-works-dark.svg">
  <img src="docs/diagrams/how-it-works-light.svg" alt="You speak to WhisperNotes; it records 16 kHz audio and saves the note, Cohere Transcribe 2 turns the recording into text on your Mac, the notes database keeps it, and the notes folder gets one folder per note with Markdown and an .m4a copy of the audio" width="720">
</picture>

1. Click Record under the note list, press ⌘N, or press Control+Shift+Space in any app, and speak. A draft of the text appears after each pause.

   <picture>
     <source media="(prefers-color-scheme: dark)" srcset="docs/images/recording-dark.png">
     <img src="docs/images/recording-light.png" alt="The recording sheet: elapsed time, level meter, the live draft, and the title, folder and language of the note" width="400">
   </picture>

2. Stop. The note is saved at once with its audio, and the final text follows: 113 s of speech took 1.57 s on an M4 Pro on 2026-12-19. A recording longer than about 5 minutes shows its progress in the note, such as "Transcribing… 36%".
3. Edit, tag and file the note. The app writes it to the note's folder: a Markdown file with its metadata on top, and the audio. Show in Finder, in the note's ⋯ menu, opens that folder.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/markdown-file-dark.png">
  <img src="docs/images/markdown-file-light.png" alt="The Markdown file of a note in its folder: YAML front matter with id, date, tags, favorite, duration and the audio file, then the title and the text" width="640">
</picture>

## Features

- A live draft while you speak, one phrase at a time.
- Transcription in the background, with Retry when it fails. A note left waiting by a quit, or by a speech model not yet installed, is transcribed at the next launch or right after the install.
- Titles from the first words: a recording you leave untitled is named after its first sentence once its text arrives. A title you type is never replaced.
- Quick capture from the menu bar or with Control+Shift+Space. The note you were editing stays open, and the text goes to the clipboard unless you copied something else since Stop.
- Optional paste into the app you were using: when the text arrives, WhisperNotes presses ⌘V in the app that was in front at Stop, if it still is. It is off by default and needs the Accessibility permission, which macOS asks for only when you turn it on.
- Import of audio and video files, such as Voice Memos recordings, by drag and drop or ⇧⌘I.
- An audio player in each note, at 1x, 1.5x or 2x speed.
- A transcript synced to its audio. Option-click a word to play from it, or right-click and choose Play from Here. While the audio is loaded, the word being played has a yellow background. Notes transcribed before this feature get it with Transcribe Again.
- A personal vocabulary for recurring mis-hearings: if the model writes "AVS" for "AWS", add the pair once.
- Clean text without fillers, or verbatim text.
- Folders, colored tags and favorites. Rename, recolor or delete a tag from its context menu; deleting asks first and says how many notes carry it.
- Several notes at once: select them with ⌘A, Shift-click or ⌘-click, then move, tag, favorite, copy, show in Finder or delete them together. ⌘C or Copy Text in the context menu copies their text, newest first.
- Search by words in any order, in the title, the tags or the text, ignoring case and accents: "perche budget" finds "il budget, perché…". Title matches come first, and each row shows the passage around the match with the words in bold.
- Nothing is lost at quit: a recording still running is saved as a note with its title, folder and language. A recording cut short by a crash comes back as a note at the next launch.
- Each note keeps its language, so Retry and Transcribe Again start in the language it was recorded in.

<details>
<summary>Keyboard shortcuts</summary>

| Shortcut | Action |
|---|---|
| ⌃⇧Space | Start or stop a quick capture, from any app |
| ⌘N | New recording; off while another sheet or alert is open |
| ⇧⌘N | New folder, with its name ready to type |
| ⇧⌘I | Import audio files |
| ⌘S | Save the note now |
| ⌘A | Select every note in the list |
| ⌘C | Copy the text of the selected notes, newest first, when the list has focus |
| ⌘⌫ | Delete the selected notes or folder, after one confirmation; while you type, it deletes to the start of the line |
| Esc | Close the recording sheet when no take runs; it does nothing while recording |
| ⌘F | Search |
| ⌘D | Add the selected notes to Favorites, or remove them |
| ⌘, | Settings |
| Space | Play or pause, when the player has focus |
| ⌘↩ | Play from the word at the cursor (Play from Cursor) |
| Option-click | Play from the clicked word |

</details>

<details>
<summary>Where your data lives</summary>

| What | Where |
|---|---|
| Notes database | `~/Library/Application Support/WhisperNotes/whisper-notes.db` |
| Recordings, one WAV per note | `~/Library/Application Support/WhisperNotes/Audio/` |
| Transcription engine and its log | `~/Library/Application Support/WhisperNotes/CohereBackend/` |
| Model | Hugging Face cache, `~/.cache/huggingface/hub/` by default |
| Notes folder, one folder per note with its Markdown and an `.m4a` copy of the audio, about 14 MB per hour | `~/Documents/Whisper Notes/`, changed in Settings |

The database is the source of truth. The app writes the notes folder and never reads it back, so an edit made in Obsidian does not reach the app, and deleting a file there loses nothing.

</details>

<details>
<summary>Troubleshooting</summary>

- **"The speech model is not installed yet" or "needs an update".** Open Settings > Speech Model and click the button there. If it says WhisperNotes needs uv, run the command it shows in Terminal, then click Try Again.
- **The level meter stays flat.** Allow WhisperNotes in System Settings > Privacy & Security > Microphone, and check the input in Sound.
- **The shortcut does nothing.** Another app may hold it. Record a different one in Settings > Quick Capture.
- **The text is copied but not pasted.** The menu bar icon turns to a warning that says why. If the reason is Accessibility, allow WhisperNotes in System Settings > Privacy & Security > Accessibility. After a rebuild macOS treats the app as new: remove it from that list with − and add it again, or run `tccutil reset Accessibility com.local.whisper-notes`.
- **A note shows a transcription error.** Click Retry. Details are in `~/Library/Application Support/WhisperNotes/CohereBackend/worker.log`.

</details>

## Development

[CONTRIBUTING.md](docs/CONTRIBUTING.md) covers setup, tests, benchmarks, screenshots, diagrams and commits. [ARCHITECTURE.md](docs/ARCHITECTURE.md) explains how the app works inside. [ATLAS.md](docs/ATLAS.md) maps every document, including the records of why each decision was made. Coding agents start from [AGENTS.md](AGENTS.md). Please follow the [code of conduct](.github/CODE_OF_CONDUCT.md).

## Licence

MIT, see [LICENSE](LICENSE). Transcription uses [Cohere Transcribe 2](https://huggingface.co/CohereLabs/cohere-transcribe-2.0) (Apache 2.0) through [MLX-Audio](https://github.com/Blaizzy/mlx-audio).
