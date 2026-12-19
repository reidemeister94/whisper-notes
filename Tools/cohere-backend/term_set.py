"""Italian sentences with English technical terms the model misspells, spoken by macOS.

uv run python term_set.py [--cache DIR]

Builds once and prints the folder that eval_accuracy.py --set takes: each sentence of
term_sentences.tsv spoken by Alice at her own pace and faster, as 16 kHz mono WAV with the
written sentence beside it in a .txt file, and terms.txt with every term. The sentences were
kept because the model wrote their term wrong on 2026-12-19 (see the vocabulary boosting
chronicle). A third column, when present, is what the voice reads instead of the sentence,
because it spells "js" and "JSON" letter by letter in Italian. Voices change with macOS
versions, so results compare only on one machine. Changing a rule here needs a new SET_NAME.
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
from pathlib import Path

from eval_dataset import CACHE

SET_NAME = "terms-it-v1"
SENTENCES = Path(__file__).with_name("term_sentences.tsv")
VOICES = {"alice": ["-v", "Alice"], "fast": ["-v", "Alice", "-r", "240"]}


def read_sentences(path: Path = SENTENCES) -> list[tuple[str, str, str]]:
    """(term, written sentence, spoken sentence) per line."""
    rows = []
    for line in path.read_text().splitlines():
        term, written, *spoken = line.split("\t")
        rows.append((term, written, spoken[0] if spoken else written))
    return rows


def build(folder: Path, rows: list[tuple[str, str, str]]) -> None:
    folder.mkdir(parents=True)
    for index, (_, written, spoken) in enumerate(rows, 1):
        for voice, options in VOICES.items():
            name = f"{index:03d}-{voice}"
            command = ["say", *options, "--file-format=WAVE", "--data-format=LEI16@16000"]
            subprocess.run([*command, "-o", str(folder / f"{name}.wav"), spoken], check=True)
            (folder / f"{name}.txt").write_text(written + "\n")
    terms = dict.fromkeys(term for term, _, _ in rows)
    (folder / "terms.txt").write_text("".join(f"{term}\n" for term in terms))


def prepare(cache: Path = CACHE) -> Path:
    folder = cache / SET_NAME
    if not (folder / "terms.txt").is_file():
        partial = cache / f"{SET_NAME}.partial"
        shutil.rmtree(partial, ignore_errors=True)
        build(partial, read_sentences())
        partial.rename(folder)  # A set that failed half way is never taken for a complete one.
    return folder


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--cache", type=Path, default=CACHE, help="Test set cache.")
    print(prepare(parser.parse_args(argv).cache))
    return 0


if __name__ == "__main__":
    sys.exit(main())
