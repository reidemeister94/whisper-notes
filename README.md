---
type: entrypoint
description: What WhisperNotes is, how to install and set it up, how to use it, and where it keeps your data.
---

# WhisperNotes

WhisperNotes is a Mac app that records your voice and turns it into searchable text notes. The transcription runs on your Mac with the open Cohere Transcribe 2 model, so your audio never leaves the machine.

<p align="center">
  <img src="docs/images/hero.png" alt="WhisperNotes main window with folders, tags, the note list and a transcribed note" width="720"/>
</p>

## What it does

- **Record and get text.** Press ⌘N, speak, click Stop. The note appears in your list at once, and its text follows moments later. On a MacBook Pro M4 Pro, a 113-second recording took 1.87 s to transcribe once the model was loaded.
- **See a draft while you speak.** The recording sheet shows a draft of the text, one phrase at a time, a fraction of a second after each pause. The note's final text still comes from one pass over the whole recording.
- **Quick capture from any app.** Press ⌃⇧Space to start recording with no window, and again to stop. The note is saved and transcribed in the background, and by default its text is copied to the clipboard. A menu bar icon shows the state and the last note.
- **Never lose a recording.** The audio is saved before transcription starts. If transcription fails, or you quit meanwhile, the note keeps its audio and offers a Transcribe button. A recording cut short by a crash becomes a new note at the next launch.
- **Import audio files.** Drop audio or video files on the note list, or use File > Import Audio. Each file becomes a note and is transcribed like a recording.
- **Listen back.** Each note with audio has a player above its text, with a 10-second skip back and 1x, 1.5x or 2x speed.
- **Transcribe again.** Any note with audio can be transcribed again, for example in another language. The app asks before it replaces existing text.
- **14 languages.** Arabic, Chinese, Dutch, English, French, German, Greek, Italian, Japanese, Korean, Polish, Portuguese, Spanish and Vietnamese. You choose a default and can change it for a single recording. The app always tells the model which language to expect, and the "Italian default" entry means Italian.
- **Clean or verbatim text.** Clean drops fillers and repetitions. Verbatim keeps every word as spoken.
- **Your own vocabulary.** If the model writes "AVS" whenever you say "AWS", add that pair in Settings. Every new transcription then writes it your way.
- **Organize.** Folders, colored tags, favorites, and smart lists: All Transcriptions, Favorites, Recent (last 7 days) and Uncategorized. Drag a note onto a folder to move it. Each row in the list shows the first line of the text and the recording length.
- **Search.** The search box looks in titles and text, and ignores case and accents: "perche" finds "perché".
- **Edit in place.** Your changes are saved 3 seconds after you stop typing, and at once when you switch note or quit.
- **Markdown export.** Every note is also written as a Markdown file with YAML front matter, so the notes folder works as an Obsidian vault.

The app uses Cohere Transcribe 2 because it ranks first in the Italian table of the [Hugging Face Open ASR Leaderboard](https://huggingface.co/spaces/hf-audio/open_asr_leaderboard), with a 2.56% word error rate (read on 2026-12-18). The model is free under the Apache 2.0 licence and needs no account.

## Requirements

- A Mac with Apple Silicon and macOS 14 Sonoma or later.
- About 4.3 GB of disk for the model, downloaded once, plus about 2 MB per minute of recorded audio.
- About 4.5 GB of free memory while transcribing. The app gives it back after 5 idle minutes.
- To build the app: Swift 6.1 or later, from the Command Line Tools or Xcode 16.3 or later.
- [uv](https://docs.astral.sh/uv/), to install the transcription backend.
- An internet connection, only for the one-time setup.

## Install and first run

1. Build the app and copy it to Applications.

   ```bash
   xcode-select --install   # skip if Xcode or the Command Line Tools are already installed
   brew install uv
   git clone https://github.com/reidemeister94/whisper-notes.git
   cd whisper-notes
   make app-bundle
   cp -R WhisperNotes.app /Applications/
   open /Applications/WhisperNotes.app
   ```

   The build is signed ad hoc, not by a registered developer. If macOS refuses to open it, go to System Settings > Privacy & Security and click Open Anyway.

2. Click Continue on the welcome screen, pick your main language and click Get Started.

3. Set up transcription. Open Settings with ⌘, and click **Run Setup** in the Transcription section. Setup installs a private Python environment with uv, then downloads the model from Hugging Face. Its output scrolls in Settings and ends with "Setup finished". The status line then reads "Ready to transcribe."

   Below the button, Settings also shows the same command with a Copy button, if you prefer to run it in Terminal. After an app update the status may say the backend is out of date: click Run Setup again.

You can record before setup is done. The recording sheet then shows a warning, and the note keeps its audio until you transcribe it.

## How to use it

1. Press ⌘N, or click the red microphone above the note list. The recording sheet proposes a title such as "Recording 2026-12-18 15:30". Pick a folder, or create one from the same menu, and change the language if needed.
2. Click the red circle to start. A timer runs and a five-bar meter shows the input level. When you pause for a little more than a second, the phrase you just said appears as a draft under the controls; this needs a finished setup. If the input stays silent for 3 seconds, the sheet asks you to check the input device. Plugging in headphones while you record does not stop the recording.
3. Click the circle again to stop. The sheet closes and the new note shows "Transcribing…". If setup did not download the model, the first transcription does it and says so. The text stays read-only until it arrives.
4. Edit the title and text, add tags, mark favorites. To transcribe again, open the ⋯ menu of the note and choose Transcribe Again.

Silence and steady noise give no text. On the real model, 60 s of pink noise at -30 dBFS, 30 s at -50 dBFS and 30 s of digital silence each gave 0 words (2026-12-18). The note then says "No speech detected in the recording." and offers Retry.

### Quick capture

Press ⌃⇧Space in any app to start recording, and press it again to stop. A short sound confirms each press. The note is titled like "Recording 2026-12-18 15:30", goes to Uncategorized and uses your default language. When its text arrives, the app copies it to the clipboard, ready to paste.

The waveform icon in the menu bar shows the state: a record mark while recording, a speech bubble while transcribing, a warning when something went wrong. Its menu offers Start or Stop Recording, the last transcribed note with Copy Text, Open WhisperNotes and Quit. Closing the window does not quit the app, so the shortcut and the menu keep working.

In Settings > Quick Capture you can record a different shortcut, which must include ⌃ or ⌘, or turn it off with the x button. The same section turns off the copy to the clipboard. If the recording sheet is open, the shortcut works like its record button, with the sheet's title, folder and language.

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌃⇧Space | Start or stop a quick capture, from any app; changed in Settings |
| ⌘N | New recording |
| ⇧⌘N | New folder |
| ⇧⌘I | Import audio files |
| ⌘S | Save the note now |
| ⌘⌫ | Delete the selected note or folder, after a confirmation |
| ⌘F | Search |
| ⌘D | Add to or remove from Favorites |
| ⌘, | Settings |
| Space | Play or pause, when the player has focus |

## Where your data lives

| What | Where |
|---|---|
| Notes database | `~/Library/Application Support/WhisperNotes/whisper-notes.db` |
| Recordings, one 16 kHz mono WAV per note | `~/Library/Application Support/WhisperNotes/Audio/` |
| Transcription environment and its log | `~/Library/Application Support/WhisperNotes/CohereBackend/` |
| Model | Hugging Face cache, `~/.cache/huggingface/hub/` by default |
| Markdown export | `~/Documents/Whisper Notes/`, changed in Settings > Storage |

The database is the source of truth. The Markdown files are a copy that the app writes and never reads back, so an edit made in Obsidian does not reach the app. Each file is named after the note title plus the first 8 characters of its id, such as `Team meeting 3F2A9C1E.md`, inside a subfolder named after the note's folder. Deleting a note also deletes its recording and its Markdown file. When you choose a new notes folder, the app writes every note into it and leaves the old files where they are.

## Privacy

Everything happens on your Mac. Recording, transcription, search and storage need no network and no account, and the app sends no telemetry. The network is used only during setup: uv downloads Python 3.12 if needed and the MLX-Audio packages, and the model comes from Hugging Face. After that, the model loads from the local cache without any network call.

## Troubleshooting

**"Transcription is not set up yet" or "out of date".** Open Settings and click Run Setup. If the log says "uv not found", run `brew install uv` and try again. While setup runs, the status says it is setting up, and a transcription started meanwhile fails: click Retry once setup finishes.

**The meter stays flat, or the sheet says "Microphone access denied".** Allow WhisperNotes in System Settings > Privacy & Security > Microphone. If access is allowed but the input is silent, choose the right input in System Settings > Sound. A quick capture with no access plays an error sound, and the menu bar shows a warning with the same advice.

**The quick-capture shortcut does nothing.** If Settings says "macOS refused this shortcut", another app holds it: record a different one. If the menu bar shows a warning icon, open its menu to read the problem.

**A note shows a transcription error.** Click Retry in the note. If the message says the backend stopped, the details are in `~/Library/Application Support/WhisperNotes/CohereBackend/worker.log`. The worker's output is added at its end, and the file starts over once it passes 1 MB.

## Development

```bash
make setup-dev-env   # SwiftLint, SwiftFormat, pre-commit and commitizen hooks
make build
make test
make lint
```

[docs/CONTRIBUTING.md](docs/CONTRIBUTING.md) covers tests, benchmarks, commits and the backend. [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains how the app works inside. Please follow the [code of conduct](.github/CODE_OF_CONDUCT.md).

## Licence

MIT, see [LICENSE](LICENSE). The transcription uses [Cohere Transcribe 2](https://huggingface.co/CohereLabs/cohere-transcribe-2.0) (Apache 2.0) through [MLX-Audio](https://github.com/Blaizzy/mlx-audio).
