"""The real script on the real model. Opt in by naming the backend venv Python:

WHISPER_NOTES_COHERE_PYTHON=/path/to/venv/bin/python uv run pytest tests/test_integration.py
"""

import json
import os
import subprocess
from pathlib import Path

import pytest

import bench_transcribe as bench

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
    load, speech, missing, verbatim, *no_speech = map(json.loads, result.stdout.splitlines())
    assert load["ok"] is True
    long_wer = bench.word_error_rate(bench.LONG_TEXT, speech["text"])
    assert long_wer is not None and long_wer <= 0.1, speech["text"]
    # Without VAD, the model itself must give no text for room tone or silence.
    texts = {name: reply["text"] for name, reply in zip(NO_SPEECH, no_speech, strict=True)}
    print("NO_SPEECH", texts)
    assert texts == dict.fromkeys(NO_SPEECH, "")
    assert missing["ok"] is False
    assert verbatim["ok"] is True and verbatim["text"]
