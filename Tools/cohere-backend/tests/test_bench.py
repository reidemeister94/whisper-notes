"""Pure helpers of the benchmark: no model, no subprocess."""

import math
import wave
from pathlib import Path

import pytest

import bench_transcribe as bench


def test_noise_fixture_is_mono_16k_at_the_requested_level(tmp_path: Path) -> None:
    path = tmp_path / "noise.wav"
    bench.write_pink_noise(path, seconds=2.0, dbfs=-30.0)
    with wave.open(str(path)) as audio:
        assert (audio.getnchannels(), audio.getframerate(), audio.getsampwidth()) == (1, 16000, 2)
        assert audio.getnframes() == 32000
        frames = audio.readframes(audio.getnframes())
    samples = memoryview(frames).cast("h")
    rms = math.sqrt(sum(s * s for s in samples) / len(samples)) / 32768
    assert 20 * math.log10(rms) == pytest.approx(-30.0, abs=0.5)
    assert bench.audio_seconds(path) == 2.0
