#!/usr/bin/env python3
"""Exhaustively compare archived ERI images with the original Win32 vendor SDK."""
import argparse
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import time

from compare import WIBO_BIN, capture_port, check_pin, digest, hash_file, read_bounded
from inventory import MAX_ASSET, Span, media_info, noa_entries, sections, unique_table


def shape(data):
    v = media_info(data, "eri", detail=False)["video"]
    frames = v["stored_picture_kinds"].get("I", 0)
    if not (frames > 0 and frames == sum(v["stored_picture_kinds"].values()) == v["declared_frames"]):
        raise ValueError("expected independently stored I pictures in this ERI corpus")
    return v, frames


def canonical_oracle(data, width, height, bits, pitch, channels):
    rgb = bytearray(width * height * channels)
    if bits == 8:
        gray = b"".join(data[k * pitch:k * pitch + width] for k in range(height))
        for i in range(3):
            rgb[i::3] = gray
    else:
        for i, c in enumerate((2, 1, 0, 3)[:channels]):
            rgb[i::channels] = data[c::4]
    return rgb


def oracle_eri(case, encoded, v, count, wibo, oracle):
    with encoded.open("rb") as f:
        blob = Span(f, 0, os.fstat(f.fileno()).st_size)
        top = unique_table(blob, 64)
        info = unique_table(top["Header"])["ImageInf"]
        frames = [part for tag, part in sections(top["Stream"]) if tag == "ImageFrm"]
        if len(frames) != count:
            raise ValueError("expected one payload for each independent picture")
        with (case / "image-input").open("xb") as out:
            out.write(info.read(0, 68))
            out.write(struct.pack("<I", count))
            for part in frames:
                out.write(struct.pack("<I", part.size))
                part.dump(out)
    result = subprocess.run([str(wibo), str(oracle)], cwd=case, timeout=30, check=True,
                            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    width, height, bits, pitch, fmt, frames = struct.unpack_from("<6I", result.stdout)
    expected_bits = 8 if v["bits"] == 8 else 32
    expected_pitch = (v["width"] * (expected_bits // 8) + 3) & ~3
    if (width, height, bits, pitch, fmt, frames) != (
            v["width"], abs(v["signed_height"]), expected_bits, expected_pitch, v["format"], count):
        raise ValueError("official image raster layout changed")
    frame_size = pitch * height
    if len(result.stdout) != 24 + frame_size * count:
        raise ValueError("official image data length changed")
    channels = 4 if fmt & 0x04000000 else 3
    hashes = []
    for i in range(count):
        data = result.stdout[24 + frame_size * i:24 + frame_size * (i + 1)]
        hashes.append(digest(canonical_oracle(data, width, height, bits, pitch, channels)))
    return hashes, channels


def port_images(path, width, height, frames, channels):
    rgba = read_bounded(path)
    stride = width * height * 4
    if len(rgba) != stride * frames:
        raise ValueError("candidate output not a full lossless image strip")
    hashes = []
    for i in range(frames):
        image = rgba[i * stride:(i + 1) * stride]
        if channels == 3:
            rgb = bytearray(width * height * 3)
            for c in range(3):
                rgb[c::3] = image[c::4]
        else:
            rgb = image
        hashes.append(digest(rgb))
    return hashes


def batches(paths, scope):
    for archive, records in scope.items():
        path = paths[archive]
        with path.open("rb") as f:
            entries = noa_entries(Span(f, 0, os.fstat(f.fileno()).st_size))
            batch, size = [], 0
            for record in records:
                v = record["metadata"]["video"]
                n = v["stored_picture_kinds"].get("I", 0)
                image_bytes = v["width"] * abs(v["signed_height"]) * 4 * n
                if not 0 < image_bytes <= MAX_ASSET or n != v["declared_frames"]:
                    raise ValueError("unexpected ERI frame dimensions")
                if batch and (len(batch) >= 40 or size + image_bytes > 48 << 20):
                    yield archive, path, batch
                    batch, size = [], 0
                i = record["media_index"]
                _name, kind, payload, encoding, unpacked = entries[i]
                if kind != "eri" or encoding != 0 or unpacked != record["unpacked_bytes"]:
                    raise ValueError("active raw ERI member changed")
                batch.append((i, payload.start, unpacked, v, n, record["input_sha256"]))
                size += image_bytes
            if batch:
                yield archive, path, batch


def raw_batch(job, a, output, codec_sha):
    archive, path, entries = job
    with tempfile.TemporaryDirectory(dir=output, prefix="raw-eri-") as tmp, path.open("rb") as f:
        work = Path(tmp)
        pending, jobs = [], []
        for idx, start, length, v, n, expect in entries:
            directory = work / str(idx)
            directory.mkdir()
            encoded = directory / "input.eri"
            with encoded.open("xb") as dest:
                Span(f, start, length).dump(dest)
            check_pin(encoded, expect)
            row = dict(case=f"{archive}:{idx}", input_sha256=expect, frames=n, width=v["width"],
                       height=abs(v["signed_height"]), file_bits=v["bits"],
                       format=v["format"], architecture=v["architecture"])
            try:
                gold, channels = oracle_eri(directory, encoded, v, n, a.wibo, a.oracle_eri)
            except (ValueError, struct.error, subprocess.CalledProcessError, subprocess.TimeoutExpired) as err:
                row.update(status="oracle_failure", message=str(err)[:200])
                pending.append((row, None, None))
                continue
            dest = directory / "port.rgba"
            row.update(channels=channels, oracle_frame_sha256=gold)
            pending.append((row, dest, gold))
            jobs.append(dict(input=str(encoded), kind="eri", output=str(dest)))
        got, observed = capture_port(work, a.port_codec, a.godot, jobs) if jobs else (codec_sha, [])
        if got != codec_sha:
            raise ValueError("candidate codec changed during the sweep")
        observed = iter(observed)
        rows = []
        for row, dest, expected in pending:
            rows.append(row)
            if dest is None:
                continue
            item = next(observed)
            if not item.get("ok"):
                row.update(status="port_failure", message=item.get("error", "?"))
                continue
            w, h, n = row["width"], row["height"], row["frames"]
            if (item["width"], item["height"]) != (w, h * n):
                row.update(status="port_shape_failure", port_width=item["width"], port_height=item["height"])
                continue
            actual = port_images(dest, w, h, n, row["channels"])
            matches = sum(x == y for x, y in zip(expected, actual, strict=True))
            row.update(status="exact" if matches == n else "mismatch", matched_frames=matches, port_frame_sha256=actual)
    return rows


def production_archive_capture(a, w, plan, codec_sha):
    scripts = w / "scripts"
    resources = w / "assets/codepages"
    scripts.mkdir()
    resources.mkdir(parents=True)
    for x in ("noa_archive.gd", "erisan_decoder.gd", "linux_sidecar.gd", "cp932_decoder.gd"):
        shutil.copyfile(a.port_root / "scripts" / x, scripts / x)
    shutil.copyfile(a.port_root / "assets/codepages/cp932.tbl", resources / "cp932.tbl")
    (w / "project.godot").write_text("config_version=5\n", encoding="utf-8")
    (w / "codec.gdextension").write_text(
        '[configuration]\nentry_symbol="yzk_codec_init"\ncompatibility_minimum="4.1"\n'
        '[libraries]\nlinux="res://libyzk_codec.so"\n', encoding="utf-8")
    (w / ".godot").mkdir()
    (w / ".godot/extension_list.cfg").write_text("res://codec.gdextension\n", encoding="utf-8")
    shutil.copyfile(a.port_codec, w / "libyzk_codec.so")
    check_pin(w / "libyzk_codec.so", codec_sha)
    args, output = w / "port-plan.json", w / "port-result.json"
    args.write_text(json.dumps(plan), encoding="utf-8")
    env = dict(PATH=os.defpath, HOME=str(w), XDG_CONFIG_HOME=str(w), XDG_CACHE_HOME=str(w), XDG_DATA_HOME=str(w))
    adapter = Path(__file__).with_name("inspect_noa_eri.gd").resolve()
    subprocess.run([str(a.godot), "--headless", "--path", str(w), "--script", str(adapter), "--",
                    str(args), str(output)], cwd=w, env=env, check=True, stdin=subprocess.DEVNULL, timeout=100)
    return json.loads(read_bounded(output))


def packed_comparison(a, output, paths, packed, codec_sha):
    with tempfile.TemporaryDirectory(dir=output, prefix="packed-eri-") as temporary:
        workspace = Path(temporary)
        expected, plan = [], []
        for i, (archive, records) in enumerate(packed.items()):
            w = workspace / f"archive-{i}"
            w.mkdir()
            shutil.copyfile(paths[archive], w / "resource.noa")
            (w / "resource.noa").chmod(0o400)
            with paths[archive].open("rb") as f:
                entries = noa_entries(Span(f, 0, os.fstat(f.fileno()).st_size))
                with (w / "extract-plan").open("xb") as out:
                    out.write(struct.pack("<I", len(records)))
                    for r in records:
                        name, kind, data, encoding, unpacked = entries[r["media_index"]]
                        if (kind != "eri" or encoding != 0x80000010 or name != r["entry"]
                                or data.sha256() != r["stored_sha256"] or unpacked != r["unpacked_bytes"]):
                            raise ValueError("compressed original corpus member changed")
                        encoded = name.encode("cp932")
                        out.write(struct.pack("<I", len(encoded)) + encoded + struct.pack("<I", unpacked))
            child = subprocess.run([str(a.wibo), str(a.oracle_noa)], cwd=w, check=True, timeout=30,
                                   stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            offset = 0
            for r in records:
                n, = struct.unpack_from("<I", child.stdout, offset)
                offset += 4
                data = child.stdout[offset:offset + n]
                offset += n
                if len(data) != n or n != r["unpacked_bytes"]:
                    raise ValueError("official NOA member payload incomplete")
                p = w / str(r["media_index"])
                p.mkdir()
                blob = p / "official.eri"
                blob.write_bytes(data)
                with blob.open("rb") as f:
                    v, frames = shape(Span(f, 0, n))
                sha, channels = oracle_eri(p, blob, v, frames, a.wibo, a.oracle_eri)
                case = f'{archive}:{r["media_index"]}'
                expected.append(dict(case=case, stored_sha256=r["stored_sha256"], unpacked_sha256=digest(data),
                                     frames=frames, width=v["width"], height=abs(v["signed_height"]),
                                     channels=channels, oracle_frame_sha256=sha))
                plan.append(dict(archive=str(paths[archive]), name=r["entry"], port_pixels=str(p / "port.rgba"),
                                 case=case))
            if offset != len(child.stdout):
                raise ValueError("trailing data in official NOA pipe")
        port = production_archive_capture(a, workspace, plan, codec_sha)
        for want, got, job in zip(expected, port, plan, strict=True):
            w, h, n = want["width"], want["height"], want["frames"]
            if want["case"] != got["case"] or (got["width"], got["height"]) != (w, h * n):
                raise ValueError("candidate NOA member returned the wrong shape or identity")
            result = port_images(Path(job["port_pixels"]), w, h, n, want["channels"])
            yield want | dict(port_unpacked_sha256=got["unpacked_sha256"], port_frame_sha256=result,
                              unpacked_exact=got["unpacked_sha256"] == want["unpacked_sha256"],
                              frames_exact=result == want["oracle_frame_sha256"])


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("game-root", "work-root", "output", "inventory", "godot", "port-codec", "port-root",
                "wibo", "oracle-eri", "oracle-noa"):
        p.add_argument("--" + key, type=Path, required=True)
    p.add_argument("--census", type=Path, default=Path(__file__).with_name("active_census_v1.json"))
    p.add_argument("--workers", type=int, default=3)
    p.add_argument("--committed-reference", action="store_true")
    a = p.parse_args()
    output = a.output.resolve()
    for attr in ("game_root", "work_root", "inventory", "godot", "port_codec", "port_root", "wibo",
                 "oracle_eri", "oracle_noa"):
        setattr(a, attr, getattr(a, attr).resolve(strict=True))
    if (a.work_root.is_relative_to(a.game_root) or not output.is_relative_to(a.work_root)
            or output.exists() or not 1 <= a.workers <= 6):
        p.error("use 1–6 workers and a new scratch output outside original resources")
    check_pin(a.wibo, WIBO_BIN)
    codec_sha = hash_file(a.port_codec)
    inv = json.loads(read_bounded(a.inventory))
    active = json.loads(read_bounded(a.census))
    if inv["inputs"] != active["inputs"]:
        p.error("detailed inventory must be generated from the pinned active archives")
    paths, raw, packed = {}, defaultdict(list), defaultdict(list)
    pins = {x["file"]: x["sha256"] for x in active["inputs"]}
    for r in inv["media"]:
        if r["format"] != "eri":
            continue
        filename = r["container"]
        if filename not in paths:
            path = (a.game_root / filename).resolve(strict=True)
            if not path.is_relative_to(a.game_root):
                p.error("archive must stay in the original resource root")
            check_pin(path, pins[filename])
            paths[filename] = path
        (raw if r["archive_encoding"] == 0 else packed)[filename].append(r)
    t0 = time.monotonic()
    output.mkdir(mode=0o700)
    counters, totals = Counter(), Counter()
    raw_path = output / "raw-cases.jsonl"
    packed_path = output / "packed-cases.jsonl"
    with raw_path.open("x", encoding="utf-8") as f, ThreadPoolExecutor(max_workers=a.workers) as pool:
        for i, result in enumerate(pool.map(lambda x: raw_batch(x, a, output, codec_sha), batches(paths, raw))):
            for row in result:
                f.write(json.dumps(row, separators=(",", ":")) + "\n")
                counters[row["status"]] += 1
                totals["frames"] += row["frames"]
                totals["exact_frames"] += row.get("matched_frames", 0)
                if row.get("channels") == 4:
                    totals["rgba_frames"] += row["frames"]
            if i % 10 == 0:
                print(f"raw batch {i}: {dict(counters)}", flush=True)
    with packed_path.open("x", encoding="utf-8") as f:
        packed_rows = list(packed_comparison(a, output, paths, packed, codec_sha))
        for row in packed_rows:
            f.write(json.dumps(row, separators=(",", ":")) + "\n")
    packed_exact = sum(r["frames_exact"] and r["unpacked_exact"] for r in packed_rows)
    report = dict(schema="entis.codec.legacy-complete-eri.v1", oracle_eri_sha256=hash_file(a.oracle_eri),
                  oracle_noa_sha256=hash_file(a.oracle_noa), candidate_sha256=codec_sha,
                  raw_counts=counters, raw_frames=totals, packed_count=len(packed_rows), packed_exact=packed_exact,
                  packed_frames=sum(x["frames"] for x in packed_rows),
                  raw_cases_jsonl_sha256=hash_file(raw_path), packed_cases_jsonl_sha256=hash_file(packed_path),
                  seconds=round(time.monotonic() - t0))
    (output / "summary.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report))
    if a.committed_reference:
        gold = json.loads(Path(__file__).with_name("legacy_complete_eri_v1.json").read_text(encoding="utf-8"))
        for axis in ("raw_cases_jsonl_sha256", "packed_cases_jsonl_sha256"):
            if report[axis] != gold[axis]:
                print(f"Reference evidence changed: {axis}")
                return 1
    return 0 if counters["exact"] == 2370 and totals["exact_frames"] == 3098 and packed_exact == 50 else 1


if __name__ == "__main__":
    raise SystemExit(main())
