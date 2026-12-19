"""The --serve request loop, driven with a fake model: no MLX needed."""

import io
import json
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path

import pytest

import cohere_transcribe as backend


@dataclass
class FakeModel:
    text: str = " ciao mondo "
    words: list[tuple[str, float, float]] = field(default_factory=list)
    error: Exception | None = None
    progress: list[tuple[int, int]] = field(default_factory=list)
    calls: list[tuple[str, dict[str, object]]] = field(default_factory=list)

    def transcribe(
        self, audio: str, *, on_progress: backend.Progress, timestamps: bool, **kwargs: object
    ) -> backend.Transcript:
        self.calls.append((audio, kwargs))
        for done, total in self.progress:
            on_progress(done, total)
        if self.error:
            raise self.error
        return backend.Transcript(self.text, self.words if timestamps else None)


@dataclass
class FakeLoader:
    model: FakeModel = field(default_factory=FakeModel)
    error: Exception | None = None
    downloads: bool = False
    loaded: list[str] = field(default_factory=list)

    def __call__(self, model_id: str, on_download: Callable[[], None]) -> FakeModel:
        self.loaded.append(model_id)
        if self.downloads:
            on_download()
        if self.error:
            raise self.error
        return self.model


@pytest.fixture
def audio(tmp_path: Path) -> Path:
    path = tmp_path / "note.wav"
    path.write_bytes(b"RIFF")
    return path


def run(lines: list[object], loader: FakeLoader, model_id: str = "test/model") -> list[dict]:
    raw = [line if isinstance(line, str) else json.dumps(line) for line in lines]
    out = io.StringIO()
    assert backend.serve(io.StringIO("\n".join(raw) + "\n"), out, model_id, loader) == 0
    return [json.loads(line) for line in out.getvalue().splitlines()]


def test_load_answers_ok_and_loads_the_model_once() -> None:
    loader = FakeLoader()
    responses = run([{"id": 1, "op": "load"}, {"id": 2, "op": "load"}], loader, "org/m")
    assert [r["id"] for r in responses] == [1, 2]
    assert all(r["ok"] is True and isinstance(r["seconds"], float) for r in responses)
    assert loader.loaded == ["org/m"]


def test_transcribe_loads_lazily_and_returns_stripped_text(audio: Path) -> None:
    loader = FakeLoader()
    request = {"id": 7, "op": "transcribe", "audio": str(audio), "language": "fr"}
    [response] = run([request], loader)
    assert response["id"] == 7
    assert response["ok"] is True
    assert response["text"] == "ciao mondo"
    assert isinstance(response["seconds"], float)
    assert loader.model.calls == [
        (str(audio), {"language": "fr", "transcript_mode": "clean", "max_tokens": 512, "boost": []})
    ]


def test_boost_phrases_reach_the_model(audio: Path) -> None:
    loader = FakeLoader()
    request = {"id": 1, "op": "transcribe", "audio": str(audio), "boost": ["AWS", "Kubernetes"]}
    [response] = run([request], loader)
    assert response["ok"] is True
    assert loader.model.calls[0][1]["boost"] == ["AWS", "Kubernetes"]


def test_transcribe_defaults_to_italian_and_verbatim_switches_mode(audio: Path) -> None:
    loader = FakeLoader()
    run(
        [
            {"id": 1, "op": "transcribe", "audio": str(audio)},
            {"id": 2, "op": "transcribe", "audio": str(audio), "verbatim": True},
        ],
        loader,
    )
    modes = [(kw["language"], kw["transcript_mode"]) for _, kw in loader.model.calls]
    assert modes == [("it", "clean"), ("it", "verbatim")]


def test_missing_audio_is_an_error_and_does_not_load_the_model(tmp_path: Path) -> None:
    loader = FakeLoader()
    missing = tmp_path / "gone.wav"
    [response] = run([{"id": 3, "op": "transcribe", "audio": str(missing)}], loader)
    assert response == {"id": 3, "ok": False, "error": f"Audio file not found: {missing}"}
    assert loader.loaded == []


@pytest.mark.parametrize(
    ("request_line", "error"),
    [
        ("not json", "Invalid JSON request"),
        ("[1, 2]", "Request must be a JSON object"),
        ({"id": 4, "op": "dance"}, "Unknown op: 'dance'"),
        ({"id": 4, "op": "transcribe"}, "Field 'audio' must be a string"),
        ({"id": 4, "op": "transcribe", "audio": "/a.wav", "language": 3}, "Field 'language'"),
        ({"id": 4, "op": "transcribe", "audio": "/a.wav", "verbatim": "yes"}, "Field 'verbatim'"),
        ({"id": 4, "op": "transcribe", "audio": "/a.wav", "timestamps": 1}, "Field 'timestamps'"),
        ({"id": 4, "op": "transcribe", "audio": "/a.wav", "boost": "AWS"}, "Field 'boost'"),
        ({"id": 4, "op": "transcribe", "audio": "/a.wav", "boost": ["AWS", 3]}, "Field 'boost'"),
    ],
)
def test_bad_requests_get_an_error_and_the_worker_keeps_serving(
    request_line: object, error: str, audio: Path
) -> None:
    loader = FakeLoader()
    bad, good = run([request_line, {"id": 9, "op": "transcribe", "audio": str(audio)}], loader)
    assert bad["ok"] is False
    assert bad["id"] == (4 if isinstance(request_line, dict) else None)
    assert bad["error"].startswith(error)
    assert good == {"id": 9, "ok": True, "text": "ciao mondo", "seconds": good["seconds"]}


def test_model_failure_is_reported_and_the_next_request_still_works(audio: Path) -> None:
    loader = FakeLoader(model=FakeModel(error=ValueError("Unsupported language: xx")))
    first, second = run(
        [
            {"id": 1, "op": "transcribe", "audio": str(audio), "language": "xx"},
            {"id": 2, "op": "load"},
        ],
        loader,
    )
    assert first == {"id": 1, "ok": False, "error": "Unsupported language: xx"}
    assert second["ok"] is True


def test_load_failure_is_retried_on_the_next_request() -> None:
    loader = FakeLoader(error=OSError("disk on fire"))
    first, second = run([{"id": 1, "op": "load"}, {"id": 2, "op": "load"}], loader)
    assert first == {"id": 1, "ok": False, "error": "disk on fire"}
    assert second["ok"] is False
    assert len(loader.loaded) == 2


def test_missing_mlx_audio_points_to_the_setup_command() -> None:
    loader = FakeLoader(error=ModuleNotFoundError("No module named 'mlx_audio'"))
    [response] = run([{"id": 1, "op": "load"}], loader)
    assert response["error"] == backend.SETUP_HINT


def test_error_without_message_uses_the_exception_name() -> None:
    [response] = run([{"id": 1, "op": "load"}], FakeLoader(error=MemoryError()))
    assert response["error"] == "MemoryError"


def test_error_message_is_trimmed() -> None:
    error = RuntimeError("\n=====\n  ffmpeg not found!\n")
    [response] = run([{"id": 1, "op": "load"}], FakeLoader(error=error))
    assert response["error"] == "=====\n  ffmpeg not found!"


def test_download_event_comes_before_the_response() -> None:
    event, response = run([{"id": "a", "op": "load"}], FakeLoader(downloads=True))
    assert event == {"id": "a", "event": "downloading"}
    assert response["id"] == "a"
    assert response["ok"] is True


def test_progress_events_come_before_the_response(audio: Path) -> None:
    loader = FakeLoader(model=FakeModel(progress=[(8, 12), (12, 12)]))
    *events, response = run([{"id": 5, "op": "transcribe", "audio": str(audio)}], loader)
    assert events == [
        {"id": 5, "event": "progress", "done": 8, "total": 12},
        {"id": 5, "event": "progress", "done": 12, "total": 12},
    ]
    assert response["ok"] is True


def test_blank_lines_are_ignored() -> None:
    assert run(["", "   ", {"id": 1, "op": "load"}], FakeLoader())[0]["id"] == 1


def test_timestamps_add_compact_words_as_plain_json_numbers(audio: Path) -> None:
    class Float64(float):
        """Stands for numpy.float64, which the aligner returns among plain floats."""

    words = [("ciao", Float64(0.12), 0.5), ("mondo,", 0.5, Float64(1.23456))]
    loader = FakeLoader(model=FakeModel(words=words))
    request = {"id": 1, "op": "transcribe", "audio": str(audio)}
    plain, timed = run([request, {**request, "id": 2, "timestamps": True}], loader)
    assert "words" not in plain
    assert timed["text"] == "ciao mondo"
    assert timed["words"] == [
        {"w": "ciao", "s": 0.12, "e": 0.5},
        {"w": "mondo,", "s": 0.5, "e": 1.235},
    ]
    assert all(type(value) is float for word in timed["words"] for value in (word["s"], word["e"]))


def test_timestamps_on_silence_give_an_empty_word_list(audio: Path) -> None:
    loader = FakeLoader(model=FakeModel(text=""))
    request = {"id": 1, "op": "transcribe", "audio": str(audio), "timestamps": True}
    [response] = run([request], loader)
    assert response["text"] == "" and response["words"] == []
