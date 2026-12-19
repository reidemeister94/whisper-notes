"""The batched path's own logic, without MLX: piece boundaries, row ends, order and progress."""

import random
import sys
import types
from types import SimpleNamespace

import pytest

import cohere_transcribe as backend

RATE = 16000


def mean_square(samples: list[float], starts: list[int]) -> list[float]:
    window = backend.QUIET_WINDOW
    return [sum(x * x for x in samples[i : i + window]) / window for i in starts]


def upstream_bounds(samples: list[float], rate: int) -> list[tuple[int, int]]:
    """Model.generate's loop in mlx-audio 0.6.12, with Python numbers for MLX arrays."""
    chunk_size, search_size, window = 35 * rate, 5 * rate, 1600
    bounds, position = [], 0
    while position < len(samples):
        end = min(position + chunk_size, len(samples))
        if end < len(samples):
            start = end - search_size
            candidates = range(start, end - window, window)
            end = min(candidates, key=lambda i: mean_square(samples, [i])[0])
        bounds.append((position, end))
        position = end
    return bounds


def test_audio_up_to_35_seconds_is_one_piece() -> None:
    def no_search(starts: list[int]) -> list[float]:
        raise AssertionError("a single piece needs no quiet point")

    assert backend.chunk_bounds(35 * RATE, RATE, no_search) == [(0, 35 * RATE)]
    assert backend.chunk_bounds(1, RATE, no_search) == [(0, 1)]
    assert backend.chunk_bounds(0, RATE, no_search) == []


def test_a_piece_ends_at_the_first_quietest_window_of_its_last_5_seconds() -> None:
    searched: list[list[int]] = []

    def levels(starts: list[int]) -> list[float]:
        searched.append(starts)
        return [0.5, 0.2, 0.9, 0.2] + [1.0] * (len(starts) - 4)

    bounds = backend.chunk_bounds(60 * RATE, RATE, levels)
    assert searched[0] == list(range(30 * RATE, 35 * RATE - 1600, 1600))
    assert bounds == [(0, 30 * RATE + 1600), (30 * RATE + 1600, 60 * RATE)]


@pytest.mark.parametrize("seed", range(5))
def test_boundaries_match_upstream_on_random_audio(seed: int) -> None:
    rng = random.Random(seed)
    rate = 1000  # 35 s pieces and 1600-sample windows still give three candidates.
    samples = [rng.uniform(-1, 1) * rng.choice((0.01, 1.0)) for _ in range(rng.randint(1, 400_000))]
    ours = backend.chunk_bounds(len(samples), rate, lambda starts: mean_square(samples, starts))
    assert ours == upstream_bounds(samples, rate)
    assert ours[0][0] == 0 and ours[-1][1] == len(samples)
    assert all(a[1] == b[0] for a, b in zip(ours, ours[1:], strict=False))


def test_batches_keep_order_and_the_last_may_be_short() -> None:
    assert backend.batches([1, 2, 3, 4, 5], 2) == [[1, 2], [3, 4], [5]]
    assert backend.batches([], 8) == []


def test_each_row_stops_at_its_first_end_token() -> None:
    end = 3
    rows = [[5, 6, 3, 9, 3], [3, 7, 7, 7, 7], [8, 8, 8, 8, 8]]
    # A row keeps decoding after it ended; a row that never ends used the whole budget.
    assert backend.until_end(rows, end) == [[5, 6], [], [8, 8, 8, 8, 8]]


class OrderedPieces(backend.BatchedTranscriber):
    """The real orchestration with the MLX steps replaced: each piece's text is its start."""

    def __init__(self) -> None:
        config = SimpleNamespace(decoder_config={"max_position_embeddings": 100})
        model = SimpleNamespace(
            sample_rate=1000, config=config, prompt_tokens=lambda language, mode: [1, 2, 3]
        )
        super().__init__(model)
        self.batch_sizes: list[int] = []
        self.budgets: list[int] = []
        self.boosters: list[object] = []

    def energies(self, waveform: list[int]):  # type: ignore[override]
        return lambda starts: [1.0] * len(starts)

    def booster(self, phrases: list[str]):  # type: ignore[override]
        return ("booster", tuple(phrases))

    def transcribe_pieces(
        self, pieces: list, prompt: list[int], budget: int, timestamps: bool = False,
        booster=None,
    ) -> tuple[list[str], list]:  # fmt: skip
        self.batch_sizes.append(len(pieces))
        self.budgets.append(budget)
        self.boosters.append(booster)
        rows = (
            [backend.AlignmentRow("ctc", "boundary", len(p), p) for p in pieces]
            if timestamps
            else []
        )
        return [str(piece[0]) for piece in pieces], rows

    def align(self, rows, offsets, texts, language):  # type: ignore[override]
        # One word per piece, timed at the piece's start in the recording.
        assert [row.samples[0] for row in rows] == [int(text) for text in texts]
        return [(text, offset, offset + 1.0) for text, offset in zip(texts, offsets, strict=True)]

    @staticmethod
    def join(texts: list[str], language: str) -> str:
        return " ".join(texts)


@pytest.fixture
def audio_of(monkeypatch: pytest.MonkeyPatch):
    def install(samples: list[int]) -> None:
        utils = types.SimpleNamespace(load_audio=lambda path, sr: samples)
        monkeypatch.setitem(sys.modules, "mlx_audio.stt.utils", utils)

    return install


def test_texts_keep_the_order_of_the_pieces_across_batches(
    audio_of, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(backend, "BATCH_SIZE", 4)
    audio_of(list(range(300_000)))  # 300 s at 1 kHz: ten pieces of 30 s.
    transcriber = OrderedPieces()
    progress: list[tuple[int, int]] = []
    result = transcriber.transcribe(
        "a.wav", language="it", transcript_mode="clean", max_tokens=512,
        on_progress=lambda done, total: progress.append((done, total)),
    )  # fmt: skip
    starts = [a for a, _ in backend.chunk_bounds(300_000, 1000, lambda s: [1.0] * len(s))]
    assert result.text == " ".join(map(str, starts))
    assert result.words is None
    assert transcriber.batch_sizes == [4, 4, 2]
    assert progress == [(4, 10), (8, 10), (10, 10)]
    # The budget leaves room for the prompt within the decoder's positions.
    assert transcriber.budgets == [97, 97, 97]
    assert transcriber.boosters == [None, None, None]


def test_one_booster_serves_every_batch_of_a_request(
    audio_of, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(backend, "BATCH_SIZE", 4)
    audio_of(list(range(300_000)))
    transcriber = OrderedPieces()
    transcriber.transcribe(
        "a.wav", language="it", transcript_mode="clean", max_tokens=512,
        on_progress=lambda done, total: None, boost=["AWS", "pull request"],
    )  # fmt: skip
    assert transcriber.boosters == [("booster", ("AWS", "pull request"))] * 3


def test_a_single_piece_sends_no_progress_and_empty_audio_no_text(audio_of) -> None:
    progress: list[tuple[int, int]] = []

    def run() -> str:
        return OrderedPieces().transcribe(
            "a.wav", language="it", transcript_mode="clean", max_tokens=50,
            on_progress=lambda done, total: progress.append((done, total)),
        ).text  # fmt: skip

    audio_of([7] * 20_000)
    assert run() == "7"
    audio_of([])
    assert run() == ""
    assert progress == []


def test_timestamps_time_each_batch_at_its_place_in_the_recording(
    audio_of, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(backend, "BATCH_SIZE", 4)
    audio_of(list(range(300_000)))
    transcriber = OrderedPieces()
    result = transcriber.transcribe(
        "a.wav", language="it", transcript_mode="clean", max_tokens=512,
        on_progress=lambda done, total: None, timestamps=True,
    )  # fmt: skip
    starts = [a for a, _ in backend.chunk_bounds(300_000, 1000, lambda s: [1.0] * len(s))]
    assert result.text == " ".join(map(str, starts))
    assert result.words == [(str(a), a / 1000, a / 1000 + 1.0) for a in starts]


def test_timestamps_on_empty_audio_give_no_words(audio_of) -> None:
    audio_of([])
    result = OrderedPieces().transcribe(
        "a.wav", language="it", transcript_mode="clean", max_tokens=50,
        on_progress=lambda done, total: None, timestamps=True,
    )  # fmt: skip
    assert result.text == "" and result.words == []
