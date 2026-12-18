<div align="center">

# WhisperNotes

**Local-first voice transcription for macOS.**
Record, transcribe, and organize — entirely on your Mac. No uploads, no subscription, no telemetry.

[![CI](https://github.com/reidemeister94/whisper-notes/actions/workflows/ci.yml/badge.svg)](https://github.com/reidemeister94/whisper-notes/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-brightgreen.svg)](https://www.apple.com/macos/sonoma/)
[![Swift 5.9](https://img.shields.io/badge/Swift-5.9-orange.svg)](https://swift.org)

</div>

<br/>

<p align="center">
  <img src="docs/images/hero.png" alt="WhisperNotes main window" width="720"/>
</p>

A native Swift/SwiftUI app that turns audio into searchable, organized notes with [Cohere Transcribe](https://huggingface.co/CohereLabs/cohere-transcribe-03-2026), running locally on Apple Silicon through MLX. No Electron, no web views, no cloud.

---

## Why WhisperNotes?

Most transcription tools send your audio to someone else's server. WhisperNotes doesn't — recording, storage, and transcription all run on your Mac.

- **Private by default** — Your audio never leaves the machine. Only optional model downloads touch the network.
- **Native & fast** — Pure SwiftUI. Instant launch, light on resources.
- **Free & open source** — MIT licensed. No limits, no premium tier.
- **Obsidian-ready** — Every note is auto-saved as Markdown with YAML frontmatter. Point Obsidian at the folder and you're done.

---

## Features

- **Accurate local transcription** — Cohere Transcribe 03-2026 on MLX. On the Hugging Face Open ASR Leaderboard (December 2026) it has the lowest Italian word error rate among open models: 2.99%.
- **No invented text** — A voice activity detector (Silero) passes only speech to the model, so silence and steady background noise do not turn into words. Voices from a TV or radio still do.
- **One-click recording** — Animated recording indicator and a running timer; the text arrives a few seconds after you stop.
- **Guided first launch** — A welcome screen and language setup get you recording in minutes.
- **Per-recording language** — Set a default or override it per recording. Cohere supports 14 languages: Arabic, Chinese, Dutch, English, French, German, Greek, Italian, Japanese, Korean, Polish, Portuguese, Spanish, Vietnamese.
- **Organize everything** — Custom folders, color-coded tags, favorites, full-text search, and drag-and-drop between folders.
- **Smart folders** — All, Favorites, Recent (last 7 days), and Uncategorized — always up to date.
- **Edit in place** — Change titles and transcription text inline, with autosave.
- **Markdown sync** — Every save writes a `.md` with YAML frontmatter. SQLite stays the source of truth.
- **Keyboard-driven** — `⌘N` record · `⇧⌘N` new folder · `⌘S` save · `⌘F` search · `⌘D` favorite.

<p align="center">
  <img src="docs/images/features.png" alt="Recording and organization" width="580"/>
  <br/>
  <img src="docs/images/markdown-export.png" alt="Markdown files in Finder" width="620"/>
</p>

---

## Quick Start

### 1. Build WhisperNotes

```bash
git clone https://github.com/reidemeister94/whisper-notes.git
cd whisper-notes
make app-bundle

# Optional: copy to Applications
cp -r WhisperNotes.app /Applications/
```

> **First launch:** Right-click the app → **Open** to bypass Gatekeeper (the build is unsigned).

### 2. Set up the transcription backend

Open **Settings** (`⌘,`) and run the setup command shown there, once. It uses `uv` to install MLX-Audio into `~/Library/Application Support/WhisperNotes/CohereBackend/venv`. The model (about 4 GB) downloads from Hugging Face on the first transcription; it is gated, so accept its terms on Hugging Face and run `hf auth login` once.

| Setting | Description | Default |
|---------|-------------|---------|
| Transcription language | Language passed to Cohere, which does not detect it | Italian |
| Notes folder | Where Markdown files are saved | `~/Documents/Whisper Notes/` |

On a MacBook Pro M4 Pro, a 4-minute Italian memo transcribes in about 5.2 s with about 4.3 GB of memory.

---

## Requirements

- **macOS 14.0+** (Sonoma)
- **Apple Silicon** (M1/M2/M3/M4)
- **Xcode 16.3+ or the Command Line Tools** (Swift 6.1+, to build from source)
- **[uv](https://docs.astral.sh/uv/)** and Hugging Face access to `CohereLabs/cohere-transcribe-03-2026`

---

## Architecture

Native SwiftUI shell; transcription runs in a local Python subprocess.

- **Single state object** — One `AppState` `ObservableObject` drives the app.
- **SQLite + WAL** — Fast concurrent reads, reliable persistence, batch tag queries.
- **Markdown sync** — Every save writes a `.md` with YAML frontmatter (SQLite is authoritative; sync is one-way, app → filesystem).
- **Transcription backend** — the bundled `cohere_transcribe.py` runs Cohere Transcribe with MLX-Audio in its own venv.

See [ARCHITECTURE.md](docs/ARCHITECTURE.md) for diagrams and the database schema.

### Data locations

| What | Where |
|------|-------|
| Database & audio | `~/Library/Application Support/WhisperNotes/` |
| Markdown | `~/Documents/Whisper Notes/` (configurable) |

---

## Development

```bash
make build               # Debug build
make build-release       # Release build
make test                # Run all tests

make setup-dev-env       # Install SwiftLint, SwiftFormat, pre-commit hooks
make lint                # Run SwiftLint
make format              # Run SwiftFormat
```

See [CONTRIBUTING.md](docs/CONTRIBUTING.md) for code style and PR guidelines.

---

## Troubleshooting

| Problem | Fix |
|---------|-----|
| "Python executable not found" | Settings → run the setup command. |
| Transcription timeout | The backend stops after 900 s. A 4-minute memo takes about 5.2 s, so check that the model downloaded. |
| Empty note after recording | The voice detector found no speech: check the microphone input level. |
| No audio input | Grant microphone access in System Settings → Privacy & Security → Microphone. |
| App won't open | Right-click → **Open** on first launch to bypass Gatekeeper. |
| Cohere model access error | Accept the model terms on Hugging Face and run `hf auth login`. |

---

## Contributing

Contributions are welcome — see [CONTRIBUTING.md](docs/CONTRIBUTING.md) for setup, commit conventions, and how to open a PR.

## License

MIT — see [LICENSE](LICENSE).

## Acknowledgments

- [Cohere Transcribe](https://huggingface.co/CohereLabs/cohere-transcribe-03-2026)
- [MLX-Audio](https://github.com/Blaizzy/mlx-audio) and [Silero VAD](https://github.com/snakers4/silero-vad)
