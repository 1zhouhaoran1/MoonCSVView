"""Run the built MoonBit CLI against independent data and reference tools."""
from __future__ import annotations

import argparse
from collections import Counter
import csv
from decimal import Decimal
import io
import operator
from pathlib import Path
import random
import re
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
if not __debug__:
    raise SystemExit("Run without -O so every assertion is checked.")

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


def encoded(rows, delimiter=","):
    stream = io.StringIO(newline="")
    csv.writer(stream, delimiter=delimiter).writerows(rows)
    return stream.getvalue().encode("utf-8")


def verify_decimal_filters():
    # Include numbers that round to the same float and negative values close to zero.
    rng = random.Random(42)
    thresholds = ["-0.5", "0", ".003", "9007199254740993", "9007199254740993.0000000000001"]
    values = [*thresholds, "9007199254740992", "-.49", ".03", "+.0030", "  -00. ", "0." + "0" * 300 + "1"]
    for _ in range(500):
        whole = rng.randrange(10 ** rng.randrange(1, 30))
        fraction = str(rng.randrange(10 ** 18)).zfill(18)
        values.append(f"{rng.choice(['-', '+', ''])}00{whole}.{fraction}0")
    rows = [[str(i), v] for i, v in enumerate(values)]
    data = encoded([["id", "amount"], *rows, ["missing", ""], ["other", "N/A"], ["exp", "1e3"]])
    for name, compare in [("ge", operator.ge), ("le", operator.le), ("lt", operator.lt), ("gt", operator.gt)]:
        for bound in thresholds:
            args = ["--where", "amount", name, bound, "--column", "id", "--record-column", "src"]
            expected = [["src", "id"]] + [
                [str(i + 2), key] for i, (key, v) in enumerate(rows) if compare(Decimal(v), Decimal(bound))]
            assert records(run("export", "-", *args, "--stream", data=data)) == expected, (name, bound)
    reject("count", "-", "--where", "amount", "lt", "NaN", status=2, message="decimal threshold")
    reject("count", "-", "--where", "id", "like", "1", status=2, message="operator")
    reject("count", "-", "--where", "amount", "gt", status=2, message="NAME OP VALUE")
    data = "x\n\u3000+1.0\u00a0\n1\u00a00\n-.1\n".encode()
    assert run("count", "-", "--where", "x", "ge", "\u20091\u3000", data=data) == "1\n"


def verify_boundaries(folder):
    # The CLI accepts option-like text as data, but expects the file first.
    for cmd in ("view", "export", "browse", "count"):
        reject(cmd, status=2, message="FILE")
        reject(cmd, "--tsv", status=2, message="FILE")
        assert run(cmd, "--help") == run("--help")
    assert run("export", "-", "--exact", "--search", "--tsv",
               data=b"x\n--tsv\nok\n") == "x\r\n--tsv\r\n"
    assert run("view", "-", data=b",id\n,1\n") == "  | id\n--+---\n  | 1\nRows 1–1 of 1\n"
    assert run("export", "-", data=b'x\r\r""\r') == 'x\r\n""\r\n""\r\n'
    # Output is a lossless interchange format. Only terminal previews escape controls.
    cells = ["=1+2", "a\x00b", "x\x1b[31m", "left\u202eright", "\ufeffdata", "e\u0301"]
    data = encoded([["value"], *[[v] for v in cells]])
    assert records(run("export", "-", data=data)) == [["value"], *[[v] for v in cells]]
    view = run("view", "-", data=data)
    assert all(ch not in view for ch in "\x00\x1b\u202e\ufeff")
    for invalid in (b"\x80", b"\xc0\x80", b"\xed\xa0\x80", b"\xf4\x90\x80\x80", b"\xf0\x9f"):
        bad = b"id\nvalid\n" + invalid
        reject("count", "-", data=bad, message="invalid UTF-8")
    source = folder / "invalid.csv"
    source.write_bytes(bad)
    for mode in [[], ["--rescan"]]:
        reject("browse", source, *mode, data=b"q\n", message="invalid UTF-8")
    reject("export", "examples/orders.csv", "--output", folder / "absent" / "file.csv")
    reject("view", folder / "absent.csv")


def verify_counts():
    # Keep tuple boundaries, embedded record delimiters and insertion order
    # across many reader batches and multiple groups of 256 output rows.
    keys = [("a,b", "c"), ("a", "b,c"), ("", "x"), ("a\tb", "x\ny"), ('"', "\r\n")]
    keys += [(str(i), "城" * 8) for i in range(800)]
    rows = [[a, b, str(i % 4)] for i, (a, b) in enumerate(keys * 5)]
    counts = Counter((b, a) for a, b, n in rows if int(n) >= 2)
    data = encoded([["count", "b", "n"], *rows])
    common = ["count", "-", "--where", "n", "ge", "2"]
    assert run(*common, data=data).strip() == str(sum(counts.values()))
    args = [*common, "--by", "b", "--by", "count", "--output-format", "tsv"]
    grouped = records(run(*args, data=data), "\t")
    assert grouped == [["b", "count", "count_"]] + [[b, a, str(n)] for (b, a), n in counts.items()]
    reject(*args, data=data + b"wrong\n", message="expected 3 columns")
    reject(*common, data=data + b'bad,"x', message="unterminated quote")
    assert run("count", "-", data=b"id\n").strip() == "0"
    assert run("count", "-", "--by", "id", data=b"id\n") == "id,count\r\n"
    assert run("count", "-", "--no-header", "--by", "c2", "--tsv", data=b"1\tx\n2\ty\n3\tx") == (
        "c2\tcount\r\nx\t2\r\ny\t1\r\n")
    assert run("count", "examples/scores.tsv", "--where", "score", "ge", "91",
               "--where", "score", "lt", "96", "--by", "subject") == "subject\tcount\r\nmath\t1\r\n"
    reject("count", "-", "--by", "a", "--by", "a", data=data, status=2, message="duplicate")
    reject("count", "-", "--by", "missing", data=data, message="unknown column")
    reject("count", "-", "--limit", "2", data=data, status=2, message="--limit")


def verify_combined_selection(folder):
    source = "examples/orders.csv"
    filters = ["--where", "city", "eq", "杭州", "--where", "order", "prefix", "a1",
               "--where", "item", "ne", "Coffee", "--ignore-case", "--in", "note"]
    columns = ["--column", "order", "--record-column", "src"]
    expected = "src,order\r\n2,A101\r\n4,A103\r\n"
    assert run("count", source, *filters).strip() == "2"
    assert run("export", source, *filters, *columns) == expected
    assert run("export", source, *filters, *columns, "--stream") == expected
    assert run("export", source, *filters, *columns, "--where", "item", "suffix", "en",
               "--where", "note", "contains", "INK") == "src,order\r\n4,A103\r\n"
    for mode in [[], ["--rescan"]]:
        target = folder / ("filtered-scan.csv" if mode else "filtered-cache.csv")
        only_one = folder / ("one-scan.csv" if mode else "one-cache.csv")
        commands = f"n\n/ink\nw {only_one}\n/\nw {target}\nq\n".encode()
        display = run("browse", source, *mode, *filters, *columns, "--limit", "1", data=commands)
        assert ranges(display) == ["Rows 1–1 of 2", "Rows 2–2 of 2", "Rows 1–1 of 1", "Rows 1–1 of 2"]
        assert target.read_bytes() == expected.encode()
        assert only_one.read_bytes() == b"src,order\r\n4,A103\r\n"
    raw = b'1,"a\nb",N\n2,,Y\n3, ,Y'
    assert run("export", "-", "--no-header", "--where", "c2", "eq", "", "--where", "c3", "eq", "Y",
               "--record-column", "src", "--column", "c1", data=raw) == "src,c1\r\n2,2\r\n"
    reject("view", source, "--record-column", "order", message="ambiguous column")
    reject("export", source, "--record-column", "a", "--record-column", "b", status=2, message="--record-column")
    reject("view", source, "--where", "note", "eq", "none", "--where", "bad", "eq", "", message="unknown column")
    reject("export", "-", "--where", "name", "eq", "x", data=b"name,name\n", message="ambiguous column")


def verify_interactive_filters(folder):
    previous = None
    for mode in [[], ["--rescan"]]:
        target = folder / ("after-error-rescan.csv" if mode else "after-error-cache.csv")
        cleared = folder / ("after-undo-rescan.csv" if mode else "after-undo-cache.csv")
        actions = [
            "n", "where item eq PEN", "filters", "where missing eq x", "where item gt bad",
            "where item", f"w {target}", "where note contains missing", "undo", "/ink",
            "filters", "/", "undo", "undo", f"w {cleared}", "q",
        ]
        result = invoke("browse", "examples/orders.csv", *mode, "--where", "city", "eq", "杭州",
                        "--limit", "1", "--record-column", "src", "--column", "order",
                        "--in", "note", "--ignore-case", data="\n".join(actions).encode())
        actual = (result.stdout, result.stderr)
        if previous is not None:
            assert actual == previous
        previous = actual
        messages = result.stderr.decode()
        for message in ['fixed "city" eq "杭州"', 'added "item" eq "PEN"', 'search "note" contains "ink"',
                        "unknown column: missing", "decimal threshold", "expected where", "No added filter"]:
            assert message in messages, (message, messages)
        assert ranges(result.stdout.decode()) == [
            "Rows 1–1 of 2", "Rows 2–2 of 2", "Rows 1–1 of 1", "Rows 0–0 of 0",
            "Rows 1–1 of 1", "Rows 1–1 of 1", "Rows 1–1 of 1", "Rows 1–1 of 2"]
        assert target.read_bytes() == b"src,order\r\n4,A103\r\n"
        assert cleared.read_bytes() == b"src,order\r\n2,A101\r\n4,A103\r\n"


if not BINARY.is_file():
    raise SystemExit(f"Build the selected CLI first. Missing file {BINARY}")

manifest = (ROOT / "moon.mod").read_text(encoding="utf-8")
version = re.search(r'^version\s*=\s*"([^"]+)"', manifest, re.MULTILINE).group(1)
assert run("--version").strip() == f"MoonCSVView {version}"
assert "--where" in run("--help")


rng = random.Random(37)
parts = ["", "北", "🎵", "A", '"', ",", "\r\n", " ", "\t", "123", "\n", "终"]
with tempfile.TemporaryDirectory(prefix="csvview-") as temp:
    verify_boundaries(Path(temp))
    verify_decimal_filters()
    verify_counts()
    verify_combined_selection(Path(temp))
    verify_interactive_filters(Path(temp))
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
print("PASS: CSV/TSV, exact decimal comparisons, grouped counts, source records, navigation and safe exports.")
