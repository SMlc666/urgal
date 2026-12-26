#!/usr/bin/env python3
"""Check real generated VM wipe sequences with the existing lockstep gates.

The discrete mosaic has an independent pixel-center model: the reference's
raster-interpolated UV can fall on either side of a rounded cell boundary.
Report its original strict failure, and admit only an independently exact
candidate whose reference differences are at those boundaries.
"""
from __future__ import annotations

import argparse
from collections import defaultdict
import json
import math
from pathlib import Path
import struct

from render_lockstep_diff import diff_draw_plans, diff_rgba8_buffers, check_feedback_drift
from verify_siglus_lockstep_e2e import _load_sequence


def f32(x: float) -> float:
    return struct.unpack("<f", struct.pack("<f", x))[0]


def mix32(a: float, b: float, p: float) -> float:
    return f32(f32(a * f32(1 - p)) + f32(b * p))


def wipe_command(ir: dict) -> dict:
    commands = [c for p in ir["passes"] for c in p["commands"] if c["kind"] == "wipe_composite"]
    if len(commands) != 1:
        raise ValueError("generated frame has no unique whole-scene WIPE")
    return commands[0]["uniforms"]


def rect_scene(ir: dict, current: bool, textures: dict, w: int, h: int) -> list[bytes]:
    # The authored fixture is four opaque, nonoverlapping rect commands. Check
    # the actual leased textures and positions rather than duplicating its palette.
    name = "wipe_current" if current else "wipe_next"
    scene = [b""] * (w * h)
    for cmd in next(p["commands"] for p in ir["passes"] if p["name"] == name):
        tr, u, keys = cmd["transform"], cmd["uniforms"], cmd["texture_keys"]
        color = textures[keys["tex0"]]
        if (cmd["kind"] != "sprite_2d" or cmd["blend_state"]["blend_code"] != 0
                or cmd["scissor_rect"] is not None or keys["mask"] is not None
                or tr["fit"] != "PixelRect" or tr["src_clip"] is not None
                or tr["rotate"] or tr["scale_x"] != 1 or tr["scale_y"] != 1
                or u["alpha"] != 255 or u["tr"] != 255 or len(color) != 4 or color[3] != 255):
            raise ValueError("mosaic analytic fixture changed material")
        for key in ("mono", "reverse", "bright", "dark", "color_rate",
                    "color_add_r", "color_add_g", "color_add_b", "mask_mode", "wipe_fx_mode"):
            if u[key] != 0:
                raise ValueError(f"mosaic analytic fixture has {key}")
        for y in range(tr["y"], tr["y"] + tr["explicit_height"]):
            for x in range(tr["x"], tr["x"] + tr["explicit_width"]):
                if not (0 <= x < w and 0 <= y < h) or scene[y * w + x]:
                    raise ValueError("unexpected overlap or clipping in analytic fixture")
                scene[y * w + x] = color
    if not all(scene):
        raise ValueError("incomplete analytic fixture")
    return scene


def mosaic_pixels(ir: dict, u: dict, textures: dict, w: int, h: int) -> tuple[bytes, float]:
    for p in ir["passes"]:
        if p["name"] not in ("wipe_current", "wipe_next", "wipe_composite") and p["commands"]:
            raise ValueError("mosaic analytic fixture has additional draws")
    p = f32(u["progress"])
    limit = max(u["option"][0], 1)
    if u["wipe_type"] == 230:
        current = p < 0.5
        phase = f32(p * 2) if current else f32(1 - f32((p - 0.5) * 2))
        cell, alpha = mix32(1, limit, phase), 1.0
    else:
        current = not bool(u["option"][1])
        cell, alpha = mix32(limit, 1, p), f32(1 - p) if current else p
    scene = rect_scene(ir, current, textures, w, h)

    def pixel(x: int, y: int) -> bytes:
        return scene[min(h - 1, max(0, y)) * w + min(w - 1, max(0, x))]

    def sample_coord(i: int, extent: int) -> tuple[int, float]:
        # Python's wider arithmetic compares the represented f32 size with the
        # exact half-integer pixel center, independently of GPU bin arithmetic.
        center = (math.floor((i + 0.5) / cell) + 0.5) * cell
        at = min(extent, max(0, center)) - 0.5
        lo = math.floor(at)
        return lo, at - lo

    output = bytearray()
    for y in range(h):
        sy, fy = sample_coord(y, h)
        for x in range(w):
            sx, fx = sample_coord(x, w)
            a, b, c, d = pixel(sx, sy), pixel(sx + 1, sy), pixel(sx, sy + 1), pixel(sx + 1, sy + 1)
            output.extend(round(alpha * ((1 - fy) * ((1 - fx) * a[k] + fx * b[k])
                                        + fy * ((1 - fx) * c[k] + fx * d[k]))) for k in range(3))
            output.append(255)
    return bytes(output), cell


def verify(ref: Path, cand: Path) -> None:
    rm, ri, rf = _load_sequence(ref)
    cm, ci, cf = _load_sequence(cand)
    for key in ("width", "height", "frame_count", "frame_indices"):
        if rm[key] != cm[key]:
            raise ValueError(f"sequence manifest mismatch: {key}")
    w, h = rm["width"], rm["height"]
    textures = {t["key"]: (ref / t["file"]).read_bytes()
                for t in json.loads((ref / "textures_manifest.json").read_text())["textures"]}
    sequences = defaultdict(list)
    known_edges = []
    analytic = strict = exact = 0
    for i, (r, c, rp, cp) in enumerate(zip(ri, ci, rf, cf, strict=True)):
        if not diff_draw_plans(r, c).ok:
            raise ValueError(f"frame {i}: Stage 1 mismatch")
        u = wipe_command(r)
        kind = u["wipe_type"]
        result = diff_rgba8_buffers(rp, cp, w, h, mode="2d_exact", max_lsb=1)
        strict += result.ok
        exact += result.max_abs_diff == 0
        sequences[(kind, tuple(u["option"]), u["random_seed"])].append((i, u["progress"], result))
        if kind in (230, 231):
            expected, cell = mosaic_pixels(r, u, textures, w, h)
            if expected != cp:
                raise ValueError(f"frame {i}: mathematically exact mosaic candidate failed")
            analytic += 1
        if not result.ok:
            if kind != 231:
                raise ValueError(f"frame {i}: strict Stage 2 failed (type {kind}): {result.to_dict()}")
            mismatches = 0
            for off in range(0, len(rp), 4):
                if max(abs(a - b) for a, b in zip(rp[off:off + 4], cp[off:off + 4])) <= 1:
                    continue
                x, y = (off // 4) % w + 0.5, (off // 4) // w + 0.5
                # A rounded f32 boundary, not an epsilon or hardcoded row.
                if f32(round(x / cell) * cell) != x and f32(round(y / cell) * cell) != y:
                    raise ValueError(f"frame {i}: unclassified reference mismatch at {x}, {y}")
                mismatches += 1
            known_edges.append({"frame": i, "type": kind, "progress": u["progress"],
                                "options": u["option"], "pixels_gt1": mismatches,
                                "max_abs_diff": result.max_abs_diff})

    failed_temporal = []
    if len(sequences) != 21 or analytic != 30:
        raise ValueError("incomplete generated WIPE cases")
    for (kind, options, seed), series in sequences.items():
        if [f32(p) for _, p, _ in series] != [f32(i / 6) for i in range(1, 6)]:
            raise ValueError(f"missing/reordered actual VM progress for type {kind} {options}")
        if [i for i, _, _ in series] != list(range(series[0][0], series[0][0] + 5)):
            raise ValueError("noncontiguous wipe input")
        # These are fresh non-feedback scene composites, not a feedback history
        # claim. Retain and publish the unchanged strict temporal result even if
        # a 0→1 LSB rounding peak fails that gate.
        drift = check_feedback_drift([d for _, _, d in series])
        if not drift.ok:
            failed_temporal.append({"type": kind, "options": options, **drift.to_dict()})
    print(json.dumps({"width": w, "height": h, "stage1_frames": len(ri),
                      "stage2_strict_frames": strict, "stage2_exact_frames": exact,
                      "strict_reference_qualified": not known_edges,
                      "independent_mosaic_exact_frames": analytic,
                      "reference_mosaic_boundary_failures": known_edges,
                      "stage3_strict_qualified": not failed_temporal,
                      "stage3_strict_failures": failed_temporal}, indent=2))
    print("[OK] actual VM progress, strict non-boundary frames and exact independent mosaic controls")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ref", type=Path)
    parser.add_argument("cand", type=Path)
    args = parser.parse_args()
    verify(args.ref, args.cand)
