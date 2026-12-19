---
type: decision
description: Why the worker decodes the pieces of long audio 8 at a time, why its text can differ from upstream on a few pieces, and why it now reports progress.
status: active
archived: false
work_status: completed
---

# Batched decoding and transcription progress

## The request

The owner asked to make long recordings transcribe much faster without changing their text, and to show progress on long jobs.

## Why this work mattered

A 25-minute meeting took about 29 s and the note said only "Transcribing…" the whole time. MLX-Audio cuts audio into pieces of at most 35 s and runs them one after the other. For each piece it decodes one token at a time and reads every token back to the CPU before it starts the next step, so the GPU waits on Python at every token. Its README says batched decoding is not implemented, and no MLX-Audio newer than 0.6.12 exists (PyPI, 2026-12-19).

## Decisions

**The worker decodes its own batches; site-packages stays untouched.** `BatchedTranscriber` in `cohere_transcribe.py` mirrors `generate` of mlx-audio 0.6.12 without word timestamps. It cuts the audio at the same points, encodes 8 pieces as one padded batch, and decodes all 8 rows in step until every row has ended. A row that ended keeps decoding and its extra tokens are dropped, which keeps the loop simple. The code calls upstream internals (`_frontend`, `encode`, `decode`, `make_cache`, `prompt_tokens`). `requirements.txt` pins them, and the integration test compares the two paths on the real model, so a new pin that changes them fails there.

**The CPU never waits for a token.** The loop queues step n+1 on the GPU before it asks whether every row ended at step n. This alone took the 243 s memo from 4.41 s to 4.11 s and the FLEURS short clips from a real-time factor of 0.0195 to 0.0175, with the same text.

**Batch size 8.** Measured on 2026-12-19 on the 13-minute file (25 pieces), warm, median of 3: 12.1 s at batch 1, 10.3 s at 2, 9.6 s at 4, 9.0 s at 8, 9.05 s at 16. The GPU peak was 4.6 GB at batch 1, 5.35 GB at 8 and 6.05 GB at 16. Batch 8 adds 0.75 GB, which a 16 GB Mac can hold.

**The encoder is now the limit.** It takes about 0.31 s per piece and is compute bound: 7.8 s of the 9 s for the 13-minute file. Batching it saves only 6%, because each piece is already 433 frames. Removing the encoder's sync after each of its 48 layers made no measurable difference, so the code keeps upstream's encoder. Encoding the next batch on a second GPU stream while the current one decodes gave 8.72 s against 8.78 s, so it was dropped. Quantized weights speed up only the decoder; their effect on accuracy is a separate decision.

**Text can differ from upstream on a few pieces, and that is accepted.** Audio of one piece runs the same operations as upstream: the 150 short FLEURS clips gave the same 150 texts. With several rows, bf16 rounds differently. Tested with identical encoder output, decoding 8 copies of one piece changed 4 of 45 pieces against decoding it alone, while padding the decoder's memory changed none: the decoder's matrix products take another kernel with 8 rows than with 1. The encoder's padded batch also changes its sums. A changed rounding flips a near tie, and the change can spread through the rest of the piece. Over the owner's recordings joined into 13 and 24 minutes, two pieces changed: one lost five commas and a repeated "domani", the other read "mancano due settimane allo stipendio" for "manca due settimane lo stipendio". Without punctuation, 1 word in about 1,350 and 3 words in about 2,430 changed. The 113 s and 243 s recordings and the FLEURS long clips gave the same text, and the FLEURS word error rate stayed at 1.05%. Exact equality would mean decoding one row at a time, which is the speed we started from.

**Progress is counted in pieces and sent per batch.** After each batch the worker sends `{"id":2,"event":"progress","done":16,"total":45}`, only when the audio has more than one piece, so the worker alone decides when progress exists. The engine passes it to the caller, `AppState` keeps the share done inside `.transcribing(progress:)`, and the note reads "Transcribing… 36%". A 4-minute memo is one batch, so it shows no percentage before its text arrives about 3 s later. The 24-minute file gets 6 updates about 2.5 s apart. This replaces, for transcription, the "No progress fraction" decision of [2026-12-18](2026-12-18__transcribe-2-worker-and-background-flow.md), which was about the model download and still holds for it.

## Measurements

The same files on 2026-12-19, M4 Pro, warm worker through `bench_transcribe.py`, median of 3 runs, before (upstream `generate`) and after:

| Audio | Pieces | Before | After |
|---|---|---|---|
| 23 s recording | 1 | 0.35 s | 0.33 s |
| 113 s recording | 4 | 1.83 s | 1.43 s |
| 243 s voice memo | 8 | 4.45 s | 2.95 s |
| 13 min of recordings joined | 25 | 13.1 s | 8.9 s |
| 24 min of recordings joined | 45 | 23.7 s | 16.5 s |

Long audio is about 1.5 times faster, not more, because the encoder now takes most of the time. Other agents and another app used the GPU during part of the day: a first baseline of the 13-minute file read 15.7 s. The numbers above come from two runs back to back with no other model process alive.

## Left open

Word timings were added later on top of the batched path; see [synced transcript](2026-12-19__synced-transcript.md).

The owner's terminal tool, `italian-transcriber`, got its own batched engine the same day. A side-by-side run on 2026-12-19 (M4 Pro, warm model, bf16, median of 3, under CPU load from other work, so single-digit gains are noise) found it about 20% faster on long audio: 24 minutes in 14.8 s against 18.6 s. About half came from its code and half from MLX 0.33. Two of its techniques, tried one at a time on this worker, look worth porting together for about 5 to 7%: forcing the encoder's evaluation every 16 layers instead of after each, and dropping finished rows from the KV cache. Neither has passed the FLEURS comparison yet. Length sorting, a pre-sized cache and a decode batch of 12 gave nothing. A smaller encoder batch (2) saves 0.25 to 0.5 GB with no speed change. MLX 0.33 sped up the other engine by 12 to 16% on audio over 10 minutes but showed no clear gain here, and it needs macOS 15, so the pin stays. The 8-bit weights were slower on long audio there too (+11% on 24 minutes), which confirms bf16.

The terminal tool was later replaced by the open-source `fonia` CLI, which ships the same batched engine with the 8-bit weights and MLX 0.33 as defaults; the measurements above still describe it.
