---
type: guide
description: How to set up, build and test WhisperNotes, and how to add code, a benchmark, a database migration, a new backend pin or a diagram change.
---

# Contributing

This guide takes you from a fresh clone to a commit that passes the hooks and CI. Read [ARCHITECTURE.md](ARCHITECTURE.md) first if you have not seen the code yet: it explains the processes, components and flows that this guide refers to.

## Setup

You need an Apple Silicon Mac with macOS 14 or later, Swift 6.1 or later, [Homebrew](https://brew.sh) and [uv](https://docs.astral.sh/uv/). Xcode is not required: the Command Line Tools are enough to build, test and lint.

```bash
xcode-select --install   # skip if Xcode or the Command Line Tools are installed
brew install uv
git clone https://github.com/reidemeister94/whisper-notes.git
cd whisper-notes
make setup-dev-env       # installs SwiftLint, SwiftFormat, pre-commit, commitizen and the git hooks
make build
make test
```

Run the Swift tools through `make` or through `Tools/dev-env`, never bare. With Xcode installed, `Tools/dev-env` changes nothing. With only the Command Line Tools it fixes two gaps:

- Recent SDKs declare SwiftUI's `@State` as a macro whose plugin ships only with Xcode, so it picks the newest installed SDK that can expand it.
- SwiftLint looks for `sourcekitdInProc` only inside Xcode, so it points SwiftLint at the copy in the Command Line Tools.

To run a single test suite, for example:

```bash
Tools/dev-env swift test --filter DatabaseTests
```

To try the app, run `make app-bundle` and open `WhisperNotes.app`. It uses your real data folders, listed under "Where your data lives" in the [README](../README.md). To try it at scale without them, run `make library` (see [Profiling](#profiling)).

## Make targets

| Target | What it does |
|---|---|
| `make setup-dev-env` | Installs the tools with Homebrew and the pre-commit and commit-msg hooks |
| `make build` | Debug build |
| `make build-release` | Release build |
| `make test` | Runs every Swift test; the benchmarks, the screenshots and the integration test skip themselves |
| `make bench` | Runs the benchmarks on a release build, one suite at a time; `BENCH=SearchBenchmarks` runs only the suites whose name contains it |
| `make library` | Opens the app on a generated library of `NOTES` notes (20,000 by default) in a temp folder |
| `make profile` | Profiles the app on that library: an Instruments trace with Xcode, signpost durations and a sample without |
| `make screenshots` | Renders the README images into `docs/images` |
| `make diagrams` | Renders the changed diagrams in `docs/diagrams` to a light and a dark SVG each |
| `make lint` | SwiftLint in strict mode on `Sources/` and `Tests/`, as CI does |
| `make lint-fix` | SwiftLint with automatic fixes |
| `make format` | SwiftFormat on `Sources/` and `Tests/` |
| `make app-bundle` | Builds `WhisperNotes.app` with `Tools/build-app`, signed ad hoc |
| `make clean` | Removes `.build`, the app bundle and profiling files |
| `make changelog`, `make bump` | Release housekeeping with commitizen |

`Tools/build-app` copies `Packaging/Info.plist`, `Packaging/AppIcon.icns` and the `WhisperNotes_WhisperNotesLib.bundle` resource bundle into the app. It fails if the bundle lacks `CohereBackend/cohere_transcribe.py`, because an app without the backend script cannot transcribe.

## Tests

All Swift tests use Swift Testing: `import Testing`, `@Test`, `#expect` and `#require`. There is no XCTest. Swift Testing exports its own `Tag` type, so the test module declares `typealias Tag = WhisperNotesLib.Tag` in `State/ModelsTests.swift`.

The tests in `Tests/WhisperNotesTests` mirror the source folders: `State`, `Persistence`, `Audio`, `Transcription` and `Views`. Shared fakes and fixtures live in `Support`, the `make bench` suites in `Benchmarks`, and the `make screenshots` suite in `Screenshots`.

Each test builds its own world and shares nothing:

- **Temporary folders.** `TemporaryDirectory` creates a unique folder under `$TMPDIR` and deletes it when the test ends. Put the test database and its notes folder inside it: `Database(path: temp.path("test.db"))` and `NotesFolder(baseURL: temp.url.appendingPathComponent("notes"))`. A test never touches Application Support, `~/Documents/Whisper Notes` or `UserDefaults.standard`.
- **App state.** `AppState(db:notesFolder:)` takes the injected database and notes folder. Its `defaults` argument is nil by default, which keeps settings in memory. To test that a setting persists, pass `temp.defaults()`, which stores them in a plist inside the test's temporary folder.
- **The fake worker.** `FakeWorkers` provides a `WorkerLauncher` that starts in-memory workers. They answer like `cohere_transcribe.py --serve`, with no process and no model. Change `respond` to delay an answer, return an error or call `crash(code:)`. Pass it as `TranscriptionEngine(launcher: workers.launcher)`.
- **Waiting.** `eventually { <condition> }` waits for background work and fails the test after 60 s.
- **Quick capture.** `QuickCapture` takes a recorder factory, a sound player and a clipboard writer, so its tests pass `FakeRecorder` and closures that record each call. Only the app registers the system-wide shortcut, at launch, so a test never takes over a key combination.
- **Paste.** `FakePasteSystem` replaces every system call of the paste, so no test needs the Accessibility permission or posts a key.
- **A fake backend folder.** `TestBackend.make(in:stamp:)` lays out a script, a venv Python and `requirements.txt`, with a matching, stale or missing stamp. Use it to test readiness and setup.
- **Audio.** `AudioFixtures` writes tones, encoded files and an interrupted recording on the fly. `Tests/Fixtures/tone-440hz-2s.mp3` is the one checked-in file.

Three kinds of tests are opt-in, so `make test` stays fast and needs no model: the integration test, the benchmarks and the screenshots.

The integration test drives the real worker and model. Build a separate venv for it, so the app's own venv is left alone:

```bash
WHISPER_NOTES_COHERE_HOME="$TMPDIR/wn-backend" bash Sources/WhisperNotes/Resources/CohereBackend/setup_cohere_backend.sh
WHISPER_NOTES_COHERE_PYTHON="$TMPDIR/wn-backend/venv/bin/python" Tools/dev-env swift test --filter TranscriptionEngineIntegrationTests
```

`make screenshots` renders the README images from the real views, light and dark, on fictional notes in a temporary folder, with no screen-recording permission. Run it after a visible UI change and commit the PNGs.

### Benchmarks

The benchmarks run with `make bench`, one suite at a time, so that no suite times its work while another loads the machine. They work on a generated library in a temporary folder and drive the real window content off screen. The library (`SyntheticLibrary`) has 20 folders and 10 tags, and notes of 100 to 900 characters with one in 50 of 20,000. It holds the same data on every run.

Each row prints the median and the slowest sample, because a stutter is the slowest frame, not the typical one. The current results, at 5,000 and 20,000 notes, are in [ARCHITECTURE.md](ARCHITECTURE.md#performance-at-scale). Other suites time the search alone, the vocabulary, the word timings, the Markdown rebuild and each part of the recording path.

To add a benchmark:

1. Write a `@Test` in a suite whose name ends in `Benchmarks` and that is marked `@Suite(.enabled(if: Benchmark.isEnabled), .serialized)`.
2. Use `BenchLibrary(notes:)` for a generated library with a backend that is never ready, so no benchmark starts a worker. `BenchWindow` hosts the real views: call `render()` after each change, as the next run loop turn would.
3. Time a single step with `Benchmark.measure`, a sequence such as keystrokes with `Benchmark.measureSteps`, and print the rows with `Benchmark.report`.

`Benchmarks/SelectionBenchmarks.swift` is a short example. Claim a gain only against the same suite run on the code before the change, on the same machine: the numbers move by 10 to 20% with what else the Mac is doing.

### Backend tests

The Python backend has its own tests, benchmark and accuracy evaluation in `Tools/cohere-backend`, run with uv:

```bash
cd Tools/cohere-backend
uv run pytest            # no model needed; the two integration tests skip themselves
uv run ruff check .
WHISPER_NOTES_COHERE_PYTHON="$TMPDIR/wn-backend/venv/bin/python" uv run pytest tests/test_integration.py
uv run python bench_transcribe.py --fixtures --json "$TMPDIR/bench.json"
uv run python eval_accuracy.py --json "$TMPDIR/eval.json"
uv run python eval_accuracy.py --compare baselines/fleurs-it-v1-clean.json "$TMPDIR/eval.json"
```

The tests import `cohere_transcribe.py` straight from the app's resource folder. They turn off Python bytecode, because SwiftPM copies that folder whole into the app and a stray `__pycache__` would ship with it. The [backend README](../Sources/WhisperNotes/Resources/CohereBackend/README.md#tests-benchmark-and-accuracy-evaluation) describes what the benchmark and the evaluation report, and the current baseline.

`eval_accuracy.py` measures accuracy on real Italian speech, a fixed subset of the FLEURS test set that its first run downloads into `~/.cache/whisper-notes-eval`. A full run takes about a minute on an M4 Pro. It prints the word error rate (WER) and character error rate per group, the real-time factor and the worst utterances.

To judge an engine change, run the evaluation once on each side and compare the two files. For example, to see whether a branch in another worktree changes the texts:

```bash
uv run python eval_accuracy.py --json "$TMPDIR/main.json"
uv run python eval_accuracy.py --script ../../../other-worktree/Sources/WhisperNotes/Resources/CohereBackend/cohere_transcribe.py --json "$TMPDIR/branch.json"
uv run python eval_accuracy.py --compare "$TMPDIR/main.json" "$TMPDIR/branch.json"
```

The comparison lists every utterance whose text changed, with the words before and after. The engine is deterministic, so two runs of the same code give the same texts, and any change in the list comes from the change under test. `--model` tries other weights, `--verbatim` the verbatim mode, and `--extra '{"field": "value"}'` adds a field to every request. Times depend on the machine and on what else runs on the GPU, so compare them only between runs on the same Mac.

FLEURS has almost no English technical terms, so a second set covers them. It holds Italian sentences with a term the model wrote wrong, such as "Pydantic", "OAuth" or "middleware", read by the macOS voice Alice at her own pace and faster. `term_sentences.tsv` holds the sentences. A third column is what the voice reads when it would spell a term letter by letter.

`term_set.py` builds the audio once into `~/.cache/whisper-notes-eval/terms-it-v1` and prints the folder. `--set` scores any folder of WAV files with a `.txt` reference beside each. It reports how many uses of the terms in its `terms.txt` the texts got right (`terms %`, on normalized words) and how many extra uses they wrote (`extra`). Score the set before and after a change, then compare:

```bash
SET=$(uv run python term_set.py)
uv run python eval_accuracy.py --set "$SET" --json "$TMPDIR/terms.json"
# make the change, then:
uv run python eval_accuracy.py --set "$SET" --json "$TMPDIR/terms-after.json"
uv run python eval_accuracy.py --compare "$TMPDIR/terms.json" "$TMPDIR/terms-after.json"
```

Voices change with macOS versions, so compare runs of this set only on one Mac.

### The recording smoke test

`--cohere-recording-smoke-test` checks the whole chain on a real Mac. Launched with that flag, the app records a phrase spoken by `say` through the speakers and the microphone, transcribes it with the real worker and checks the Markdown file. It works on a throwaway database, audio folder and notes folder, and must never assign a setting: it once replaced the owner's notes folder.

```bash
WhisperNotes.app/Contents/MacOS/WhisperNotes --cohere-recording-smoke-test
```

It prints `SMOKE_TEST_SUCCESS` and exits 0, or prints `SMOKE_TEST_FAILURE` with the reason and exits 1. `WHISPER_NOTES_SMOKE_TEST_PHRASE`, `WHISPER_NOTES_SMOKE_TEST_TITLE` and `WHISPER_NOTES_SMOKE_TEST_VOICE` change the phrase, the note title and the `say` voice.

## Profiling

The app marks its hot paths with signposts (`Signposts.interval`): `Reload`, `Finish launch`, `Filter notes`, `Save note`, `Save notes` and `List update`. They cost well under a microsecond when nothing records, so they stay in release builds, and you can add one around any code you want to see.

Never profile on your own notes. `make library` builds the app and opens it on a generated library in `$TMPDIR/whisper-notes-library-<NOTES>`. The first run creates it (20,000 notes take about a minute, then the audio copies encode in the background), and later runs reuse it. Settings stay in memory and the worker log goes into that folder. The speech model is the one installed, so transcription works. `make library NOTES=5000` picks another size, and `LIBRARY=<folder>` another place. The flag behind it is `WhisperNotes.app/Contents/MacOS/WhisperNotes --library <folder> --notes <count>`.

`make profile` does the same under a profiler, until you quit the app. With Xcode it records an Instruments Time Profiler trace and opens it, with the intervals in the Points of Interest track. With only the Command Line Tools it prints each interval with its duration when the app quits, for example `Finish launch 8.4 ms`, and writes a call-tree sample of the first 20 s. Its last lines name the files.

To see where a slow action spends its time without Xcode, start it and run `sample WhisperNotes 5` in another terminal. The busiest functions are listed under "Sort by top of stack" at the end.

## Commits and CI

Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/), such as `fix: keep the draft when a transcription arrives`. The commitizen commit-msg hook rejects any other form. The pre-commit hooks then trim trailing whitespace, fix file endings, check YAML and merge markers, run SwiftLint in strict mode, run SwiftFormat, and check that the diagrams match their sources. Run `make format` before you commit, because the SwiftFormat hook fails a commit when it has to reformat a file. Never skip the hooks with `--no-verify`.

CI runs on GitHub Actions, on the `xcode-27` runner with Xcode 27.3 (the same compiler as the Command Line Tools of macOS 27.3), for every push and pull request to `main`. It checks the diagrams and runs `make lint`, `make build` and `make test`. A change that passes the hooks and those three targets locally passes CI. Please follow the [code of conduct](../.github/CODE_OF_CONDUCT.md).

## Where new code goes

| You add | Put it in |
|---|---|
| A view | Its own file in `Sources/WhisperNotes/Views`, reading shared state from `AppState` through `@EnvironmentObject` |
| App behavior or state | A new `State/AppState+<Feature>.swift` extension, not `AppState.swift` |
| A table and its queries | Its own `Persistence/Database+<Table>.swift` extension, as `Database+Vocabulary.swift` does; the SQL helpers in `Database.swift` are internal for that |
| Recording, conversion or playback | `Sources/WhisperNotes/Audio` |
| Worker, engine or preview logic | `Sources/WhisperNotes/Transcription` |
| A test | The folder of `Tests/WhisperNotesTests` that matches the source folder; shared fakes in `Support` |
| A menu command or shortcut | `Sources/WhisperNotes/Views/AppCommands.swift`, calling a method on `AppState` |
| Backend Python | `Sources/WhisperNotes/Resources/CohereBackend`, with its tests in `Tools/cohere-backend/tests` |
| App bundle metadata | `Packaging/Info.plist` |
| The reason behind a decision | A chronicle in `docs/chronicles`, routed from [ATLAS.md](ATLAS.md) |

Two limits shape these rules. First, SwiftLint fails a file over 500 lines. On 2026-12-19 `Database.swift` has 487 lines and `AppState.swift` 391, after search, tags, folders and word timings moved to their own files. Second, there is one source of truth for the UI. Do not add a parallel view model that copies notes out of `AppState`. Store a selected note's id, never a copy of the note, because a copy goes stale after the next write.

## How to add a database migration

The schema version is SQLite's `PRAGMA user_version`, and `Database.migrations` holds one SQL script per version. Entry n upgrades a database from version n to version n + 1, inside one transaction with the version bump. To change the schema, append an entry after the last one. For example, to give folders a color:

```swift
static let migrations = [
    """
    CREATE TABLE IF NOT EXISTS folders ( ... );   // version 1, unchanged
    """,
    // ... every later entry, unchanged
    """
    ALTER TABLE folders ADD COLUMN color TEXT;
    """,
]
```

Never edit an entry that has shipped. Users' databases already ran it, so an edit only makes new databases differ from old ones. A new table gets its own extension file, as `Database+Vocabulary.swift` does for `vocabulary` and `Database+WordTimings.swift` for `word_timings`.

Then add a test that creates a database at the previous version with `executeRawSQL`, opens it with `Database(path:)` and checks the upgrade and `schemaVersion`. `DatabaseVocabularyTests` shows the pattern for version 2, and `DatabaseTests` for the note's language and automatic title. Test the behavior, not the final version number: compare `schemaVersion` with `Database.migrations.count`. A migration that fails stops the app at launch, so test it on a copy of a real database too.

## How to change the backend pin

The backend dependencies live in `Sources/WhisperNotes/Resources/CohereBackend`. `requirements.in` names the one direct dependency, `mlx-audio==0.6.12` today. `requirements.txt` pins every package that it pulls in.

1. Change the version in `requirements.in`.
2. Regenerate `requirements.txt` from that folder, with the command written at the top of `requirements.in`:

   ```bash
   MACOSX_DEPLOYMENT_TARGET=14.0 uv pip compile requirements.in -o requirements.txt --python-version 3.12 --python-platform aarch64-apple-darwin
   ```

   The deployment target matters: without it, uv may pick wheels that need a newer macOS than the app's minimum, as `mlx` 0.33 does.
3. Check `BatchedTranscriber` in `cohere_transcribe.py` against the new version's `generate`, because it calls MLX-Audio's internals.
4. Build a fresh venv in a temporary home and run the backend tests, the integration tests, the benchmark and the accuracy evaluation against it, as shown above. Compare the benchmark JSON with the previous run, and the evaluation with `baselines/fleurs-it-v1-clean.json`. The texts should match or improve, and the times should not get worse.
5. Commit both files. The app compares the hash of the bundled `requirements.txt` with the stamp in each user's venv. After the update, every user sees "The speech model needs an update after the app update. Update it in Settings." until they click Update Speech Model.

To change the model itself, change `DEFAULT_MODEL_ID` in `cohere_transcribe.py` and update the model facts in `SpeechModel`, the README and the backend README.

## How to change a diagram

The diagrams in [ARCHITECTURE.md](ARCHITECTURE.md) and the README are [PlantUML](https://plantuml.com) sources in `docs/diagrams`. The C4 views use the [C4-PlantUML](https://github.com/plantuml-stdlib/C4-PlantUML) library that ships inside PlantUML. Two shared files set the look: `theme.iuml` holds the colors and fonts of every diagram, and `c4.iuml` applies them to the C4 views. Each `.puml` file becomes two SVGs next to it, `<name>-light.svg` and `<name>-dark.svg`. The Markdown shows the one that matches the reader's GitHub theme through a `<picture>` element.

1. Install PlantUML once: `brew install plantuml`. It brings Java and Graphviz. You need it only to render diagrams.
2. Edit the `.puml` file. Keep the C4 levels: a person, our system, a container for a process or a store, a component for a part of the app, and an external element for anything outside WhisperNotes. Check each box and arrow against the code.
3. Run `make diagrams`. It renders only the diagrams whose sources changed, in about 3 s. `Tools/diagrams --all` renders every one.
4. Look at both SVGs, then commit the sources and the SVGs together.

Each SVG ends with a comment that holds the SHA-256 of its sources: the `.puml` file and the shared `.iuml` files. `Tools/diagrams --check` compares those hashes without running PlantUML, so the pre-commit hook and CI catch an SVG that is older than its source on any Mac.

Two PlantUML quirks matter. A message must stay on one line, with `\n` where it should wrap. A tilde must be written as `<U+007E>`, because a bare `~` escapes the next character.
