"""Run the built MoonBit CLI against independent data and reference tools."""
from __future__ import annotations

import csv
import io
from pathlib import Path
import random
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / "_build/wasm/debug/build/cmd/main/main.wasm"


def process(*args, cwd=ROOT, data=b"", fail=False):
    result = subprocess.run([str(arg) for arg in args], cwd=cwd, input=data,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            timeout=45, check=False)
    if (result.returncode == 0) == fail:
        raise AssertionError((args, result.returncode,
                              result.stderr.decode("utf-8", "replace")[:700],
                              result.stdout.decode("utf-8", "replace")[:350]))
    return result.stdout


def run(*args, **options):
    return process("moonrun", BINARY, "--", *args, **options).decode("utf-8")


if not BINARY.is_file():
    raise SystemExit("Run moon build --target wasm first.")


rng = random.Random(37)
parts = ["", "北", "🎵", "A", '"', ",", "\r\n", " ", "\t", "123", "\n", "终"]
with tempfile.TemporaryDirectory(prefix="csvview-") as temp:
    for delim, suffix in [(",", "csv"), ("\t", "tsv")]:
        header = ["key", "name", "memo", "kind"]
        rows = [[str(i), "".join(rng.choices(parts, k=8)), "".join(rng.choices(parts, k=5)),
                 "Keep" if i % 3 == 0 else "omit"] for i in range(120)]
        file = Path(temp) / ("原始数据." + suffix)
        with file.open("w", encoding="utf-8-sig", newline="") as out:
            csv.writer(out, delimiter=delim).writerows([header, *rows])
        result = run("export", file)
        assert list(csv.reader(io.StringIO(result, newline=""), delimiter=delim)) == [header, *rows]
        args = ["export", "-", "--search", "keep", "--ignore-case", "--in", "kind",
                "--column", "memo", "--column", "key"]
        if suffix == "tsv":
            args.append("--tsv")
        subset = run(*args, data=file.read_bytes())
        expected = [["memo", "key"]] + [[r[2], r[0]] for r in rows[::3]]
        assert list(csv.reader(io.StringIO(subset, newline=""), delimiter=delim)) == expected
    demo = "examples/orders.csv"
    pages = run("browse", demo, "--limit", "2", data=b"n\np\n/tea\nq\n")
    for marker in ["Rows 1–2 of 6", "Rows 3–4 of 6", "Rows 1–2 of 2"]:
        assert marker in pages, pages
    assert run("view", "-", data=b'a,b\n"bad', fail=True) == ""
print("PASS: 240 randomized CSV/TSV records, stdin, projection and interactive navigation.")
