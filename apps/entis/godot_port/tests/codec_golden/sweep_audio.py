#!/usr/bin/env python3
"""Compare all MIO members in the pinned original resource archives, offline."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from collections import Counter
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import tempfile
import time

from build_mio_oracle import ARCHIVE_SHA256, ORACLE_ID
from compare import capture_port, check_pin, hash_file, read_bounded
from inventory import Span, media_info, noa_entries, unique_table, sections

ARCHIVES = ("sound.noa", "voice.noa")
MAX_BATCH = 128
TARGET_BATCH_PCM = 72 << 20
FORMAT_FIELDS = ("version", "transformation", "architecture", "channels", "sample_rate", "bits")


def section_plan(path, source):
    """Preserve byte-identical SoundInf/SoundStm inputs; no repaired assets."""
    outer = unique_table(source, 64)
    header = unique_table(outer["Header"])["SoundInf"]
    chunks = [sec for tag, sec in sections(outer["Stream"]) if tag == "SoundStm"]
    if not 0 < len(chunks) <= 10000:
        raise ValueError("unexpected SoundStm chunk count")
    with path.open("xb") as out:
        out.write(header.read(0, 40))
        out.write(struct.pack("<I", len(chunks)))
        for sec in chunks:
            if not 0 < sec.size - 8 <= 8 << 20:
                raise ValueError("unexpected SoundStm size")
            out.write(sec.read(0, 8))
            out.write(struct.pack("<I", sec.size - 8))
            sec.sub(8, sec.size - 8).dump(out)


def batches(paths):
    for filename, path in paths.items():
        with path.open("rb") as f:
            arc = Span(f, 0, os.fstat(f.fileno()).st_size)
            batch, expected_size = [], 0
            for index, (_name, kind, stored, encoding, num_bytes) in enumerate(noa_entries(arc)):
                if kind != "mio":
                    continue
                if encoding != 0:
                    raise ValueError(f"{filename}:{index}: expected an uncompressed MIO member")
                media = stored.sub(0, num_bytes)
                meta = media_info(media, kind, detail=False)["audio"]
                frames = meta["declared_samples"]
                if frames != meta["chunk_samples_sum"] or not 0 < frames or meta["bits"] not in (8, 16):
                    raise ValueError(f"{filename}:{index}: SoundStm and SoundInf PCM declarations disagree")
                pcm_bytes = meta["channels"] * (meta["bits"] // 8) * frames
                if len(batch) == MAX_BATCH or (batch and expected_size + pcm_bytes > TARGET_BATCH_PCM):
                    yield filename, path, batch
                    batch, expected_size = [], 0
                expected_size += pcm_bytes
                batch.append((index, media.start, media.size, pcm_bytes, meta))
            if batch:
                yield filename, path, batch


def run_batch(batch, folder, oracle, codec, godot, expected_codec_hash):
    filename, path, entries = batch
    with tempfile.TemporaryDirectory(dir=folder, prefix="mio-batch-") as scratch:
        w = Path(scratch)
        jobs, pending = [], []
        with path.open("rb") as original:
            for index, start, length, expected_bytes, meta in entries:
                source = Span(original, start, length)
                encoded, plan, pcm, port = (w / f"{index}.{ext}" for ext in ("mio", "plan", "pcm", "port"))
                record = dict(case=f"{filename}:{index}", input_sha256=source.sha256(),
                              format=",".join(str(meta[k]) for k in FORMAT_FIELDS),
                              expected_bytes=expected_bytes, chunks=meta["chunk_count"])
                try:
                    with encoded.open("xb") as out:
                        source.dump(out)
                    section_plan(plan, source)
                    child = subprocess.run([str(oracle), str(plan), str(pcm)], check=False, timeout=35,
                                           cwd=w, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                           stderr=subprocess.PIPE)
                    if child.returncode or pcm.stat().st_size != expected_bytes:
                        record.update(status="oracle_failure", exit=child.returncode,
                                      message=child.stderr.decode(errors="replace")[:200])
                        pending.append((record, None, None))
                        continue
                    record["oracle_pcm_sha256"] = hash_file(pcm)
                    record["sample_frames"] = meta["declared_samples"]
                    jobs.append(dict(input=str(encoded), kind="mio", output=str(port)))
                    pending.append((record, port, meta))
                except (ValueError, OSError, subprocess.TimeoutExpired) as err:
                    record.update(status="harness_error", message=str(err)[:200])
                    pending.append((record, None, None))
        try:
            if jobs:
                port_hash, observations = capture_port(w, codec, godot, jobs)
                if port_hash != expected_codec_hash:
                    raise ValueError("candidate codec changed while the sweep was running")
            else:
                observations = []
        except (ValueError, OSError, subprocess.TimeoutExpired, subprocess.CalledProcessError) as err:
            observations = [dict(ok=False, error=str(err)[:200]) for _ in jobs]
        results = []
        actual = iter(observations)
        for row, port, meta in pending:
            if not port:
                results.append(row)
                continue
            observed = next(actual)
            if not observed.get("ok"):
                row.update(status="port_failure", message=observed.get("error", "?"))
            elif (observed["channels"], observed["sample_rate"], observed["bits_per_sample"]) != (
                    meta["channels"], meta["sample_rate"], meta["bits"]):
                row.update(status="port_bad_format", observed=observed)
            else:
                row["port_pcm_sha256"] = hash_file(port)
                row["port_bytes"] = port.stat().st_size
                row["status"] = "exact" if (row["port_pcm_sha256"] == row["oracle_pcm_sha256"]
                                            and row["port_bytes"] == row["expected_bytes"]) else "mismatch"
            results.append(row)
        return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game-root", type=Path, required=True)
    parser.add_argument("--work-root", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True, help="new private directory under work root")
    parser.add_argument("--godot", type=Path, required=True)
    parser.add_argument("--port-codec", type=Path, required=True)
    parser.add_argument("--port-commit", required=True)
    parser.add_argument("--oracle", type=Path, required=True)
    parser.add_argument("--oracle-metadata", type=Path, required=True)
    parser.add_argument("--workers", type=int, default=3)
    parser.add_argument("--committed-reference", action="store_true", help="require the full pinned PCM corpus digest")
    parser.add_argument("--census", type=Path, default=Path(__file__).with_name("active_census_v1.json"),
                        help="metadata-only pinned input archive digests")
    parser.add_argument("--reference", type=Path, default=Path(__file__).with_name("reference_full_mio_v1.json"))
    args = parser.parse_args()

    original = args.game_root.resolve(strict=True)
    work = args.work_root.resolve(strict=True)
    output = args.output.resolve()
    if work.is_relative_to(original) or not output.is_relative_to(work) or output.exists():
        parser.error("new output and scratch directory must stay outside original resources")
    if not (1 <= args.workers <= 6 and re.fullmatch("[0-9a-f]{40}", args.port_commit)):
        parser.error("expected 1–6 workers and a full port commit SHA")
    oracle = args.oracle.resolve(strict=True)
    codec = args.port_codec.resolve(strict=True)
    godot = args.godot.resolve(strict=True)
    provenance = json.loads(read_bounded(args.oracle_metadata))
    if provenance["id"] != ORACLE_ID or provenance["package_sha256"] != ARCHIVE_SHA256:
        parser.error("not the pinned independent ERISA source witness")
    check_pin(oracle, provenance["executable_sha256"])
    codec_hash = hash_file(codec)
    godot_hash = hash_file(godot)
    census = json.loads(read_bounded(args.census))
    if census["schema"] != "entis.codec.input-census.v1":
        parser.error("expected a pinned active input census")
    pins = {row["file"]: row for row in census["inputs"]}
    paths = {}
    for filename in ARCHIVES:
        path = (original / filename).resolve(strict=True)
        if not path.is_relative_to(original) or path.stat().st_size != pins[filename]["bytes"]:
            parser.error(f"unexpected original archive shape: {filename}")
        check_pin(path, pins[filename]["sha256"])
        paths[filename] = path

    t0 = time.monotonic()
    output.mkdir(mode=0o700)
    counts, by_format, by_archive = Counter(), {}, {}
    with (output / "cases.jsonl").open("x", encoding="utf-8") as out, ThreadPoolExecutor(
            max_workers=args.workers) as pool:
        actions = pool.map(lambda item: run_batch(item, output, oracle, codec, godot, codec_hash), batches(paths))
        for i, rows in enumerate(actions):
            for row in rows:
                counts[row["status"]] += 1
                by_format.setdefault(row["format"], Counter())[row["status"]] += 1
                entry = by_archive.setdefault(row["case"].split(":", 1)[0], Counter())
                entry["inputs"] += 1
                entry["chunks"] += row["chunks"]
                entry["pcm_bytes"] += row["expected_bytes"]
                entry["exact_inputs"] += row["status"] == "exact"
                out.write(json.dumps(row, separators=(",", ":")) + "\n")
            out.flush()
            if i % 5 == 0:
                print(f"batch {i}: {dict(counts)}", flush=True)

    expected = census["media"]["mio"]
    report = dict(schema="entis.codec.complete-mio-sweep.v1", oracle=provenance,
                  source_archives=[pins[x] for x in ARCHIVES],
                  port=dict(commit=args.port_commit, library_sha256=codec_hash, godot_sha256=godot_hash),
                  expected_mio_inputs=expected, counts=dict(counts), by_format=by_format, by_archive=by_archive,
                  batch_target_bytes=TARGET_BATCH_PCM, workers=args.workers, seconds=round(time.monotonic() - t0),
                  complete=sum(counts.values()) == expected,
                  cases_jsonl_sha256=hash_file(output / "cases.jsonl"))
    with (output / "summary.json").open("x", encoding="utf-8") as out:
        json.dump(report, out, indent=2)
        out.write("\n")
    print(json.dumps(report))
    exact = report["complete"] and counts.get("exact") == expected
    if args.committed_reference:
        reference = json.loads(read_bounded(args.reference))
        if reference["cases_jsonl_sha256"] != report["cases_jsonl_sha256"]:
            print("Recorded whole-corpus PCM/chunk summary digest changed")
            return 1
    return 0 if exact else 1


if __name__ == "__main__":
    raise SystemExit(main())
