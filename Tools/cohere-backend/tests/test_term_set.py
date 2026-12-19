"""The term test set's generator without the speech synthesizer."""

import subprocess
from pathlib import Path

import pytest

import term_set


def test_the_sentence_list_is_well_formed() -> None:
    rows = term_set.read_sentences()
    assert len(rows) >= 20
    for term, written, spoken in rows:
        assert term in written and spoken
    assert len({term for term, _, _ in rows}) == len(rows)


def test_build_writes_each_voice_with_the_written_reference(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    spoken: list[str] = []

    def say(command: list[str], check: bool) -> None:
        Path(command[command.index("-o") + 1]).write_bytes(b"RIFF")
        spoken.append(command[-1])

    monkeypatch.setattr(subprocess, "run", say)
    rows = [("JSON", "Il file JSON.", "Il file geison."), ("AWS", "Su AWS.", "Su AWS.")]
    term_set.build(tmp_path / "set", rows)
    names = sorted(p.name for p in (tmp_path / "set").iterdir())
    assert names == [
        "001-alice.txt", "001-alice.wav", "001-fast.txt", "001-fast.wav",
        "002-alice.txt", "002-alice.wav", "002-fast.txt", "002-fast.wav", "terms.txt",
    ]  # fmt: skip
    assert (tmp_path / "set/001-fast.txt").read_text() == "Il file JSON.\n"
    assert spoken == ["Il file geison.", "Il file geison.", "Su AWS.", "Su AWS."]
    assert (tmp_path / "set/terms.txt").read_text() == "JSON\nAWS\n"
