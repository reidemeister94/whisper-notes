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

A native Swift/SwiftUI app that turns audio into searchable, organized notes using local transcription engines — [whisper.cpp](https://github.com/ggerganov/whisper.cpp), Cohere Transcribe, and Voxtral. No Electron, no web views, no cloud.

---

## Why WhisperNotes?

Most transcription tools send your audio to someone else's server. WhisperNotes doesn't — recording, storage, and transcription all run on your Mac.

- **Private by default** — Your audio never leaves the machine. Only optional model downloads touch the network.
- **Native & fast** — Pure SwiftUI. Instant launch, light on resources.
- **Free & open source** — MIT licensed. No limits, no premium tier.
- **Obsidian-ready** — Every note is auto-saved as Markdown with YAML frontmatter. Point Obsidian at the folder and you're done.

---

## Features

- **Three local engines** — whisper.cpp (default), Cohere Transcribe 03-2026, and Voxtral Realtime 4B (streaming preview). Switch anytime in Settings.
- **One-click recording** — Animated recording indicator and a running timer; with Voxtral, text streams in live as you speak.
- **Guided first launch** — A welcome screen and language setup get you recording in minutes.
- **Per-recording language** — Set a default or override it per recording. Each engine offers only the languages it supports.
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

### 1. Install whisper.cpp (default engine)

```bash
git clone https://github.com/ggerganov/whisper.cpp.git
cd whisper.cpp
cmake -B build
cmake --build build --config Release

# Download a model (large-v3-turbo recommended)
./models/download-ggml-model.sh large-v3-turbo
```

### 2. Build WhisperNotes

```bash
git clone https://github.com/reidemeister94/whisper-notes.git
cd whisper-notes
./build.sh

# Optional: copy to Applications
cp -r WhisperNotes.app /Applications/
```

> **First launch:** Right-click the app → **Open** to bypass Gatekeeper (the build is unsigned).

### 3. Configure

Open **Settings** (`⌘,`) and pick an engine. For the default Whisper engine, point WhisperNotes to your `whisper-cli` binary and model file — green indicators confirm valid paths.

| Setting | Description | Default |
|---------|-------------|---------|
| Engine | Transcription backend | Whisper (whisper.cpp) |
| whisper-cli path | Path to the `whisper-cli` binary | `~/Documents/whisper.cpp/build/bin/whisper-cli` |
| Model path | Path to the GGML model file | `~/Documents/whisper.cpp/models/ggml-large-v3-turbo.bin` |
| Cohere Python | Python used by the bundled Cohere backend | App Support venv, or your own Python |
| Voxtral model directory | Directory with the Voxtral model files | `~/Models/voxtral-mini-4b` |
| Notes folder | Where Markdown files are saved | `~/Documents/Whisper Notes/` |

**Cohere Transcribe:** Select it in Settings and run the setup command shown there. It installs dependencies into `~/Library/Application Support/WhisperNotes/CohereBackend/venv`; the model downloads from Hugging Face on first use.

---

## Requirements

- **macOS 14.0+** (Sonoma)
- **Apple Silicon** (M1/M2/M3/M4)
- **Xcode 15+** (to build from source)
- **Cohere Transcribe (optional):** Python 3.11+, `ffmpeg`, and Hugging Face access to `CohereLabs/cohere-transcribe-03-2026`
- **Voxtral (optional):** a local Voxtral Mini 4B Realtime model directory

---

## Architecture

Native SwiftUI shell; transcription engines are local adapters configured from Settings.

- **Single state object** — One `AppState` `ObservableObject` drives the app.
- **SQLite + WAL** — Fast concurrent reads, reliable persistence, batch tag queries.
- **Markdown sync** — Every save writes a `.md` with YAML frontmatter (SQLite is authoritative; sync is one-way, app → filesystem).
- **Engine adapters** — whisper.cpp and Cohere run as local subprocesses; Voxtral streams through the vendored `Cvoxtral` C target.

See [ARCHITECTURE.md](ARCHITECTURE.md) for diagrams and the database schema.

### Data locations

| What | Where |
|------|-------|
| Database & audio | `~/Library/Application Support/WhisperNotes/` |
| Markdown | `~/Documents/Whisper Notes/` (configurable) |

---

## Development

```bash
swift build              # Debug build
swift build -c release   # Release build
swift test               # Run all tests

make setup-dev-env       # Install SwiftLint, SwiftFormat, pre-commit hooks
make lint                # Run SwiftLint
make format              # Run SwiftFormat
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for code style and PR guidelines.

---

## Troubleshooting

| Problem | Fix |
|---------|-----|
| "whisper-cli not found" | Check the path in Settings and confirm whisper.cpp is built. |
| "Model not found" | Verify the model path in Settings; re-download if corrupted. |
| Transcription timeout | Large files may exceed the 300s default — check model file integrity. |
| No audio input | Grant microphone access in System Settings → Privacy & Security → Microphone. |
| App won't open | Right-click → **Open** on first launch to bypass Gatekeeper. |
| Cohere Python not found | Settings → Cohere Transcribe → run the setup command, then click "Use app venv". |
| Cohere model access error | Accept the model terms on Hugging Face and run `hf auth login`. |

---

## Contributing

Contributions are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md) for setup, commit conventions, and how to open a PR.

## License

MIT — see [LICENSE](LICENSE).

## Acknowledgments

- [whisper.cpp](https://github.com/ggerganov/whisper.cpp) by Georgi Gerganov
- [OpenAI Whisper](https://github.com/openai/whisper) — the original speech recognition model
- [Cohere Transcribe](https://huggingface.co/CohereLabs/cohere-transcribe-03-2026)
- [Voxtral](https://huggingface.co/mistralai/Voxtral-Mini-4B-Realtime-2602)
