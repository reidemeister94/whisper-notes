# WhisperNotes

Native macOS app (Swift/SwiftUI) for dictation notes: it records audio, transcribes it on the Mac, organizes notes in folders and tags, and exports each one to its own folder, Markdown text with a compressed copy of its audio. SQLite is the only source of truth; the export is one-way, app to file system.

- Build: `make build` · `make build-release` · `make app-bundle` (signed `.app`, through `Tools/build-app`). Test: `make test` (Swift Testing, no XCTest). Lint and format: `make lint` · `make format` (SwiftLint, SwiftFormat, 140 columns). Benchmark: `make bench`. Hooks: `make setup-dev-env`.
- Run Swift tools only through `make` or `Tools/dev-env`. Without Xcode it picks an SDK that can expand SwiftUI macros and points SwiftLint at the Command Line Tools sourcekitd.
- Pre-commit hooks and commitizen conventional-commit messages run on every commit. Run `make format` first: the SwiftFormat hook fails a commit when it reformats. Never `--no-verify`.
- Platform: macOS 14+, Apple Silicon, Swift 6.1+ (Xcode 16.3+ or Command Line Tools).
- Data: database, `Audio/` (the WAVs, the only audio the app plays and transcribes) and `CohereBackend/` (venv, `worker.log`) in `~/Library/Application Support/WhisperNotes/`; the notes folder `~/Documents/Whisper Notes/` (set in Settings) holds one folder per note with `<title>.md` and an AAC `<title>.m4a` copy, and the app never reads it. Tests and tools never touch these: use temp folders and the injection points `Database(path:)` and `AppState(db:notesFolder:)`.
- One engine: Cohere Transcribe 2 (`CohereLabs/cohere-transcribe-2.0`) on `mlx-audio==0.6.12`, in a long-lived Python worker that the app owns. No VAD and no Hugging Face login. The backend is self-contained in `Sources/WhisperNotes/Resources/CohereBackend`; never reference the separate `italian-transcriber` project.
- The backend pin lives in `requirements.txt`. The setup script stamps the venv with the hash of that file, and the app treats a different hash as "run setup again". Python always through `uv`; backend tests and benchmark are in `Tools/cohere-backend`.
- A note is created on Stop, before transcription. Per-note transcription state is in memory only: a note with audio and empty text is "not transcribed" unless `transcribed_at` says the worker already answered it (no speech). The app queues every note with audio, no text and no `transcribed_at`, in the note's own language, at launch (when the speech model is ready) and after a successful install. A failure never queues a note again. A take still running at quit is saved as a note then.
- Assigning `AppState.notesPath`, `language` or another setting persists at once. The smoke test (`--cohere-recording-smoke-test`) runs on throwaway data and must never assign them: it once replaced the owner's notes folder.
- `AudioRecorder` taps the input node in the hardware format and converts to 16 kHz mono; never capture through a mixer (it recorded silence).
- Source folders by area: `State`, `Persistence`, `Audio`, `Transcription`, `Views`; tests mirror them.
- The live preview during recording is a draft only: the note text always comes from one full pass after Stop.
- `AppState.swift` and `Database.swift` are close to SwiftLint's 500-line limit: new features go in extension files. Schema changes go in `Database.migrations`.
- `Tools/build-app` must copy `WhisperNotes_WhisperNotesLib.bundle` into the app and verify `CohereBackend/cohere_transcribe.py`.

| Read | When |
|------|------|
| `.agents/rules/architecture.md` | You change code in `Sources/` or `Tests/`: who owns what, and the constraints of each part |
| `.agents/rules/ui-conventions.md` | You change a view: SwiftUI pitfalls, shortcuts, drag-and-drop |
| `docs/ARCHITECTURE.md` | You need the diagrams, the data model or a flow end to end |
| `docs/CONTRIBUTING.md` | You set up the project, add a test, a migration or change the backend pin |
| `docs/ATLAS.md` | You look for why a decision was made |
