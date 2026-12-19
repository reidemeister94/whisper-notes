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
| the same with `"timestamps":true` | `{"id":2,"ok":true,"text":"...","words":[{"w":"Ciao,","s":0.12,"e":0.5},...],"seconds":1.4}` |
| the same with `"boost":["AWS","pull request"]` (experimental) | the same answer, decoded with the phrases favored |

- `id` is any JSON value and comes back unchanged; a line that is not valid JSON gets
  `"id":null`.
- `language` defaults to `"it"`, `verbatim` to `false`, `timestamps` to `false`. Languages:
  ar, de, el, en, es, fr, it, ja, ko, nl, pl, pt, vi, zh, or `auto`.
- `words` is there only when `timestamps` is true: every word of the text in order, as the
  text splits on whitespace with its punctuation attached, `w` its text and `s` and `e` the
  seconds of the recording where it starts and ends, rounded to the millisecond. The keys are
  one letter because a 25-minute recording has about 4,000 words. A word the aligner cannot
  place is left out, which is rare (stderr logs it); a lone punctuation mark has no sound and
  is never in the list. The text is the same with and without timestamps. Silence gives
  `"words":[]`.
- `transcribe` loads the model first when no `load` came before. `seconds` is the time this
  request took, model load included.
- Silence or noise gives `"text":""`.
- A failure gives `{"id":2,"ok":false,"error":"human readable message"}` and the worker keeps
  serving: unknown op, wrong field type, missing audio file, unsupported language, model
  load failure (retried on the next request), MLX-Audio missing (the message names the setup
  command).
- When the model is not in the cache, the request that loads it first sends
  `{"id":1,"event":"downloading"}`, then its response after the download.
- Audio longer than one 35 s piece sends `{"id":2,"event":"progress","done":8,"total":41}`
  after each batch of pieces, `done` of `total` pieces transcribed. Audio of one piece sends
  none.
- A line with `event` is never the final answer to a request.
- `boost` is an experiment the app does not send: a list of phrases, default empty. With
  phrases, decoding adds 6 to the logit of every token that continues a phrase the model
  has started, so "Pidantic" can end as "Pydantic". Without it, decoding runs the same
  operations as before. See "Vocabulary boosting" below.

stdout carries only these lines: the script moves every other write, from Python or C, to
stderr. stderr is a free-form log; the client must keep reading it (or send it to a file),
or a full pipe blocks the worker. The worker exits with code 0 when stdin closes, so it
cannot outlive the app. There is no cancel request: to stop a long transcription, kill the
process and start a new one.

A cached model loads with no network call. Online, a black-holed network made the Hugging
Face check wait 75 s before it used the cache.

## Batched decoding

The model works on pieces of at most 35 s. `BatchedTranscriber` cuts the audio where
MLX-Audio's `generate` cuts it (each piece ends at the quietest 0.1 s of its last 5 s), then
encodes and decodes 8 pieces at a time: the encoder takes the batch padded to its longest
piece, and the decoder runs all rows in step until every row has ended, greedy as upstream.
The CPU checks the end of step n while the GPU runs step n+1, so no step waits for a token
to reach the CPU. It mirrors `generate` of mlx-audio 0.6.12 and calls its internals
(`_frontend`, `encode`, `decode`, `make_cache`, `prompt_tokens`), so a new pin must be checked
against it.

With `timestamps`, the encoder also keeps the two layers that upstream's word timestamp heads
read (`encode(..., timestamps=True)`, which leaves its output unchanged), and each row gets
its CTC and word-boundary logits (`_alignment_logits`) once the batch is decoded. Upstream's
`ReferenceAligner` then times the words of the batch's pieces together (`align_across`).
Upstream aligns all pieces of a recording at once and only above 4 GB of logits one piece at
a time; one batch at a time keeps the logits to about 210 MB. The aligner works in numpy on
the CPU, so it runs on a second thread while the GPU does the next batch. After each batch
the worker empties MLX's buffer cache: the heads' 26 MB buffers otherwise stay in it, 1.9 GB
more on 13 minutes.

On the owner's recordings the timings equal upstream's `generate(word_timestamps=True)` for
every word on 1, 4 and 8 pieces (one batch). On 13 and 24 minutes, 2 of 1,340 and 8 of 2,422
words moved by more than 100 ms, and the median difference stayed 0. Cohere reports about 20 ms of boundary error in English and
no figure for Italian.

Cost of the timestamps, measured on 2026-12-19, M4 Pro, warm worker, median of 3 runs,
alternating with and without, under a GPU lock:

| Audio | Without | With | Extra |
|---|---|---|---|
| 23 s recording | 0.337 s | 0.348 s | 3% |
| 113 s recording | 1.44 s | 1.57 s | 9% |
| 243 s voice memo | 2.95 s | 3.30 s | 12% |
| 13 min of recordings joined | 9.11 s | 9.34 s | 2.5% |
| 24 min of recordings joined | 16.38 s | 17.20 s | 5% |

Audio of one batch (up to 8 pieces, 4.7 minutes) pays the whole alignment after its only
batch, about 0.1 s per minute of audio; longer audio hides most of it behind the GPU. The
GPU's active peak does not change; the process's peak resident memory on 24 minutes goes from
4.70 GB to 5.41 GB, the logits of two batches and the aligner's work. The FLEURS evaluation
with timestamps gave the same 153 texts as without.

Measured on 2026-12-19 on an M4 Pro (48 GB), warm worker, median of 3 runs, the same files
before (upstream `generate`, one piece at a time) and after:

| Audio | Pieces | Before | After |
|---|---|---|---|
| 23 s recording | 1 | 0.35 s | 0.33 s |
| 113 s recording | 4 | 1.83 s | 1.43 s |
| 243 s voice memo | 8 | 4.45 s | 2.95 s |
| 13 min of recordings joined | 25 | 13.1 s | 8.9 s |
| 24 min of recordings joined | 45 | 23.7 s | 16.5 s |

The encoder now takes most of the time. On the 13 min file it took 7.8 s, about 0.31 s per
piece and compute bound, against 1.5 s for decoding all 25 pieces in batches of 8; on the
24 min file, 15.3 s against 2.6 s. Batch 16 is no faster overall (9.05 s against 9.03 s on
the 13 min file) and raises the GPU peak from 5.35 GB to 6.05 GB (4.6 GB before); batch 4
is 6% slower. Encoding the next batch on a second GPU stream while the current one decodes
gave no gain (8.72 s against 8.78 s).

Audio of one piece runs the same operations as upstream and gives the same text, as on the
150 short FLEURS clips of the accuracy set. Rows decoded together round bf16 differently:
the decoder's matrix products take another kernel with 8 rows than with 1, and the
encoder's padded batch changes its sums; padding the decoder's memory alone changes
nothing. Most batched audio still gives the same text: the 113 s and 243 s recordings and
the FLEURS clips of 2, 5 and 8 minutes. In the 13 and 24 min files (25 and 45 pieces,
partly the same recordings) two pieces changed: one lost five commas and a repeated
"domani", the other read "mancano due settimane allo stipendio" for "manca due settimane lo
stipendio".

## Vocabulary boosting

An experiment, not used by the app; [the chronicle](../../../../docs/chronicles/2026-12-19__vocabulary-boosting.md)
has its measurements and what is still missing. Each phrase is encoded as the model writes it
after a space and right after an apostrophe ("l'API"), as typed and with a capital first
letter. The token sequences form a prefix tree, flattened into two small tables (bonus and
next state, per tree state and per phrase token) that live on the GPU, with one state per
batch row, so the decoding loop still never waits for the CPU. Only tokens that continue a
phrase get the bonus: boosting first tokens, often a single capital letter, pushed unclear
speech into Title Case words.

After each batch the worker empties MLX's buffer cache, with or without timestamps: without
it, a 24-minute transcription without timestamps left about 7 GB in the cache. Peak memory
with this change has not been measured yet.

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
uv run python eval_accuracy.py [--model ID] [--verbatim] [--script PATH] [--extra JSON]
uv run python eval_accuracy.py --compare baselines/fleurs-it-v1-clean.json <new>.json
uv run python eval_accuracy.py --set "$(uv run python term_set.py)" [--boost FILE]
```

The benchmark drives this script in both modes with the Python of `--python` (default
`$WHISPER_NOTES_COHERE_PYTHON`, then the app venv) and reports per file: audio length,
one-shot time and peak memory (a new process per file), warm worker time, real-time factor,
words and word error rate. A WAV with a sibling `.txt` is scored against it. `--fixtures`
adds Italian speech made with `say -v Alice` and pink noise that must give no text.
`--script` drives another copy of the script, for example the one on `main`, in one-shot
mode. The JSON file holds every run and the transcribed texts.

The benchmark measures speed on synthetic voices; the accuracy evaluation scores real human
speech. It uses 150 recordings of the FLEURS Italian test set (CC BY 4.0, read Wikipedia
sentences, about 37 minutes) and three clips of 2, 5 and 8 minutes made by joining further
recordings, so the model's 35 s pieces cut sentences in half. The first run downloads the
658 MB archive from a pinned revision, keeps only those recordings and stores them, about
100 MB, in `~/.cache/whisper-notes-eval`. Each run sends every file to one warm worker and
writes a JSON file (default `~/.cache/whisper-notes-eval/runs/<time>.json`) with every text,
the word and character error rates, the real-time factor and the worker's peak memory. It
prints the rates per group and the worst utterances with the words that differ.

Both texts are normalized before scoring: lower case, punctuation removed, apostrophes split
words ("l'auto" is "l auto"), accents kept ("è" is not "e"), thousands separators dropped
("10.000" is "10000"), and a number written as one word becomes digits ("sessanta" and "60"
match; "un", "uno" and "una" stay words). `scoring.py` lists every rule. `--compare` scores
two files again with the current rules, prints the rates side by side and lists each
utterance whose text changed, with the words that changed. `--extra '{"context": "..."}'`
adds fields to every request, to try a request option the worker does not know yet.

`baselines/fleurs-it-v1-clean.json` is the result for `mlx-audio` 0.6.12 in clean mode, on
an M4 Pro on 2026-12-19: WER 0.78% on the short recordings and 1.75% on the long clips (1.05%
overall, 5,258 words), CER 0.34%, real-time factor 0.019 (52 minutes in 59 s), peak 4.7 GB.
Most errors are foreign names ("Martelly" written "Martelli"). No error in the long clips
falls where two 35 s pieces meet: their higher rate comes from their sentences, such as "$"
in the reference that the model writes as "dollari". The 8-bit model (`--model
mlx-community/cohere-transcribe-2.0-8bit`) changed 3 of 153 texts (WER 1.08%) at the same
speed with a 3.0 GB peak. Read speech near 1% is close to the ceiling: the set catches
regressions, but it does not stand for dictation with English technical terms.
