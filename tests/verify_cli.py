"""Run the built MoonBit CLI against independent data and reference tools."""
from __future__ import annotations

import argparse
import csv
import io
from pathlib import Path
import random
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
arguments = argparse.ArgumentParser(description=__doc__)
arguments.add_argument("--binary", type=Path, help="test this native executable instead of the Wasm build")
options = arguments.parse_args()
if options.binary:
    BINARY = options.binary.resolve()
    CLI = [BINARY]
else:
    BINARY = ROOT / "_build/wasm/debug/build/cmd/main/main.wasm"
    CLI = ["moonrun", BINARY, "--"]


def invoke(*args, data=b"", status=0):
    result = subprocess.run([str(arg) for arg in (*CLI, *args)], cwd=ROOT, input=data,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            timeout=45, check=False)
    if result.returncode != status:
        raise AssertionError((args, result.returncode,
                              result.stderr.decode("utf-8", "replace")[:700],
                              result.stdout.decode("utf-8", "replace")[:350]))
    return result


def run(*args, data=b""):
    return invoke(*args, data=data).stdout.decode("utf-8")


def reject(*args, data=b"", status=1, message=None):
    result = invoke(*args, data=data, status=status)
    assert result.stdout == b"", (args, result.stdout[:350])
    error = result.stderr.decode("utf-8")
    assert error.startswith("csvview: ") and len(error.splitlines()) == 1, error
    assert "\x1b" not in error and ".mbt:" not in error, error
    if message:
        assert message in error, error


def records(text, delimiter=","):
    return list(csv.reader(io.StringIO(text, newline=""), delimiter=delimiter, strict=True))


def ranges(text):
    return [line for line in text.splitlines() if line.startswith("Rows ")]


if not BINARY.is_file():
    raise SystemExit(f"Build the selected CLI first. Missing file {BINARY}")


rng = random.Random(37)
parts = ["", "北", "🎵", "A", '"', ",", "\r\n", " ", "\t", "123", "\n", "终"]
with tempfile.TemporaryDirectory(prefix="csvview-") as temp:
    for delim, suffix in [(",", "csv"), ("\t", "tsv")]:
        header = ["key", "name", "memo", "kind"]
        rows = [[str(i), "".join(rng.choices(parts, k=8)), "".join(rng.choices(parts, k=5)),
                 ("Keep", "omit", "Keeper")[i % 3]] for i in range(120)]
        file = Path(temp) / ("原始数据." + suffix)
        with file.open("w", encoding="utf-8-sig", newline="") as out:
            csv.writer(out, delimiter=delim).writerows([header, *rows])
        result = run("export", file)
        assert run("export", file, "--stream") == result
        assert records(result, delim) == [header, *rows]
        args = ["export", "-", "--search", "keep", "--ignore-case", "--in", "kind",
                "--column", "memo", "--column", "key"]
        if suffix == "tsv":
            args.append("--tsv")
        subset = run(*args, data=file.read_bytes())
        assert run(*args, "--stream", data=file.read_bytes()) == subset
        expected = [["memo", "key"]] + [[r[2], r[0]] for r in rows if "keep" in r[3].lower()]
        assert records(subset, delim) == expected
        other, output_delim = ("tsv", "\t") if suffix == "csv" else ("csv", ",")
        exact = [*args, "--exact", "--output-format", other]
        converted = run(*exact, data=file.read_bytes())
        assert run(*exact, "--stream", data=file.read_bytes()) == converted
        assert records(converted, output_delim) == [["memo", "key"]] + [[r[2], r[0]] for r in rows[::3]]
        assert records(run("export", file, "--output-format", other), output_delim) == [header, *rows]
    long_value = ("数据,📷\r\n" + '"') * 8000
    target = io.StringIO(newline="")
    csv.writer(target).writerows([["id", "value"], ["first", long_value], ["last","tail"]])
    content = target.getvalue().encode()
    assert run("export", "-", "--stream", data=content).encode() == content
    large = Path(temp) / "跨块.csv"
    large.write_bytes(content)
    assert invoke("export", large).stdout == content
    assert invoke("export", large, "--stream").stdout == content
    # Exercise multi-byte UTF-8 across file buffers as well as many small rows.
    large_rows = [["id", "value"]] + [[str(i), f"📷杭州 {i},\t\"a\""] for i in range(10000)]
    with large.open("w", encoding="utf-8-sig", newline="") as output:
        csv.writer(output).writerows(large_rows)
    assert records(run("export", large, "--stream")) == large_rows
    last_page = run("view", large, "--limit", "3", "--offset", "9999", "--column", "id")
    assert last_page.splitlines()[-2:] == ["9999", "Rows 10000–10000 of 10000"]
    for mode in [[], ["--rescan"]]:
        copy = Path(temp) / ("copy-rescan.csv" if mode else "copy-cached.csv")
        session = invoke("browse", large, "--limit", "1", *mode, data=f"last\nw {copy}\nq\n".encode())
        assert b"Saved 10000 rows" in session.stderr
        assert copy.read_bytes() == large.read_bytes()[3:]
    view = run("view", "-", "--offset", "1", "--limit", "1", data=content)
    assert "tail" in view and "Rows 2–2 of 2" in view and "first" not in view
    for bad, reason in [(b"invalid\n", "record 4: expected 2 columns, found 1"),
                        (b'4,"bad', "record 4, column 2: unterminated quote"),
                        (b"4,\xf0\x9f", "invalid UTF-8")]:
        reject("view", "-", "--limit", "1", data=content + bad, message=reason)
        reject("export", "-", "--in", "id", "--search", "first", data=content + bad, message=reason)
        partial = invoke("export", "-", "--stream", data=content + bad, status=1)
        assert reason in partial.stderr.decode()
        assert partial.stdout.startswith(b"id,value\r\n") and content.startswith(partial.stdout)
    assert run("view", "-", "--no-header", "--column", "c2", data=b"v,x\n").splitlines()[0] == "c2"
    assert "Rows 0–0 of 0" in run("view", "-", data=b"x,y\n")
    demo = "examples/orders.csv"
    pages = run("browse", demo, "--limit", "2", data=b"n\np\n/tea\nq\n")
    assert run("browse", demo, "--limit", "2", "--rescan", data=b"n\np\n/tea\nq\n") == pages
    actions = b"n\nn\nn\np\n/none\n/TEA\n/\np\nq\n"
    filtered = ["browse", demo, "--limit", "2", "--in", "item", "--ignore-case", "--column", "order"]
    assert run(*filtered, "--rescan", data=actions) == run(*filtered, data=actions)
    reject("browse", "-", "--rescan", data=b"q\n", status=2, message="stdin")
    reject("view", demo, "--rescan", status=2, message="--rescan")
    for marker in ["Rows 1–2 of 6", "Rows 3–4 of 6", "Rows 1–2 of 2"]:
        assert marker in pages, pages
    reject("view", "-", data=b'a,b\n"bad', message="record 2, column 1")

    delivery = ["--in", "city", "--search", "杭州", "--exact", "--column", "order", "--column", "note"]
    assert records(run("export", demo, *delivery)) == [
        ["order", "note"], ["A101", "gift, large"], ["A103", 'blue "ink"']]
    assert "fragile\\nhandle with care" in run("view", demo, "--limit", "3")
    assert run("export", "examples/scores.tsv", "--in", "subject", "--search", "math", "--exact",
               "--column", "name", "--column", "score", "--output-format", "csv") == (
        "name,score\r\nAda,96\r\n林,91\r\n")

    # Save all filtered rows even if the browser is on the second page.
    expected = invoke("export", demo, *delivery, "--output-format", "tsv").stdout
    output_file = Path(temp) / "杭州 清单.tsv"
    assert run("export", demo, *delivery, "--output", output_file) == ""
    assert output_file.read_bytes() == expected
    reject("export", demo, "--output", output_file, message="already exists")
    assert output_file.read_bytes() == expected
    for mode in [[], ["--rescan"]]:
        saved = Path(temp) / ("rescan.tsv" if mode else "cached.tsv")
        actions = f"/杭州\nn\nw {output_file}\nw {saved}\nq\n".encode()
        session = invoke("browse", demo, *mode, "--limit", "1", "--width", "4",
                         "--in", "city", "--exact", "--column", "order", "--column", "note", data=actions)
        assert b"already exists" in session.stderr and b"Saved 2 rows" in session.stderr
        assert ranges(session.stdout.decode()) == ["Rows 1–1 of 6", "Rows 1–1 of 2", "Rows 2–2 of 2"]
        assert saved.read_bytes() == expected and output_file.read_bytes() == expected

    # A file export can stream to disk without exposing a malformed prefix.
    target = Path(temp) / "new.tsv"
    staging = Path(str(target) + ".csvview.part")
    reject("export", "-", "--stream", "--output", target, data=content + b'4,"bad', message="record 4")
    assert not target.exists() and not staging.exists()
    assert run("export", "-", "--output-format", "csv", "--output", target, data=content) == ""
    assert target.read_bytes() == content and not staging.exists()
    assert not list(Path(temp).glob("*.csvview.part"))
    blocked = Path(temp) / "busy.csv"
    part = Path(str(blocked) + ".csvview.part")
    part.write_bytes(b"another job")
    reject("export", demo, "--output", blocked, message="already exists")
    assert part.read_bytes() == b"another job" and not blocked.exists()

    # Simulate a second writer creating the destination while stdin is open.
    competing = Path(temp) / "competing.csv"
    staging = Path(str(competing) + ".csvview.part")
    with subprocess.Popen([*CLI, "export", "-", "--output", competing], cwd=ROOT,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
        deadline = time.monotonic() + 15
        while not staging.exists() and child.poll() is None and time.monotonic() < deadline:
            time.sleep(0.01)
        started = staging.exists()
        competing.write_bytes(b"do not replace")
        out, err = child.communicate(b"header\nrow\n", timeout=15)
        assert started and child.returncode == 1 and not out, (started, child.returncode, err)
    assert competing.read_bytes() == b"do not replace" and not staging.exists()

    jumps = b"last\ng 3\ng 0\ng 7\ng bad\nfirst\n/tea\nlast\n/absent\nlast\n/\ng 6\nq\n"
    cached = invoke(*filtered, "--exact", data=jumps)
    rescanned = invoke(*filtered, "--rescan", "--exact", data=jumps)
    assert (cached.stdout, cached.stderr) == (rescanned.stdout, rescanned.stderr)
    assert cached.stderr.count(b"No such row") == 3
    assert ranges(cached.stdout.decode()) == [
        "Rows 1–2 of 6", "Rows 5–6 of 6", "Rows 3–4 of 6", "Rows 1–2 of 6",
        "Rows 1–2 of 2", "Rows 1–2 of 2", "Rows 0–0 of 0", "Rows 0–0 of 0",
        "Rows 1–2 of 6", "Rows 5–6 of 6"]

    values = Path(temp) / "spaces.TSV"
    values.write_bytes(b"1\ttea \n2\ttea\n3\t\n4\tteapot")
    args = ["--no-header", "--column", "c1", "--in", "c2", "--exact"]
    for mode in [[], ["--stream"]]:
        assert run("export", values, *args, *mode, "--search", "") == "c1\r\n3\r\n"
        assert run("export", values, *args, *mode, "--search", "absent") == "c1\r\n"
        assert run("export", "-", *mode, "--column", "y", data=b"x,y") == "y\r\n"
    for mode in [[], ["--rescan"]]:
        output = run("browse", values, *args, *mode, data=b"/tea \n/tea\n/\nq\n")
        assert ranges(output) == ["Rows 1–4 of 4", "Rows 1–1 of 1", "Rows 1–1 of 1", "Rows 1–4 of 4"]
        lines = output.splitlines()
        assert [lines[i - 1] for i, line in enumerate(lines) if line == "Rows 1–1 of 1"] == ["1", "2"]

    reject("view", "-", data=b"\xef\xbb\xbf", message="empty input")
    reject("export", "-", "--column", "a", data=b"a,a\n1,2", message="ambiguous column")
    reject("export", "-", "--column", "bad\x1b[31m\nname", data=b"key\n", message="unknown column")
    reject("export", demo, "--output-format", "json", status=2, message="csv or tsv")
    reject("export", demo, "--output", "--stream", status=2, message="--output")
    reject("view", demo, "--output", output_file, status=2, message="--output")
    reject("export", demo, "--limit", "1", status=2, message="--limit")
    reject("browse", demo, "--stream", status=2, message="--stream")
    reject("view", demo, "--offset", "7", message="page offset")
    assert "Rows 0–0 of 6" in run("view", demo, "--offset", "6")
    for option, value in [("--limit", "0"), ("--limit", "1001"), ("--offset", "-1"),
                          ("--offset", "4294967296"), ("--width", "x"), ("--width", "201")]:
        reject("view", demo, option, value, status=2, message=option)
print("PASS: 240 randomized CSV/TSV records, 10,000-row file, filters, navigation and safe exports.")
