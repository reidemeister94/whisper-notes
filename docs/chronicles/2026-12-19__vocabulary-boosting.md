---
type: decision
description: Why the worker can boost vocabulary phrases while decoding but the app does not use it yet, what the partial measurements showed, and what the gate still needs.
status: active
archived: false
work_status: partial
---

# Vocabulary boosting

## The request

The owner speaks Italian with English technical terms and product names. The app's vocabulary ("heard" -> "written", such as "AVS" -> "AWS") is applied only as find-and-replace after the model, so it fixes only the mistakes the user has already seen and typed in. Cohere Transcribe 2 takes no prompt or word list, and a test showed it ignores its context slot. NVIDIA's TurboBias (arXiv 2508.07014) reports a better path for this model family with greedy decoding: a prefix tree of the phrases' tokens, and a bonus on the logits of tokens that follow the tree. The work was an experiment with a strict gate: ship only if FLEURS stays within 0.05 points of WER with an unrelated boost list, a targeted set gains clearly in term recall and WER, and long recordings slow down by less than 5%.

## Where it stopped

The session was closed before the gate was measured. The worker has the feature as an opt-in request field and the evaluation has the tooling for the targeted set, but the app does not send the field, so nothing changes for the user. FLEURS with boost, the targeted set's own run and the speed cost were never measured. The numbers below come from the development runs that chose the design; they are partial and are not the gate.

## Decisions

**Boost only the tokens that continue a phrase.** The first version boosted every token in the tree, as TurboBias does, phrase starts included, and added a capitalized form of each phrase. With 90 phrases almost every capital letter was the start of some phrase ("C" of "CloudWatch", "P" of "PyTorch"), so on unclear speech the model began to write words in Title Case and then drifted into English-looking words: on the garbled Eddy voice the word error rate went from 41.8% to 52.6% at a bonus of 3, and to 119% at 6, where some pieces ran on in loops. The paper's own advice for greedy decoding points the same way: it gives tokens outside the tree almost the same score as first tokens, which removes any advantage of a first token. So the first token of a phrase gets nothing: the model must start "▁P" on its own, and the bonus then makes it finish "Pydantic" rather than "Pidantic". This gave up some recall on clean speech (77 instead of 80 of 90 terms at the chosen weight) for no damage on unclear speech.

**A bonus of 6 logits.** On the development set, continuation-only boosting at 2, 3, 4, 6 and 8 recovered 73, 75, 75, 77 and 77 of 90 terms for Alice, and Eddy's word error rate stayed between 41.06% and 41.96%; 6 is the smallest weight at the plateau. It was chosen before any FLEURS run, so it may still have to come down.

**The tree runs on the GPU, one state per batch row.** The decoder queues step n+1 before the CPU knows token n, which saved about 7% on a 4-minute memo. A tree walked in Python would need each token on the CPU before the next step. Instead the tree is flattened into two tables, the bonus and the next state for each tree state and each token that occurs in a phrase, with one extra column for every other token. Each step gathers the bonus row of every batch row's state and adds it to that row's logits, takes the argmax, and looks up the next state, all as MLX operations. A token that breaks a phrase but starts another moves into that one; any other token goes back to the root. A request without phrases runs the same MLX operations in the same order as before, which is why the default path should stay identical; this was checked by reading the code, not with the FLEURS comparison the gate asks for.

**Each phrase is tokenized the way the model writes it.** SentencePiece marks a word start, so a phrase encoded alone reads as it does mid-sentence ("▁A W S"). After an apostrophe the model writes the word without that mark ("l'AWS" is "▁l ' A W S"), so each phrase also enters the tree led by the apostrophe token, which keeps the bare "A" from starting a phrase inside any word. Each phrase is taken as typed and with a capital first letter, for a sentence start.

**The targeted set is built from the model's own mistakes.** The macOS Italian voices read 90 sentences with one technical term each. The Eloquence voices (Eddy, Reed, Sandy) mangle most sentences, Eddy and Reed even give the same audio, so the set uses Alice, the one natural voice installed, at her own pace and at 240 words a minute. A first list of 90 sentences was the development set used to choose the design. A second, fresh list of 90 sentences with the same terms was transcribed without boost, and the 27 sentences where either speed got the term wrong became `terms-it-v1`: for example "Pidantic", "OOT" for OAuth, "IRA" for Jira, "Azzurri" for Azure, "mibliware". Alice reads "js" and "JSON" letter by letter in Italian ("i lunga esse"), so for Next.js, Node.js and JSON the voice reads a phonetic spelling while the reference keeps the written term. Only the sentence list and the generator are in the repo; the audio is built into the evaluation cache.

**The MLX cache is emptied after every batch.** Only the path with timestamps did it; without timestamps, 24 minutes left about 7 GB in MLX's cache. The plain path now empties it too. Its effect on peak memory and time has not been measured.

## Measurements so far (partial)

Development set: 90 sentences, Alice and Eddy, boosted with all 90 terms, scored on normalized words, run in one process on an M4 Pro on 2026-12-19.

| Boosting | Alice terms right | Alice WER | Eddy terms right | Eddy WER |
|---|---|---|---|---|
| none | 71 of 90 | 3.80% | 49 of 90 | 41.76% |
| every token, bonus 3 | 80 | 2.40% | 54 | 52.55% |
| every token, bonus 6 | 82 | 2.60% | 57 | 119.28% |
| continuations only, bonus 3 | 75 | 3.10% | 52 | 41.66% |
| continuations only, bonus 6 | 77 | 2.80% | 57 | 41.06% |
| continuations 6, first tokens 1 | 81 | 2.20% | 56 | 43.56% |

With continuations only at 6, Alice changed eight texts: seven terms became right (OAuth, Next.js, Pydantic, PyTorch, Ruff, Node.js, EventBridge) and one unrelated word changed ("Upper Mac" became "ApperMec"). Eddy's garbled speech showed the false insertions to expect: "Gravon" became "Grafana", "Lab" became "Lambda", "jinx" became "Jenkins", "PostRut" became "PostgreSQL". Each needs the model to have written the phrase's first token already.

| Gate | Result |
|---|---|
| FLEURS WER with 30 unrelated terms boosted, within +0.05 points of 1.05% | not measured |
| Changed FLEURS utterances | not measured |
| Default path identical to today | by reading the code only; no FLEURS comparison |
| Targeted set `terms-it-v1`: term recall and WER with and without boost | not measured with the evaluation; by construction each of its 27 sentences has the term wrong at one speed or both without boost |
| Speed cost on the 113 s and 243 s recordings, under 5% | not measured |
| Peak memory before and after emptying the cache on the plain path | not measured |

## What the gate still needs

Run, under the GPU lock and on an idle machine, from `Tools/cohere-backend`:

```bash
SET=$(uv run python term_set.py)
uv run python eval_accuracy.py --set "$SET" --json runs/terms.json
uv run python eval_accuracy.py --set "$SET" --boost "$SET/terms.txt" --json runs/terms-boost.json
uv run python eval_accuracy.py --json runs/fleurs.json
uv run python eval_accuracy.py --boost "$SET/terms.txt" --json runs/fleurs-boost.json
uv run python eval_accuracy.py --compare baselines/fleurs-it-v1-clean.json runs/fleurs.json
uv run python eval_accuracy.py --compare runs/fleurs.json runs/fleurs-boost.json
```

The first FLEURS comparison should list no changed utterance (the default path), the second lists every false insertion. The set's `terms.txt` has 27 terms; the gate asks for about 30 unrelated to FLEURS. Then time the 113 s and 243 s recordings with and without boost, alternating, median of 3, and read the peak memory of a 24-minute transcription with and without the cache change. If it passes, the app's full pass of a note sends the vocabulary's written side as `boost`, the live preview does not, find-and-replace stays as the backstop, and Settings says the words also guide the transcriber.
