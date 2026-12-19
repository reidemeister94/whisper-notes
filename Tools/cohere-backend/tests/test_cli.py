"""Argument handling, stdout isolation and model resolution, without MLX."""

import json
import subprocess
import sys
import types
from pathlib import Path

import pytest

import cohere_transcribe as backend

SCRIPT = Path(backend.__file__)


def run_script(*args: str, stdin: str = "") -> subprocess.CompletedProcess[str]:
    # The tooling venv has no MLX-Audio, so every model load fails with the setup hint.
    return subprocess.run(
        [sys.executable, str(SCRIPT), *args],
        input=stdin,
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )


@pytest.mark.parametrize("args", [[], ["a.wav", "--serve"]])
def test_needs_exactly_one_of_audio_or_serve(args: list[str]) -> None:
    result = run_script(*args)
    assert result.returncode == 2
    assert "give an audio file or --serve" in result.stderr


def test_one_shot_missing_file_exits_1(tmp_path: Path) -> None:
    result = run_script(str(tmp_path / "gone.wav"))
    assert result.returncode == 1
    assert result.stdout == ""
    assert f"Audio file not found: {tmp_path / 'gone.wav'}" in result.stderr


def test_one_shot_without_mlx_audio_shows_the_setup_hint(tmp_path: Path) -> None:
    audio = tmp_path / "a.wav"
    audio.write_bytes(b"RIFF")
    result = run_script(str(audio))
    assert result.returncode == 1
    assert backend.SETUP_HINT in result.stderr


def test_one_shot_prints_only_the_text(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    audio = tmp_path / "a.wav"
    audio.write_bytes(b"RIFF")
    seen: dict[str, object] = {}

    class Model:
        def transcribe(
            self, path: str, *, on_progress: object, **kwargs: object
        ) -> backend.Transcript:
            seen.update(kwargs, path=path)
            return backend.Transcript(" testo \n")

    def loader(model_id: str, on_download: object) -> Model:
        seen["model_id"] = model_id
        return Model()

    monkeypatch.setattr(backend, "load_model", loader)
    monkeypatch.setattr(backend, "claim_stdout", lambda: sys.stdout)
    argv = [str(audio), "--language", "de", "--verbatim", "--model", "org/x"]
    assert backend.main(argv) == 0
    assert capsys.readouterr().out == "testo\n"
    assert seen == {
        "path": str(audio),
        "language": "de",
        "transcript_mode": "verbatim",
        "max_tokens": 512,
        "timestamps": False,
        "boost": [],
        "model_id": "org/x",
    }


def test_worker_answers_on_stdout_and_exits_on_eof() -> None:
    requests = '{"id": 1, "op": "load"}\n{"id": 2, "op": "load"}\n'
    result = run_script("--serve", stdin=requests)
    assert result.returncode == 0
    responses = [json.loads(line) for line in result.stdout.splitlines()]
    assert responses == [
        {"id": 1, "ok": False, "error": backend.SETUP_HINT},
        {"id": 2, "ok": False, "error": backend.SETUP_HINT},
    ]


def test_claim_stdout_sends_library_prints_to_stderr() -> None:
    code = (
        "import os, cohere_transcribe as c\n"
        "out = c.claim_stdout()\n"
        "print('library noise', flush=True)\n"
        "os.write(1, b'C noise\\n')\n"
        "out.write('protocol\\n'); out.flush()\n"
    )
    result = subprocess.run(
        [sys.executable, "-c", code],
        cwd=SCRIPT.parent,
        capture_output=True,
        text=True,
        timeout=30,
        check=True,
    )
    assert result.stdout == "protocol\n"
    assert "library noise" in result.stderr
    assert "C noise" in result.stderr


class NotCached(Exception):
    pass


def fake_libraries(monkeypatch: pytest.MonkeyPatch, cached: bool) -> list[tuple]:
    calls: list[tuple] = []

    def snapshot_download(repo_id: str, **kwargs: object) -> str:
        calls.append(("snapshot_download", repo_id, kwargs))
        if not cached:
            raise NotCached
        return "/cache/snapshot"

    def load(source: str) -> str:
        calls.append(("load", source))
        return "model"

    modules = {
        "huggingface_hub": types.SimpleNamespace(snapshot_download=snapshot_download),
        "huggingface_hub.errors": types.SimpleNamespace(LocalEntryNotFoundError=NotCached),
        "mlx_audio.stt": types.SimpleNamespace(load=load),
        "mlx_audio.utils": types.SimpleNamespace(DEFAULT_ALLOW_PATTERNS=["*.json"]),
    }
    for name, module in modules.items():
        monkeypatch.setitem(sys.modules, name, module)
    return calls


def test_cached_model_loads_from_disk_without_network(monkeypatch: pytest.MonkeyPatch) -> None:
    calls = fake_libraries(monkeypatch, cached=True)
    downloads: list[bool] = []
    assert backend.load_model("org/m", lambda: downloads.append(True)).model == "model"
    assert calls == [
        (
            "snapshot_download",
            "org/m",
            {"allow_patterns": ["*.json"], "local_files_only": True},
        ),
        ("load", "/cache/snapshot"),
    ]
    assert downloads == []


def test_missing_model_announces_the_download_then_lets_mlx_audio_fetch_it(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    calls = fake_libraries(monkeypatch, cached=False)
    downloads: list[bool] = []
    assert backend.load_model("org/m", lambda: downloads.append(True)).model == "model"
    assert calls[-1] == ("load", "org/m")
    assert downloads == [True]
