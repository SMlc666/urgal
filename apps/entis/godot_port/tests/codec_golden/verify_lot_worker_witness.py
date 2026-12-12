#!/usr/bin/env python3
"""Compare test-only D worker/seek outputs against captured Win32 SDK positives."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import subprocess

HERE = Path(__file__).resolve().parent
ALLOWED = {4, 5, 15, 16, 19, 20, 25}
FILTERS = ("0", "1024", "2048")


def sha(data):
    return hashlib.sha256(data).hexdigest()


def sources():
    cases = {}
    for name in ("reference_sdk_formats_v1.json", "reference_sdk_lot_geometry_v1.json",
                 "reference_sdk_lot_soundtrack_v1.json"):
        witness = json.loads((HERE / name).read_text())
        for entry in witness.get("cases", [witness]):
            if entry["id"] in ALLOWED:
                cases[entry["id"]] = entry
    if set(cases) != ALLOWED:
        raise ValueError("Missing pinned guarded LOT witnesses")
    return cases


def check_rows(rows, official, wanted_audio):
    frames = official["frames"]
    # The independently authored order for the admitted seven-frame controls
    # is I B P B I B P; do not derive the comparison from the worker's answer.
    b_types = tuple(i in (1, 3, 5) for i in range(len(frames)))
    want = {}
    for i, frame in enumerate(frames):
        want[("sequential", 0, i)] = frame["display"]
        want[("b-reference" if b_types[i] else "sequential-anchor", 0, i)] = frame["reference"]
        next_anchor = i + int(b_types[i])
        want[("seek-anchor", i, next_anchor)] = frames[next_anchor]["reference"]
        for j in range(i, next_anchor + 1):
            want[("seek", i, j)] = frames[j]["display"]
        if b_types[i]:
            want[("borrowed-prev", i, i - 1)] = frames[i - 1]["reference"]
            want[("borrowed-next", i, next_anchor)] = frames[next_anchor]["reference"]
    want[("replacement", 5, 5)] = frames[5]["display"]
    got = {}
    for row in rows:
        if "target" not in row:
            continue
        key = row["route"], row["target"], row["index"]
        if key in got:
            raise ValueError(f"duplicate worker evidence {key}")
        got[key] = row["sha256"]
    if got != want:
        raise ValueError([(key, want.get(key), got.get(key)) for key in sorted(set(got) | set(want))
                          if got.get(key) != want.get(key)])
    budget, = (row for row in rows if row["route"] == "admission")
    if (budget["source_count"] != 1 or budget["refusals"] != 4
            or not 0 < budget["high_water"] <= budget["limit"]):
        raise ValueError(f"wrong combined transport reservation evidence: {budget}")
    pcm_windows = [row for row in rows if row["route"] == "pcm-window"]
    if wanted_audio:
        original_pcm = b"".join(struct.pack("<h", i * 197 % 16384 - 8192) for i in range(11200))
        pcm, = (row for row in rows if row["route"] == "pcm")
        if pcm["samples"] != 11200 or pcm["sha256"] != wanted_audio or sha(original_pcm) != wanted_audio:
            raise ValueError("independently authored PCM changed")
        expected_samples = (0, 1599, 1600, 4799, 4800, 7999, 8000, 9600, 11199, 11200)
        if tuple(row["sample"] for row in pcm_windows) != expected_samples:
            raise ValueError("PCM witness offsets changed")
        for row in pcm_windows:
            start = row["sample"]
            count = min(64, 11200 - start)
            if row["count"] != count or row["sha256"] != sha(original_pcm[start * 2:(start + count) * 2]):
                raise ValueError(f"different SDK sample window at {start}")
    else:
        silent, = (row for row in rows if row["route"] == "silent")
        if silent["bytes"] != 0 or pcm_windows:
            raise ValueError("a silent witness produced fake audio")
    return len(got), len(pcm_windows), budget["high_water"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--candidate", type=Path, required=True)
    parser.add_argument("--case", action="append", metavar="ID=PATH", required=True)
    args = parser.parse_args()
    cases = sources()
    requested = {}
    for spec in args.case:
        raw_id, path = spec.split("=", 1)
        case_id = int(raw_id)
        # Never open a portrait or another file outside the pinned matrix.
        if case_id not in cases or case_id in requested:
            parser.error(f"LOT worker case {case_id} outside the pinned matrix or repeated")
        requested[case_id] = Path(path).resolve(strict=True)
    for case_id, fixture in requested.items():
        case = cases[case_id]
        if not 64 <= fixture.stat().st_size <= 2 * 1024 * 1024 or sha(fixture.read_bytes()) != case["sha256"]:
            raise ValueError(f"source is not the approved SDK witness {case_id}")
        for mode in FILTERS:
            result = subprocess.run((args.candidate.resolve(strict=True), fixture, mode),
                                    capture_output=True, text=True, timeout=90)
            if result.returncode or result.stderr:
                raise ValueError(f"native witness error for {case_id}/{mode}: {result.stderr}")
            rows = [json.loads(line) for line in result.stdout.splitlines()]
            output, windows, peak = check_rows(rows, case["profiles"][mode], case.get("pcm_sha256"))
            print(json.dumps(dict(id=case_id, fixture=case["name"], flags=int(mode), targets=7,
                                  sdk_surface_checks=output, pcm_windows=windows,
                                  witness_high_water=peak, cancelled=1, superseded=1)))
        if sha(fixture.read_bytes()) != case["sha256"]:
            raise ValueError(f"SDK witness {case_id} changed")


if __name__ == "__main__":
    main()
