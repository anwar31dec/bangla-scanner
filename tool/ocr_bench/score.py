#!/usr/bin/env python3
"""Scores prepared benchmark pages: runs Tesseract on them and compares with the truth.

    python3 tool/ocr_bench/score.py <corpus dir> <prepared dir> <tessdata dir> [label]

<prepared dir> holds `<name>.png` (or .jpg) for every `<corpus>/<name>.gt.txt`.
Prints the error rate (lower is better) and Tesseract's mean word confidence per page
condition. The error of a page is its character error rate (edit distance / length of
the truth); for the `table` pages it is the share of table cells that were not read.

Pages whose name starts with `mixed` are read with `ben+eng`, the others with `ben`,
with the same Tesseract arguments as the app (lib/features/ocr/data/ocr_engine.dart).
"""
import csv
import io
import re
import subprocess
import sys
import tempfile
import unicodedata
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


def normalize(text: str) -> str:
    return re.sub(r"\s+", " ", unicodedata.normalize("NFC", text)).strip()


def edit_distance(a: str, b: str) -> int:
    previous = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        current = [i]
        for j, cb in enumerate(b, 1):
            current.append(min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (ca != cb)))
        previous = current
    return previous[-1]


def recognize(image: Path, tessdata: Path, language: str) -> tuple[str, float]:
    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp) / "out"
        subprocess.run(
            ["tesseract", str(image), str(base), "--tessdata-dir", str(tessdata), "-l", language,
             "--psm", "3", "-c", "preserve_interword_spaces=1",
             # Not the `txt tsv` config names: a bare tessdata folder has no configs/.
             "-c", "tessedit_create_txt=1", "-c", "tessedit_create_tsv=1"],
            check=True, capture_output=True,
        )
        text = base.with_suffix(".txt").read_text(encoding="utf-8")
        rows = csv.DictReader(io.StringIO(base.with_suffix(".tsv").read_text(encoding="utf-8")),
                              delimiter="\t", quoting=csv.QUOTE_NONE)
        confidences = [float(r["conf"]) for r in rows if r["level"] == "5" and r["text"].strip()]
    return text, (sum(confidences) / len(confidences) if confidences else 0.0)


def score_page(truth_file: Path, prepared: Path, tessdata: Path) -> tuple[str, str, float, float]:
    stem = truth_file.name.removesuffix(".gt.txt")
    text_key, condition = stem.split("_", 1)
    image = next(p for p in (prepared / f"{stem}.png", prepared / f"{stem}.jpg") if p.exists())
    text, confidence = recognize(image, tessdata, "ben+eng" if text_key == "mixed" else "ben")
    truth = normalize(truth_file.read_text(encoding="utf-8"))
    if text_key == "table":
        # Tesseract may read a table column by column: count the cells it missed,
        # whatever the order.
        found = Counter(normalize(text).split(" "))
        cells = Counter(truth.split(" "))
        error = 1 - sum((cells & found).values()) / sum(cells.values())
    else:
        error = min(1.0, edit_distance(truth, normalize(text)) / len(truth))
    return text_key, condition, error, confidence


def main() -> None:
    corpus, prepared, tessdata = (Path(a) for a in sys.argv[1:4])
    label = sys.argv[4] if len(sys.argv) > 4 else f"{prepared.name} / {tessdata.name}"
    truths = sorted(corpus.glob("*.gt.txt"))
    with ThreadPoolExecutor(max_workers=6) as pool:
        results = list(pool.map(lambda t: score_page(t, prepared, tessdata), truths))

    by_condition = defaultdict(list)
    for text_key, condition, error, confidence in results:
        by_condition[condition].append((text_key == "table", error, confidence))
    print(f"\n== {label}")
    print(f"{'condition':<12}{'text':>7}{'table':>7}{'conf':>6}   (error %, lower is better)")
    def row(name: str, values: list) -> None:
        def mean(table: bool) -> str:
            errors = [v[1] for v in values if v[0] == table]
            return f"{100 * sum(errors) / len(errors):>7.1f}" if errors else f"{'-':>7}"
        print(f"{name:<12}{mean(False)}{mean(True)}{sum(v[2] for v in values) / len(values):>6.0f}")

    for condition, values in by_condition.items():
        row(condition, values)
    row("ALL", [v for values in by_condition.values() for v in values])


if __name__ == "__main__":
    main()
