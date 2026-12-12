#!/usr/bin/env python3
"""Generate ordinary lossless MIO fixtures with the independent Win32 encoder."""
import argparse
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile

from build_mio_oracle import ARCHIVE_SHA256, ORACLE_ID
from compare import WIBO_BIN, capture_port, check_pin, digest, hash_file, read_bounded
from inventory import MAGIC, Span

PCM16 = 16
PCM8 = 8


def section(tag, value):
    return struct.pack("<8sQ", tag.ljust(8, b" "), len(value)) + value


def convert_pcm8_to_s16(data):
    return b"".join(struct.pack("<h", (byte - 128) * 256) for byte in data)


def make_fixtures(data, folder):
    import io
    source = Span(io.BytesIO(data), 0, len(data))
    cases, offset = source.unpack("<I")[0], 4
    if cases != 4:
        raise ValueError("unexpected ordinary PCM case count")
    jobs = []
    for i in range(cases):
        info = source.read(offset, 40)
        offset += 40
        version, transform, arch, channels, rate, _blocks, _degree, frames, _lap, bits = struct.unpack("<10I", info)
        chunks, = source.unpack("<I", offset)
        offset += 4
        if (version, transform, arch, channels, rate, frames, bits, chunks) != (
                0x020100, 0x03020000, 0xFFFFFFFC, i % 2 + 1, 32000 if i < 2 else 48000,
                893, PCM8 if i < 2 else PCM16, 3):
            raise ValueError("unexpected ordinary PCM header")
        stream, oracle_plan, plain, sizes = [], [info, struct.pack("<I", chunks)], [], []
        for task in range(chunks):
            header = source.read(offset, 8)
            length, = source.unpack("<I", offset + 8)
            offset += 12
            chunk_version, flags, _reserved, samples = struct.unpack("<BBHI", header)
            if (chunk_version, flags, samples) != (1, 0 if task == 1 else 1, (127, 257, 509)[task]):
                raise ValueError("unexpected ordinary PCM chunk header")
            payload = source.read(offset, length)
            offset += length
            width, = source.unpack("<I", offset)
            offset += 4
            if width != samples * channels * (bits // 8):
                raise ValueError("generator did not preserve source PCM frames")
            plain.append(source.read(offset, width))
            offset += width
            stream.append(section(b"SoundStm", header + payload))
            oracle_plan += [header, struct.pack("<I", length), payload]
            sizes.append(samples)
        main = MAGIC + struct.pack("<I", 0x03000100) + bytes(4)
        main += b"Music Interleaved and Orthogonal transformed".ljust(48, b"\0")
        file_header = section(b"FileHdr", struct.pack("<5I", 0x020100, 0x100, 0, 0, 0))
        container = (main + section(b"Header", file_header + section(b"SoundInf", info))
                     + section(b"Stream", b"".join(stream)))
        encoded = folder / f"{i}.mio"
        encoded.write_bytes(container)
        plan = folder / f"{i}.oracle-plan"
        plan.write_bytes(b"".join(oracle_plan))
        jobs.append(dict(case=f"pcm{bits}-{rate}-{channels}ch", channels=channels, rate=rate, source_bits=bits,
                         frames=frames, chunk_frames=sizes, input_sha256=digest(container),
                         plain=b"".join(plain), encoded=encoded, plan=plan))
    if offset != len(data):
        raise ValueError("trailing vendor generator bytes")
    return jobs


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for item in ("wibo", "generator", "oracle", "oracle-metadata", "port-codec", "godot", "work-root", "output"):
        p.add_argument("--" + item, type=Path, required=True)
    a = p.parse_args()
    work = a.work_root.resolve(strict=True)
    out = a.output.resolve()
    if not out.is_relative_to(work) or out.exists():
        p.error("reports must be new files inside private scratch")
    check_pin(a.wibo, WIBO_BIN)
    provenance = json.loads(read_bounded(a.oracle_metadata))
    if provenance["id"] != ORACLE_ID or provenance["package_sha256"] != ARCHIVE_SHA256:
        p.error("expected the independently pinned vendor PCM decoder")
    check_pin(a.oracle, provenance["executable_sha256"])

    with tempfile.TemporaryDirectory(dir=work, prefix="official-mio-variants-") as temp:
        w = Path(temp)
        generated = subprocess.run([str(a.wibo.resolve()), str(a.generator.resolve())], cwd=w,
                                   capture_output=True, check=True, stdin=subprocess.DEVNULL, timeout=15).stdout
        witnesses = make_fixtures(generated, w)
        tasks = []
        for i, record in enumerate(witnesses):
            pcm = w / f"{i}.oracle-pcm"
            subprocess.run([str(a.oracle.resolve()), str(record.pop("plan")), str(pcm)], cwd=w,
                           check=True, stdin=subprocess.DEVNULL, timeout=15)
            official = read_bounded(pcm)
            plain = record["plain"]
            if official != plain:
                raise ValueError("vendor decoder didn't losslessly round-trip its own generated samples")
            record["official_pcm_sha256"] = digest(official)
            tasks.append(dict(input=str(record.pop("encoded")), kind="mio", output=str(w / f"{i}.port-pcm")))
        codec_sha, observed = capture_port(w, a.port_codec, a.godot, tasks)
        for record, got, task in zip(witnesses, observed, tasks, strict=True):
            plain = record.pop("plain")
            record["status"] = "candidate_rejected"
            if not got.get("ok", False):
                record["candidate_error"] = got.get("error", "unknown")
                continue
            actual = read_bounded(Path(task["output"]))
            record.update(port_pcm_sha256=digest(actual), port_bits=got["bits_per_sample"],
                          port_frames=len(actual) * 8 // got["bits_per_sample"] // got["channels"])
            if (got["sample_rate"], got["channels"]) != (record["rate"], record["channels"]):
                record["status"] = "candidate_metadata_mismatch"
            elif got["bits_per_sample"] == record["source_bits"] and actual == plain:
                record["status"] = "native_pcm_exact"
            elif (record["source_bits"] == PCM8 and got["bits_per_sample"] == PCM16
                  and actual == convert_pcm8_to_s16(plain)):
                record["status"] = "unsigned_pcm8_normalized_exactly_to_signed_pcm16"
            else:
                record["status"] = "candidate_pcm_mismatch"
    report = dict(schema="entis.codec.officially-generated-lossless-mio-variants.v1", synthetic=True,
                  oracle_encoder_sha256=hash_file(a.generator), oracle_decoder=provenance,
                  generated_bundle_sha256=digest(generated), candidate_codec_sha256=codec_sha, cases=witnesses)
    with out.open("x", encoding="utf-8") as f:
        json.dump(report, f, indent=2)
        f.write("\n")
    for result in witnesses:
        print(result["case"], result["status"], result.get("candidate_error", ""))
    return int(any(x["status"] != "native_pcm_exact" for x in witnesses))


if __name__ == "__main__":
    raise SystemExit(main())
