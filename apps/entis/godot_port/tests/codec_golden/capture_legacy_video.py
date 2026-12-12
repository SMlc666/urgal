#!/usr/bin/env python3
"""Stream legacy official MEI rasters to RGB hashes without saving any frames."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
from threading import Timer

from compare import WIBO_BIN, check_pin, digest, hash_file, read_bounded
from inventory import Span, sections, unique_table

MEI_SHA256 = "9509dc23f0060f0ac98b67a3d7c3331bc0a0efc95450c8e0f311c51c592bf137"
PROFILE = {"auto": 0, "scalar": 1, "mmx": 2}
FLAGS = {"default": 0, "off": 0x0400, "forced": 0x0800}
WIDTH, HEIGHT, STRIDE = 800, 600, 3200


def to_rgb(data):
    if len(data) != HEIGHT * STRIDE:
        raise ValueError("short Win32 raster")
    rgb = bytearray(WIDTH * HEIGHT * 3)
    rgb[0::3] = data[2::4]
    rgb[1::3] = data[1::4]
    rgb[2::3] = data[0::4]
    return rgb


def row(index, source, display, reference, dslot=None, rslot=None):
    result = dict(index=index, kind=source[0], stream_section=source[1],
                  frame_flags=source[2].read(1, 1)[0])
    if dslot is not None:
        result.update(display_slot=dslot, reference_slot=rslot)
    result["display_rgb_sha256"] = digest(display)
    result["reference_rgb_sha256"] = digest(reference)
    return result


def capture(a, original, work):
    with tempfile.TemporaryDirectory(dir=work, prefix="legacy-mei-video-") as temp:
        w = Path(temp)
        movie = w / "opening.mei"
        shutil.copyfile(original, movie)
        check_pin(movie, MEI_SHA256)
        movie.chmod(0o400)
        with original.open("rb") as game:
            container = Span(game, 0, original.stat().st_size)
            outer = unique_table(container, 64)
            header = unique_table(outer["Header"])
            image_inf = header["ImageInf"]
            if image_inf.unpack("<IIIIIiI") != (131584, 1, 4294967295, 1, WIDTH, -HEIGHT, 32):
                raise ValueError("unexpected ImageInf format/orientation")
            declared = header["FileHdr"].unpack("<I", 12)[0]
            frames = []
            for index, (tag, body) in enumerate(sections(outer["Stream"])):
                if tag == "ImageFrm":
                    frames.append(("I", index, body))
                elif tag == "DiffeFrm":
                    frames.append(("B" if body.read(1, 1)[0] & 2 else "P", index, body))
            if len(frames) != 2520 or declared != 2521:
                raise ValueError("unexpected number of authored picture records")
            rows, counts, terminal = [], Counter(), None
            display_digest, reference_digest = hashlib.sha256(), hashlib.sha256()
            selection = struct.pack("<3I", FLAGS[a.filter], PROFILE[a.profile], len(frames))
            (w / "frame-plan.bin").write_bytes(selection)
            with (w / "stderr").open("xb") as errors:
                child = subprocess.Popen([str(a.wibo), str(a.animation)], cwd=w, stdout=subprocess.PIPE,
                                         stderr=errors, stdin=subprocess.DEVNULL)
                deadline = Timer(240, lambda: (child.poll() is None and child.kill()))
                deadline.start()
                try:
                    for i, source in enumerate(frames):
                        record = child.stdout.read(44)
                        if len(record) != 44:
                            raise ValueError(f"official playback ended before capture {i}")
                        v, index, width, height, bpp, pitch, fmt, mode, dslot, rslot, cpu = struct.unpack("<11I", record)
                        if index != i or mode != FLAGS[a.filter] | 1:
                            raise ValueError("unexpected Win32 playback cursor/profile")
                        if v == 3:
                            terminal = dict(step=i, current_index=dslot, declared_frame_count=rslot)
                            break
                        if (v, width, height, bpp, pitch, fmt) != (2, WIDTH, HEIGHT, 32, STRIDE, 1):
                            raise ValueError("unexpected Win32 playback output layout")
                        disp = to_rgb(child.stdout.read(HEIGHT * STRIDE))
                        ref = to_rgb(child.stdout.read(HEIGHT * STRIDE))
                        display_digest.update(disp)
                        reference_digest.update(ref)
                        rows.append(row(index, source, disp, ref, dslot, rslot))
                        counts[source[0]] += 1
                        if disp != ref:
                            counts[source[0] + "_distinct_display"] += 1
                    if child.stdout.read(1) or child.wait(timeout=5):
                        raise ValueError("unexpected Win32 exit or trailing stream data")
                finally:
                    deadline.cancel()
                    if child.poll() is None:
                        child.kill()
                        child.wait()
            if len(rows) != 2519 or terminal != dict(step=2519, current_index=2520, declared_frame_count=2521):
                raise ValueError("official playback terminal profile changed")
            direct = None
            if a.profile == "auto" and a.filter == "off":
                last = frames[-1]
                if last[0] != "I":
                    raise ValueError("unplayed tail record is not an independently decodable I picture")
                with (w / "frame-input").open("xb") as f:
                    f.write(image_inf.read(0, 68))
                    f.write(struct.pack("<I", last[2].size))
                    last[2].dump(f)
                subprocess.run([str(a.wibo), str(a.direct_intra)], cwd=w, stdin=subprocess.DEVNULL,
                               check=True, timeout=15)
                last_rgb = to_rgb(read_bounded(w / "frame-bgra"))
                direct = row(2519, last, last_rgb, last_rgb)
            check_pin(original, MEI_SHA256)
    return rows, direct, dict(
        schema="entis.codec.legacy-win32-mei-video.v1", source_sha256=MEI_SHA256,
        source_archive_sha256="c923f6fb8661d005a76336a997c43598dd09b77155db6eebfc2aa8cb408cb6ad",
        playback_executable_sha256=hash_file(a.animation), direct_executable_sha256=hash_file(a.direct_intra),
        cpu_features=cpu, profile=a.profile, filter=a.filter, layout="800x600 top-down RGB8; excludes alpha",
        stored_pictures=len(frames), reported_total=declared, playback_pictures=len(rows),
        counts=counts, terminal_cursor=terminal, sequential_display_root_sha256=display_digest.hexdigest(),
        sequential_reference_root_sha256=reference_digest.hexdigest())


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--movie", type=Path, required=True)
    p.add_argument("--work-root", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True, help="new directory for metadata only")
    p.add_argument("--wibo", type=Path, required=True)
    p.add_argument("--animation", type=Path, required=True)
    p.add_argument("--direct-intra", type=Path, required=True)
    p.add_argument("--profile", choices=PROFILE, default="auto")
    p.add_argument("--filter", choices=FLAGS, default="off")
    a = p.parse_args()
    original = a.movie.resolve(strict=True)
    work = a.work_root.resolve(strict=True)
    out = a.output.resolve()
    for key in ("wibo", "animation", "direct_intra"):
        setattr(a, key, getattr(a, key).resolve(strict=True))
    if (not out.is_relative_to(work) or out.exists() or work.is_relative_to(original.parent)):
        p.error("new work/output must be outside original resource directory")
    check_pin(a.wibo, WIBO_BIN)
    check_pin(original, MEI_SHA256)
    rows, direct, summary = capture(a, original, work)
    out.mkdir(mode=0o700)
    with (out / "playback_sha.jsonl").open("x", encoding="utf-8") as f:
        for result in rows:
            f.write(json.dumps(result, separators=(",", ":")) + "\n")
    summary["playback_sha_jsonl_sha256"] = hash_file(out / "playback_sha.jsonl")
    if direct:
        intra = [x | {"qualified_by": "official-playback-no-loop"} for x in rows if x["kind"] == "I"]
        intra.append(direct | {"qualified_by": "direct-official-intra-no-loop-not-playback"})
        path = out / "intra_sha.jsonl"
        with path.open("x", encoding="utf-8") as f:
            for result in intra:
                f.write(json.dumps(result, separators=(",", ":")) + "\n")
        summary["intra_sha_jsonl_sha256"] = hash_file(path)
    with (out / "summary.json").open("x", encoding="utf-8") as f:
        json.dump(summary, f, indent=2)
        f.write("\n")
    print(json.dumps(summary))


if __name__ == "__main__":
    main()
