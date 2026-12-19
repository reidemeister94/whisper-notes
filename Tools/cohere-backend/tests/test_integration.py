"""The real script on the real model. Opt in by naming the backend venv Python:

WHISPER_NOTES_COHERE_PYTHON=/path/to/venv/bin/python uv run pytest tests/test_integration.py
"""

import json
import os
import subprocess
import wave
from pathlib import Path

import pytest

import bench_transcribe as bench
from scoring import word_error_rate

PYTHON = os.environ.get("WHISPER_NOTES_COHERE_PYTHON")
pytestmark = pytest.mark.skipif(not PYTHON, reason="set WHISPER_NOTES_COHERE_PYTHON to opt in")


@pytest.fixture(scope="module")
def fixtures(tmp_path_factory: pytest.TempPathFactory) -> dict[str, Path]:
    folder = tmp_path_factory.mktemp("fixtures")
    silence = folder / "silence_30s.wav"
    bench.write_wav(silence, [0] * bench.RATE * 30)
    return {path.stem: path for path in [*bench.make_fixtures(folder), silence]}


def test_one_shot_transcribes_italian_speech(fixtures: dict[str, Path]) -> None:
    result = subprocess.run(
        [str(PYTHON), str(bench.SCRIPT), str(fixtures["speech_short"]), "--language", "it"],
        capture_output=True,
        text=True,
        timeout=300,
        check=True,
    )
    wer = bench.word_error_rate(bench.SHORT_TEXT, result.stdout)
    assert wer is not None and wer <= 0.1, result.stdout


NO_SPEECH = ["noise_loud_60s", "noise_quiet_30s", "silence_30s"]


def test_worker_serves_speech_noise_and_errors_then_exits_on_eof(
    fixtures: dict[str, Path],
) -> None:
    requests = [
        {"id": 1, "op": "load"},
        {"id": 2, "op": "transcribe", "audio": str(fixtures["speech_long"]), "language": "it"},
        {"id": 3, "op": "transcribe", "audio": "/missing.wav"},
        {"id": 4, "op": "transcribe", "audio": str(fixtures["speech_short"]), "verbatim": True},
        *(
            {"id": 5 + i, "op": "transcribe", "audio": str(fixtures[name])}
            for i, name in enumerate(NO_SPEECH)
        ),
    ]
    result = subprocess.run(
        [str(PYTHON), str(bench.SCRIPT), "--serve"],
        input="".join(json.dumps(r) + "\n" for r in requests),
        capture_output=True,
        text=True,
        timeout=600,
        check=True,
    )
    lines = [json.loads(line) for line in result.stdout.splitlines()]
    # The 52 s speech and the 60 s noise are two pieces each: a progress event precedes each answer.
    assert [line for line in lines if "event" in line] == [
        {"id": 2, "event": "progress", "done": 2, "total": 2},
        {"id": 5, "event": "progress", "done": 2, "total": 2},
    ]
    load, speech, missing, verbatim, *no_speech = [line for line in lines if "ok" in line]
    assert load["ok"] is True
    long_wer = bench.word_error_rate(bench.LONG_TEXT, speech["text"])
    assert long_wer is not None and long_wer <= 0.1, speech["text"]
    # Without VAD, the model itself must give no text for room tone or silence.
    texts = {name: reply["text"] for name, reply in zip(NO_SPEECH, no_speech, strict=True)}
    print("NO_SPEECH", texts)
    assert texts == dict.fromkeys(NO_SPEECH, "")
    assert missing["ok"] is False
    assert verbatim["ok"] is True and verbatim["text"]


BATCHED_AND_UPSTREAM = """
import json, sys
import cohere_transcribe as backend
backend.BATCH_SIZE = 2  # Several batches, the last one short.
transcriber = backend.load_model(backend.DEFAULT_MODEL_ID, lambda: None)
for path in sys.argv[1:]:
    progress = []
    batched = transcriber.transcribe(
        path, language="it", transcript_mode="clean", max_tokens=backend.MAX_TOKENS,
        on_progress=lambda done, total: progress.append([done, total]),
    ).text
    timed = transcriber.transcribe(
        path, language="it", transcript_mode="clean", max_tokens=backend.MAX_TOKENS,
        on_progress=lambda done, total: None, timestamps=True,
    )
    upstream = transcriber.model.generate(
        path, language="it", transcript_mode="clean", max_tokens=backend.MAX_TOKENS,
        word_timestamps=True,
    )
    print(json.dumps({
        "batched": batched, "upstream": upstream.text, "progress": progress,
        "timed_text": timed.text, "words": backend.word_entries(timed.words),
        "upstream_words": [
            {"w": w["word"], "s": w["start"], "e": w["end"]}
            for segment in upstream.segments for w in segment["words"]
        ],
    }))
"""


def test_batched_decoding_matches_upstream_text(fixtures: dict[str, Path], tmp_path: Path) -> None:
    # Five copies of the long fixture make several 35 s pieces, cut at different points.
    speech = tmp_path / "speech_x5.wav"
    with wave.open(str(fixtures["speech_long"])) as audio:
        frames = audio.readframes(audio.getnframes())
    with wave.open(str(speech), "wb") as audio:
        audio.setnchannels(1)
        audio.setsampwidth(2)
        audio.setframerate(bench.RATE)
        audio.writeframes(frames * 5)
    paths = [speech, fixtures["speech_short"], fixtures["noise_loud_60s"]]
    result = subprocess.run(
        [str(PYTHON), "-c", BATCHED_AND_UPSTREAM, *map(str, paths)],
        cwd=bench.SCRIPT.parent,
        env={**os.environ, "PYTHONDONTWRITEBYTECODE": "1"},
        capture_output=True,
        text=True,
        timeout=600,
        check=True,
    )
    long, short, noise = map(json.loads, result.stdout.splitlines())
    # One piece decodes alone, exactly as upstream does.
    assert short["batched"] == short["upstream"]
    assert noise["batched"] == noise["upstream"]
    # Rows decoded together round bf16 differently from one row, which can flip a near tie
    # (on 2026-12-19, punctuation or a repeated word in 1 to 3 pieces of 25 to 45). A bug in
    # the order or ends of rows would change far more than this.
    assert (word_error_rate(long["upstream"], long["batched"]) or 0) <= 0.01
    total = long["progress"][-1][1]
    assert total > 2
    assert long["progress"] == [[min(done, total), total] for done in range(2, total + 2, 2)]
    assert short["progress"] == [] and noise["batched"].strip() == ""
    # Timestamps change no text; their words are the text's words, in order and in time.
    for result in (long, short, noise):
        assert result["timed_text"] == result["batched"]
        assert [w["w"] for w in result["words"]] == result["batched"].split()
        assert all(w["s"] < w["e"] for w in result["words"])
        assert all(
            a["s"] <= b["s"] for a, b in zip(result["words"], result["words"][1:], strict=False)
        )
    # One piece is aligned exactly as upstream aligns it.
    assert [(w["w"], w["s"], w["e"]) for w in short["words"]] == [
        (w["w"], round(w["s"], 3), round(w["e"], 3)) for w in short["upstream_words"]
    ]
