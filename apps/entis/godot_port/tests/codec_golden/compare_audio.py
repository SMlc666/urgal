#!/usr/bin/env python3
"""Compare the native port with pinned independent PCM, one original chunk at a time."""
import argparse
from array import array
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile

from build_mio_oracle import ARCHIVE_SHA256, ORACLE_ID
from compare import capture_port, check_pin, digest, hash_file, read_bounded
from inventory import MAGIC, MAX_ASSET, Span, media_info, noa_entries, sections, unique_table

DEFAULT_CASES = ("sound.noa:0", "sound.noa:22", "sound.noa:34", "sound.noa:38",
                 "sound.noa:81", "sound.noa:121", "voice.noa:0", "opening.mei")


def extract_case(root, case, folder, index):
    archive, sep, case_index = case.partition(":")
    path = (root / archive).resolve(strict=True)
    if not path.is_relative_to(root) or not path.is_file() or path.suffix != (".noa" if sep else ".mei"):
        raise ValueError("case must be an original MIO archive member or a MEI file inside root")
    kind = "mio" if sep else "mei"
    plan = folder / f"{index}.oracle-input"
    pcm = folder / f"{index}.oracle-pcm"
    with path.open("rb") as f:
        payload = Span(f, 0, os.fstat(f.fileno()).st_size)
        if sep:
            entries = noa_entries(payload)
            idx = int(case_index)
            if not 0 <= idx < len(entries):
                raise ValueError("case index outside archive")
            _name, found_kind, stored, encoding, unpacked = entries[idx]
            if found_kind != "mio" or encoding != 0:
                raise ValueError("this witness requires raw MIO archive members")
            payload = stored.sub(0, unpacked)
            path = folder / f"{index}.mio"
            with path.open("xb") as original:
                payload.dump(original)
        if payload.size > MAX_ASSET:
            raise ValueError("audio input outside private witness budget")
        info = media_info(payload, kind, detail=True)
        outer = unique_table(payload, 64)
        header = unique_table(outer["Header"])["SoundInf"]
        chunks = [x for tag, x in sections(outer["Stream"]) if tag == "SoundStm"]
        if not 0 < len(chunks) <= 10000:
            raise ValueError("SoundStm chunk count outside private witness budget")
        with plan.open("xb") as output:
            output.write(header.read(0, 40))
            output.write(struct.pack("<I", len(chunks)))
            for chunk in chunks:
                if not 0 < chunk.size - 8 <= 8 << 20:
                    raise ValueError("SoundStm size outside private witness budget")
                output.write(chunk.read(0, 8))
                output.write(struct.pack("<I", chunk.size - 8))
                chunk.sub(8, chunk.size - 8).dump(output)
        adapted = None
        if kind == "mei":
            # Diagnostic only: access the port's full intermediate PCM without
            # the MEI API's final trim. SoundInf and every SoundStm stay intact.
            title = MAGIC + struct.pack("<I", 0x03000100) + bytes(4)
            title += b"Music Interleaved and Orthogonal".ljust(48, b"\0")
            adapted = folder / f"{index}.mio"
            with adapted.open("xb") as output:
                output.write(title)
                output.write(struct.pack("<8sQ", b"Header  ", 16 + header.size))
                output.write(struct.pack("<8sQ", b"SoundInf", header.size))
                header.dump(output)
                output.write(struct.pack("<8sQ", b"Stream  ", sum(16 + x.size for x in chunks)))
                for chunk in chunks:
                    output.write(struct.pack("<8sQ", b"SoundStm", chunk.size))
                    chunk.dump(output)
    job = dict(input=str(path), kind=kind, output=str(folder / f"{index}.port-pcm"))
    adaptation = None if adapted is None else dict(input=str(adapted), kind="mio", output=str(folder / f"{index}.diagnostic-pcm"))
    audio = info["audio"]
    if audio["chunk_samples_sum"] != audio["declared_samples"] or audio["bits"] not in (8, 16):
        raise ValueError("this witness requires the per-chunk lengths to exactly cover the declared PCM")
    return dict(case=case, input_sha256=hash_file(path), audio=audio), info["sound_chunks"], plan, pcm, job, adaptation


def pcm_values(data, bits):
    integers = array("B" if bits == 8 else "h", data)
    if bits != 8 and sys.byteorder != "little":
        integers.byteswap()
    return integers


def compare_pcm(reference, port, bits, channels):
    if bits not in (8, 16) or channels not in (1, 2):
        raise ValueError("unsupported oracle PCM layout")
    stride = (bits // 8) * channels
    if not reference or len(reference) % stride or len(port) % stride:
        raise ValueError("bad PCM sample/channel layout")
    ref, got = pcm_values(reference, bits), pcm_values(port, bits)
    delta_count, max_error, first = 0, 0, None
    for index, (a, b) in enumerate(zip(ref, got)):
        if a != b:
            if first is None:
                first = dict(frame=index // channels, channel=index % channels)
            delta_count += 1
            max_error = max(max_error, abs(a - b))
    return dict(exact=reference == port, overlapping_samples_differing=delta_count,
                max_absolute_sample_error=max_error, first_sample_difference=first,
                oracle_frames=len(reference) // stride, port_frames=len(port) // stride,
                port_extra_frames=max(0, len(port) - len(reference)) // stride,
                port_missing_frames=max(0, len(reference) - len(port)) // stride)


def chunk_report(chunks, expected, pcm, stride, block_width=1):
    if stride <= 0 or block_width <= 0:
        raise ValueError("invalid PCM geometry")
    expected_pos = pcm_pos = 0
    evidence = []
    for index, chunk in enumerate(chunks):
        frames = chunk["samples"]
        if frames <= 0:
            raise ValueError("empty SoundStm PCM")
        padded = (frames + block_width - 1) // block_width * block_width
        length = frames * stride
        vendor = expected[expected_pos:expected_pos + length]
        if len(vendor) != length:
            raise ValueError("vendor PCM is shorter than declared")
        projected = pcm[pcm_pos:pcm_pos + length]
        evidence.append(dict(index=index, stream_section=chunk["stream_section"], flags=chunk["flags"],
                             first_frame=expected_pos // stride, frames=frames, oracle_sha256=digest(vendor),
                             port_sha256=digest(projected) if len(projected) == length else None,
                             exact=vendor == projected))
        expected_pos += length
        pcm_pos += padded * stride
    if expected_pos != len(expected):
        raise ValueError("vendor PCM is longer than declared")
    return evidence, pcm_pos == len(pcm)


def same_oracle_evidence(reference, observed):
    expected_rows, actual_rows = reference["evidence"], observed["evidence"]
    if not len(expected_rows) == len(actual_rows):
        return False
    for want, got in zip(expected_rows, actual_rows, strict=True):
        if any(want.get(k) != got.get(k) for k in ("case", "input_sha256", "audio", "oracle_pcm_sha256")):
            return False
        timing = ("index", "stream_section", "flags", "first_frame", "frames", "oracle_sha256")
        if [[x[k] for k in timing] for x in want["chunks"]] != [[x[k] for k in timing] for x in got["chunks"]]:
            return False
    return True


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--godot", type=Path, required=True)
    p.add_argument("--port-codec", type=Path, required=True)
    p.add_argument("--port-commit", required=True)
    p.add_argument("--port-label", default="committed")
    p.add_argument("--game-root", type=Path, required=True)
    p.add_argument("--work-root", type=Path, required=True)
    p.add_argument("--oracle", type=Path, required=True)
    p.add_argument("--oracle-metadata", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True, help="new metadata-only result")
    group = p.add_mutually_exclusive_group()
    group.add_argument("--case", action="append", help="MIO archive.noa:media_index or a MEI file")
    group.add_argument("--committed-reference", action="store_true", help="require matching golden PCM and chunk timing")
    a = p.parse_args()
    cases = a.case or DEFAULT_CASES
    original = a.game_root.resolve(strict=True)
    work = a.work_root.resolve(strict=True)
    out = a.output.resolve()
    if any(x.is_relative_to(original) for x in (out, work)) or out.exists():
        p.error("output must be new; work/output must not modify original resources")
    if not re.fullmatch("[0-9a-f]{40}", a.port_commit) or not 1 <= len(set(cases)) == len(cases) <= 32:
        p.error("expected a full commit and 1–32 unique cases")
    provenance = json.loads(read_bounded(a.oracle_metadata))
    if provenance["id"] != ORACLE_ID or provenance["package_sha256"] != ARCHIVE_SHA256:
        p.error("expected the pinned independent ERISA source witness")
    check_pin(a.oracle, provenance["executable_sha256"])
    with tempfile.TemporaryDirectory(dir=work, prefix="codec-golden-pcm-") as temp:
        folder = Path(temp)
        jobs, pending = [], []
        for i, case in enumerate(cases):
            row, chunks, plan, pcm, job, adaptation = extract_case(original, case, folder, i)
            subprocess.run([str(a.oracle.resolve()), str(plan), str(pcm)], check=True, timeout=35,
                           cwd=folder, stdin=subprocess.DEVNULL)
            pending.append((row, chunks, pcm, len(jobs)))
            jobs.append(job)
            if adaptation:
                jobs.append(adaptation)
        port_bin, observations = capture_port(folder, a.port_codec, a.godot, jobs)
        evidence = []
        for row, chunks, reference, index in pending:
            audio = row["audio"]
            port = observations[index]
            raw = read_bounded(reference)
            stride = audio["channels"] * (audio["bits"] // 8)
            decoded = b""
            if (port.get("ok") and (port["channels"], port["sample_rate"], port["bits_per_sample"])
                    == (audio["channels"], audio["sample_rate"], audio["bits"])):
                decoded = read_bounded(Path(jobs[index]["output"]))
            row["oracle_pcm_sha256"] = digest(raw)
            row["port_pcm_sha256"] = digest(decoded) if decoded else None
            row["port_status"] = "decoded_pcm" if decoded else "missing_or_wrong_format"
            row["comparison"] = compare_pcm(raw, decoded, audio["bits"], audio["channels"])
            row["chunks"], _ = chunk_report(chunks, raw, decoded, stride)
            if jobs[index]["kind"] == "mei" and observations[index + 1].get("ok"):
                untrimmed = read_bounded(Path(jobs[index + 1]["output"]))
                block = 1 << audio["subband_degree"] if audio["transformation"] in (5, 261) else 1
                alignment = block if len(untrimmed) != len(raw) else 1
                aligned, whole = chunk_report(chunks, raw, untrimmed, stride, alignment)
                row["padding_diagnostic"] = dict(
                    intermediate_frames=len(untrimmed) // stride, rounding_alignment_frames=alignment,
                    current_api_is_intermediate_prefix=bool(decoded) and untrimmed.startswith(decoded),
                    intermediate_consumed=whole, declared_chunks_exact=sum(x["exact"] for x in aligned))
            evidence.append(row)
    report = dict(schema="entis.codec.pcm-witness.v1", oracle=provenance,
                  port=dict(base_commit=a.port_commit, label=a.port_label, library_sha256=port_bin,
                            godot_sha256=hash_file(a.godot)),
                  evidence=evidence, complete_corpus=False)
    with out.open("x", encoding="utf-8") as stream:
        json.dump(report, stream, indent=2)
        stream.write("\n")
    for item in evidence:
        row = item["comparison"]
        print(f'{item["case"]}: exact={row["exact"]}, frames {row["port_frames"]}/{row["oracle_frames"]}, '
              f'overlapping samples differing={row["overlapping_samples_differing"]}, '
              f'first differing sample={row["first_sample_difference"]}')
    if a.committed_reference:
        gold = json.loads(Path(__file__).with_name("reference_pcm_v1.json").read_text(encoding="utf-8"))
        if not same_oracle_evidence(gold, report):
            print("Recorded PCM golden or timing changed", file=sys.stderr)
            return 1
    return 0 if all(x["comparison"]["exact"] for x in evidence) else 1


if __name__ == "__main__":
    raise SystemExit(main())
