#!/usr/bin/env python3
"""Compare complete positive LOT/DCT sequences with the original Win32 SDK."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import tempfile
from types import SimpleNamespace

from compare import WIBO_BIN, check_pin
from inventory import Span, sections, unique_table
from witness_sdk_formats import FILTERS, playback, run

HERE = Path(__file__).resolve().parent


def verify_packets(media, witness):
    with media.open("rb") as source:
        root = unique_table(Span(source, 0, media.stat().st_size), 64)
        info = unique_table(root["Header"])["ImageInf"].unpack("<IIIIiiIIIIIIIIIII")
        packets = []
        for tag, body in sections(root["Stream"]):
            if tag not in ("ImageFrm", "DiffeFrm"):
                continue
            version, flags, encode, bits = body.unpack("<4B")
            expected_encode = 0 if info[1] == 5 and tag == "ImageFrm" else 1
            if (version, bits, encode) != (0x28, 8, expected_encode):
                raise ValueError("Original SDK LOT/DCT packet declaration changed")
            packets.append(dict(tag=tag, flags=flags, bytes=body.size))
        if list(info) != witness["info"] or packets != witness["pictures"]:
            raise ValueError("Original SDK stream structure changed")


def compare_port(candidate, media, flags, info, official, cwd, guard=False):
    route = ("--pure-dct",) if info[1] == 1 else ("--guarded-core",) if guard else ()
    command = (candidate, media, str(flags)) + route
    result = run(command, cwd, capture_output=True, check=True)
    components = 4 if info[3] & 0x04000000 else 3
    frame_bytes = info[4] * abs(info[5]) * components
    frames = official["frames"]
    view = memoryview(result.stdout)
    if len(view) != len(frames) * frame_bytes * 2:
        raise ValueError("Candidate emitted the wrong number of RGB/RGBA surfaces")
    fail = []
    for i, picture in enumerate(frames):
        for j, plane in enumerate(("display", "reference")):
            at = (i * 2 + j) * frame_bytes
            have = hashlib.sha256(view[at:at + frame_bytes]).hexdigest()
            if have != picture[plane]:
                fail.append((i, plane, have))
    return fail


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("wibo", "generator", "oracle-player", "candidate", "work-root"):
        parser.add_argument(f"--{key}", type=lambda p: Path(p).resolve(strict=True), required=True)
    parser.add_argument("--diagnostic-portrait", action="store_true",
                        help="verify historical non-parity on an unfixed port, not the current candidate")
    parser.add_argument("--guarded-core", action="store_true",
                        help="validate the explicit guarded core route")
    parser.add_argument("--portrait-oracle-player", type=lambda p: Path(p).resolve(strict=True),
                        help="verify portraits with the explicit zero-guard SDK animation wrapper")
    parser.add_argument("--complete-grid-generator", type=lambda p: Path(p).resolve(strict=True),
                        help="also check complete half-block edges and reject stock compact anchors")
    parser.add_argument("--wide", action="store_true",
                        help="also verify RGB/RGBA up to 1024 pixels per axis")
    parser.add_argument("--expanded-rgb", action="store_true",
                        help="verify separately authored wide and odd RGB LOT against the pinned zero-guard SDK")
    parser.add_argument("--expanded-rgba", action="store_true",
                        help="verify separately authored Alpha anchors/deltas across all four channels")
    args = parser.parse_args()
    if args.wide and not args.complete_grid_generator:
        parser.error("wide validation requires the complete-grid fixture generator")
    if args.complete_grid_generator and (not args.portrait_oracle_player or not args.guarded_core):
        parser.error("complete-grid validation requires guarded core and zero-guard SDK playback")
    if args.portrait_oracle_player and args.diagnostic_portrait:
        parser.error("the historic diagnostic and fixed portrait comparison are exclusive")
    if (args.expanded_rgb or args.expanded_rgba) and not args.portrait_oracle_player:
        parser.error("expanded LOT validation needs the zero-guard SDK oracle")
    portrait = (SimpleNamespace(wibo=args.wibo, oracle_player=args.portrait_oracle_player)
                if args.portrait_oracle_player else None)
    check_pin(args.wibo, WIBO_BIN)
    golden = json.loads((HERE / "reference_sdk_formats_v1.json").read_text())
    controls = [case for case in golden["cases"] if case["name"] in ("lot-rgb-411", "lot-rgb-444")]
    geometry = json.loads((HERE / "reference_sdk_lot_geometry_v1.json").read_text())["cases"]
    controls.extend(case for case in geometry
                    if not case.get("known_inexact_pictures") or args.diagnostic_portrait or portrait)
    if len(controls) != (12 if args.diagnostic_portrait or portrait else 8):
        raise ValueError("Expected eight parity controls, plus four optional diagnostics")
    if args.expanded_rgb:
        expanded = json.loads((HERE / "reference_sdk_lot_expanded_rgb_v1.json").read_text())["cases"]
        if len(expanded) != 14:
            raise ValueError("Expected fourteen separately authored RGB LOT cases")
        controls.extend({**case, "zero_guard": True} for case in expanded)
    if args.expanded_rgba:
        expanded = json.loads((HERE / "reference_sdk_lot_expanded_rgba_v1.json").read_text())["cases"]
        if len(expanded) != 8:
            raise ValueError("Expected eight separately authored RGBA LOT cases")
        controls.extend({**case, "zero_guard": True} for case in expanded)
    grids = None
    if args.complete_grid_generator:
        grids = json.loads((HERE / "reference_sdk_lot_complete_grid_v1.json").read_text())
        if len(grids["cases"]) != 20 or len(grids["legacy_short"]) != 4:
            raise ValueError("Expected twenty complete-grid controls and four stock encoder cases")
        controls.extend({**case, "zero_guard": True, "corrected_author": True} for case in grids["cases"])
    if args.wide:
        wide = json.loads((HERE / "reference_sdk_lot_wide_v1.json").read_text())["cases"]
        if len(wide) != 24:
            raise ValueError("Expected four layouts at each of six larger canvas sizes")
        controls.extend({**case, "zero_guard": True, "corrected_author": True} for case in wide)
    failed = False
    with tempfile.TemporaryDirectory(dir=args.work_root, prefix="entis-lot-mixed-positive-") as scratch:
        for case in controls:
            work = Path(scratch) / case["name"]
            work.mkdir()
            (work / "sdk-profile.bin").write_bytes(struct.pack("<I", case["id"]))
            generator = args.complete_grid_generator if case.get("corrected_author") else args.generator
            authored = run((args.wibo, generator), work, capture_output=True, check=True)
            if authored.stderr.decode("utf-8").strip() != case["name"]:
                raise ValueError("Original author selected a different fixture")
            media = work / "sdk-generated-media"
            check_pin(media, case["sha256"])
            verify_packets(media, case)
            for flags in FILTERS:
                with_zero_guard = portrait and (case.get("known_inexact_pictures") or case.get("zero_guard"))
                official = playback(case, flags, media, portrait if with_zero_guard else args, work)
                if (not with_zero_guard or case.get("zero_guard")) and official != case["profiles"][str(flags)]:
                    raise ValueError("Original sequential SDK reference changed")
                if case["info"][3] & 0x04000000 and official["alpha_levels"] < 2:
                    raise ValueError("Original Alpha samples were unexpectedly uniform")
                failures = compare_port(args.candidate, media, flags, case["info"], official, work,
                                        guard=args.guarded_core)
                known = [(i, surface) for i in ([] if with_zero_guard else case.get("known_inexact_pictures", []))
                         for surface in ("display", "reference")]
                if [(i, surface) for i, surface, _ in failures] != known:
                    print(f"{case['name']} flags={flags}: UNEXPECTED comparison {failures}")
                    failed = True
                elif known:
                    print(f"{case['name']} flags={flags}: portrait gap confirmed "
                          f"(only DCT delta indices {case['known_inexact_pictures']} are inexact)")
                else:
                    width, height = case["info"][4], abs(case["info"][5])
                    fmt = "RGBA" if case["info"][3] & 0x04000000 else "RGB"
                    print(f"{case['name']} {width}×{height} flags={flags}: "
                          f"7/7 stored display + reference {fmt} exact" + (" (zero-guard SDK)" if with_zero_guard else ""))
        if grids is not None:
            for case in grids["legacy_short"]:
                work = Path(scratch) / ("stock-grid-" + str(case["id"]))
                work.mkdir()
                (work / "sdk-profile.bin").write_bytes(struct.pack("<I", case["id"]))
                authored = run((args.wibo, args.generator), work, capture_output=True, check=True)
                if authored.stderr.decode("utf-8").strip() != case["name"]:
                    raise ValueError("Stock encoder selected a different fixture")
                media = work / "sdk-generated-media"
                check_pin(media, case["sha256"])
                result = run((args.candidate, media, "0", "--guarded-core"), work, capture_output=True)
                if result.returncode != 1 or result.stdout or b"lacks a complete lapped grid" not in result.stderr:
                    raise ValueError("Short stock grid did not fail before publishing any picture")
                print(f"{case['name']}: incomplete stock grid explicitly refused")
    if failed:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
