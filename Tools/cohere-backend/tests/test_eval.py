"""The accuracy evaluation without model or network: test set, scores and comparison."""

import io
import json
import random
import struct
import tarfile
import wave
from array import array
from pathlib import Path
from typing import Any

import pytest

import eval_accuracy as ev
import eval_dataset as ds


def make_rows(count: int, seed: int = 0) -> list[ds.Row]:
    rng = random.Random(seed)
    rows = []
    for sentence in range(count):
        for take in range(rng.randint(1, 3)):
            gender = "MALE" if rng.random() < 0.1 else "FEMALE"
            seconds = rng.uniform(5, 25)
            rows.append(ds.Row(str(sentence), f"{sentence}-{take}.wav", f"frase {sentence}",
                               int(seconds * ds.RATE), gender))  # fmt: skip
    return rows


def test_selection_ignores_row_order_and_takes_one_recording_per_sentence() -> None:
    rows = make_rows(346)
    short, clips = ds.select(rows)
    shuffled = rows[:]
    random.Random(1).shuffle(shuffled)
    assert ds.select(shuffled) == (short, clips)
    chosen = [r.sentence_id for r in short] + [r.sentence_id for c in clips for r in c]
    assert len(short) == ds.SHORT_COUNT and len(chosen) == len(set(chosen))


def test_selection_prefers_a_male_voice() -> None:
    rows = [ds.Row("1", f"{i}.wav", "frase", ds.RATE, "FEMALE") for i in range(5)]
    rows.insert(2, ds.Row("1", "m.wav", "frase", ds.RATE, "MALE"))
    short, _ = ds.select(rows + make_rows(300, seed=4)[5:])
    assert next(r for r in short + [rows[2]] if r.sentence_id == "1").file == "m.wav"


def test_long_clips_reach_their_length_with_the_fewest_parts() -> None:
    _, clips = ds.select(make_rows(346))
    for minutes, parts in zip(ds.LONG_MINUTES, clips, strict=True):
        lengths = [r.seconds + ds.GAP_SECONDS for r in parts]
        assert sum(lengths) >= minutes * 60 > sum(lengths[:-1])


def test_parse_tsv_reads_the_fleurs_columns() -> None:
    line = (
        "1987\t32.wav\tL'incidente è avvenuto.\tl'incidente è avvenuto\tl ' i |\t170880\tFEMALE\n"
    )
    assert ds.parse_tsv(line) == [
        ds.Row("1987", "32.wav", "L'incidente è avvenuto.", 170880, "FEMALE")
    ]


def float_wav(samples: list[float], rate: int = ds.RATE) -> bytes:
    data = array("f", samples).tobytes()
    fmt = struct.pack("<HHIIHH", 3, 1, rate, rate * 4, 4, 32)
    body = b"WAVE" + b"fmt " + struct.pack("<I", len(fmt)) + fmt
    body += b"data" + struct.pack("<I", len(data)) + data
    return b"RIFF" + struct.pack("<I", len(body)) + body


def test_float_wav_becomes_16_bit_pcm() -> None:
    frames = ds.pcm16(float_wav([0.0, 0.5, -1.0, 2.0]))
    assert list(array("h", frames)) == [0, 16384, -32767, 32767]


def test_other_wav_formats_are_refused() -> None:
    with pytest.raises(ValueError, match="16 kHz mono"):
        ds.pcm16(float_wav([0.0], rate=48000))


def fake_fleurs(rows: list[ds.Row]) -> dict[str, bytes]:
    tsv = "".join(f"{r.sentence_id}\t{r.file}\t{r.text}\tx\tx\t{r.samples}\t{r.gender}\n"
                  for r in rows)  # fmt: skip
    archive = io.BytesIO()
    with tarfile.open(fileobj=archive, mode="w:gz") as tar:
        for r in rows:
            wav = float_wav([0.1] * r.samples)
            info = tarfile.TarInfo(f"test/{r.file}")
            info.size = len(wav)
            tar.addfile(info, io.BytesIO(wav))
    return {"test.tsv": tsv.encode(), "audio/test.tar.gz": archive.getvalue()}


def test_prepare_builds_the_set_once(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    rows = [ds.Row(str(i), f"{i}.wav", f"Frase {i}.", 2 * ds.RATE, "FEMALE") for i in range(9)]
    files = fake_fleurs(rows)
    monkeypatch.setattr(ds, "download", lambda name: io.BytesIO(files.pop(name)))
    monkeypatch.setattr(ds, "SHORT_COUNT", 3)
    monkeypatch.setattr(ds, "LONG_MINUTES", (0.05, 0.1))
    folder, manifest = ds.prepare(tmp_path)
    short = [u for u in manifest["utterances"] if u["group"] == "short"]
    long = [u for u in manifest["utterances"] if u["group"] == "long"]
    assert len(short) == 3 and [len(u["parts"]) for u in long] == [2, 3]
    assert long[1]["seconds"] == pytest.approx(3 * 2 + 2 * ds.GAP_SECONDS)
    with wave.open(str(folder / long[1]["audio"])) as audio:
        assert (audio.getnchannels(), audio.getframerate(), audio.getsampwidth()) == (1, 16000, 2)
    assert long[1]["reference"].count("Frase") == 3
    assert ds.prepare(tmp_path) == (folder, manifest)  # No download the second time.


def result(uid: str, group: str, reference: str, text: str, seconds: float = 10.0) -> dict:
    utterance = {"id": uid, "group": group, "reference": reference, "seconds": seconds}
    return utterance | {"text": text, "worker_seconds": seconds / 20} | ev.score(utterance, text)


def test_summary_pools_edits_over_words_per_group() -> None:
    results = [
        result("short/a", "short", "il gatto dorme", "il cane dorme"),
        result("short/b", "short", "uno due tre quattro cinque sei sette", "1 2 3 4 5 6 7"),
        result("long/c", "long", "la casa è grande", "la casa e grande", seconds=100.0),
    ]
    summary = ev.summarize(results)
    assert summary["short"]["wer"] == pytest.approx(2 / 10)  # "uno" stays a word.
    assert summary["long"]["wer"] == pytest.approx(1 / 4)
    assert summary["all"]["wer"] == pytest.approx(3 / 14)
    assert summary["all"]["rtf"] == pytest.approx(0.05)
    assert summary["long"]["cer"] == pytest.approx(1 / len("la casa è grande"))


def report(results: list[dict[str, Any]], model: str | None = None) -> dict[str, Any]:
    worker = {"load_seconds": 1.0, "peak_bytes": 4.4e9}
    return {"model": model, "verbatim": False, "extra": {}, "script": "s.py", "date": "d",
            "worker": worker, "summary": ev.summarize(results), "utterances": results}  # fmt: skip


def test_compare_lists_changed_utterances_worse_first_on_common_ones() -> None:
    a = report([
        result("short/a", "short", "il gatto dorme", "il gatto dorme"),
        result("short/b", "short", "la casa è grande", "la cosa e grande"),
        result("short/c", "short", "oggi piove", "oggi piove."),
        result("short/d", "short", "solo qui", "solo qui"),
    ])  # fmt: skip
    b = report([
        result("short/a", "short", "il gatto dorme", "il cane dorme"),
        result("short/b", "short", "la casa è grande", "la casa è grande"),
        result("short/c", "short", "oggi piove", "Oggi piove!"),
    ], model="8bit")  # fmt: skip
    text = ev.compare(a, b)
    assert "2 of 3 utterances changed" in text
    assert text.index("short/a") < text.index("short/b")
    assert "short/c" not in text
    assert "gatto -> cane" in text and "model 8bit" in text and "peak 4.40 GB" in text
    assert "1 utterances are in one file only" in text
    assert "-11.11" in text  # From 2 to 1 word errors in the 9 words both files hold.


def test_word_changes_names_the_differing_words() -> None:
    assert ev.word_changes("il gatto dorme qui", "il cane dorme") == "gatto -> cane | qui -> _"


def test_extra_fields_must_be_a_json_object() -> None:
    assert ev.build_parser().parse_args(["--extra", '{"context": "Kubernetes"}']).extra == {
        "context": "Kubernetes"
    }
    with pytest.raises(SystemExit):
        ev.build_parser().parse_args(["--extra", json.dumps(["no"])])


def test_a_folder_set_takes_each_wav_with_a_reference_and_the_terms(tmp_path: Path) -> None:
    for name in ("b", "a", "lonely"):
        ds.write_wav(tmp_path / f"{name}.wav", bytes(2 * ds.RATE))
    (tmp_path / "a.txt").write_text("Uso Kubernetes.\n")
    (tmp_path / "b.txt").write_text("Apri una pull request.")
    (tmp_path / "terms.txt").write_text("Kubernetes\n\n pull request \n")
    manifest = ev.folder_set(tmp_path)
    assert [u["id"] for u in manifest["utterances"]] == ["a", "b"]
    assert manifest["utterances"][0] | {"seconds": 1.0} == {
        "id": "a", "group": "short", "audio": "a.wav", "seconds": 1.0,
        "reference": "Uso Kubernetes.",
    }  # fmt: skip
    assert manifest["terms"] == ["Kubernetes", "pull request"]


def test_term_recall_counts_each_use_and_the_extra_ones() -> None:
    terms = ["Kubernetes", "pull request", "AWS"]
    reference = "Su Kubernetes apri una pull request, poi un'altra pull request."
    text = "Su kubernetes apri una pull-request, poi un'altra pull rekwest. AWS e AWS."
    scores = ev.score({"reference": reference}, text, terms)
    assert (scores["term_refs"], scores["term_hits"], scores["term_extra"]) == (3, 2, 2)
    rows = [{"group": "short", "seconds": 1.0, "worker_seconds": 0.1} | scores]
    assert ev.summarize(rows)["all"]["term_recall"] == pytest.approx(2 / 3)


def test_without_terms_the_recall_is_empty() -> None:
    summary = ev.summarize([result("short/a", "short", "il gatto", "il gatto")])
    assert summary["all"]["term_recall"] is None and summary["all"]["term_extra"] == 0


def test_a_boost_file_becomes_the_boost_field(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    (tmp_path / "boost.txt").write_text("AWS\n\nKubernetes\n")
    seen = {}

    def fake_run(args):
        seen["extra"] = args.extra
        raise SystemExit(0)

    monkeypatch.setattr(ev, "run", fake_run)
    with pytest.raises(SystemExit):
        ev.main(["--boost", str(tmp_path / "boost.txt"), "--extra", '{"x": 1}',
                 "--json", str(tmp_path / "r.json")])  # fmt: skip
    assert seen["extra"] == {"x": 1, "boost": ["AWS", "Kubernetes"]}
