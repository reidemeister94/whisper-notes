---
paths:
  - "Sources/**"
  - "Tests/**"
---

# Architecture & conventions

State: one `AppState` `ObservableObject` is the source of truth; views read it via `@EnvironmentObject`. Do not add parallel ViewModels for app state.

Database (`Database.swift`): raw SQLite3 C API, no ORM. WAL journal mode, foreign keys ON. Tag sync is transactional. Batch tag query (`fetchAllTranscriptionTags`) avoids N+1. Cascades: delete folder -> `folder_id = NULL`; delete transcription/tag -> cascade `transcription_tags`.

Markdown sync (`MarkdownSync.swift`): one-way app -> filesystem. SQLite is authoritative; every save writes a `.md` with YAML frontmatter. Finder-side edits/deletes do not sync back. Sync failure is logged and must not block DB saves.

Transcription: `CohereService.swift` runs `Resources/CohereBackend/cohere_transcribe.py <audio> --language <code>` with `~/Library/Application Support/WhisperNotes/CohereBackend/venv/bin/python` (override: `WHISPER_NOTES_COHERE_PYTHON`) and reads stdout. The script runs Silero VAD, then Cohere Transcribe on MLX-Audio for each speech run; no speech gives empty text.

Cohere app integration is self-contained: the bundled backend script and setup script ship as `WhisperNotesLib` resources. Do not reference the separate `italian-transcriber` project.

`AudioRecorder.swift` uses `AVAudioEngine` input tap + `AVAudioConverter` to 16kHz mono Float32 and writes a 16-bit WAV. Keep the direct input tap; mixer-based capture produced silent recordings.

Language: `SupportedLanguage.all` is the 14 Cohere languages plus `"auto"`. Cohere does not detect the language; `CohereService` maps `"auto"` to Italian. A stored language outside the list falls back to `"auto"` at launch.

Autosave: `AppState` owns the draft (title, content) of the selected note; it saves 3 s after the last edit, and at once on selection change, view disappear and app quit. A save writes only title and content onto the current note. Selection is by id (`selectedTranscriptionId`).

Key files:
| File | Role |
|------|------|
| `AppState.swift` | Centralized state, settings, CRUD (transcriptions/folders/tags) |
| `AppState+Transcription.swift` | Recording and transcription flow (extension; split out to keep both files under SwiftLint `--strict` 500-line / 400-type-body thresholds) |
| `AudioRecorder.swift` | 16kHz mono capture, WAV persistence |
| `CohereService.swift` | bundled backend subprocess and setup paths |
| `Database.swift` | SQLite3 layer: WAL, FK, batch tag queries, preflight |
| `MarkdownSync.swift` | `.md` writer with YAML frontmatter |
| `Models.swift` | Transcription, Folder, Tag, SidebarSelection, Cohere languages |
| `RecordingView.swift` | recording modal, folder commit, language override |
| `SettingsView.swift` | Cohere backend status and setup command, language, notes folder |

Targets: `WhisperNotesLib` = library + Cohere resources, `WhisperNotes` = thin `@main`, `WhisperNotesTests` = tests. `build.sh` must copy `WhisperNotes_WhisperNotesLib.bundle` into the `.app`.
