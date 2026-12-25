#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.
"""Compare real generated stencil coverage and raw sampler evidence.

Exit 0 = no mathematical membership difference in these controls.
Exit 1 = difference observed (not equality).
Exit 2 = incomplete/invalid diagnostic, including adapter mismatch.
No screenshot tolerance or assumption that one GPU's sampler is canonical.
In --known-difference-diagnostic mode, exit 0 permits only the isolated,
raw-sampler-explained known difference (not product parity). Any unexpected
difference or incomplete evidence remains nonzero.
"""
import argparse
import csv
import json
import math
from pathlib import Path
import struct
import sys

WIDTH, HEIGHT = 64, 48
INK = bytes((102, 51, 204, 255))
BLACK = bytes((0, 0, 0, 255))
CASES = (
    ("below_round", 1 / 128, 13 / 16, 1.0),
    ("original_corner", 1 / 66, 163 / 198, 1.0),
    ("dyadic_below", 1 / 64, 13 / 16, 1.0),
    ("dyadic_above", 1 / 64, 3 / 4, 1.0),
    ("larger", 1 / 32, 3 / 4, 1.0),
    ("opacity_075", 1 / 64, 13 / 16, 0.75),
    ("opacity_080", 1 / 64, 13 / 16, 0.8),
    ("control_zero", 0.0, 0.0, 1.0),
    ("control_opaque", 1.0, 0.0, 1.0),
    ("clamped_left", -0.25, 0.0, 1.0),
    ("clamped_right", 1.25, 0.0, 1.0),
)

def f32(value):
    return struct.unpack("<f", struct.pack("<f", value))[0]


def from_bits(bits):
    return struct.unpack("<f", struct.pack("<I", int(bits, 16)))[0]


def ideal_alpha(tx, ty, opacity):
    # Round the transmitted native UV as Rust f32 does; subsequent
    # evaluation is independent f64 arithmetic on the literal 2x2 mask.
    u = f32(f32(0.5 + f32(tx)) / 2)
    v = f32(f32(0.5 + f32(ty)) / 2)
    fx = min(1.0, max(0.0, 2 * u - 0.5))
    fy = min(1.0, max(0.0, 2 * v - 0.5))
    return fx * (1.0 - fy) * f32(opacity)


def compare_frame(folder, index, expected, sampler_expected=None):
    data = (folder / f"frame_{index}_fb.rgba").read_bytes()
    if len(data) != WIDTH * HEIGHT * 4:
        raise ValueError(f"{folder.name} frame {index}: incomplete RGBA")
    ink = black = other = wrong = sampler_wrong = 0
    for offset in range(0, len(data), 4):
        pixel = data[offset:offset + 4]
        ink += pixel == INK
        black += pixel == BLACK
        other += pixel not in (INK, BLACK)
        wrong += pixel != expected
        if sampler_expected is not None:
            sampler_wrong += pixel != sampler_expected
    return {
        "ink_pixels": ink, "black_pixels": black, "other_pixels": other,
        "mathematical_wrong_pixels": wrong,
        "sampler_predicted_wrong_pixels": (
            sampler_wrong if sampler_expected is not None else None
        ),
    }


def run(reference, godot):
    for folder in (reference, godot):
        manifest = json.loads((folder / "manifest.json").read_text())
        if (manifest["width"], manifest["height"], manifest["frame_count"]) != (
            WIDTH, HEIGHT, len(CASES) * 2
        ):
            raise ValueError(f"{folder.name}: invalid frame count or dimensions")
        if manifest.get("frame_indices") != list(range(1, len(CASES) * 2 + 1)):
            raise ValueError(f"{folder.name}: missing or reordered frame indices")
    reference_manifest = json.loads((reference / "manifest.json").read_text())
    name = (reference / "stencil_alpha_probe_adapter.txt").read_text().strip()
    if not name or name != reference_manifest["adapter_name"]:
        raise ValueError("raw sampler and actual WGPU renderer adapter names differ")
    with (reference / "stencil_alpha_probe.tsv").open(newline="") as stream:
        samples = list(csv.DictReader(stream, delimiter="\t"))
    if len(samples) != len(CASES):
        raise ValueError("incomplete sampler cases")
    result = {"sampler_backend": "vulkan", "matching_adapter_name": name, "cases": [], "summary": {}}
    totals = dict(wgpu=0, godot=0, sampler_prediction=0)
    wrong_frames = dict(wgpu=0, godot=0)
    threshold = f32(0.003)
    for index, (case, row) in enumerate(zip(CASES, samples)):
        label, tx, ty, opacity = case
        if row["case"] != label or tuple(
            f32(float(row[k])) for k in ("tx", "ty", "opacity")
        ) != tuple(map(f32, (tx, ty, opacity))):
            raise ValueError(f"unexpected sampler input {index}")
        ideal = ideal_alpha(tx, ty, opacity)
        raw = {key: from_bits(row[f"{key}_bits"]) for key in (
            "hardware", "manual", "hardware_effective", "manual_effective"
        )}
        if not all(math.isfinite(x) and 0.0 <= x <= 1.0 for x in raw.values()):
            raise ValueError(f"{label}: invalid raw alpha")
        unmodulated = f32(ideal_alpha(tx, ty, 1.0))
        if label != "original_corner" and raw["manual"] != unmodulated:
            raise ValueError(f"{label}: explicit dyadic alpha differs")
        if raw["manual_effective"] != f32(raw["manual"] * f32(opacity)) or (
            raw["hardware_effective"] != f32(raw["hardware"] * f32(opacity))
        ):
            raise ValueError(f"{label}: raw alpha modulation is inconsistent")
        if unmodulated in (0.0, 1.0) and raw["hardware"] != unmodulated:
            raise ValueError(f"{label}: hardware endpoint not exact")
        ideal_pass = ideal > threshold
        hardware_pass = raw["hardware_effective"] > threshold
        manual_pass = raw["manual_effective"] > threshold
        if manual_pass != ideal_pass:
            raise ValueError(f"{label}: explicit linear probe changed expected threshold membership")
        entry = {
            "case": label, "ideal_alpha": ideal, "raw_alpha": raw,
            "expected_membership": ideal_pass, "hardware_membership": hardware_pass,
            "manual_membership": manual_pass, "frames": [],
        }
        for outer in (False, True):
            frame_index = index * 2 + outer
            expected = INK if ideal_pass != outer else BLACK
            hardware_expected = INK if hardware_pass != outer else BLACK
            wgpu_metrics = compare_frame(reference, frame_index, expected, hardware_expected)
            godot_metrics = compare_frame(godot, frame_index, expected)
            for side, metrics in (("wgpu", wgpu_metrics), ("godot", godot_metrics)):
                totals[side] += metrics["mathematical_wrong_pixels"]
                wrong_frames[side] += metrics["mathematical_wrong_pixels"] != 0
            totals["sampler_prediction"] += wgpu_metrics["sampler_predicted_wrong_pixels"]
            entry["frames"].append({
                "frame": frame_index, "phase": "outer" if outer else "inner",
                "wgpu": wgpu_metrics, "godot": godot_metrics,
            })
        result["cases"].append(entry)
    result["summary"] = {
        "mathematical_wrong_pixels": {k: totals[k] for k in ("wgpu", "godot")},
        "mathematical_wrong_frames": wrong_frames,
        "wgpu_sampler_prediction_wrong_pixels": totals["sampler_prediction"],
        "frame_count_per_backend": len(CASES) * 2,
    }
    result["status"] = (
        "difference_observed" if any(totals.values()) else "no_difference_in_controls"
    )
    return result


# These are the three causally isolated near-threshold controls. Each has
# mathematical alpha below the cutoff, but a quantized hardware sample
# may be above it. A known diagnostic result requires exact per-pixel
# agreement with that raw sampler hypothesis in BOTH stencil phases.
KNOWN_DIFFERENCE_CASES = frozenset(
    ("original_corner", "dyadic_below", "opacity_080")
)


def classify_diagnostic(result):
    if [c["case"] for c in result["cases"]] != [c[0] for c in CASES]:
        raise ValueError("incomplete, duplicate, or reordered diagnostic cases")
    known = []
    unexpected = []
    pixel_count = WIDTH * HEIGHT
    for case in result["cases"]:
        label = case["case"]
        frames = case["frames"]
        if len(frames) != 2 or {f["phase"] for f in frames} != {"inner", "outer"}:
            raise ValueError(f"{label}: incomplete stencil phase evidence")
        if any(
            f["godot"]["mathematical_wrong_pixels"] != 0
            or f["wgpu"]["sampler_predicted_wrong_pixels"] != 0
            or f["wgpu"]["other_pixels"] != 0
            for f in frames
        ):
            unexpected.append(label)
            continue
        wrong = [f["wgpu"]["mathematical_wrong_pixels"] for f in frames]
        if wrong == [0, 0]:
            continue
        if (
            label in KNOWN_DIFFERENCE_CASES
            and case["expected_membership"] is False
            and case["hardware_membership"] is True
            and case["manual_membership"] is False
            and wrong == [pixel_count, pixel_count]
        ):
            known.append(label)
        else:
            unexpected.append(label)
    result["diagnostic"] = {
        "known_sampler_explained_cases": known,
        "unexpected_cases": unexpected,
        "parity_claim": False,
        "status": (
            "unexpected_difference" if unexpected
            else "completed_known_difference" if known
            else "completed_no_difference_in_controls"
        ),
    }
    return 1 if unexpected else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("wgpu", type=Path)
    parser.add_argument("godot", type=Path)
    parser.add_argument(
        "--known-difference-diagnostic", action="store_true",
        help="run the explicitly non-parity diagnostic gate for the known alpha boundary",
    )
    args = parser.parse_args()
    try:
        result = run(args.wgpu, args.godot)
        exit_code = (
            classify_diagnostic(result) if args.known_difference_diagnostic
            else int(result["status"] == "difference_observed")
        )
    except (OSError, ValueError, KeyError, IndexError, TypeError, OverflowError, csv.Error, struct.error) as exc:
        print(json.dumps({"status": "incomplete", "error": str(exc)}))
        return 2
    print(json.dumps(result, indent=2))
    return exit_code


if __name__ == "__main__":
    sys.exit(main())
