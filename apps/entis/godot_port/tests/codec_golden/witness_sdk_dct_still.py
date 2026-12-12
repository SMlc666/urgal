#!/usr/bin/env python3
"""Compare the production still API with pinned original-SDK authored RGB stills."""
import argparse
import hashlib
import json
from pathlib import Path
import tempfile

from compare import capture_port, check_pin

HERE = Path(__file__).resolve().parent
EDGES = {
    "edge411": (
        "337b7b735a38bb73b52ee9a14b44a8c0a244b9a8b1c6c4c2bfeba9bdfc8dd9d8",
        "eb8badac65b948ea7920b1bcd21861b81ac6e426cefaa1e259e2eec511df12fc",
    ),
    "edge444": (
        "7a53aa768287254204bea26f994339b269af21d6d9a73044bb537bdc84ec3e26",
        "682cb475143467be33592cc7663f4c391c4bbbcf32808ce3ff157559d27ee80d",
    ),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("work-root", "godot", "port-codec", "case411", "case444"):
        parser.add_argument(f"--{name}", required=True, type=Path)
    for name in EDGES:
        parser.add_argument(f"--{name}", type=Path)
    args = parser.parse_args()
    if bool(args.edge411) != bool(args.edge444):
        parser.error("Both odd-edge generator controls are required when either is requested.")
    official = json.loads((HERE / "reference_sdk_formats_v1.json").read_text(encoding="utf-8"))
    matrix = {case["id"]: case for case in official["cases"]}
    plan = [
        ("case411", args.case411, 64, 48, matrix[10]["sha256"], matrix[10]["still_rgb_sha256"][0]),
        ("case444", args.case444, 64, 48, matrix[11]["sha256"], matrix[11]["still_rgb_sha256"][0]),
    ]
    if args.edge411:
        plan.extend((name, getattr(args, name), 61, 47, *pins) for name, pins in EDGES.items())
    with tempfile.TemporaryDirectory(dir=args.work_root, prefix="sdk-dct-still-") as directory:
        work = Path(directory)
        jobs = []
        for name, media, _, _, pin, _ in plan:
            source = media.resolve(strict=True)
            check_pin(source, pin)
            jobs.append(dict(input=str(source), kind="eri", output=str(work / f"{name}.rgba")))
        codec_pin, observations = capture_port(work, args.port_codec, args.godot, jobs)
        for (name, _, width, height, input_pin, oracle_pin), job, result in zip(plan, jobs, observations, strict=True):
            if not result["ok"] or (result["width"], result["height"], result["raw_bytes"]) != (width, height, width * height * 4):
                raise ValueError(f"{name}: standalone codec returned unexpected status or raster dimensions: {result}")
            rgba = Path(job["output"]).read_bytes()
            if len(rgba) != width * height * 4 or any(value != 255 for value in rgba[3::4]):
                raise ValueError(f"{name}: RGB still must produce a complete opaque RGBA raster")
            rgb = bytearray(width * height * 3)
            for channel in range(3):
                rgb[channel::3] = rgba[channel::4]
            rgb_sha = hashlib.sha256(rgb).hexdigest()
            if rgb_sha != oracle_pin:
                raise ValueError(f"{name}: original normalized RGB hash differs")
            check_pin(Path(job["input"]), input_pin)
            print(json.dumps(dict(case=name, width=width, height=height, input_sha256=input_pin,
                                  codec_sha256=codec_pin, rgb_sha256=rgb_sha, exact=True)))


if __name__ == "__main__":
    main()
