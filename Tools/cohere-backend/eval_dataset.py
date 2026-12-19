"""A fixed Italian test set of real speech: a subset of the FLEURS Italian test split.

FLEURS (google/fleurs, CC BY 4.0) has 865 test recordings of 346 Wikipedia sentences, read
by native speakers, with the written sentence as reference. The subset takes one recording
per sentence (a male voice when the sentence has one, as only 38 recordings are male) and
orders sentences by a salted hash of their id, so the choice depends on no row order:

- short: the first 150 sentences, about 37 minutes, one file each;
- long: the next sentences joined with 0.4 s of silence into clips of at least 2, 5 and
  8 minutes, so the model's 35 s pieces split speech in the middle of sentences.

The files come from a pinned dataset revision and are stored as 16 kHz mono 16-bit WAV with
a manifest in the cache folder. Changing a rule here needs a new SET_NAME.
"""

from __future__ import annotations

import csv
import hashlib
import io
import json
import os
import shutil
import struct
import sys
import tarfile
import urllib.request
import wave
from array import array
from collections.abc import Iterable
from dataclasses import dataclass
from pathlib import Path
from typing import Any

SET_NAME = "fleurs-it-v1"
REVISION = "70bb2e84b976b7e960aa89f1c648e09c59f894dd"
SOURCE = f"https://huggingface.co/datasets/google/fleurs/resolve/{REVISION}/data/it_it"
LICENSE = "CC BY 4.0, FLEURS (Conneau et al., 2022), google/fleurs"
RATE = 16000
SHORT_COUNT = 150
LONG_MINUTES = (2, 5, 8)
GAP_SECONDS = 0.4
CACHE = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "whisper-notes-eval"


@dataclass(frozen=True)
class Row:
    sentence_id: str
    file: str
    text: str
    samples: int
    gender: str

    @property
    def seconds(self) -> float:
        return self.samples / RATE


def parse_tsv(text: str) -> list[Row]:
    """FLEURS columns: id, file, raw text, normalized text, characters, samples, gender."""
    reader = csv.reader(io.StringIO(text), delimiter="\t", quoting=csv.QUOTE_NONE)
    return [Row(r[0], r[1], r[2], int(r[5]), r[6]) for r in reader if r]


def rank(key: str) -> str:
    return hashlib.sha256(f"{SET_NAME}:{key}".encode()).hexdigest()


def select(rows: Iterable[Row]) -> tuple[list[Row], list[list[Row]]]:
    """The short utterances and the parts of each long clip, the same for any row order."""
    by_sentence: dict[str, list[Row]] = {}
    for row in rows:
        by_sentence.setdefault(row.sentence_id, []).append(row)
    chosen = [
        min(group, key=lambda r: (r.gender != "MALE", rank(r.file)))
        for _, group in sorted(by_sentence.items(), key=lambda item: rank(item[0]))
    ]
    short, rest = chosen[:SHORT_COUNT], iter(chosen[SHORT_COUNT:])
    clips = []
    for minutes in LONG_MINUTES:
        parts: list[Row] = []
        while sum(r.seconds + GAP_SECONDS for r in parts) < minutes * 60:
            parts.append(next(rest))
        clips.append(parts)
    return short, clips


def pcm16(wav: bytes) -> bytes:
    """The 16-bit samples of a 16 kHz mono WAV in float (FLEURS) or 16-bit PCM."""
    fmt, data, offset = None, None, 12
    while offset + 8 <= len(wav):
        chunk, size = struct.unpack_from("<4sI", wav, offset)
        body = wav[offset + 8 : offset + 8 + size]
        fmt = struct.unpack_from("<HHIIHH", body) if chunk == b"fmt " else fmt
        data = body if chunk == b"data" else data
        offset += 8 + size + size % 2
    if fmt is None or data is None or fmt[1:3] != (1, RATE):
        raise ValueError(f"expected a 16 kHz mono WAV, got format {fmt}")
    if fmt[0] == 1 and fmt[5] == 16:
        return data
    if fmt[0] != 3 or fmt[5] != 32:
        raise ValueError(f"unsupported WAV encoding {fmt}")
    floats = array("f", data[: len(data) // 4 * 4])
    return array("h", (max(-32768, min(32767, round(x * 32767))) for x in floats)).tobytes()


def write_wav(path: Path, frames: bytes) -> None:
    with wave.open(str(path), "wb") as audio:
        audio.setnchannels(1)
        audio.setsampwidth(2)
        audio.setframerate(RATE)
        audio.writeframes(frames)


def download(name: str) -> Any:
    return urllib.request.urlopen(f"{SOURCE}/{name}", timeout=60)


def extract(wanted: set[str]) -> dict[str, bytes]:
    """Stream the test archive (658 MB) once and keep only the wanted recordings."""
    print(f"downloading FLEURS Italian test audio once from {SOURCE}", file=sys.stderr)
    found = {}
    with (
        download("audio/test.tar.gz") as response,
        tarfile.open(fileobj=response, mode="r|gz") as tar,
    ):
        for member in tar:
            name = Path(member.name).name
            if member.isfile() and name in wanted:
                file = tar.extractfile(member)
                assert file  # A regular member always has a file object.
                found[name] = pcm16(file.read())
    if missing := wanted - found.keys():
        raise RuntimeError(f"{len(missing)} recordings missing from the archive")
    return found


def entry(group: str, name: str, parts: list[Row], frames: bytes) -> dict[str, Any]:
    return {
        "id": f"{group}/{name}",
        "group": group,
        "audio": f"{group}/{name}.wav",
        "seconds": round(len(frames) / 2 / RATE, 3),
        "reference": " ".join(r.text for r in parts),
        "parts": [r.file for r in parts],
    }


def build(folder: Path) -> list[dict[str, Any]]:
    with download("test.tsv") as response:
        short, clips = select(parse_tsv(response.read().decode()))
    audio = extract({r.file for r in short} | {r.file for clip in clips for r in clip})
    gap = bytes(2 * round(GAP_SECONDS * RATE))
    utterances = []
    for group, items in (("short", [[r] for r in short]), ("long", clips)):
        (folder / group).mkdir(parents=True)
        for index, parts in enumerate(items, 1):
            name = Path(parts[0].file).stem if group == "short" else f"clip-{index}"
            frames = gap.join(audio[r.file] for r in parts)
            write_wav(folder / group / f"{name}.wav", frames)
            utterances.append(entry(group, name, parts, frames))
    return utterances


def prepare(cache: Path = CACHE) -> tuple[Path, dict[str, Any]]:
    """The set's folder and manifest, downloaded and built on first use."""
    folder = cache / SET_NAME
    if not (folder / "manifest.json").is_file():
        partial = cache / f"{SET_NAME}.partial"
        shutil.rmtree(partial, ignore_errors=True)
        manifest = {"name": SET_NAME, "source": SOURCE, "license": LICENSE}
        manifest["utterances"] = build(partial)
        (partial / "manifest.json").write_text(json.dumps(manifest, indent=1, ensure_ascii=False))
        partial.rename(folder)  # A set that failed half way is never taken for a complete one.
    return folder, json.loads((folder / "manifest.json").read_text())
