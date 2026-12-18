---
type: reference
description: How the bundled Cohere Transcribe 2 backend is set up and called, with its JSON Lines worker protocol, audio formats, tests and benchmark.
---

# Cohere Backend

This directory ships inside WhisperNotes. `cohere_transcribe.py` runs Cohere Transcribe 2
(`CohereLabs/cohere-transcribe-2.0`, Apache 2.0, no Hugging Face login) with MLX-Audio on
Apple Silicon. The model gives no text on silence or noise, so there is no VAD step.

## Setup

`setup_cohere_backend.sh` creates or upgrades the venv
`${WHISPER_NOTES_COHERE_HOME:-~/Library/Application Support/WhisperNotes/CohereBackend}/venv`
with `uv`, makes it match `requirements.txt` exactly, writes that file's SHA-256 to
`venv/requirements.sha256` (the app calls a venv without a matching stamp out of date), then loads the model once, which
downloads it (about 4.3 GB) into the Hugging Face cache. `--no-model` skips that step. Run it
again when the app reports the backend out of date, which happens after an update that changes
`requirements.txt`. `requirements.txt` pins every package for macOS 14 (the app
minimum); `requirements.in` holds the direct dependency and the command that regenerates it.

## One-shot mode

```bash
python cohere_transcribe.py <audio> --language it [--verbatim] [--model ID]
```

Prints the text on stdout and exits 0. On error it prints a message on stderr and exits 1;
wrong arguments exit 2. `--verbatim` keeps fillers and repetitions; the default `clean`
removes them.

## Worker mode

`python cohere_transcribe.py --serve [--model ID]` keeps the model in memory (about 4.5 GB)
and speaks JSON Lines: one UTF-8 JSON object per line on stdin, one per line on stdout,
flushed after each line. The worker handles one request at a time, in order.

| Request | Success response |
|---|---|
| `{"id":1,"op":"load"}` | `{"id":1,"ok":true,"seconds":0.3}` once the model is in memory |
| `{"id":2,"op":"transcribe","audio":"/abs/file.wav","language":"it","verbatim":false}` | `{"id":2,"ok":true,"text":"...","seconds":1.3}` |

- `id` is any JSON value and comes back unchanged; a line that is not valid JSON gets
  `"id":null`.
- `language` defaults to `"it"`, `verbatim` to `false`. Languages: ar, de, el, en, es, fr,
  it, ja, ko, nl, pl, pt, vi, zh, or `auto`.
- `transcribe` loads the model first when no `load` came before. `seconds` is the time this
  request took, model load included.
- Silence or noise gives `"text":""`.
- A failure gives `{"id":2,"ok":false,"error":"human readable message"}` and the worker keeps
  serving: unknown op, wrong field type, missing audio file, unsupported language, model
  load failure (retried on the next request), MLX-Audio missing (the message names the setup
  command).
- When the model is not in the cache, the request that loads it first sends
  `{"id":1,"event":"downloading"}`, then its response after the download. A line with
  `event` is never the final answer to a request.

stdout carries only these lines: the script moves every other write, from Python or C, to
stderr. stderr is a free-form log; the client must keep reading it (or send it to a file),
or a full pipe blocks the worker. The worker exits with code 0 when stdin closes, so it
cannot outlive the app. There is no cancel request: to stop a long transcription, kill the
process and start a new one.

A cached model loads with no network call. Online, a black-holed network made the Hugging
Face check wait 75 s before it used the cache.

## Audio input

MLX-Audio reads WAV (any sample rate and channel count), MP3 and FLAC without ffmpeg.
M4A/AAC, CAF, AIFF and OGG need `ffmpeg` on the PATH, which an app started from Finder does
not have: convert them to WAV before sending them.

## Tests and benchmark

They live in `Tools/cohere-backend`, outside the app bundle:

```bash
cd Tools/cohere-backend
uv run pytest                                   # no model needed
WHISPER_NOTES_COHERE_PYTHON=<venv>/bin/python uv run pytest tests/test_integration.py
uv run python bench_transcribe.py --fixtures [file.wav ...] [--json runs/<date>.json]
```

The benchmark drives this script in both modes with the Python of `--python` (default
`$WHISPER_NOTES_COHERE_PYTHON`, then the app venv) and reports per file: audio length,
one-shot time and peak memory (a new process per file), warm worker time, real-time factor,
words and word error rate. A WAV with a sibling `.txt` is scored against it. `--fixtures`
adds Italian speech made with `say -v Alice` and pink noise that must give no text.
`--script` drives another copy of the script, for example the one on `main`, in one-shot
mode. The JSON file holds every run and the transcribed texts.
