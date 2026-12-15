#!/usr/bin/env python3
"""Compare two ordered private capture manifests. See docs/checkpoint-comparison.md."""
import argparse
import json
import math
import re
import sys
import wave
from array import array
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
KINDS = ("pixels", "pcm", "state")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def unique(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, "duplicate JSON key")
        result[key] = value
    return result


def finite(value):
    number = float(value)
    require(math.isfinite(number), "non-finite number")
    return number


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique,
                      parse_constant=finite, parse_float=finite)


def manifest(path):
    path = path.resolve()
    require(not path.is_relative_to(ROOT), "keep captures outside the checkout")
    doc = read_json(path)
    require(isinstance(doc, dict) and set(doc) == {"version", "checkpoints"}
            and type(doc["version"]) is int and doc["version"] == 1,
            "expected a version 1 manifest")
    rows = doc["checkpoints"]
    require(isinstance(rows, list) and rows, "empty or invalid checkpoints")
    entries = {}
    for row in rows:
        require(isinstance(row, dict) and not set(row).difference(("id", *KINDS)),
                "unknown checkpoint field")
        key = row.get("id")
        require(isinstance(key, str) and re.fullmatch(r"[A-Za-z0-9._-]+", key)
                and key not in entries, "invalid or duplicate checkpoint id")
        captures = {}
        for kind in KINDS:
            if kind not in row:
                continue
            name = row[kind]
            require(isinstance(name, str) and name and not Path(name).is_absolute(),
                    f"{key}: expected a relative {kind} path")
            item = (path.parent / name).resolve()
            require(item.is_relative_to(path.parent) and not item.is_relative_to(ROOT)
                    and item.is_file(), f"{key}: missing or out-of-tree {kind} capture")
            captures[kind] = item
        require(captures, f"{key}: checkpoint has no observations")
        entries[key] = captures
    return entries


def pixels(left, right, diagnostics=None):
    try:
        from PIL import Image
    except ImportError as exc:
        raise ValueError("pixel comparison requires Pillow") from exc

    def load(path):
        with path.open("rb") as source:
            header = source.read(30)
            source.seek(0)
            with Image.open(source, formats=["BMP", "PNG"]) as img:
                require(img.mode in {"RGB", "RGBA"} and getattr(img, "n_frames", 1) == 1
                        and "transparency" not in img.info,
                        "expected a single truecolor RGB/RGBA image without color key")
                if img.format == "PNG":
                    require(header[24] == 8 and header[25] in (2, 6), "expected 8-bit truecolor PNG")
                else:
                    require(int.from_bytes(header[28:30], "little") == 24,
                            "expected 24-bit BMP; export other depths as an explicit PNG")
                return img.copy()  # Keep raw channel values, including hidden RGB under alpha.

    a, b = load(left), load(right)
    if diagnostics is not None:
        diagnostics["wine_rgb565"] = wine_rgb565(a, b)
    return pixel_metrics(a, b)


def wine_rgb565(reference, candidate):
    """The reference must already be an expanded 16-bit display capture."""
    if reference.mode != "RGB" or candidate.mode != "RGB" or reference.size != candidate.size:
        return {"skipped": "requires two equally sized RGB frames"}
    # Truncate to 5/6/5 high bits, then replicate high bits into the low positions.
    rb = [(v & 0xf8) | (v >> 5) for v in range(256)]
    g = [(v & 0xfc) | (v >> 6) for v in range(256)]
    lut = rb + g + rb
    if reference.tobytes() != reference.point(lut).tobytes():
        return {"skipped": "reference contains values outside bit-replicated RGB565"}
    return pixel_metrics(reference, candidate.point(lut))


def pixel_metrics(a, b):
    from PIL import ImageChops

    shapes = [[*x.size, x.mode] for x in (a, b)]
    if shapes[0] != shapes[1]:
        return {"match": False, "shapes": shapes}
    delta = ImageChops.difference(a, b)
    bands = delta.split()
    peak = bands[0]
    for band in bands[1:]:
        peak = ImageChops.lighter(peak, band)
    count = a.width * a.height
    changed = count - peak.histogram()[0]
    total_error = sum((i % 256) * n for i, n in enumerate(delta.histogram()))
    return {"match": changed == 0, "shape": shapes[0], "changed_pixels": changed,
            "total_pixels": count, "bbox_exclusive": peak.getbbox(),
            "max_abs": peak.getextrema()[1], "mae": total_error / (count * len(bands))}


def pcm(left, right):
    def read(stream, frames):
        block = stream.readframes(frames)
        require(len(block) == frames * stream.getnchannels() * 2, "truncated or unaligned PCM")
        values = array("h", block)
        if sys.byteorder != "little":
            values.byteswap()
        return values

    with wave.open(str(left), "rb") as a, wave.open(str(right), "rb") as b:
        formats = []
        for stream in (a, b):
            require(stream.getcomptype() == "NONE" and stream.getsampwidth() == 2
                    and stream.getnframes() > 0 and stream.getframerate() > 0,
                    "expected nonempty, signed 16-bit PCM WAV")
            formats.append(dict(rate=stream.getframerate(), channels=stream.getnchannels(),
                                frames=stream.getnframes()))
        if formats[0] != formats[1]:
            return {"match": False, "formats": formats}
        channels, frames = a.getnchannels(), a.getnframes()
        first = None
        peak = changed = squares = 0
        for offset in range(0, frames, 8192):
            n = min(8192, frames - offset)
            for i, (x, y) in enumerate(zip(read(a, n), read(b, n))):
                if x == y:
                    continue
                if first is None:
                    first = {"frame": offset + i // channels, "channel": i % channels}
                error = abs(x - y)
                peak = max(peak, error)
                squares += error * error
                changed += 1
        require(not a.readframes(1) and not b.readframes(1), "partial trailing PCM frame")
        return {"match": changed == 0, **formats[0], "changed_samples": changed,
                "first_difference": first, "max_abs": peak,
                "rmse": math.sqrt(squares / (frames * channels))}


def state(left, right):
    # Compare selected semantic fields, not address ranges or serialized bytes.
    # Object key order is immaterial; arrays (stacks, channels, choices) are ordered.
    def differences(a, b, path):
        if type(a) is not type(b):
            yield path
        elif isinstance(a, dict):
            for k in sorted(a.keys() | b.keys()):
                child = path + "/" + k.replace("~", "~0").replace("/", "~1")
                if k not in a or k not in b:
                    yield child
                else:
                    yield from differences(a[k], b[k], child)
        elif isinstance(a, list):
            for i in range(max(len(a), len(b))):
                child = f"{path}/{i}"
                if i >= min(len(a), len(b)):
                    yield child
                else:
                    yield from differences(a[i], b[i], child)
        elif a != b:
            yield path

    a, b = read_json(left), read_json(right)
    require(all(isinstance(x, dict) and x for x in (a, b)), "state must be a nonempty semantic object")
    changed, paths = 0, []
    for path in differences(a, b, ""):
        changed += 1
        if changed <= 20:
            paths.append(path)
    return {"match": changed == 0, "changed_fields": changed, "first_paths": paths}


def compare_checkpoint(key, a, b, diagnose_wine_rgb565):
    entry = {"id": key}
    for kind, check in (("pixels", pixels), ("pcm", pcm), ("state", state)):
        if kind not in a and kind not in b:
            continue
        if kind not in a or kind not in b:
            entry[kind] = {"match": False, "missing": "reference" if kind not in a else "candidate"}
            continue
        if kind == "pixels" and diagnose_wine_rgb565:
            entry["diagnostics"] = {}
            entry[kind] = pixels(a[kind], b[kind], diagnostics=entry["diagnostics"])
        else:
            entry[kind] = check(a[kind], b[kind])
    entry["match"] = all(entry[k]["match"] for k in KINDS if k in entry)
    return entry


def first_difference(left, right, diagnose_wine_rgb565):
    """Do not search forward past a missing logical tick or shifted event."""
    from itertools import zip_longest

    report = {"scope": "ordered_prefix", "verified_prefix_count": 0,
              "first_difference": None, "checkpoints": []}
    for index, (a, b) in enumerate(zip_longest(left, right)):
        if a != b:
            report["first_difference"] = {
                "index": index, "kind": "checkpoint_order", "reference": a, "candidate": b,
            }
            break
        entry = compare_checkpoint(a, left[a], right[b], diagnose_wine_rgb565)
        if not entry["match"]:
            report["first_difference"] = {"index": index, "kind": "observation", **entry}
            report["checkpoints"].append(entry)
            break
        report["verified_prefix_count"] += 1
    report["match"] = report["first_difference"] is None
    return report


def compare(reference, candidate, *, diagnose_wine_rgb565=False, stop_first=False):
    left, right = manifest(reference), manifest(candidate)
    if stop_first:
        return first_difference(left, right, diagnose_wine_rgb565)
    report = {"order_matches": list(left) == list(right), "checkpoints": []}
    for key in dict.fromkeys([*left, *right]):
        report["checkpoints"].append(compare_checkpoint(
            key, left.get(key, {}), right.get(key, {}), diagnose_wine_rgb565))
    report["match"] = report["order_matches"] and all(row["match"] for row in report["checkpoints"])
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--diagnose-wine-rgb565", action="store_true",
                        help="also compare an expanded Wine RGB565 reference to a truncated "
                             "and bit-replicated RGB port (does not affect verdict)")
    parser.add_argument("--first-difference", action="store_true",
                        help="verify the ordered prefix and report only its first divergent observation")
    args = parser.parse_args()
    try:
        report = compare(args.reference, args.candidate,
                         diagnose_wine_rgb565=args.diagnose_wine_rgb565, stop_first=args.first_difference)
    except (OSError, ValueError, EOFError, wave.Error, RecursionError) as exc:
        print(f"Invalid capture ({type(exc).__name__}): {exc}", file=sys.stderr)
        return 2
    print(json.dumps(report, indent=2, allow_nan=False))
    return 0 if report["match"] else 1


if __name__ == "__main__":
    sys.exit(main())
