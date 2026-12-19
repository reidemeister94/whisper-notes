"""Score the backend's accuracy on real Italian speech (FLEURS) with a warm worker.

uv run python eval_accuracy.py [--script PATH] [--verbatim] [--extra '{"field": 1}']
uv run python eval_accuracy.py --set FOLDER [--boost terms.txt]
uv run python eval_accuracy.py --compare before.json after.json

The first run downloads the test set into ~/.cache/whisper-notes-eval (see eval_dataset.py).
--set scores a folder of WAV files with matching .txt references instead, and the recall of
the terms in its terms.txt. Each run writes a JSON file with every text and score; the
comparison prints what changed.
"""

from __future__ import annotations

import argparse
import difflib
import json
import os
import platform
import subprocess
import sys
import time
import wave
from pathlib import Path
from typing import Any

import eval_dataset
from bench_transcribe import APP_PYTHON, SCRIPT, WorkerProcess, backend_versions
from scoring import count_phrase, edit_distance, normalize

GROUPS = ("short", "long", "all")


def score(utterance: dict[str, Any], text: str, terms: list[str] = ()) -> dict[str, Any]:
    """Word and character errors and, for each listed term, its uses in the reference, how
    many of them the text has (`term_hits`) and its uses beyond them (`term_extra`)."""
    ref, hyp = normalize(utterance["reference"]), normalize(text)
    ref_words = ref.split()
    word_errors = edit_distance(ref_words, hyp.split())
    char_errors = edit_distance(ref, hyp)
    uses = [(count_phrase(t, utterance["reference"]), count_phrase(t, text)) for t in terms]
    return {
        "word_errors": word_errors, "ref_words": len(ref_words),
        "char_errors": char_errors, "ref_chars": len(ref),
        "wer": word_errors / len(ref_words), "cer": char_errors / len(ref),
        "term_refs": sum(r for r, _ in uses), "term_hits": sum(min(r, h) for r, h in uses),
        "term_extra": sum(max(h - r, 0) for r, h in uses),
    }  # fmt: skip


def summarize(results: list[dict[str, Any]]) -> dict[str, dict[str, Any]]:
    """Corpus rates per group: all edits over all reference words, not a mean of rates."""
    summary = {}
    for group in GROUPS:
        rows = [r for r in results if group in ("all", r["group"])]
        if not rows:
            continue
        total = {k: sum(r[k] for r in rows) for k in ("seconds", "worker_seconds")}
        edits = {k: sum(r[k] for r in rows) for k in ("word_errors", "ref_words")}
        chars = {k: sum(r[k] for r in rows) for k in ("char_errors", "ref_chars")}
        terms = {
            k: sum(r.get(k, 0) for r in rows) for k in ("term_refs", "term_hits", "term_extra")
        }
        summary[group] = {
            "n": len(rows), "audio_seconds": round(total["seconds"], 1),
            "worker_seconds": round(total["worker_seconds"], 2),
            "rtf": total["worker_seconds"] / total["seconds"],
            "wer": edits["word_errors"] / edits["ref_words"],
            "cer": chars["char_errors"] / chars["ref_chars"], "ref_words": edits["ref_words"],
            "term_recall": terms["term_hits"] / terms["term_refs"] if terms["term_refs"] else None,
            "term_extra": terms["term_extra"],
        }  # fmt: skip
    return summary


def transcribe_all(
    args: argparse.Namespace, folder: Path, utterances: list[dict[str, Any]], log_path: Path
) -> tuple[list[dict[str, Any]], dict[str, float]]:
    command = [args.python, str(args.script), *(["--model", args.model] if args.model else [])]
    results = []
    with open(log_path, "w") as log:
        worker = WorkerProcess(command, log)
        loaded, _ = worker.request(op="load")
        ready = time.perf_counter() - worker.started
        for index, utterance in enumerate(utterances, 1):
            fields = {"language": "it", "verbatim": args.verbatim, **args.extra}
            audio = str(folder / utterance["audio"])
            response, round_trip = worker.request(op="transcribe", audio=audio, **fields)
            results.append({
                "id": utterance["id"], "group": utterance["group"],
                "seconds": utterance["seconds"], "reference": utterance["reference"],
                "text": response["text"], "worker_seconds": response["seconds"],
                "round_trip_seconds": round(round_trip, 3),
                **score(utterance, response["text"], args.terms),
            })  # fmt: skip
            print(f"\r{index}/{len(utterances)}", end="", file=sys.stderr, flush=True)
        print(file=sys.stderr)
        stats = {"ready_seconds": ready, "load_seconds": loaded["seconds"]}
        return results, stats | {"peak_bytes": worker.close()}


def machine() -> str:
    chip = subprocess.run(["sysctl", "-n", "machdep.cpu.brand_string"], capture_output=True)
    return f"{chip.stdout.decode().strip()} macOS {platform.mac_ver()[0]}"


def home_relative(path: str | Path) -> str:
    return str(path).replace(str(Path.home()), "~", 1)


def revision(script: Path) -> str:
    """The branch and commit of the script's checkout, "+changes" when it has edits."""

    def git(*args: str) -> str:
        done = subprocess.run(["git", "-C", str(script.parent), *args], capture_output=True)
        return done.stdout.decode().strip()

    edited = git("status", "--porcelain", "--", script.name)
    commit = git("rev-parse", "--short", "HEAD") or "no git"
    return f"{git('branch', '--show-current') or 'detached'}@{commit}{'+changes' * bool(edited)}"


def folder_set(folder: Path) -> dict[str, Any]:
    """A manifest of every WAV in `folder` with a sibling .txt reference, one short utterance
    each; the terms are the lines of its terms.txt."""
    utterances = []
    for audio in sorted(folder.glob("*.wav")):
        if (reference := audio.with_suffix(".txt")).is_file():
            with wave.open(str(audio)) as file:
                seconds = file.getnframes() / file.getframerate()
            utterances.append({
                "id": audio.stem, "group": "short", "audio": audio.name,
                "seconds": round(seconds, 3), "reference": reference.read_text().strip(),
            })  # fmt: skip
    terms = folder / "terms.txt"
    return {
        "name": folder.name, "source": home_relative(folder), "license": "local",
        "terms": lines(terms) if terms.is_file() else [], "utterances": utterances,
    }  # fmt: skip


def lines(path: Path) -> list[str]:
    return [line.strip() for line in path.read_text().splitlines() if line.strip()]


def run(args: argparse.Namespace) -> dict[str, Any]:
    if args.set:
        folder, manifest = args.set, folder_set(args.set)
    else:
        folder, manifest = eval_dataset.prepare(args.cache)
    args.terms = manifest.get("terms", [])
    utterances = manifest["utterances"][: args.limit]
    results, worker = transcribe_all(args, folder, utterances, args.json.with_suffix(".log"))
    return {
        "set": {k: manifest[k] for k in ("name", "source", "license")},
        "date": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "machine": machine(),
        "python": home_relative(args.python), "script": home_relative(args.script),
        "revision": revision(args.script),
        "model": args.model, "verbatim": args.verbatim, "extra": args.extra, "terms": args.terms,
        "versions": backend_versions(args.python), "worker": worker,
        "summary": summarize(results), "utterances": results,
    }  # fmt: skip


def rows_table(rows: list[tuple[str, ...]]) -> str:
    widths = [max(len(row[i]) for row in rows) for i in range(len(rows[0]))]
    return "\n".join(
        "  ".join(
            c.ljust(w) if i == 0 else c.rjust(w)
            for i, (c, w) in enumerate(zip(row, widths, strict=True))
        )
        for row in rows
    )


def summary_table(summary: dict[str, dict[str, Any]]) -> str:
    rows = [("set", "n", "audio min", "words", "WER %", "CER %", "RTF", "terms %", "extra")]
    for group, s in summary.items():
        rows.append((
            group, str(s["n"]), f"{s['audio_seconds'] / 60:.1f}", str(s["ref_words"]),
            f"{s['wer'] * 100:.2f}", f"{s['cer'] * 100:.2f}", f"{s['rtf']:.4f}",
            percent(s.get("term_recall")), str(s.get("term_extra", "-")),
        ))  # fmt: skip
    return rows_table(rows)


def percent(value: float | None) -> str:
    return "-" if value is None else f"{value * 100:.1f}"


def word_changes(before: str, after: str, limit: int = 6) -> str:
    """The normalized words that differ, as "old -> new" pieces, for a quick read."""
    a, b = normalize(before).split(), normalize(after).split()
    opcodes = difflib.SequenceMatcher(a=a, b=b, autojunk=False).get_opcodes()
    pieces = [
        f"{' '.join(a[i1:i2]) or '_'} -> {' '.join(b[j1:j2]) or '_'}"
        for tag, i1, i2, j1, j2 in opcodes
        if tag != "equal"
    ]
    more = f" (+{len(pieces) - limit} more)" if len(pieces) > limit else ""
    return " | ".join(pieces[:limit]) + more


def worst_lines(results: list[dict[str, Any]], count: int) -> list[str]:
    worst = sorted(results, key=lambda r: (-r["wer"], r["id"]))[:count]
    return [
        f"{r['id']}  WER {r['wer'] * 100:.1f}%  {word_changes(r['reference'], r['text'])}"
        for r in worst
        if r["wer"] > 0
    ]


def describe(report: dict[str, Any]) -> str:
    """One line naming what produced a result file."""
    worker = report["worker"]
    return (
        f"model {report['model'] or 'default'}, {'verbatim' if report['verbatim'] else 'clean'}"
        f", extra {json.dumps(report['extra'])}, {report.get('revision', report['script'])}"
        f", {report['date']}, load {worker['load_seconds']:.1f} s"
        f", peak {worker['peak_bytes'] / 1e9:.2f} GB"
    )


def compare(a: dict[str, Any], b: dict[str, Any]) -> str:
    """Rates on the utterances both files hold, then each one whose text changed, worst first.

    Both files are scored again from their texts, so a change of normalization applies to
    old result files too.
    """
    terms = a.get("terms") or b.get("terms") or []
    before = {r["id"]: r | score(r, r["text"], terms) for r in a["utterances"]}
    after = {r["id"]: r | score(r, r["text"], terms) for r in b["utterances"]}
    common = sorted(before.keys() & after.keys())
    x_summary = summarize([before[i] for i in common])
    y_summary = summarize([after[i] for i in common])
    rows = [("set", "n", "WER a %", "WER b %", "diff", "CER a %", "CER b %", "RTF a", "RTF b",
             "terms a %", "terms b %", "extra a", "extra b")]  # fmt: skip
    for group, x in x_summary.items():
        y = y_summary[group]
        rows.append((
            group, str(x["n"]), f"{x['wer'] * 100:.2f}", f"{y['wer'] * 100:.2f}",
            f"{(y['wer'] - x['wer']) * 100:+.2f}", f"{x['cer'] * 100:.2f}",
            f"{y['cer'] * 100:.2f}", f"{x['rtf']:.4f}", f"{y['rtf']:.4f}",
            percent(x["term_recall"]), percent(y["term_recall"]),
            str(x["term_extra"]), str(y["term_extra"]),
        ))  # fmt: skip
    changed = sorted(
        (i for i in common if normalize(before[i]["text"]) != normalize(after[i]["text"])),
        key=lambda i: (before[i]["wer"] - after[i]["wer"], i),
    )
    lines = [f"a: {describe(a)}", f"b: {describe(b)}", "", rows_table(rows), ""]
    lines.append(f"{len(changed)} of {len(common)} utterances changed (worse first):")
    for i in changed:
        x, y = before[i], after[i]
        lines.append(f"{i}  WER {x['wer'] * 100:.1f}% -> {y['wer'] * 100:.1f}%")
        lines.append(f"    {word_changes(x['text'], y['text'])}")
    if only := before.keys() ^ after.keys():
        lines.append(f"{len(only)} utterances are in one file only and were left out")
    return "\n".join(lines)


def json_object(text: str) -> dict[str, Any]:
    value = json.loads(text)
    if not isinstance(value, dict):
        raise argparse.ArgumentTypeError("--extra must be a JSON object")
    return value


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--compare", nargs=2, type=Path, metavar=("A", "B"),
                        help="Compare two result files instead of running.")  # fmt: skip
    parser.add_argument(
        "--python",
        default=os.environ.get("WHISPER_NOTES_COHERE_PYTHON", str(APP_PYTHON)),
        help="Backend venv Python. Default: $WHISPER_NOTES_COHERE_PYTHON or the app venv.",
    )
    parser.add_argument("--script", type=Path, default=SCRIPT, help="Backend script to drive.")
    parser.add_argument("--model", help="Model id passed to the script. Default: its own.")
    parser.add_argument("--verbatim", action="store_true", help="Verbatim instead of clean.")
    parser.add_argument("--extra", type=json_object, default={},
                        help="JSON object merged into every transcribe request.")  # fmt: skip
    parser.add_argument("--set", type=Path, help="Folder of WAVs with .txt references.")
    parser.add_argument("--boost", type=Path, help="Phrases, one per line, to send as boost.")
    parser.add_argument("--limit", type=int, help="Only the first N utterances, for a quick try.")
    parser.add_argument("--worst", type=int, default=10, help="Worst utterances to list.")
    parser.add_argument("--cache", type=Path, default=eval_dataset.CACHE, help="Test set cache.")
    parser.add_argument("--json", type=Path, help="Result file. Default: <cache>/runs/<time>.json")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    if args.boost:
        args.extra = {**args.extra, "boost": lines(args.boost)}
    if args.compare:
        a, b = (json.loads(path.read_text()) for path in args.compare)
        print(compare(a, b))
        return 0
    args.json = args.json or args.cache / "runs" / time.strftime("%Y%m%d-%H%M%S.json")
    args.json.parent.mkdir(parents=True, exist_ok=True)
    report = run(args)
    args.json.write_text(json.dumps(report, indent=1, ensure_ascii=False) + "\n")
    print(summary_table(report["summary"]))
    print("\nworst utterances (normalized reference -> transcript):")
    print("\n".join(worst_lines(report["utterances"], args.worst)) or "none")
    print(f"\n{describe(report)}\nversions: {report['versions']}\nresults: {args.json}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
