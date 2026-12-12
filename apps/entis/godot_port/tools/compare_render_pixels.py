#!/usr/bin/env python3
"""Compare explicitly registered, lossless RGB capture regions.

Registration is supplied per image. We never shift, rescale, color-correct or
search for a better match. The report contains hashes and aggregate errors only.
"""

import argparse
import hashlib
from io import BytesIO
import json
from pathlib import Path

from PIL import Image, ImageChops

MAX_EDGE = 4096
MAX_PNG_BYTES = 32 << 20
MAX_PIXELS = 8_388_608
MAX_CASES = 32


def _pair(value, label, lo, hi):
    if not isinstance(value, list) or len(value) != 2:
        raise ValueError(f"{label}: expected two integers")
    if any(type(v) is not int or not lo <= v <= hi for v in value):
        raise ValueError(f"{label}: expected two integers in [{lo}, {hi}]")
    return tuple(value)


def _load_capture(base, capture, extent):
    if not isinstance(capture, dict):
        raise ValueError("expected a capture object")
    path = base / capture["png"]
    if path.stat().st_size > MAX_PNG_BYTES:
        raise ValueError(f"{path.name}: PNG file exceeds capture budget")
    xy = _pair(capture["xy"], "capture origin", 0, MAX_EDGE - 1)
    # Open from the exact bytes we hash, avoiding a mixed identity/read if a
    # capture job is still exporting the file.
    with path.open("rb") as handle:
        payload = handle.read(MAX_PNG_BYTES + 1)
    if len(payload) > MAX_PNG_BYTES:
        raise ValueError(f"{path.name}: PNG file exceeds capture budget")
    sha = hashlib.sha256(payload).hexdigest()
    if sha != capture["sha256"]:
        raise ValueError(f"{path.name}: capture does not match its recorded SHA-256")
    with Image.open(BytesIO(payload), formats=["PNG"]) as image:
        width, height = image.size
        if width < 1 or height < 1 or width > MAX_EDGE or height > MAX_EDGE or width * height > MAX_PIXELS:
            raise ValueError(f"{path.name}: PNG dimensions exceed capture budget")
        if getattr(image, "n_frames", 1) != 1:
            raise ValueError(f"{path.name}: expected static PNG")
        end_x, end_y = xy[0] + extent[0], xy[1] + extent[1]
        if end_x > width or end_y > height:
            raise ValueError(f"{path.name}: explicit region escapes the image")
        clipped = image.crop((*xy, end_x, end_y))
        # Capture the full composite, not a transparent intermediate layer.
        if clipped.convert("RGBA").getchannel("A").getextrema() != (255, 255):
            raise ValueError(f"{path.name}: region contains uncomposited pixels")
        return clipped.convert("RGB"), {"sha256": sha, "xy": xy, "image_size": (width, height)}


def _histogram_quantile(histogram, count, numerator):
    rank = (count * numerator + 99) // 100
    accumulated = 0
    for error, n_pixels in enumerate(histogram):
        accumulated += n_pixels
        if accumulated >= rank:
            return error
    raise ValueError("empty error histogram")


def evaluate(base, manifest):
    if manifest.get("schema") != 1:
        raise ValueError("unknown comparison schema")
    cases = manifest["cases"]
    if not isinstance(cases, list) or not 1 <= len(cases) <= MAX_CASES:
        raise ValueError(f"manifest must contain 1–{MAX_CASES} cases")
    results = []
    names = set()
    for case in cases:
        name = case["cue"]
        if not isinstance(name, str) or not name or name in names:
            raise ValueError("each case needs a unique authored cue")
        names.add(name)
        extent = _pair(case["size"], "comparison extent", 1, MAX_EDGE)
        count = extent[0] * extent[1]
        max_delta, allowed_bad = case["max_channel_error"], case["allowed_bad_pixels"]
        if count > MAX_PIXELS or type(max_delta) is not int or not 0 <= max_delta <= 255 or type(allowed_bad) is not int or not 0 <= allowed_bad <= count:
            raise ValueError(f"{name}: invalid extent or tolerance")
        original, original_meta = _load_capture(base, case["original"], extent)
        candidate, candidate_meta = _load_capture(base, case["candidate"], extent)
        delta = ImageChops.difference(original, candidate)
        red, green, blue = delta.split()
        histogram = ImageChops.lighter(ImageChops.lighter(red, green), blue).histogram()
        bad = sum(histogram[max_delta + 1 :])
        results.append({
            "cue": name,
            "size": extent,
            "pixels": count,
            "original": original_meta,
            "candidate": candidate_meta,
            "exact_pixels": histogram[0],
            "bad_pixels": bad,
            "p95_max_channel_error": _histogram_quantile(histogram, count, 95),
            "max_channel_error": max(i for i, n_pixels in enumerate(histogram) if n_pixels),
            "thresholds": {"max_channel_error": max_delta, "allowed_bad_pixels": allowed_bad},
            "pass": bad <= allowed_bad,
        })
    return {"schema": 1, "cases": results, "pass": all(result["pass"] for result in results)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path, help="private comparison configuration; region origins are fixed capture coordinates")
    args = parser.parse_args()
    try:
        with args.manifest.open(encoding="utf-8") as handle:
            result = evaluate(args.manifest.parent, json.load(handle))
    except (KeyError, OSError, TypeError, ValueError, Image.DecompressionBombError) as error:
        parser.exit(2, f"Invalid comparison: {error}\n")
    print(json.dumps(result, ensure_ascii=False, indent=2, sort_keys=True))
    return 0 if result["pass"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
