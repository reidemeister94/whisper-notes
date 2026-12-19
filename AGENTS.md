# WhisperNotes

Native macOS app (Swift/SwiftUI) for dictation notes. It records audio, transcribes it on the Mac, keeps notes in folders and tags, and exports them to Markdown. SQLite is the only source of truth. The Markdown export goes one way, from the app to the file system.

## Commands

- Build: `make build`, `make build-release`, `make app-bundle` (the signed `.app`, through `Tools/build-app`).
- Test: `make test` (Swift Testing, no XCTest). Backend: `cd Tools/cohere-backend && uv run pytest`.
- Lint and format: `make lint`, `make format` (SwiftLint and SwiftFormat, 140 columns). Benchmarks: `make bench`. Hooks: `make setup-dev-env`.
- Run Swift tools only through `make` or `Tools/dev-env`. Without Xcode, it picks an SDK that can expand the SwiftUI macros and points SwiftLint at the Command Line Tools sourcekitd.
- Every commit runs the pre-commit hooks and a commitizen check of the conventional-commit message. Run `make format` first, because the SwiftFormat hook fails a commit when it reformats a file. Never use `--no-verify`.

## Facts every change must respect

- Platform: macOS 14 or later, Apple Silicon, Swift 6.1 or later (Xcode 16.3 or later, or the Command Line Tools).
- User data: the database, `Audio/` and `CohereBackend/` (the venv and `worker.log`) are in `~/Library/Application Support/WhisperNotes/`. The Markdown export is in `~/Documents/Whisper Notes/` by default, set in Settings. Tests and tools never touch these folders: use temp folders and the injection points `Database(path:)` and `AppState(db:notesFolder:)`.
- One engine: Cohere Transcribe 2 (`CohereLabs/cohere-transcribe-2.0`) on `mlx-audio==0.6.12`, in a long-lived Python worker that the app owns. There is no VAD and no Hugging Face login.
- The backend is self-contained in `Sources/WhisperNotes/Resources/CohereBackend`. Never reference the owner's separate `fonia` CLI (formerly `italian-transcriber`).
- `requirements.in` holds the direct pin and `requirements.txt` pins every package. The setup script stamps the venv with the hash of `requirements.txt`, and the app reads a different hash as "run setup again". Run Python only through `uv`.
- The app creates a note on Stop, before transcription. Per-note transcription state is in memory only: a note with audio and empty text is "not transcribed".
- The live preview during recording is a draft only. The note text always comes from one full pass after Stop.
- Assigning `AppState.notesPath`, `language` or another setting persists it at once. The smoke test (`--cohere-recording-smoke-test`) runs on throwaway data and must never assign a setting: it once replaced the owner's notes folder.
- `AudioRecorder` taps the input node in the hardware format and converts to 16 kHz mono. Never capture through a mixer: it recorded silence.
- SwiftLint fails a file over 500 lines. `AppState.swift` and `Database.swift` are close to it, so new features go in extension files, and schema changes go in `Database.migrations`.
- `Tools/build-app` must copy `WhisperNotes_WhisperNotesLib.bundle` into the app and verify that it holds `CohereBackend/cohere_transcribe.py`.

## Where to read

| Read | When |
|------|------|
| `.agents/rules/architecture.md` | You change code in `Sources/` or `Tests/`: who owns what, and the constraints of each part |
| `.agents/rules/ui-conventions.md` | You change a view: SwiftUI pitfalls, shortcuts, drag-and-drop and the text each state shows |
| `docs/ARCHITECTURE.md` | You need the diagrams, the data model, a flow end to end or a measured number |
| `docs/CONTRIBUTING.md` | You set up the project, add a test, a benchmark or a migration, or change the backend pin |
| `Sources/WhisperNotes/Resources/CohereBackend/README.md` | You change the Python worker: its protocol, batching and accuracy evaluation |
| `docs/ATLAS.md` | You look for the reason behind a decision |
