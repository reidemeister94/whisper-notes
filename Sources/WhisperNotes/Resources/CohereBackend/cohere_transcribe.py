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
from functools import partial
from pathlib import Path
from typing import Any, Protocol, TextIO, cast

DEFAULT_MODEL_ID = "CohereLabs/cohere-transcribe-2.0"
# The model decodes 35 s pieces; fast Italian speech used up to 177 tokens per piece in
# clean mode, and verbatim text needs more.
MAX_TOKENS = 512
SETUP_HINT = "MLX-Audio is missing. Run the setup command shown in Settings."


class Output(Protocol):
    text: str


class SpeechModel(Protocol):
    def generate(self, audio: str, **kwargs: Any) -> Output: ...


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
    return cast(SpeechModel, load(source))  # load() is typed as a generic nn.Module.


def transcribe(model: SpeechModel, audio: Path, *, language: str, verbatim: bool) -> str:
    output = model.generate(
        str(audio),
        language=language,
        transcript_mode="verbatim" if verbatim else "clean",
        max_tokens=MAX_TOKENS,
    )
    return output.text.strip()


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
            if not audio.is_file():
                raise RequestError(f"Audio file not found: {audio}")
            model = self.ensure_model(request_id)
            return {"text": transcribe(model, audio, language=language, verbatim=verbatim)}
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
        text = transcribe(model, args.audio, language=args.language, verbatim=args.verbatim)
    except Exception as exc:
        traceback.print_exc(file=sys.stderr)
        print(describe(exc), file=sys.stderr)
        return 1
    out.write(text + "\n")
    out.flush()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
