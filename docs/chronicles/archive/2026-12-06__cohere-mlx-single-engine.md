---
type: decision
description: Why WhisperNotes keeps only Cohere Transcribe, runs it on MLX-Audio, and always runs Silero VAD first.
status: superseded
archived: true
work_status: completed
plan: docs/plans/archive/2026-12-06__cohere-mlx-single-engine
superseded_by: docs/chronicles/2026-12-18__transcribe-2-worker-and-background-flow
supersedes:
  - docs/chronicles/archive/2026-07-06__cohere-transcribe-engine-and-recording-smoke-test
---

# Cohere on MLX as the only engine, with Silero VAD

## The request

The owner asked which open speech-to-text model is best for Italian on a MacBook Pro M4 Pro with 48 GB, balancing accuracy and speed, with no constraint from the current stack. After the evaluation the owner chose to keep Cohere, move the WhisperNotes backend to MLX ("Backend MLX nell'app"), remove whisper.cpp and Voxtral ("Rimuovi entrambi"), and, after the smoke test showed invented text, run VAD on every recording ("Sì, sempre acceso").

## Why this work matters

On 2026-12-06 the Hugging Face Open ASR Leaderboard (version 1.18.0, read through the page API) ranks Cohere Transcribe 03-2026 first among open models for Italian, with 2.99% WER: FLEURS 2.34, Common Voice 2.53, MLS 4.09. whisper-large-v3-turbo, the old default engine, has 5.43; Voxtral Mini 4B Realtime has 6.44. Larger models (Voxtral Small 24B 3.42, Nemotron 3.5 Transcribe 3.63) are slower on a Mac and not more accurate on the Italian average.

The app ran Cohere with PyTorch. On the same 242.8 s memo that took 12.34 s and 8.70 GB (measurement in the italian-transcriber README). On this Mac the configured Python (`/opt/anaconda3/envs/whisper`) and the App Support venv no longer existed, so the Cohere engine did not work at all.

## Decisions

**One engine.** whisper.cpp and Voxtral lose on Italian accuracy, and Voxtral added about 12,000 lines of vendored C and Metal. Consequences: languages outside Cohere's 14 are gone, and there is no live text during recording. The Python path setting is gone too: the app always uses its own venv, so an old setting cannot point at a missing environment again.

**MLX-Audio 0.6.9 instead of PyTorch.** The backend now transcribes the memo in 3.58 s median without VAD (4.30 GB), the same text as the italian-transcriber CLI. Setup uses `uv` and needs no ffmpeg, because the app records WAV and MLX-Audio reads it.

**Silero VAD on every recording.** Cohere turns silence and noise into fluent invented text. 60 s of pink noise gave 212 invented words, and the first smoke-test recording, which was nearly silent (mean -44 dB), gave two invented sentences about Egyptian politics. With VAD both give no text. The cost: the memo takes 5.2 s instead of 3.6 s, and on continuous speech VAD can cut words at run edges. The speech runs go to the model in one batch (6.5 s when sent one at a time), and a recording with no speech does not load the model. The backend also turns off Hugging Face progress bars, because `CohereService` reads stdout before stderr and the first 4 GB download could fill the stderr pipe. Rejected: VAD as an option, because a dictation app has no case where invented text is acceptable.

**VAD through the Silero adapter, not `generate(vad=True)`.** MLX-Audio 0.6.9 still fails with a type error on that path: its adapter calls `astype(np.float32)` on an MLX array. The same adapter works on a NumPy array, so the script calls it directly. `requirements.txt` pins `mlx-audio==0.6.9`.

**The smoke test checks the phrase and saves no settings.** It accepted any non-empty text, so it passed on invented text. It now needs half of the phrase's longer words. It also called `saveSettings()` with its temp notes folder: since July the owner's notes folder pointed at `/tmp/whispernotes-ui-verify-1783342719/...`, and the Markdown files of 16 notes were lost from there. The folder was reset to the default and the Markdown regenerated from SQLite.

**`build.sh` accepts both resource bundle layouts.** Swift 6.4.2 puts bundle resources under `Contents/Resources`; the old check looked at the bundle root and failed before this change.
