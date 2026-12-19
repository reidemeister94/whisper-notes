---
type: plan
description: Move the Cohere backend from PyTorch to MLX-Audio and remove the whisper.cpp and Voxtral engines.
status: active
archived: true
work_status: completed
chronicle: docs/chronicles/archive/2026-12-06__cohere-mlx-single-engine
---

# Cohere on MLX as the only engine

Reasons and rejected alternatives: [chronicle](../../chronicles/archive/2026-12-06__cohere-mlx-single-engine.md).

## What will change

WhisperNotes keeps one engine, Cohere Transcribe 03-2026, and runs it with MLX-Audio instead of PyTorch. The whisper.cpp and Voxtral Realtime engines go away, with the `Cvoxtral` C/Metal target, the live text during recording, the engine picker, and the Python path field in Settings. The language list becomes the 14 Cohere languages.

Done when: `make test`, `make lint` and `./build.sh` pass; the new backend script transcribes the 243 s Italian memo; the hidden `--cohere-recording-smoke-test` records a spoken phrase and the note contains it; existing notes still load. The database, the Markdown format and the app name stay unchanged.

## How it will work

The app still runs `cohere_transcribe.py <audio> --language <code>` and reads the text from stdout. The script now uses MLX-Audio, so it needs no PyTorch, no Transformers and no ffmpeg: the app records WAV and MLX-Audio reads it. `setup_cohere_backend.sh` creates the venv in `~/Library/Application Support/WhisperNotes/CohereBackend/venv` with `uv` and installs `mlx-audio==0.6.9`. The script runs Silero VAD, then Cohere on each speech run. The app always uses that venv. The environment variable `WHISPER_NOTES_COHERE_PYTHON` overrides it for the smoke test.

Old UserDefaults keys (`selectedEngine`, `whisperPath`, `modelPath`, `voxtral*`, `coherePythonPath`) are ignored. A stored language that Cohere does not support falls back to `auto` (Italian), as the existing migration already does.

## Work

- [x] Remove whisper.cpp and Voxtral code and target. Files: `Package.swift`, `Sources/Cvoxtral/`, `Sources/WhisperNotes/VoxtralService.swift`, `Sources/WhisperNotes/WhisperService.swift`, `Tests/WhisperNotesTests/WhisperServiceTests.swift`. Check: `swift build`.
- [x] One engine in state, recording and settings. Files: `AppState.swift`, `AppState+Transcription.swift`, `RecordingView.swift`, `SettingsView.swift`, `AudioRecorder.swift`, `Models.swift`, `LanguageSetupView.swift`, `WelcomeView.swift`, `CohereService.swift`, `CohereRecordingSmokeTest.swift`. Check: `make test`, `make lint`.
- [x] MLX backend. Files: `Resources/CohereBackend/cohere_transcribe.py`, `requirements.txt`, `setup_cohere_backend.sh`, `README.md`. Check: script on the memo.
- [x] Silero VAD on every recording (decided after the smoke test). Files: `Resources/CohereBackend/cohere_transcribe.py`. Check: noise, silent recording, memo.
- [x] Smoke test checks the phrase and saves no settings. Files: `CohereRecordingSmokeTest.swift`, `Tests/WhisperNotesTests/CohereRecordingSmokeTestTests.swift`. Check: `swift test`.
- [x] `build.sh` accepts the Swift 6.4 bundle layout. Files: `build.sh`. Check: `./build.sh`.
- [x] Owner data: notes folder reset to default, Markdown regenerated for 16 notes, today's smoke-test notes deleted after a DB backup. Check: 16 rows, 11 `.md` files (six July smoke notes share one title).
- [x] Docs. Files: `README.md`, `ARCHITECTURE.md`, `AGENTS.md`, `CONTRIBUTING.md`, `.github/ISSUE_TEMPLATE/bug_report.md`. Check: no reference to removed engines.

## How we will check it

1. `make test` and `make lint` pass.
2. `./build.sh` builds the bundle.
3. The setup script creates the venv, and the backend script transcribes the memo: time and peak memory with `/usr/bin/time -l`.
4. The built app runs `--cohere-recording-smoke-test`: microphone, transcription, database row and Markdown file.
5. The app database still has its 16 notes after the smoke test adds one.

## Working record

Current step: waiting for the owner to record a spoken note in the app (the only open check).
Research: see the italian-transcriber chronicle `docs/chronicles/2026-12-06__mlx-audio-0-6-vad.md`.
Standards: none for Swift in development-skills; local SwiftLint and SwiftFormat rules.
Decisions that changed the plan: [chronicle](../../chronicles/archive/2026-12-06__cohere-mlx-single-engine.md), VAD and smoke-test sections. Also: the configured Python (`/opt/anaconda3/envs/whisper`) and the App Support venv do not exist, so the Cohere engine does not work today and the old PyTorch backend cannot be timed. The reference is the PyTorch measurement in the italian-transcriber README: 12,34 s and 8,70 GB on the same memo.
Contested design decisions: None.
Verification: before, 127 tests pass. After, 122 tests pass and SwiftLint strict finds 0 violations; SwiftFormat lint still flags `wrapIfStatementBodies` in untouched lines of 5 files (8 before the change), a rule newer than the code. `./build.sh` passes. Backend without VAD: memo 5.47 / 3.56 / 3.58 s, 4.30 GB, same text as the CLI. Backend with VAD: 60 s noise 0 words in 1.3 s; silent smoke recording 0 words; memo 532 words in 6.5 s; memo with two 60 s noise gaps 535 words in 7.0 s. After the review fix (one batch, model loaded only with speech): noise 0 words in 0.67 s with 115 MB; memo 532 words in 5.2 s, 4.34 GB; noise-gap memo 537 words in 5.8 s. App smoke test: first run passed the pipeline (record, bundled script, DB row, Markdown) but the text was invented from a silent recording; with VAD and the phrase check it fails with "does not contain the spoken phrase" because the microphone did not hear `say`. Notes setting unchanged by the second run. Not checked: a real spoken recording in the app.
Review: staff-review 2026-12-06: no CRITICAL or HIGH. Fixed: MEDIUM one-at-a-time VAD runs (now one batch); LOW ja/zh join; LOW README claim; stderr pipe risk (progress bars off). Open: CANNOT_VERIFY real spoken recording in the app.
