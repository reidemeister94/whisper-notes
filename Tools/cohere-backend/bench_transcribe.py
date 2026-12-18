"""Benchmark the bundled transcription backend by driving the real script in both modes.

uv run python bench_transcribe.py --fixtures [AUDIO.wav ...] [--json runs/today.json]

One-shot runs start a new process per transcription, as the app did before the worker.
Worker runs start one --serve process, load the model once and send every file to it.
A WAV with a sibling .txt file is scored against that text (word error rate).
"""

from __future__ import annotations

import argparse
import json
import math
import os
import platform
import random
import re
import statistics
import subprocess
import sys
import tempfile
import time
import wave
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import IO, Any

REPO = Path(__file__).resolve().parents[2]
SCRIPT = REPO / "Sources/WhisperNotes/Resources/CohereBackend/cohere_transcribe.py"
APP_PYTHON = Path.home() / "Library/Application Support/WhisperNotes/CohereBackend/venv/bin/python"
RATE = 16000

SHORT_TEXT = "Domani mattina abbiamo la riunione con il cliente per discutere il nuovo progetto."
LONG_TEXT = (
    "Questa è una nota vocale di prova per misurare la velocità della trascrizione. "
    "Ieri pomeriggio il gruppo ha rivisto il piano di lavoro e ha deciso di rimandare il "
    "rilascio alla settimana prossima, perché mancano ancora alcune verifiche sui dati. "
    "Marco si occupa della documentazione, mentre Giulia controlla le prestazioni del "
    "sistema e prepara un riassunto per la direzione. Il cliente ha chiesto di aggiungere "
    "un riepilogo mensile delle spedizioni, con il dettaglio dei ritardi e dei costi di "
    "trasporto. Serve anche una pagina più semplice per chi usa il telefono in magazzino. "
    "Prima di chiudere la giornata ricordati di inviare il verbale a tutti i partecipanti, "
    "di aggiornare il calendario condiviso e di prenotare la sala grande per giovedì. "
    "Se qualcosa non è chiaro, scrivimi pure un messaggio e ne parliamo domani a pranzo. "
    "Infine, la prossima volta proviamo a iniziare puntuali, così finiamo prima e "
    "abbiamo più tempo per le domande e per le proposte di tutti."
)


def words(text: str) -> list[str]:
    return re.findall(r"\w+", text.lower())


def word_error_rate(reference: str, hypothesis: str) -> float | None:
    """Word-level edit distance divided by the reference length; None without reference."""
    ref, hyp = words(reference), words(hypothesis)
    if not ref:
        return None
    row = list(range(len(hyp) + 1))
    for i, ref_word in enumerate(ref, 1):
        previous, row[0] = row[0], i
        for j, hyp_word in enumerate(hyp, 1):
            previous, row[j] = (
                row[j],
                min(row[j] + 1, row[j - 1] + 1, previous + (ref_word != hyp_word)),
            )
    return row[-1] / len(ref)


def write_wav(path: Path, samples: list[int]) -> None:
    with wave.open(str(path), "wb") as audio:
        audio.setnchannels(1)
        audio.setsampwidth(2)
        audio.setframerate(RATE)
        audio.writeframes(b"".join(s.to_bytes(2, "little", signed=True) for s in samples))


def write_pink_noise(path: Path, *, seconds: float, dbfs: float, seed: int = 7) -> None:
    """Pink noise (Paul Kellet's filter), the noise that made the old model invent text."""
    rng = random.Random(seed)
    b0 = b1 = b2 = 0.0
    raw = []
    for _ in range(int(seconds * RATE)):
        white = rng.uniform(-1.0, 1.0)
        b0 = 0.99765 * b0 + white * 0.0990460
        b1 = 0.96300 * b1 + white * 0.2965164
        b2 = 0.57000 * b2 + white * 1.0526913
        raw.append(b0 + b1 + b2 + white * 0.1848)
    scale = 10 ** (dbfs / 20) / math.sqrt(sum(x * x for x in raw) / len(raw))
    write_wav(path, [max(-32768, min(32767, round(x * scale * 32768))) for x in raw])


def audio_seconds(path: Path) -> float:
    with wave.open(str(path)) as audio:
        return audio.getnframes() / audio.getframerate()


def make_fixtures(folder: Path) -> dict[Path, str]:
    """Italian speech with known text, and noise that must give no text."""
    fixtures = {}
    for name, text in (("speech_short", SHORT_TEXT), ("speech_long", LONG_TEXT)):
        path = folder / f"{name}.wav"
        voice = ["say", "-v", "Alice", "--file-format=WAVE", "--data-format=LEI16@16000"]
        subprocess.run([*voice, "-o", str(path), text], check=True)
        fixtures[path] = text
    for name, seconds, dbfs in (("noise_loud_60s", 60.0, -30.0), ("noise_quiet_30s", 30.0, -50.0)):
        path = folder / f"{name}.wav"
        write_pink_noise(path, seconds=seconds, dbfs=dbfs)
        fixtures[path] = ""
    return fixtures


@dataclass
class FileResult:
    path: Path
    audio_seconds: float
    reference: str | None
    oneshot_seconds: list[float] = field(default_factory=list)
    oneshot_peak_bytes: list[int] = field(default_factory=list)
    worker_seconds: list[float] = field(default_factory=list)
    worker_round_trip_seconds: list[float] = field(default_factory=list)
    texts: dict[str, str] = field(default_factory=dict)

    @property
    def text(self) -> str:
        return self.texts.get("worker", self.texts.get("oneshot", ""))

    @property
    def wer(self) -> float | None:
        return None if self.reference is None else word_error_rate(self.reference, self.text)


def wait_peak(process: subprocess.Popen[str]) -> int:
    """Wait for the process and return its peak resident memory in bytes (macOS units)."""
    _, status, usage = os.wait4(process.pid, 0)
    process.returncode = os.waitstatus_to_exitcode(status)
    return usage.ru_maxrss


def run_oneshot(command: list[str], result: FileResult, log: IO[str]) -> None:
    started = time.perf_counter()
    process = subprocess.Popen(
        [*command, str(result.path)], stdout=subprocess.PIPE, stderr=log, text=True
    )
    assert process.stdout  # PIPE was requested.
    text = process.stdout.read()
    peak = wait_peak(process)
    if process.returncode != 0:
        raise RuntimeError(f"one-shot failed on {result.path.name}; see {log.name}")
    result.oneshot_seconds.append(time.perf_counter() - started)
    result.oneshot_peak_bytes.append(peak)
    result.texts["oneshot"] = text.strip()


class WorkerProcess:
    def __init__(self, command: list[str], log: IO[str]) -> None:
        self.started = time.perf_counter()
        self.process = subprocess.Popen(
            [*command, "--serve"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=log, text=True, bufsize=1,
        )  # fmt: skip
        assert self.process.stdin and self.process.stdout  # PIPE was requested.
        self.stdin, self.stdout = self.process.stdin, self.process.stdout
        self.next_id = 0

    def request(self, **fields: Any) -> tuple[dict[str, Any], float]:
        self.next_id += 1
        sent = time.perf_counter()
        self.stdin.write(json.dumps({"id": self.next_id, **fields}) + "\n")
        self.stdin.flush()
        for line in self.stdout:
            message = json.loads(line)
            if message.get("id") == self.next_id and "ok" in message:
                if not message["ok"]:
                    raise RuntimeError(f"worker error: {message['error']}")
                return message, time.perf_counter() - sent
        raise RuntimeError("worker exited")

    def close(self) -> int:
        self.stdin.close()
        return wait_peak(self.process)


def run_worker(
    command: list[str], args: argparse.Namespace, results: list[FileResult], log: IO[str]
) -> dict[str, float]:
    worker = WorkerProcess(command, log)
    loaded, _ = worker.request(op="load")
    ready = time.perf_counter() - worker.started
    for result in results:
        for _ in range(args.repeat):
            response, round_trip = worker.request(
                op="transcribe",
                audio=str(result.path),
                language=args.language,
                verbatim=args.verbatim,
            )
            result.worker_seconds.append(response["seconds"])
            result.worker_round_trip_seconds.append(round_trip)
            result.texts["worker"] = response["text"]
    return {"ready_seconds": ready, "load_seconds": loaded["seconds"], "peak_bytes": worker.close()}


def median(values: list[float] | list[int]) -> float | None:
    return statistics.median(values) if values else None


def cell(value: float | None, digits: int = 2) -> str:
    return "-" if value is None else f"{value:.{digits}f}"


def table(results: list[FileResult]) -> str:
    header = ("file", "audio s", "one-shot s", "one-shot GB", "worker s", "RTF", "words", "WER")
    rows = [header]
    for r in results:
        warm = median(r.worker_seconds)
        peak = median(r.oneshot_peak_bytes)
        rows.append((
            r.path.name[:28], cell(r.audio_seconds, 1), cell(median(r.oneshot_seconds)),
            cell(peak and peak / 1e9), cell(warm), cell(warm and warm / r.audio_seconds, 4),
            str(len(words(r.text))), cell(r.wer, 3),
        ))  # fmt: skip
    widths = [max(len(row[i]) for row in rows) for i in range(len(header))]
    return "\n".join(
        "  ".join(
            c.ljust(w) if i == 0 else c.rjust(w)
            for i, (c, w) in enumerate(zip(row, widths, strict=True))
        )
        for row in rows
    )


def backend_versions(python: str) -> dict[str, str]:
    code = (
        "import importlib.metadata as m, json\n"
        "print(json.dumps({p: m.version(p) for p in ('mlx-audio', 'mlx', 'huggingface-hub')}))"
    )
    return json.loads(
        subprocess.run([python, "-c", code], capture_output=True, text=True, check=True).stdout
    )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("paths", nargs="*", type=Path, help="16 kHz WAV files to transcribe.")
    parser.add_argument("--fixtures", action="store_true", help="Add generated speech and noise.")
    parser.add_argument(
        "--python",
        default=os.environ.get("WHISPER_NOTES_COHERE_PYTHON", str(APP_PYTHON)),
        help="Backend venv Python. Default: $WHISPER_NOTES_COHERE_PYTHON or the app venv.",
    )
    parser.add_argument("--script", type=Path, default=SCRIPT, help="Backend script to drive.")
    parser.add_argument("--modes", default="oneshot,worker", help="oneshot, worker or both.")
    parser.add_argument("--repeat", type=int, default=3, help="Runs per file; medians reported.")
    parser.add_argument("--language", default="it")
    parser.add_argument("--verbatim", action="store_true")
    parser.add_argument("--model", help="Model id passed to the script. Default: its own.")
    parser.add_argument("--json", type=Path, help="Write every run, with texts, to this file.")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    modes = set(args.modes.split(","))
    if not modes <= {"oneshot", "worker"} or not (args.paths or args.fixtures):
        build_parser().error("give WAV files or --fixtures, and modes among oneshot,worker")
    command = [args.python, str(args.script), *(["--model", args.model] if args.model else [])]
    with tempfile.TemporaryDirectory(prefix="bench-transcribe-") as tmp:
        sources = {p: p.with_suffix(".txt") for p in args.paths}
        references = {p: t.read_text() if t.is_file() else None for p, t in sources.items()}
        references |= make_fixtures(Path(tmp)) if args.fixtures else {}
        args.paths = list(references)
        results = [FileResult(p, audio_seconds(p), references[p]) for p in args.paths]
        oneshot = [*command, "--language", args.language, *(["--verbatim"] * args.verbatim)]
        with open(Path(tmp) / "backend.log", "w") as log:
            for result in results if "oneshot" in modes else []:
                for _ in range(args.repeat):
                    run_oneshot(oneshot, result, log)
            worker = run_worker(command, args, results, log) if "worker" in modes else None
    report = {
        "date": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        "machine": f"{platform.machine()} macOS {platform.mac_ver()[0]}",
        "python": args.python, "script": str(args.script), "model": args.model,
        "language": args.language, "verbatim": args.verbatim, "repeat": args.repeat,
        "versions": backend_versions(args.python), "worker": worker,
        "files": [asdict(r) | {"path": str(r.path), "wer": r.wer} for r in results],
    }  # fmt: skip
    print(table(results))
    if worker:
        print(
            f"\nworker: ready {worker['ready_seconds']:.2f} s after spawn, model load "
            f"{worker['load_seconds']:.2f} s, peak {worker['peak_bytes'] / 1e9:.2f} GB"
        )
    print(f"versions: {report['versions']}")
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
