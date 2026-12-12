#!/usr/bin/env python3
"""Independent original Win32 ERI verification of the unmodified backup only."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import re
import time

from compare import WIBO_BIN, check_pin, hash_file, read_bounded
from sweep_legacy_eri import batches, raw_batch

BIN_NAME = "data1.noa"
EXPECTED_SHA = "8956763db9c6e1559d5c19d376c6b6960bf3a629dace4ace90a39e474d88975b"
EXPECTED_SIZE = 278776268


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ("backup-root", "inventory", "godot", "port-codec", "wibo", "oracle-eri", "work-root", "output"):
        p.add_argument("--" + arg, type=Path, required=True)
    p.add_argument("--port-commit", required=True)
    p.add_argument("--workers", type=int, default=3)
    p.add_argument("--committed-reference", action="store_true")
    a = p.parse_args()
    out = a.output.resolve()
    for attr in ("backup_root", "inventory", "godot", "port_codec", "wibo", "oracle_eri", "work_root"):
        setattr(a, attr, getattr(a, attr).resolve(strict=True))
    if not (1 <= a.workers <= 6 and re.fullmatch("[0-9a-f]{40}", a.port_commit)):
        p.error("expected 1–6 workers and a full port commit")
    if a.work_root.is_relative_to(a.backup_root) or not out.is_relative_to(a.work_root) or out.exists():
        p.error("new output and work must stay outside the backup archive")
    backup = (a.backup_root / BIN_NAME).resolve(strict=True)
    if not backup.is_relative_to(a.backup_root) or backup.stat().st_size != EXPECTED_SIZE:
        p.error("expected the separately supplied unmodified original archive, not the active data1")
    check_pin(a.wibo, WIBO_BIN)
    check_pin(backup, EXPECTED_SHA)
    inv = json.loads(read_bounded(a.inventory))
    inputs = [dict(file=BIN_NAME, bytes=EXPECTED_SIZE, sha256=EXPECTED_SHA)]
    if inv["inputs"] != inputs:
        p.error("inventory must be generated for the unmodified original archive only")
    rows = inv["media"]
    if len(rows) != 449 or inv["metadata_gaps"] or any(r["format"] != "eri" or r["archive_encoding"] for r in rows):
        p.error("unexpected backup media census")
    path = out / "cases.jsonl"
    out.mkdir(mode=0o700)
    code_sha = hash_file(a.port_codec)
    t0 = time.monotonic()
    counts, frames = Counter(), Counter()
    with path.open("x", encoding="utf-8") as evidence, ThreadPoolExecutor(max_workers=a.workers) as pool:
        groups = batches({BIN_NAME: backup}, {BIN_NAME: rows})
        for result in pool.map(lambda job: raw_batch(job, a, out, code_sha), groups):
            for row in result:
                counts[row["status"]] += 1
                frames["total"] += row["frames"]
                frames["exact"] += row.get("matched_frames", 0)
                frames["rgba"] += row["frames"] if row.get("channels") == 4 else 0
                evidence.write(json.dumps(row, separators=(",", ":")) + "\n")
    check_pin(backup, EXPECTED_SHA)
    summary = dict(schema="entis.codec.unmodified-data1-rgba-witness.v1", inputs=inputs,
                   scope="unmodified original data1.noa only; exclude active patched data1 and other files",
                   oracle_eri_sha256=hash_file(a.oracle_eri), port_commit=a.port_commit,
                   port_codec_sha256=code_sha, godot_sha256=hash_file(a.godot), counts=counts, frames=frames,
                   cases_jsonl_sha256=hash_file(path), seconds=round(time.monotonic() - t0))
    (out / "summary.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(summary))
    if a.committed_reference:
        ref = json.loads(Path(__file__).with_name("legacy_original_data1_v1.json").read_text(encoding="utf-8"))
        if summary["cases_jsonl_sha256"] != ref["cases_jsonl_sha256"]:
            print("Unmodified data1 case evidence did not match")
            return 1
    return 0 if counts["exact"] == 449 and frames["exact"] == frames["total"] == 1177 else 1


if __name__ == "__main__":
    raise SystemExit(main())
