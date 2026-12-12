#!/usr/bin/env python3
"""Match the optional LOT I-only reference to four original SDK witnesses."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import tempfile

from compare import WIBO_BIN, check_pin
from inventory import Span, sections, unique_table

HERE = Path(__file__).resolve().parent


def sha(data):
    return hashlib.sha256(data).hexdigest()


def run(args, cwd):
    return subprocess.run(args, cwd=cwd, stdin=subprocess.DEVNULL, check=True,
                          capture_output=True, timeout=30)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("wibo", "generator", "oracle-trace", "candidate", "work-root"):
        parser.add_argument(f"--{key}", type=lambda value: Path(value).resolve(strict=True), required=True)
    a = parser.parse_args()
    check_pin(a.wibo, WIBO_BIN)
    expected = json.loads((HERE / "reference_sdk_lot_i_v1.json").read_text())
    formats = json.loads((HERE / "reference_sdk_formats_v1.json").read_text())["cases"]
    with tempfile.TemporaryDirectory(dir=a.work_root, prefix="entis-lot-i-positive-") as scratch:
        work = Path(scratch)
        for case_id, profile in ((4, "411"), (5, "444")):
            case = work / profile
            case.mkdir()
            (case / "sdk-profile.bin").write_bytes(struct.pack("<I", case_id))
            run((a.wibo, a.generator), case)
            media = case / "sdk-generated-media"
            check_pin(media, formats[case_id]["sha256"])
            with media.open("rb") as f:
                root = unique_table(Span(f, 0, media.stat().st_size), 64)
                info = unique_table(root["Header"])["ImageInf"].read(0, 68)
                packets = [(tag, frame.read(0, frame.size)) for tag, frame in sections(root["Stream"])
                           if tag in ("ImageFrm", "DiffeFrm")]
            for index, (tag, packet) in enumerate(packets):
                if tag != "ImageFrm":
                    if packet[2] != 1:
                        raise ValueError("Expected the qualified SDK delta packets to use DCT")
                    continue
                if packet[2] != 0:
                    raise ValueError("Expected a LOT anchor, not DCT")
                compare = next(item for item in expected if item["case"] == case_id and item["index"] == index)
                frame = case / f"i-{index}"
                frame.mkdir()
                (frame / "image-input").write_bytes(info+struct.pack("<2I", 1, len(packet))+packet)
                (frame / "i.payload").write_bytes(packet)
                original = run((a.wibo, a.oracle_trace), frame)
                from_sdk = original.stdout[24:]
                if len(original.stdout) != 24 + 64 * 48 * 4:
                    raise ValueError("Original SDK did not return one 64×48 raster")
                original_rgb = bytearray(64 * 48 * 3)
                for c, k in enumerate((2, 1, 0)):
                    original_rgb[c::3] = from_sdk[k::4]
                trace = (frame / "lot-block-state.bin").read_bytes()
                if sha(trace) != compare["signed_sha256"] or sha(original_rgb) != compare["rgb_sha256"]:
                    raise ValueError("Original Win32 SDK signed-plane/RGB witness changed")
                if len(trace) != 28 * compare["macroblocks"] + 2 * compare["coefficients"]:
                    raise ValueError("Original lapped macro-block count changed")
                run((a.candidate, profile, "i.payload", "port-trace.bin", "port-rgb.bin"), frame)
                if trace != (frame / "port-trace.bin").read_bytes() or original_rgb != (frame / "port-rgb.bin").read_bytes():
                    raise ValueError(f"LOT {profile} anchor {index}: native reference mismatch")
                print(f"LOT {profile} anchor {index}: {compare['macroblocks']} signed macroblocks and 3072 RGB pixels exact")


if __name__ == "__main__":
    main()
