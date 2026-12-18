# WhisperNotes

Native macOS app (Swift/SwiftUI): audio recording, local transcription, organization, and Markdown export. SQLite is the sole source of truth; Markdown sync is one-way app -> filesystem.

- Build: `make build` · `make build-release` · `./build.sh` (signed .app bundle). Test: `make test` (Swift Testing, no XCTest). Run Swift tools through `make` or `scripts/dev-env`: without Xcode it picks an SDK that can expand SwiftUI macros and points SwiftLint at the CLT sourcekitd. Lint/format: `make lint` · `make format` (SwiftLint/SwiftFormat 140-col). `make setup-dev-env` installs hooks.
- Pre-commit hooks (trailing-whitespace, end-of-file-fixer, SwiftLint, SwiftFormat) + commitizen conventional-commit messages run on every commit. Do not `--no-verify`.
- Platform: macOS 14+ (Sonoma), Apple Silicon (arm64), Swift 6.1+ (Xcode 16.3+ or Command Line Tools).
- Data: DB + audio in `~/Library/Application Support/WhisperNotes/`; Markdown in `~/Documents/Whisper Notes/` (configurable in Settings).
- Testability: library/executable split — `@testable import WhisperNotesLib`; `Database(path:)` and `AppState(db:mdSync:)` accept injection for temp DBs.
- One engine: Cohere Transcribe 03-2026 on MLX-Audio, run by the bundled `cohere_transcribe.py` in the App Support venv (`setup_cohere_backend.sh`, uv). whisper.cpp and Voxtral were removed (`docs/chronicles/2026-12-06__cohere-mlx-single-engine.md`).
- Cohere is self-contained in `Sources/WhisperNotes/Resources/CohereBackend`; never reference the standalone `italian-transcriber` project from this app.
- `AudioRecorder` uses an input-node tap + `AVAudioConverter` to 16kHz mono Float32 while writing 16-bit WAV; avoid mixer-based capture (it recorded silence).
- `build.sh` must copy `WhisperNotes_WhisperNotesLib.bundle` into `WhisperNotes.app/Contents/Resources` and verify `CohereBackend/cohere_transcribe.py`.
- The backend always runs Silero VAD before Cohere: without it Cohere invents fluent text from silence. `generate(vad=True)` is broken in MLX-Audio 0.6.9, so the script calls the Silero adapter with a NumPy array; keep `mlx-audio` pinned.
- The smoke test (`--cohere-recording-smoke-test`) must never save settings: it once replaced the user's notes folder with a temp folder. Assigning `AppState.notesPath` or `language` persists at once, so it must not assign them.
- Maps & deeper docs: `docs/ATLAS.md` (decisions + plans), `ARCHITECTURE.md` (diagrams, DB schema, component map), `CONTRIBUTING.md`.

| Rule | Scope (paths:) | Topic |
|------|----------------|-------|
| `.agents/rules/architecture.md` | `Sources/**`, `Tests/**` | State, DB, markdown sync, Cohere backend, key files |
| `.agents/rules/ui-conventions.md` | `Sources/**` | SwiftUI pitfalls, keyboard shortcuts, drag-and-drop |
