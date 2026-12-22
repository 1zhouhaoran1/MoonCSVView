"""Measure browsing, filtered exports and counts with a native Release build."""
from __future__ import annotations

import argparse
import ctypes
import os
from pathlib import Path
from statistics import median
import subprocess
import tempfile
import time


def peak_mib(proc):
    """Read the Windows child's peak working set while its handle is still open."""
    if os.name != "nt":
        return None

    class Counters(ctypes.Structure):
        _fields_ = [
            ("size", ctypes.c_uint32),
            ("faults", ctypes.c_uint32),
            ("peak_working_set", ctypes.c_size_t),
            ("remaining_counters", ctypes.c_size_t * 7),
        ]

    query = ctypes.WinDLL("psapi", use_last_error=True).GetProcessMemoryInfo
    query.argtypes = (ctypes.c_void_p, ctypes.POINTER(Counters), ctypes.c_uint32)
    query.restype = ctypes.c_int
    info = Counters()
    info.size = ctypes.sizeof(info)
    if not query(int(proc._handle), ctypes.byref(info), info.size):
        raise ctypes.WinError(ctypes.get_last_error())
    return info.peak_working_set / (1024 * 1024)


def sample(command, data):
    start = time.perf_counter()
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE) as proc:
        try:
            out, err = proc.communicate(data, timeout=120)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.communicate()
            raise
        elapsed = time.perf_counter() - start
        if proc.returncode:
            raise RuntimeError(err.decode("utf-8", "replace"))
        return out, err, elapsed, peak_mib(proc)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--rows", type=int, default=250000)
    parser.add_argument("--runs", type=int, default=3)
    args = parser.parse_args()
    if args.rows < 100 or args.runs < 1:
        parser.error("Use at least 100 rows and one run.")
    exe = args.binary.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="csvview-bench-") as folder:
        source = Path(folder) / "orders.csv"
        with source.open("w", encoding="utf-8", newline="") as stream:
            stream.write("order,city,item,note\r\n")
            for i in range(1, args.rows + 1):
                city = "Berlin" if i % 5 == 0 else "杭州"
                stream.write(f'A{i:06d},{city},tea,"gift, large"\r\n')
        print(f"{args.rows:,} orders, {source.stat().st_size:,} bytes, {args.runs} runs per mode")
        browse = [exe, "browse", source, "--in", "city", "--limit", "20"]
        export = [exe, "export", source, "--in", "city", "--search", "Berlin", "--column", "order"]
        count = [exe, "count", source, "--where", "item", "eq", "tea"]
        keys = b"n\np\n/Berlin\nq\n"
        cases = {
            "cached": (browse, keys),
            "rescan": ([*browse, "--rescan"], keys),
            "export": (export, b""),
            "stream": ([*export, "--stream"], b""),
            "count": ([*count, "--where", "city", "eq", "Berlin"], b""),
            "grouped": ([*count, "--by", "city", "--by", "item"], b""),
        }
        expected = b"order\r\n" + b"".join(
            f"A{i:06d}\r\n".encode() for i in range(5, args.rows + 1, 5))
        berlin = args.rows // 5
        grouped = (f"city,item,count\r\n杭州,tea,{args.rows - berlin}\r\n"
                   f"Berlin,tea,{berlin}\r\n").encode()
        first = f"Rows 1–20 of {args.rows}"
        pages = [first, f"Rows 21–40 of {args.rows}", first, f"Rows 1–20 of {args.rows // 5}"]
        reference = None
        times = {mode: [] for mode in cases}
        peaks = {mode: [] for mode in cases}
        for iteration in range(args.runs):
            for mode in (reversed(cases) if iteration % 2 else cases):
                out, err, seconds, memory = sample(*cases[mode])
                if mode in ("cached", "rescan"):
                    actual = [line for line in out.decode().splitlines() if line.startswith("Rows ")]
                    if reference is None:
                        reference = out, err
                    if actual != pages or reference != (out, err):
                        raise AssertionError(f"Inconsistent browser results for {mode}: {actual}")
                elif mode == "count":
                    if out.strip() != str(berlin).encode() or err:
                        raise AssertionError("Incorrect combined count")
                elif mode == "grouped":
                    if out != grouped or err:
                        raise AssertionError("Incorrect grouping or ordering")
                elif out != expected or err:
                    raise AssertionError(f"Unexpected output for {mode}")
                times[mode].append(seconds)
                if memory is not None:
                    peaks[mode].append(memory)
        for mode in cases:
            memory = f", {median(peaks[mode]):.2f} MiB peak" if peaks[mode] else ""
            print(f"{mode:8} median {median(times[mode]):.3f} s{memory}")


if __name__ == "__main__":
    main()
