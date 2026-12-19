"""Bundled Cohere Transcribe 2 backend for WhisperNotes, on MLX for Apple Silicon.

One-shot: python cohere_transcribe.py <audio> --language it [--verbatim] [--model ID]
prints the text on stdout; errors go to stderr with exit code 1.

Worker: python cohere_transcribe.py --serve keeps the model loaded and speaks JSON Lines,
one request per stdin line and one response per stdout line. It exits on stdin EOF.
The protocol is described in README.md.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
import traceback
from collections.abc import Callable, Iterable
from concurrent.futures import Future, ThreadPoolExecutor
from dataclasses import dataclass
from functools import partial
from pathlib import Path
from typing import Any, Protocol, TextIO

DEFAULT_MODEL_ID = "CohereLabs/cohere-transcribe-2.0"
# The model decodes 35 s pieces; fast Italian speech used up to 177 tokens per piece in
# clean mode, and verbatim text needs more.
MAX_TOKENS = 512
SETUP_HINT = "MLX-Audio is missing. Run the setup command shown in Settings."
# Upstream's cuts: 35 s pieces, each ending at the quietest 0.1 s window of its last 5 s.
CHUNK_SECONDS = 35
SEARCH_SECONDS = 5
QUIET_WINDOW = 1600
BATCH_SIZE = 8
# Logit bonus for a token that continues a boosted phrase.
BOOST_WEIGHT = 6.0

Progress = Callable[[int, int], None]


@dataclass
class Transcript:
    text: str
    # (word, start s, end s) in audio order; None when timestamps were not asked for.
    words: list[tuple[str, float, float]] | None = None


@dataclass
class AlignmentRow:
    """One piece as the word aligner reads it: head logits, spectrogram frames, samples."""

    ctc: Any
    boundary: Any
    frames: int
    samples: Any


class SpeechModel(Protocol):
    def transcribe(
        self, audio: str, *, language: str, transcript_mode: str, max_tokens: int,
        on_progress: Progress, timestamps: bool, boost: list[str],
    ) -> Transcript: ...  # fmt: skip


Loader = Callable[[str, Callable[[], None]], SpeechModel]


class RequestError(ValueError):
    """A request the worker cannot run; the worker answers it and keeps serving."""


def load_model(model_id: str, on_download: Callable[[], None]) -> SpeechModel:
    """Load the model from the Hugging Face cache, downloading it only when missing.

    A cached model is opened with no network call at all: with a black-holed network the
    online check waited 75 s before it fell back to the cache. huggingface_hub returns only
    complete snapshots here, so an interrupted download is resumed online.
    """
    from huggingface_hub import snapshot_download
    from huggingface_hub.errors import LocalEntryNotFoundError
    from mlx_audio.stt import load
    from mlx_audio.utils import DEFAULT_ALLOW_PATTERNS

    try:
        # The same file patterns MLX-Audio downloads, or the snapshot looks incomplete.
        source = snapshot_download(
            model_id, allow_patterns=DEFAULT_ALLOW_PATTERNS, local_files_only=True
        )
    except LocalEntryNotFoundError:
        on_download()
        source = model_id
    return BatchedTranscriber(load(source))


def transcribe(
    model: SpeechModel,
    audio: Path,
    *,
    language: str,
    verbatim: bool,
    on_progress: Progress = lambda done, total: None,
    timestamps: bool = False,
    boost: list[str] | None = None,
) -> Transcript:
    result = model.transcribe(
        str(audio),
        language=language,
        transcript_mode="verbatim" if verbatim else "clean",
        max_tokens=MAX_TOKENS,
        on_progress=on_progress,
        timestamps=timestamps,
        boost=boost or [],
    )
    return Transcript(result.text.strip(), result.words)


def word_entries(words: list[tuple[str, float, float]]) -> list[dict[str, Any]]:
    """The protocol's compact form, in plain floats: the aligner mixes in numpy floats."""
    return [{"w": w, "s": round(float(s), 3), "e": round(float(e), 3)} for w, s, e in words]


def chunk_bounds(
    length: int, rate: int, energies: Callable[[list[int]], list[float]]
) -> list[tuple[int, int]]:
    """The (start, end) samples of each piece, cut where upstream cuts them.

    `energies` gives the mean square of the QUIET_WINDOW samples at each start.
    """
    bounds, position = [], 0
    while position < length:
        end = min(position + CHUNK_SECONDS * rate, length)
        if end < length:
            candidates = list(range(end - SEARCH_SECONDS * rate, end - QUIET_WINDOW, QUIET_WINDOW))
            levels = energies(candidates)
            end = candidates[min(range(len(levels)), key=levels.__getitem__)]
        bounds.append((position, end))
        position = end
    return bounds


def batches[T](items: list[T], size: int) -> list[list[T]]:
    return [items[i : i + size] for i in range(0, len(items), size)]


def until_end(rows: list[list[int]], end: int) -> list[list[int]]:
    """Each row's tokens before its first end token; a row decoded on after it finished."""
    return [row[: row.index(end)] if end in row else row for row in rows]


@dataclass
class BoostTrie:
    """The boosted phrases' tokens as a prefix tree, flattened into two tables by state.

    State 0 is the root. Column c of a row stands for the token columns[c], and the last
    column of `next` for any other token. bonus[s][c] is what decoding adds to that token's
    logit in state s, next[s][c] the state after it: deeper in a phrase, the start of a
    phrase, or the root.
    """

    columns: list[int]
    bonus: list[list[float]]
    next: list[list[int]]

    def advance(self, states: list[int], tokens: list[int]) -> list[int]:
        """Each row's state after its token; the GPU does the same with array lookups."""
        index = {token: c for c, token in enumerate(self.columns)}
        other = len(self.columns)
        return [self.next[s][index.get(t, other)] for s, t in zip(states, tokens, strict=True)]


def build_trie(phrases: list[list[int]], weight: float) -> BoostTrie:
    """The trie of token sequences, with `weight` on every token that continues a phrase.

    A phrase's first token gets nothing: boosting first tokens, which are often one capital
    letter, turned garbled speech into Title Case words. The model starts the phrase on its
    own and the bonus completes it.
    """
    children: list[dict[int, int]] = [{}]
    for tokens in phrases:
        node = 0
        for token in tokens:
            if token not in children[node]:
                children[node][token] = len(children)
                children.append({})
            node = children[node][token]
    root = children[0]
    columns = sorted({token for node in children for token in node})
    bonus = [[0.0] * len(columns)]
    for node in children[1:]:
        bonus.append([weight if token in node else 0.0 for token in columns])
    next_states = [
        [node.get(token, root.get(token, 0)) for token in columns] + [0] for node in children
    ]
    return BoostTrie(columns, bonus, next_states)


def boost_sequences(tokenizer: Any, phrases: list[str]) -> list[list[int]]:
    """Each phrase's tokens as the model writes it after a space, and after an apostrophe
    ("l'API") led by the apostrophe token, as written and with a capital first letter.

    The tokenizer marks a word start, so a phrase alone encodes as it reads mid-sentence.
    """

    def encode(text: str) -> list[int]:
        return tokenizer.encode(text, add_special_tokens=False).ids

    apostrophe, lead = tokenizer.token_to_id("'"), encode("'")
    sequences: list[list[int]] = []
    for phrase in dict.fromkeys(p.strip() for p in phrases if p.strip()):
        for form in dict.fromkeys((phrase, phrase[0].upper() + phrase[1:])):
            sequences.append(encode(form))
            attached = encode("'" + form)
            if len(attached) > len(lead) and attached[: len(lead)] == lead:
                sequences.append([apostrophe, *attached[len(lead) :]])
    return sequences


class Booster:
    """A BoostTrie on the GPU with one state per batch row, so no step waits for the CPU."""

    def __init__(self, trie: BoostTrie, vocab_size: int) -> None:
        import mlx.core as mx

        self.width = len(trie.columns) + 1
        column_of = [self.width - 1] * vocab_size
        for column, token in enumerate(trie.columns):
            column_of[token] = column
        self.columns = mx.array(trie.columns, dtype=mx.int32)
        self.bonus = mx.array(trie.bonus, dtype=mx.float32)
        self.next = mx.array(trie.next, dtype=mx.int32).reshape(-1)
        self.column_of = mx.array(column_of, dtype=mx.int32)

    def start(self, rows: int) -> Any:
        import mlx.core as mx

        return mx.zeros((rows,), dtype=mx.int32)

    def bias(self, logits: Any, states: Any) -> Any:
        import mlx.core as mx

        logits = logits.astype(mx.float32)
        columns = mx.broadcast_to(self.columns, (logits.shape[0], self.columns.size))
        boosted = mx.take_along_axis(logits, columns, axis=-1) + self.bonus[states]
        return mx.put_along_axis(logits, columns, boosted, axis=-1)

    def advance(self, states: Any, tokens: Any) -> Any:
        return self.next[states * self.width + self.column_of[tokens]]


class BatchedTranscriber:
    """Cohere Transcribe 2 with several pieces of one recording decoded together.

    It mirrors Model.generate of mlx-audio 0.6.12 (stt/models/cohere_asr_v2), the version
    requirements.txt pins: same pieces, prompt, token budget, joining and word aligner.
    Upstream decodes one piece at a time and reads every token back to the CPU; a batch-1
    step is bound by memory bandwidth, so BATCH_SIZE rows cost little more than one.
    """

    def __init__(self, model: Any) -> None:
        self.model = model
        self._aligner: Any = None

    def transcribe(
        self, audio: str, *, language: str, transcript_mode: str, max_tokens: int,
        on_progress: Progress, timestamps: bool = False, boost: list[str] | None = None,
    ) -> Transcript:  # fmt: skip
        from mlx_audio.stt.utils import load_audio

        model = self.model
        waveform = load_audio(audio, sr=model.sample_rate)
        if len(waveform) == 0:
            return Transcript("", [] if timestamps else None)
        prompt = model.prompt_tokens(language or "auto", transcript_mode)
        positions = model.config.decoder_config.get("max_position_embeddings", 4096)
        budget = min(max_tokens, positions - len(prompt))
        bounds = chunk_bounds(len(waveform), model.sample_rate, self.energies(waveform))
        booster = self.booster(boost) if boost else None
        texts: list[str] = []
        aligned: list[Future[list[tuple[str, float, float]]]] = []
        # The aligner runs on the CPU, so each batch is aligned while the GPU does the next.
        with ThreadPoolExecutor(1) as aligner:
            for batch in batches(bounds, BATCH_SIZE):
                pieces = [waveform[a:b] for a, b in batch]
                batch_texts, rows = self.transcribe_pieces(
                    pieces, prompt, budget, timestamps, booster
                )
                texts += batch_texts
                if timestamps:
                    offsets = [a / model.sample_rate for a, _ in batch]
                    aligned.append(aligner.submit(self.align, rows, offsets, batch_texts, language))
                if len(bounds) > 1:
                    on_progress(len(texts), len(bounds))
            words = [word for batch in aligned for word in batch.result()] if timestamps else None
        return Transcript(self.join(texts, language), words)

    def booster(self, phrases: list[str]) -> Booster | None:
        sequences = boost_sequences(self.model._tokenizer, phrases)
        if not sequences:
            return None
        trie = build_trie(sequences, BOOST_WEIGHT)
        return Booster(trie, self.model.config.vocab_size)

    @staticmethod
    def energies(waveform: Any) -> Callable[[list[int]], list[float]]:
        import mlx.core as mx

        def levels(starts: list[int]) -> list[float]:
            # Upstream's expression, one window at a time, so the values match it bit for bit.
            means = [mx.mean(waveform[i : i + QUIET_WINDOW] ** 2) for i in starts]
            mx.eval(means)
            return [float(mean.item()) for mean in means]

        return levels

    def transcribe_pieces(
        self, pieces: list[Any], prompt: list[int], budget: int, timestamps: bool = False,
        booster: Booster | None = None,
    ) -> tuple[list[str], list[AlignmentRow]]:  # fmt: skip
        """Each piece's text and, with timestamps, what the aligner needs of it.

        Capturing the two encoder layers the heads read changes nothing in the encoder's
        output, so the text is the same with and without timestamps.
        """
        model = self.model
        features, lengths = model._frontend(pieces)
        dtype = model.model["encoder"].subsampler.layers[0].weight.dtype
        features = features.astype(dtype)
        encoded, valid, states = model.encode(features, lengths, timestamps=timestamps)
        memory = model.model["decoder"].proj(encoded)
        rows = self.decode(memory, valid, prompt, budget, booster)
        texts = [model._tokenizer.decode(row, skip_special_tokens=True).strip() for row in rows]
        rows = []
        if timestamps:
            import numpy as np

            # MLX work stays on this thread; the aligner's thread gets numpy arrays only.
            for row, length in enumerate(lengths.tolist()):
                row_states = {layer: state[row : row + 1] for layer, state in states.items()}
                ctc, boundary = model._alignment_logits(row_states, features[row : row + 1], length)
                rows.append(AlignmentRow(ctc, boundary, length, np.asarray(pieces[row])))
        self.release_cache()
        return texts, rows

    @staticmethod
    def release_cache() -> None:
        """Empties MLX's buffer cache after a batch. It otherwise kept about 7 GB after 24
        minutes without timestamps, and the heads' 26 MB buffers a piece (1.9 GB more on 13
        minutes) with them."""
        import mlx.core as mx

        mx.clear_cache()

    def align(
        self, rows: list[AlignmentRow], offsets: list[float], texts: list[str], language: str
    ) -> list[tuple[str, float, float]]:
        """Times the words of one batch of pieces, as upstream times all pieces of a recording.

        One batch at a time bounds the logits held in memory to BATCH_SIZE pieces (about
        210 MB); upstream does the same per piece above 4 GB. Words the aligner cannot place
        are left out.
        """
        from mlx_audio.stt.models.cohere_asr_v2.alignment import (
            QUIET_EDGE_MIN_DURATION,
            _detect_quiet_spans,
            _frame_rms,
        )

        rate = self.model.sample_rate
        chunks = []
        for row, offset, text in zip(rows, offsets, texts, strict=True):
            chunks.append({
                "ctc": row.ctc, "boundary": row.boundary, "length": row.frames, "offset": offset,
                "text": text, "silence_spans": _detect_quiet_spans(row.samples, rate),
                "edge_silence_spans": _detect_quiet_spans(
                    row.samples, rate, min_duration=QUIET_EDGE_MIN_DURATION
                ),
                "frame_rms": _frame_rms(row.samples, rate),
            })  # fmt: skip
        timed, missed, error = self.aligner().align_across(None, language, chunks)
        if missed or error:
            print(f"Word timestamps: {len(missed)} words not placed ({error})", file=sys.stderr)
        return [(word, float(start), float(end)) for word, start, end in timed]

    def aligner(self) -> Any:
        """Upstream's aligner with the checkpoint's settings, built once."""
        if self._aligner is None:
            from mlx_audio.stt.models.cohere_asr_v2.alignment import ReferenceAligner

            model, c = self.model, self.model.config
            if c.word_timestamp_layer is None or c.word_boundary_layer is None:
                raise RequestError("This speech model has no word timestamp heads")
            frontend = model._frontend.config
            self._aligner = ReferenceAligner(
                model._tokenizer,
                window=c.word_boundary_window_frames,
                penalty=c.word_boundary_penalty,
                min_duration=c.word_boundary_min_duration_frames,
                subsampling_factor=c.encoder_config["subsampling_factor"],
                alignment_tokenizer=model._alignment_tokenizer,
                hop_duration=frontend.hop_length / frontend.sample_rate,
            )
        return self._aligner

    def decode(
        self, memory: Any, valid: Any, prompt: list[int], budget: int,
        booster: Booster | None = None,
    ) -> list[list[int]]:  # fmt: skip
        """Greedy decoding of every row in step until all rows have ended.

        The CPU checks the end of step n while the GPU runs step n+1, so it never waits for a
        token; a row that ended keeps decoding and its extra tokens are dropped. A booster
        adds its bonus to the logits from each row's state in the phrase tree.
        """
        import mlx.core as mx

        model, end = self.model, self.model.config.eos_token_id
        cache = model.make_cache()
        ids = mx.array([prompt] * memory.shape[0])
        ended = mx.zeros((memory.shape[0],), dtype=mx.bool_)
        states = booster.start(memory.shape[0]) if booster else None
        steps, previous = [], None
        for _ in range(budget):
            logits = model.decode(ids, memory, valid, cache)[:, -1]
            if booster:
                logits = booster.bias(logits, states)
            token = mx.argmax(logits, axis=-1)
            if booster:
                states = booster.advance(states, token)
            ended = ended | (token == end)
            all_ended = mx.all(ended)
            mx.async_eval(token, all_ended)
            steps.append(token)
            ids = token[:, None]
            if previous is not None and previous.item():
                break
            previous = all_ended
        return until_end(mx.stack(steps, axis=1).tolist(), end)

    @staticmethod
    def join(texts: list[str], language: str) -> str:
        from mlx_audio.stt.models.cohere_asr_v2.alignment import _is_chinese_or_japanese_script

        no_space = language in ("ja", "zh") or (
            language in (None, "auto") and _is_chinese_or_japanese_script("".join(texts))
        )
        return ("" if no_space else " ").join(texts)


def describe(exc: BaseException) -> str:
    if isinstance(exc, ImportError):
        return SETUP_HINT
    return str(exc).strip() or type(exc).__name__


class Worker:
    """Runs requests one at a time and keeps the model loaded between them."""

    def __init__(self, model_id: str, loader: Loader, emit: Callable[[dict], None]) -> None:
        self.model_id = model_id
        self.loader = loader
        self.emit = emit
        self.model: SpeechModel | None = None

    def ensure_model(self, request_id: object) -> SpeechModel:
        if self.model is None:
            announce = partial(self.emit, {"id": request_id, "event": "downloading"})
            self.model = self.loader(self.model_id, announce)
        return self.model

    def run(self, request: dict[str, Any]) -> dict[str, Any]:
        request_id = request.get("id")
        op = request.get("op")
        if op == "load":
            self.ensure_model(request_id)
            return {}
        if op == "transcribe":
            audio = Path(field(request, "audio", str))
            language = field(request, "language", str, "it")
            verbatim = field(request, "verbatim", bool, False)
            timestamps = field(request, "timestamps", bool, False)
            boost = field(request, "boost", list, [])
            if not all(isinstance(phrase, str) for phrase in boost):
                raise RequestError("Field 'boost' must be a list of strings")
            if not audio.is_file():
                raise RequestError(f"Audio file not found: {audio}")
            model = self.ensure_model(request_id)

            def progress(done: int, total: int) -> None:
                self.emit({"id": request_id, "event": "progress", "done": done, "total": total})

            result = transcribe(
                model, audio, language=language, verbatim=verbatim, on_progress=progress,
                timestamps=timestamps, boost=boost,
            )  # fmt: skip
            if result.words is None:
                return {"text": result.text}
            return {"text": result.text, "words": word_entries(result.words)}
        raise RequestError(f"Unknown op: {op!r}")

    def handle(self, line: str) -> dict[str, Any]:
        request: dict[str, Any] = {}
        started = time.perf_counter()
        try:
            request = parse(line)
            result = self.run(request)
        except Exception as exc:  # A bad request or a failed load must not end the worker.
            if not isinstance(exc, RequestError):
                traceback.print_exc(file=sys.stderr)
            return {"id": request.get("id"), "ok": False, "error": describe(exc)}
        seconds = round(time.perf_counter() - started, 3)
        return {"id": request.get("id"), "ok": True, **result, "seconds": seconds}


def field(request: dict[str, Any], name: str, kind: type, default: Any = None) -> Any:
    value = request.get(name, default)
    if not isinstance(value, kind):
        raise RequestError(f"Field {name!r} must be a {'string' if kind is str else kind.__name__}")
    return value


def parse(line: str) -> dict[str, Any]:
    try:
        request = json.loads(line)
    except json.JSONDecodeError as exc:
        raise RequestError(f"Invalid JSON request: {exc}") from exc
    if not isinstance(request, dict):
        raise RequestError("Request must be a JSON object")
    return request


def serve(requests: Iterable[str], out: TextIO, model_id: str, loader: Loader = load_model) -> int:
    def emit(message: dict) -> None:
        out.write(json.dumps(message, ensure_ascii=False) + "\n")
        out.flush()

    worker = Worker(model_id, loader, emit)
    for line in requests:
        if line.strip():
            emit(worker.handle(line))
    return 0


def claim_stdout() -> TextIO:
    """Keep stdout for this script's own output and send every other write to stderr.

    Libraries print to stdout (MLX-Audio prints each piece's text when verbose) and C code
    writes to file descriptor 1 directly; one stray line would corrupt the protocol.
    """
    own = os.fdopen(os.dup(1), "w", encoding="utf-8")
    sys.stdout.flush()
    os.dup2(2, 1)
    return own


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Transcribe audio with Cohere Transcribe on MLX.")
    parser.add_argument("audio", type=Path, nargs="?", help="Audio file to transcribe once.")
    parser.add_argument("--serve", action="store_true", help="Run as a JSON Lines worker.")
    parser.add_argument("--language", default="it", help="Language code. Default: it")
    parser.add_argument("--verbatim", action="store_true", help="Keep fillers and repetitions.")
    parser.add_argument("--model", default=DEFAULT_MODEL_ID, help="Hugging Face model id.")
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    if (args.audio is None) != args.serve:
        parser.error("give an audio file or --serve")
    out = claim_stdout()
    if args.serve:
        return serve(sys.stdin, out, args.model)
    if not args.audio.is_file():
        print(f"Audio file not found: {args.audio}", file=sys.stderr)
        return 1
    try:
        model = load_model(args.model, lambda: None)
        text = transcribe(model, args.audio, language=args.language, verbatim=args.verbatim).text
    except Exception as exc:
        traceback.print_exc(file=sys.stderr)
        print(describe(exc), file=sys.stderr)
        return 1
    out.write(text + "\n")
    out.flush()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
