"""Bundled Cohere Transcribe backend for WhisperNotes, on MLX for Apple Silicon.

WhisperNotes runs: python cohere_transcribe.py <audio> --language <code>
and reads the transcription from stdout. Errors go to stderr with exit code 1.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

DEFAULT_MODEL_ID = "CohereLabs/cohere-transcribe-03-2026"
SAMPLE_RATE = 16000
# Languages written without spaces between sentences, as in MLX-Audio's own chunk join.
NO_SPACE_LANGUAGES = {"ja", "zh"}


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Transcribe audio with Cohere Transcribe on MLX."
    )
    parser.add_argument("audio", type=Path, help="Audio file to transcribe.")
    parser.add_argument("--language", default="it", help="Language code. Default: it")
    parser.add_argument(
        "--model", default=DEFAULT_MODEL_ID, help="Hugging Face model id."
    )
    parser.add_argument(
        "--max-new-tokens", type=int, default=256, help="Tokens per audio chunk."
    )
    return parser


def transcribe(audio: Path, *, language: str, model_id: str, max_new_tokens: int) -> str:
    """Transcribe only the speech that Silero finds, so silence and noise never become text.

    MLX-Audio 0.6.9 fails with generate(vad=True) on Cohere: its Silero adapter calls
    astype(np.float32) on an MLX array. The same adapter works on a NumPy array, so the
    speech runs are found here and transcribed in one batch.
    """
    import numpy as np
    from mlx_audio.stt import load
    from mlx_audio.stt.models.cohere_asr.vad import SileroMlxBackend, segment_audio
    from mlx_audio.stt.utils import load_audio

    waveform = np.array(load_audio(str(audio), sr=SAMPLE_RATE))
    runs = segment_audio(waveform, SileroMlxBackend(), merge_gap_s=1.0, max_chunk_s=30.0)
    if not runs:
        return ""  # No speech: skip loading the 4 GB model.
    chunks = [waveform[run.start_sample : run.end_sample] for run in runs]
    texts = load(model_id).transcribe(
        language=language,
        audio_arrays=chunks,
        sample_rates=[SAMPLE_RATE] * len(chunks),
        punctuation=True,
        max_tokens=max_new_tokens,
    )
    separator = "" if language in NO_SPACE_LANGUAGES else " "
    return separator.join(text.strip() for text in texts if text.strip())


def model_load_hint(model_id: str, exc: Exception) -> str:
    raw = str(exc)
    if any(word in raw.lower() for word in ("gated", "401", "403", "unauthorized")):
        return (
            f"Cannot access {model_id}. Accept the model terms on Hugging Face, "
            "then run: hf auth login"
        )
    return raw


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    if not args.audio.is_file():
        print(f"Audio file not found: {args.audio}", file=sys.stderr)
        return 1
    try:
        text = transcribe(
            args.audio,
            language=args.language,
            model_id=args.model,
            max_new_tokens=args.max_new_tokens,
        )
    except ImportError:
        print(
            "MLX-Audio is missing. Run the setup command shown in Settings.",
            file=sys.stderr,
        )
        return 1
    except Exception as exc:
        print(model_load_hint(args.model, exc), file=sys.stderr)
        return 1
    print(text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
