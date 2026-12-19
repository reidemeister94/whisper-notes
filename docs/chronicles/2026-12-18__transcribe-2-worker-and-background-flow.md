---
type: decision
description: Why the app moved to Cohere Transcribe 2, keeps the model in a long-lived worker, and creates the note before it transcribes.
status: active
archived: false
work_status: completed
supersedes:
  - docs/chronicles/archive/2026-12-06__cohere-mlx-single-engine
---

# Cohere Transcribe 2, a long-lived worker, and the note created first

## The request

The owner asked to improve the transcription engine, with their own terminal transcriber as the reference, and to judge the app as a daily user would.

## Why this work mattered

The terminal tool already ran `CohereLabs/cohere-transcribe-2.0` with a pre-loaded server. The app still ran `cohere-transcribe-03-2026` with a Silero VAD step, and it started a new Python process, which loaded 4 GB, for every recording. On 2026-12-18 that older model was also absent from the Hugging Face cache of the owner's Mac and is gated, so the app could not transcribe at all.

The recording sheet stayed open and blocked the app during transcription. The note was created only after the text arrived, so quitting in between lost the note and left a WAV that no note referenced. Two of the owner's 16 notes had audio and no text, and the app had no way to retry.

## Decisions

**Cohere Transcribe 2 stays the engine.** On the Open ASR Leaderboard Italian table it is first with 2.56 WER; the next model has 3.02. An independent test by a competing app (FLEURS Italian, 2026-12-11) gave 1.45 for Transcribe 2, 2.48 for Parakeet Ultra, 2.58 for Whisper turbo and 4.39 for Apple Speech. Parakeet Ultra is about 7 times faster and makes about 70% more Italian errors. No streaming model is usable for Italian: Voxtral Realtime has 6.44 WER and Nemotron streaming 8.78.

**No VAD.** Transcribe 2 returns no text for silence and noise: 60 s of pink noise gave 0 words, where the older model invented 212. This replaces the "Silero VAD on every recording" decision of [2026-12-06](archive/2026-12-06__cohere-mlx-single-engine.md) and removes the dependency on an internal MLX-Audio module.

**`mlx-audio==0.6.12`, full-precision weights.** Compared with 0.6.10 on 23 files, the text was identical and the speed equal within noise. The 4-bit community weights measured slower, and no source shows the 8-bit weights are faster. `mlx` stays at 0.32.5 because 0.33 ships no macOS 14 wheels.

**Python stays, in one worker process.** The Swift ports of the model appeared in the same month and are slower or immature. The backend script has a `--serve` mode: JSON Lines on stdin and stdout, the operations `load` and `transcribe`, one `downloading` event, and exit when stdin closes, so the worker cannot outlive the app. Measured warm on an M4 Pro: a 6 s phrase in 0.13 s, a 113 s recording in 1.87 s, a 243 s memo in 4.65 s. The worker is ready 0.38 s after launch when the model is cached.

**The model loads when the recording sheet opens and the worker stops after 5 idle minutes.** The loaded model holds about 4.5 GB. Loading while the user speaks hides the load time; stopping when idle returns the memory. Rejected: a daemon with a socket and a pid file, as the terminal tool has, because the app can own the process directly.

**A cached model loads without the network.** With the network unreachable, the online check waited 75 s before it fell back to the cache; offline-first takes 0.24 s.

**No progress fraction.** MLX-Audio gives no per-piece callback, and the download total grows while files are queued, so a fraction would jump backwards. The worker sends one `downloading` event.

**The note is created on Stop, then transcribed in the background.** The audio is recorded straight into the audio folder, the note exists at once with empty text, and the sheet closes. Per-note state (transcribing, failed) lives in memory only: a note with audio and no text is "not transcribed" by definition, so nothing new is stored. While a note is transcribed its text is read-only, so arriving text cannot overwrite typing. "Transcribe Again" repeats the transcription from the stored audio and asks before it replaces existing text.

**The venv carries a stamp.** The setup script writes the hash of the `requirements.txt` it installed. The app compares it with the bundled file, so a stale environment is detected from files alone, before the user records. Setup runs from Settings with live output.

**Worker errors go to a file.** `worker.log` cannot fill up and block the worker as an unread pipe can, and it keeps the last crash.

**"auto" still means Italian.** Transcribe 2 can detect the language, but that was tested on one sample only.

**The smoke test runs on throwaway data.** Six of the owner's 16 notes had been written by it into the real database.

## Not measured

The older engine could not be timed again, because its model needs a login. Its figures come from the 2026-12-06 record.
