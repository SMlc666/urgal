#!/usr/bin/env python3
"""Check real generated VM wipe sequences with the existing lockstep gates.

The discrete mosaic has an independent pixel-center model: the reference's
raster-interpolated UV can fall on either side of a rounded cell boundary.
Report its original strict failure, and admit only an independently exact
candidate whose reference differences are at those boundaries. Moving and
scaled rectangles also have independent exact rational pixel-center coverage
and a strict max-1-LSB bilinear control of both independent renderers.
"""
from __future__ import annotations

import argparse
import copy
from collections import defaultdict
from fractions import Fraction
import json
import math
from pathlib import Path
import struct
import shutil

from render_lockstep_diff import diff_draw_plans, diff_rgba8_buffers, check_feedback_drift
from verify_siglus_lockstep_e2e import _load_sequence


def f32(x: float) -> float:
    return struct.unpack("<f", struct.pack("<f", x))[0]


def wipe_clock_ticks(elapsed: Fraction) -> float:
    """Linear live VM samples are exact 16.16 ticks, not arbitrary f32 ratios."""
    return (elapsed.numerator * 65536 // elapsed.denominator) / 65536


def wipe_command(ir: dict) -> dict:
    commands = [c for p in ir["passes"] for c in p["commands"] if c["kind"] in ("wipe_composite", "page_wipe")]
    if len(commands) != 1:
        raise ValueError("generated frame has no unique whole-scene WIPE")
    return commands[0]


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



# These are explicit synthetic controls, not an engine effect allowlist. An
# absent lease in any previously supported mask case must still fail closed.
FALLBACK_CASES = {(6, (0,)), (6, (1,)), (199, (2,)), (900, (2,)),
                  (901, (0, 16000, 0, 0, 0)), (3, ())}
MASK_ENDPOINT_CONTROL = (5, (0, 2, 7))


def fallback_pixels(ir: dict, u: dict, textures: dict, w: int, h: int) -> bytes:
    """Independent white-mask or generic mix expectation from actual authored rects."""
    for render_pass in ir["passes"]:
        if render_pass["name"] not in ("wipe_current", "wipe_next", "wipe_composite") and render_pass["commands"]:
            raise ValueError("fallback analytic fixture has additional draws")
    p = Fraction.from_float(f32(u["progress"]))
    kind = u["wipe_type"]
    if kind in (6, 199, 900):
        # White mask has luminance one; reveal threshold is zero. The
        # renderer explicitly returns NEXT at progress zero, FRONT at one.
        fade = {0: Fraction(0), 1: Fraction(1, 2), 2: Fraction(3, 4)}[u["option"][0]]
        if p == 0:
            current = Fraction(0)
        elif not fade:
            current = Fraction(1)
        else:
            current = min(Fraction(1), p / fade)
    elif kind == 901:
        if u["option"] != [0, 16000, 0, 0, 0]:
            raise ValueError("unknown white rotating-mask analytic control")
        old = rect_scene(ir, False, textures, w, h)
        front = rect_scene(ir, True, textures, w, h)
        if p == 0 or p == 1:
            return b"".join(old if p == 0 else front)
        # A one-pixel opaque white fallback covers only the logical pixels
        # whose quantized source position lands in its single texel. This
        # authored control deliberately has no rotation and one tile.
        scale = f32(f32(16 * float(p)) * float(p))
        return b"".join(
            front[y * w + x]
            if math.floor(f32(f32((x - (w // 2 - 1)) / scale) + 0.5)) == 1
            and math.floor(f32(f32((y - (h // 2 - 1)) / scale) + 0.5)) == 1
            else old[y * w + x]
            for y in range(h) for x in range(w)
        )
    elif kind == 3:
        current = p  # generic unsupported family has the same NEXT→FRONT polarity
    else:
        raise ValueError("unexpected fallback control type")
    curr, nxt = rect_scene(ir, True, textures, w, h), rect_scene(ir, False, textures, w, h)
    return bytes(round(a * current + b * (1 - current))
                 for c, n in zip(curr, nxt, strict=True) for a, b in zip(c, n, strict=True))


def mosaic_pixels(ir: dict, u: dict, textures: dict, w: int, h: int) -> tuple[bytes, float]:
    for p in ir["passes"]:
        if p["name"] not in ("wipe_current", "wipe_next", "wipe_composite") and p["commands"]:
            raise ValueError("mosaic analytic fixture has additional draws")
    p = f32(u["progress"])
    level = max(0, min(9, u["option"][0]))
    minimum = 10 * (level + 1)
    maximum = [250, 400, 600, 800, 1000, 1500, 2000, 3000, 4000, 5000][level]
    if u["wipe_type"] == 230:
        # Independent integer 16.16 ramp admission and discrete square grid.
        t = Fraction.from_float(f32(math.floor(f32(p * 50)) / 50))
        t = Fraction(int(t * 65536), 65536) if t < Fraction(95, 100) else Fraction.from_float(p)
        ramp = f32(2 * min(t, 1 - t))
        span = math.floor(f32(minimum + f32(f32(ramp * ramp) * (maximum - minimum))))
        old, opacity = p < 0.5, 255
    else:
        old = u["option"][1] == 0
        step = f32(math.floor(f32(p * 25)) / 25)
        t = step if old else f32(1 - (step if step < 0.95 else p))
        span = f32(minimum + f32(t * (maximum - minimum)))
        opacity = math.floor(f32(f32(1 - p if old else p) * 255))
    cut = f32(span / 10000)
    shared = u.get("effect_option3", [])
    if [f32(v) for v in shared] != [cut, float(old), f32(opacity / 255), 0.0]:
        raise ValueError("derived native mosaic constants differ from independent model")
    cell = f32(cut * w)
    scene = rect_scene(ir, not old, textures, w, h)
    base = rect_scene(ir, old, textures, w, h)

    def sample_coord(i: int, extent: int) -> int:
        # Compare exactly representable pixel centers with the actual f32
        # cell edges in wider arithmetic, then read its first aligned texel.
        grid = f32(math.floor((i + 0.5) / cell) * cell)
        return min(extent - 1, max(0, math.floor(grid)))

    output = bytearray()
    for y in range(h):
        sy = sample_coord(y, h)
        for x in range(w):
            sx = sample_coord(x, w)
            src, dst = scene[sy * w + sx], base[y * w + x]
            output.extend(round((opacity * src[k] + (255 - opacity) * dst[k]) / 255)
                          for k in range(3))
            output.append(255)
    return bytes(output), cell


def over(dst: list[float] | bytes, src: list[float]) -> list[float]:
    oa, da = src[3] / 255, dst[3] / 255
    alpha = oa + da * (1 - oa)
    if not alpha:
        return [0.0] * 4
    return [(src[k] * oa + dst[k] * da * (1 - oa)) / alpha for k in range(3)] + [alpha * 255]


def rect_pixel(scene: list[bytes], x: Fraction, y: Fraction, rect: tuple, alpha: Fraction,
               w: int, h: int) -> list[float]:
    l, t, rw, rh = rect
    if not (l <= x <= l + rw and t <= y <= t + rh):
        return [0.0] * 4
    sx = float(max(0, min(w, (x - l) * w / rw))) - 0.5
    sy = float(max(0, min(h, (y - t) * h / rh))) - 0.5
    ix, iy = math.floor(sx), math.floor(sy)
    fx, fy = sx - ix, sy - iy

    def get(px, py):
        return scene[min(h - 1, max(0, py)) * w + min(w - 1, max(0, px))]

    a, b, c, d = get(ix, iy), get(ix + 1, iy), get(ix, iy + 1), get(ix + 1, iy + 1)
    pixel = [(1 - fy) * ((1 - fx) * a[k] + fx * b[k])
             + fy * ((1 - fx) * c[k] + fx * d[k]) for k in range(4)]
    pixel[3] *= float(alpha)
    return pixel


def move_rect(direction: int, mode: int, p: Fraction, incoming: bool, w: int, h: int) -> tuple:
    if mode == 0:
        return 0, 0, w, h
    if mode == 1:
        t = 1 - p if incoming else p
        sign = -1 if direction % 2 == 0 else 1
        if not incoming:
            sign = -sign
        return (0, sign * t * h, w, h) if direction <= 1 else (sign * t * w, 0, w, h)
    scale = p if incoming else 1 - p
    if direction <= 1:
        return 0, (1 - scale) * h if (direction == 1) == incoming else 0, w, scale * h
    return (1 - scale) * w if (direction == 3) == incoming else 0, 0, scale * w, h


def scale_rect(mode: int, scale: Fraction, opt: list, w: int, h: int) -> tuple:
    # Independent exact pixel-space geometry, no normalized UV round trip.
    ax, ay = {
        1: (0, 0), 2: (w, 0), 3: (0, h), 4: (w, h),
        7: (0, 0), 8: (0, h), 9: (0, 0), 10: (w, 0),
        11: (min(w, max(0, opt[2])), min(h, max(0, opt[3]))) if len(opt) > 3 else (0, 0),
    }.get(mode, (Fraction(w, 2), Fraction(h, 2)))
    sx = 1 if mode in (5, 7, 8) else scale
    sy = 1 if mode in (6, 9, 10) else scale
    return ax * (1 - sx), ay * (1 - sy), w * sx, h * sy


def moving_rect_pixels(ir: dict, u: dict, textures: dict, w: int, h: int) -> tuple[bytes, tuple]:
    kind = u["wipe_type"]
    p = Fraction.from_float(f32(u["progress"]))
    opt = u["option"]
    curr, nxt = rect_scene(ir, True, textures, w, h), rect_scene(ir, False, textures, w, h)
    if kind == 200:
        cr = move_rect(opt[0] % 4, opt[1], p, True, w, h)
        nr = move_rect(opt[0] % 4, opt[2], p, False, w, h)
        edges = (cr, nr)
    elif kind == 215:
        # Authored coordinates are clamped in logical pixels. Reversed
        # endpoints and a one-pixel minimum still define a real rectangle.
        sx, ex = sorted((min(w, max(0, opt[2])), min(w, max(0, opt[4]))))
        sy, ey = sorted((min(h, max(0, opt[3])), min(h, max(0, opt[5]))))
        specified = (sx, sy, max(1, ex - sx), max(1, ey - sy))
        whole = (0, 0, w, h)
        incoming = opt[1] == 0
        start, end = (specified, whole) if incoming else (whole, specified)
        mr = tuple(a * (1 - p) + b * p for a, b in zip(start, end))
        edges = (mr,)
        base, moving = (nxt, curr) if incoming else (curr, nxt)
        alpha = (Fraction(1), p, 1 - p)[opt[0]]
    else:
        incoming = kind == 210
        amount = p if incoming else 1 - p
        mr = scale_rect(opt[0], amount, opt, w, h)
        edges = (mr,)
        base, moving = (nxt, curr) if incoming else (curr, nxt)
        alpha = amount if opt[1] == 1 else Fraction(1)
    output = bytearray()
    for yi in range(h):
        y = Fraction(2 * yi + 1, 2)
        for xi in range(w):
            x = Fraction(2 * xi + 1, 2)
            if kind == 200:
                c, n = rect_pixel(curr, x, y, cr, Fraction(1), w, h), rect_pixel(nxt, x, y, nr, Fraction(1), w, h)
                v = over(c, n) if opt[1] == 0 else over(n, c)
            else:
                v = over(base[yi * w + xi], rect_pixel(moving, x, y, mr, alpha, w, h))
            output.extend(round(c) for c in over([0, 0, 0, 255], v))
    return bytes(output), edges


def verify_rectangle_pixels(expected: bytes, reference: bytes, candidate: bytes,
                            w: int, h: int, frame: int) -> None:
    # Both implementations must follow the independent inclusive pixel-center
    # geometry. A boundary is not grounds for excluding a mismatching pixel.
    for role, actual in (("reference", reference), ("candidate", candidate)):
        if not diff_rgba8_buffers(expected, actual, w, h, mode="2d_exact", max_lsb=1).ok:
            raise ValueError(f"frame {frame}: independent pixel-center rectangle {role} failed")
    if not diff_rgba8_buffers(reference, candidate, w, h, mode="2d_exact", max_lsb=1).ok:
        raise ValueError(f"frame {frame}: strict rectangle renderer pair failed")


def page_midpoint_pixels(ir: dict, u: dict, textures: dict, w: int, h: int) -> bytes:
    # At the midpoint of a full 300 turn, the two planes are edge-on. For
    # 301 the moving halves are edge-on and the two stationary halves occupy
    # the canvas with the original half-pixel shift. This is an independent
    # pixel-space check, not another implementation of the perspective planner.
    for p in ir["passes"]:
        if p["name"] not in ("wipe_current", "wipe_next", "wipe_composite") and p["commands"]:
            raise ValueError("page midpoint fixture has unexpected other draws")
    if u["wipe_type"] == 300:
        return b"\0\0\0\xff" * (w * h)
    curr = rect_scene(ir, True, textures, w, h)
    nxt = rect_scene(ir, False, textures, w, h)
    out = bytearray()
    for y in range(h):
        for x in range(w):
            if x + 0.5 >= w - 0.5 or y + 0.5 >= h - 0.5:
                out.extend(b"\0\0\0\xff")
                continue
            left = x + 0.5 < w / 2 - 0.5
            # The ordinary direction keeps OLD's left stationary and
            # FRONT's right stationary; the reverse direction swaps them.
            scene = curr if left == bool(u["option"][0]) else nxt
            src = [scene[sy * w + sx] for sy in (y, min(y + 1, h - 1))
                   for sx in (x, min(x + 1, w - 1))]
            out.extend(round(sum(p[k] for p in src) / 4) for k in range(4))
    return bytes(out)


def verify_page_geometry(cmd: dict, kind: int) -> None:
    if (cmd["kind"] != "page_wipe" or not cmd["blend_state"]["culling"]
            or not cmd["depth_state"]["depth_test"] or not cmd["depth_state"]["depth_write"]):
        raise ValueError("native page command lacks actual culling/depth semantics")
    draws = cmd["uniforms"].get("page_draws")
    if not isinstance(draws, list) or len(draws) != (2 if kind == 300 else 4):
        raise ValueError("native page draws missing or incomplete")
    for draw in draws:
        verts = draw["vertices"]
        if type(draw["use_current"]) is not bool or len(verts) != 6:
            raise ValueError("native page draw source or quad count invalid")
        for v in verts:
            if len(v) != 6 or not all(math.isfinite(x) for x in v) or v[3] <= 0:
                raise ValueError("invalid native page homogeneous vertex")
        if verts[1] != verts[3] or verts[2] != verts[5]:
            raise ValueError("native page quad's shared vertices diverge")


def verify(ref: Path, cand: Path, strict_all: bool = False) -> None:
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
    generated_masks = defaultdict(set)
    checked_gray = set()
    generated_frames = 0
    fallback_frames = 0
    fallback_identities = set()
    endpoint_records = 0
    page_frames = page_exact = page_analytic = page_temporal = 0
    analytic = rect_analytic = masks = mask_exact = strict = exact = 0
    for i, (r, c, rp, cp) in enumerate(zip(ri, ci, rf, cf, strict=True)):
        if not diff_draw_plans(r, c).ok:
            raise ValueError(f"frame {i}: Stage 1 mismatch")
        command = wipe_command(r)
        u = command["uniforms"]
        kind = u["wipe_type"]
        result = diff_rgba8_buffers(rp, cp, w, h, mode="2d_exact", max_lsb=1)
        strict += result.ok
        exact += result.max_abs_diff == 0
        case = (kind, tuple(u["option"]))
        identity = (*case, u["random_seed"])
        sequences[identity].append((i, u["progress"], result))
        if case in FALLBACK_CASES:
            if command["texture_keys"]["mask"] is not None:
                raise ValueError(f"frame {i}: authored raw fallback unexpectedly has a mask lease")
            desired = fallback_pixels(r, u, textures, w, h)
            if not all(diff_rgba8_buffers(desired, actual, w, h, mode="2d_exact", max_lsb=1).ok
                       for actual in (rp, cp)):
                raise ValueError(f"frame {i}: independent fallback arithmetic failed")
            if f32(u["progress"]) == 0 and (desired != rp or desired != cp):
                raise ValueError(f"frame {i}: exact initial fallback scene was not retained")
            if result.max_abs_diff != 0:
                raise ValueError(f"frame {i}: reference fallback render is not byte-exact")
            fallback_identities.add(identity)
            fallback_frames += 1
        elif 5 <= kind < 200 and kind != 50:
            key = command["texture_keys"]["mask"]
            pixels = textures.get(key)
            if pixels is None or len(pixels) != w * h * 4:
                raise ValueError(f"frame {i}: generated mask missing from actual native lease")
            if key not in checked_gray:
                if any(r != g or r != b or a != 255 for r, g, b, a in zip(*[iter(pixels)] * 4)):
                    raise ValueError(f"frame {i}: generated mask is not opaque grayscale")
                checked_gray.add(key)
            generated_masks[identity].add(key)
            if result.max_abs_diff != 0:
                raise ValueError(f"frame {i}: generated mask render is not byte-exact")
            generated_frames += 1
            if case == MASK_ENDPOINT_CONTROL and f32(u["progress"]) == 0:
                desired = b"".join(rect_scene(r, False, textures, w, h))
                if rp != desired or cp != desired:
                    raise ValueError(f"frame {i}: known mask endpoint did not retain exact scene")
                endpoint_records += 1
        if kind in (300, 301):
            verify_page_geometry(command, kind)
            page_frames += 1
            page_exact += result.max_abs_diff == 0
            if f32(u["progress"]) == 0.5 and u["option"][2] == 0:
                expected = page_midpoint_pixels(r, u, textures, w, h)
                for actual in (rp, cp):
                    if not diff_rgba8_buffers(expected, actual, w, h, mode="2d_exact", max_lsb=1).ok:
                        raise ValueError(f"frame {i}: independent page midpoint failed")
                    if kind == 300 and expected != actual:
                        raise ValueError(f"frame {i}: edge-on page altered under scene")
                page_analytic += 1
        if kind == 220 and f32(u["progress"]) == 0.5:
            # The cross-raster envelope has two zero weights at its exact
            # midpoint. This authored control has an empty opaque-black
            # UNDER pass; it cannot be mistaken for the old blended output.
            under = next(p for p in r["passes"] if p["name"] == "wipe_under")
            if under["commands"] or under["clear_color"] != [0.0, 0.0, 0.0, 1.0]:
                raise ValueError(f"frame {i}: unexpected cross-raster midpoint control")
            expected_black = bytes([0, 0, 0, 255]) * (w * h)
            if rp != expected_black or cp != expected_black:
                raise ValueError(f"frame {i}: cross-raster midpoint did not expose UNDER")
        if kind in (230, 231):
            expected, cell = mosaic_pixels(r, u, textures, w, h)
            if expected != cp:
                raise ValueError(f"frame {i}: mathematically exact mosaic candidate failed")
            analytic += 1
        if kind in (200, 210, 211, 215):
            expected, _ = moving_rect_pixels(r, u, textures, w, h)
            verify_rectangle_pixels(expected, rp, cp, w, h, i)
            rect_analytic += 1
        if kind in (900, 901) and case not in FALLBACK_CASES:
            masks += 1
            mask_exact += result.max_abs_diff == 0
        if not result.ok:
            if kind != 231:
                raise ValueError(f"frame {i}: strict Stage 2 failed (type {kind}): {result.to_dict()}")
            mismatches = 0
            for off in range(0, len(rp), 4):
                if max(abs(a - b) for a, b in zip(rp[off:off + 4], cp[off:off + 4])) <= 1:
                    continue
                x, y = (off // 4) % w + 0.5, (off // 4) // w + 0.5
                # The historical discrete mosaic cell residual is separate;
                # the repaired moving rectangles no longer admit edge errors.
                on_edge = f32(round(x / cell) * cell) == x or f32(round(y / cell) * cell) == y
                if not on_edge:
                    raise ValueError(f"frame {i}: unclassified reference mismatch at {x}, {y}")
                mismatches += 1
            known_edges.append({"frame": i, "type": kind, "progress": u["progress"],
                                "options": u["option"], "pixels_gt1": mismatches,
                                "max_abs_diff": result.max_abs_diff})

    failed_temporal = []
    if (len(sequences) != 126 or analytic != 30 or rect_analytic != 75 or masks != 25
            or generated_frames != 306 or len(generated_masks) != 61
            or len({kind for kind, _, _ in generated_masks}) != 59
            or page_frames != 50 or page_analytic != 6 or endpoint_records != 1
            or fallback_frames != 36 or len(fallback_identities) != 6
            or {(kind, opts) for kind, opts, _ in fallback_identities} != FALLBACK_CASES):
        raise ValueError("incomplete generated WIPE cases")
    if any(len(keys) != 1 for keys in generated_masks.values()):
        raise ValueError("generated mask changed during one wipe's progress")
    repeated = [(opts, seed, next(iter(keys))) for (kind, opts, seed), keys in generated_masks.items() if kind == 40]
    if (len(repeated) != 2 or repeated[0][0] != repeated[1][0]
            or repeated[0][1] == repeated[1][1] or repeated[0][2] == repeated[1][2]):
        raise ValueError("fresh random wipe did not regenerate from its actual VM seed")
    for (kind, options, seed), series in sequences.items():
        endpoint_control = (kind, options) in FALLBACK_CASES or (kind, options) == MASK_ENDPOINT_CONTROL
        steps = range(6) if endpoint_control else range(1, 6)
        if [f32(p) for _, p, _ in series] != [wipe_clock_ticks(Fraction(i, 6)) for i in steps]:
            raise ValueError(f"missing/reordered actual VM progress for type {kind} {options}")
        if [i for i, _, _ in series] != list(range(series[0][0], series[0][0] + len(steps))):
            raise ValueError("noncontiguous wipe input")
        # These are fresh non-feedback scene composites, not a feedback history
        # claim. Retain and publish the unchanged strict temporal result even if
        # a 0→1 LSB rounding peak fails that gate.
        drift = check_feedback_drift([d for _, _, d in series])
        if kind in (300, 301):
            if not drift.ok:
                raise ValueError(f"page temporal control failed (type {kind})")
            page_temporal += 1
        if not drift.ok:
            if (kind, options, seed) in generated_masks or (kind, options, seed) in fallback_identities:
                raise ValueError(f"generated mask or fallback temporal control failed (type {kind})")
            failed_temporal.append({"type": kind, "options": options, **drift.to_dict()})
    print(json.dumps({"width": w, "height": h, "stage1_frames": len(ri),
                      "stage2_strict_frames": strict, "stage2_exact_frames": exact,
                      "strict_reference_qualified": not known_edges,
                      "independent_mosaic_exact_frames": analytic,
                      "independent_rectangle_strict_frames": rect_analytic,
                      "external_mask_frames": masks, "external_mask_exact_frames": mask_exact,
                      "generated_mask_exact_frames": generated_frames,
                      "generated_mask_strict_temporal_sequences": len(generated_masks),
                      "known_mask_endpoint_exact_frames": endpoint_records,
                      "reference_fallback_exact_frames": fallback_frames,
                      "reference_fallback_strict_temporal_sequences": len(fallback_identities),
                      "fallback_commercial_effect_semantics": "unverified",
                      "page_strict_frames": page_frames, "page_exact_frames": page_exact,
                      "page_midpoint_independent_frames": page_analytic,
                      "page_strict_temporal_sequences": page_temporal,
                      "reference_mosaic_boundary_failures": known_edges,
                      "reference_rectangle_boundary_failures": [],
                      "stage3_strict_qualified": not failed_temporal,
                      "stage3_strict_failures": failed_temporal}, indent=2))
    if strict_all and (known_edges or failed_temporal or strict != len(ri)):
        raise ValueError("complete typed scene reference failed unchanged full strict frame/temporal gate")
    print("[OK] actual VM progress, strict non-boundary frames, exact independent mosaic and strict rectangle controls")


def verify_lifecycle(ref: Path, cand: Path) -> None:
    """Real nonblocking WIPE_ALL retrigger, end, and fresh completion."""
    rm, ri, rf = _load_sequence(ref)
    cm, ci, cf = _load_sequence(cand)
    for key in ("width", "height", "frame_count", "frame_indices"):
        if rm[key] != cm[key]:
            raise ValueError(f"lifecycle manifest mismatch: {key}")
    w, h = rm["width"], rm["height"]
    expected = [(0, 0), (0, 0), (0, Fraction(1, 12)), (1, 0), (1, 0), (1, Fraction(1, 12)),
                (None, 0), (None, 0), (None, 0), (2, 0), (2, 0)]
    expected += [(2, Fraction(n, 6)) for n in range(1, 6)] + [(None, 0)]
    if rm["frame_count"] != len(expected):
        raise ValueError("incomplete actual wipe lifecycle")
    textures = {t["key"]: (ref / t["file"]).read_bytes()
                for t in json.loads((ref / "textures_manifest.json").read_text())["textures"]}
    lease_frames = rm["native_texture_frames"]
    if len(lease_frames) != len(expected):
        raise ValueError("incomplete actual per-frame texture leases")
    old_keys = set()
    uploads, retirements, sampled_masks = [], [], []
    identities = {}
    results = []
    counts = [0, 0, 0]

    def color(red: int) -> tuple[int, int, int, int]:
        return red, 50, 110, 255

    for i, ((group, progress), r, c, rp, cp, lease) in enumerate(zip(expected, ri, ci, rf, cf, lease_frames, strict=True)):
        if not diff_draw_plans(r, c).ok or rp != cp:
            raise ValueError(f"lifecycle frame {i}: non-exact reference plan/pixels")
        results.append(diff_rgba8_buffers(rp, cp, w, h, mode="2d_exact", max_lsb=1))
        keys = set(lease)
        if len(keys) != len(lease):
            raise ValueError(f"lifecycle frame {i}: duplicate actual lease key")
        uploads.append(len(keys - old_keys))
        retirements.append(len(old_keys - keys))
        old_keys = keys
        wipe = [cmd for p in r["passes"] for cmd in p["commands"] if cmd["kind"] == "wipe_composite"]
        colors = {tuple(rp[n:n+4]) for n in range(0, len(rp), 4)}
        if group is None:
            final = color(95 if i < 9 else 211)
            if wipe or colors != {final} or len(keys) != 1 or {textures[k] for k in keys} != {bytes(final)}:
                raise ValueError(f"lifecycle frame {i}: explicit/natural completion retained old scene or material")
            sampled_masks.append(0)
            continue
        if len(wipe) != 1:
            raise ValueError(f"lifecycle frame {i}: missing active authored wipe")
        cmd = wipe[0]
        u = cmd["uniforms"]
        key = cmd["texture_keys"]["mask"]
        if key not in keys or len(keys) != 3 or len(textures[key]) != w*h*4:
            raise ValueError(f"lifecycle frame {i}: wrong actual mask lease")
        identity = (u["random_seed"], key)
        if group not in identities and any(r != g or r != b or a != 255 for r,g,b,a in zip(*[iter(textures[key])]*4)):
            raise ValueError(f"lifecycle frame {i}: mask is not opaque grayscale")
        if (u["wipe_type"] != 40 or tuple(u["option"]) != (0, 5, 7)
                or f32(u["progress"]) != wipe_clock_ticks(Fraction(progress))
                or identities.setdefault(group, identity) != identity):
            raise ValueError(f"lifecycle frame {i}: wrong actual wipe identity/progress")
        before, after = map(color, ((41, 167), (167, 95), (95, 211))[group])
        if {textures[k] for k in keys - {key}} != {bytes(before), bytes(after)}:
            raise ValueError(f"lifecycle frame {i}: stale or incomplete scene texture lease")
        if colors != ({before, after} if progress else {before}):
            raise ValueError(f"lifecycle frame {i}: wrong independent scene colors at interruption/restart")
        revealed = sum(tuple(rp[n:n+4]) == after for n in range(0, len(rp), 4))
        if revealed < counts[group]:
            raise ValueError(f"lifecycle frame {i}: reveal regressed during one wipe")
        counts[group] = revealed
        sampled_masks.append(1)
    if len({seed for seed, _ in identities.values()}) != 3 or len({key for _, key in identities.values()}) != 3:
        raise ValueError("authored restart reused a retired mask or seed")
    if (cm.get("native_texture_uploads") != uploads or cm.get("native_texture_retirements") != retirements
            or cm.get("native_sampled_masks") != sampled_masks or not check_feedback_drift(results).ok):
        raise ValueError("production native material replacement or strict lifecycle temporal check failed")
    print(f"[OK] {w}x{h} actual authored wipe lifecycle: {len(expected)} exact frames, 3 fresh masks, "
          f"native uploads={sum(uploads)} retirements={sum(retirements)}, zero stale sampled masks")


# This selects the complete simple authored move/scale/raster families from
# the same actual generated VM matrix; unsupported families remain in the
# unchanged full legacy gate and are not counted in the typed-target result.
SAMPLED_CASE_COUNTS = {200: 4, 210: 3, 211: 3, 212: 4, 213: 2, 214: 2, 215: 5, 220: 2, 221: 2}


def _sampled_series(plans: list[dict]) -> dict:
    groups = defaultdict(list)
    for i, plan in enumerate(plans):
        cmd = wipe_command(plan)
        u = cmd["uniforms"]
        if u["wipe_type"] in SAMPLED_CASE_COUNTS:
            groups[(u["wipe_type"], tuple(u["option"]), u["random_seed"])].append((i, f32(u["progress"])))
    counts = {kind: sum(key[0] == kind for key in groups) for kind in SAMPLED_CASE_COUNTS}
    if counts != SAMPLED_CASE_COUNTS:
        raise ValueError(f"incomplete typed-target sequence families: {counts}")
    for key, series in groups.items():
        if len(series) != 5 or [p for _, p in series] != [wipe_clock_ticks(Fraction(i, 6)) for i in range(1, 6)]:
            raise ValueError(f"missing or reordered actual authored sampled sequence {key}")
        if [i for i, _ in series] != list(range(series[0][0], series[0][0] + 5)):
            raise ValueError("noncontiguous sampled sequence")
    return groups


def stage_sampled_reference(ref: Path, staged: Path) -> None:
    manifest, plans, _ = _load_sequence(ref)
    groups = _sampled_series(plans)
    selected = sorted(i for series in groups.values() for i, _ in series)
    if manifest["frame_count"] != 637 or len(selected) != 135 or len(set(selected)) != 135:
        raise ValueError("wrong full authored typed-target input coverage")
    if ref.resolve() == staged.resolve() or (staged.exists() and any(staged.iterdir())):
        raise ValueError("sampled reference output must be an independent empty directory")
    staged.mkdir(parents=True, exist_ok=True)
    result = dict(manifest, frame_count=len(selected),
                  frame_indices=[manifest["frame_indices"][i] for i in selected],
                  sampled_wipe_selected_indices=selected)
    if "native_texture_frames" in manifest:
        result["native_texture_frames"] = [manifest["native_texture_frames"][i] for i in selected]
    (staged/"manifest.json").write_text(json.dumps(result))
    texture_manifest = json.loads((ref/"textures_manifest.json").read_text())
    for entry in texture_manifest["textures"]:
        name = entry["file"]
        if Path(name).name != name:
            raise ValueError("unexpected nested authored texture filename")
        shutil.copyfile(ref/name, staged/name)
    shutil.copyfile(ref/"textures_manifest.json", staged/"textures_manifest.json")
    for out, old in enumerate(selected):
        for suffix in ("_ir.json", "_fb.rgba"):
            shutil.copyfile(ref/f"frame_{old}{suffix}", staged/f"frame_{out}{suffix}")
    print(f"[OK] staged {len(selected)} actual authored samples in {len(groups)} full sequences; 502 other frames excluded")


def stage_sampled_candidate(full: Path, staged: Path, selected_ref: Path) -> None:
    """Reuse exact selected frames of a complete qualified typed execution."""
    fm, fi, ff = _load_sequence(full)
    sm, si, _ = _load_sequence(selected_ref)
    indices = sm.get("sampled_wipe_selected_indices", [])
    if (fm["frame_count"] != 637 or sm["frame_count"] != 135
            or len(indices) != 135 or len(set(indices)) != 135
            or any(type(i) is not int or i < 0 or i >= 637 for i in indices)
            or fm.get("execution_backend") != "rd_vulkan"
            or fm.get("sampled_wipe_required") is not True
            or fm.get("rd_dispatch_mode") != "batch" or not fm.get("rd_device_name")
            or len(fm.get("rd_batch_frames", [])) != 637
            or (fm["width"], fm["height"]) != (sm["width"], sm["height"])
            or sm["frame_indices"] != [fm["frame_indices"][i] for i in indices]):
        raise ValueError("selected control requires the complete actual typed frame sequence")
    if any(not diff_draw_plans(fi[source], si[n]).ok for n, source in enumerate(indices)):
        raise ValueError("selected candidate does not name its exact original source plans")
    if staged.resolve() in (full.resolve(), selected_ref.resolve()) or (staged.exists() and any(staged.iterdir())):
        raise ValueError("selected candidate output must be an independent empty directory")
    staged.mkdir(parents=True, exist_ok=True)
    result = dict(fm, frame_count=135, frame_indices=sm["frame_indices"],
                  rd_batch_frames=[fm["rd_batch_frames"][i] for i in indices])
    for key in ("native_texture_uploads", "native_texture_retirements", "native_sampled_masks"):
        if key in fm:
            if len(fm[key]) != 637: raise ValueError("incomplete actual typed texture sequence")
            result[key] = [fm[key][i] for i in indices]
    (staged / "manifest.json").write_text(json.dumps(result))
    for n, i in enumerate(indices):
        for suffix in ("_ir.json","_fb.rgba"):
            shutil.copyfile(full/f"frame_{i}{suffix}", staged/f"frame_{n}{suffix}")
    print("[OK] reused 135 independently selected frames from the complete actual typed execution")


def _sampled_batch_matches(plan: dict, stats: dict) -> bool:
    expected = {"sampled_wipe_targets": 2, "typed_emote_targets": 0, "retained_image_versions": 0, "clears": 2, "copies": 0, "image_copies": 0, "readbacks": 1,
                "submits": 1, "syncs": 1, "active": False, "pending": 0, "deferred": 0,
                "dispatches": 1 + sum(cmd["kind"] == "sprite_2d" for p in plan["passes"] for cmd in p["commands"])}
    return all(type(stats.get(k)) is type(value) and stats[k] == value for k,value in expected.items())


def verify_sampled(ref: Path, cand: Path) -> None:
    rm, ri, rf = _load_sequence(ref)
    cm, ci, cf = _load_sequence(cand)
    if rm["frame_count"] != 135 or len(rm.get("sampled_wipe_selected_indices", [])) != 135:
        raise ValueError("typed samples must use the complete selected actual reference")
    if any(rm[k] != cm[k] for k in ("width", "height", "frame_count", "frame_indices")):
        raise ValueError("typed reference sequence manifest mismatch")
    if cm.get("execution_backend") != "rd_vulkan" or cm.get("sampled_wipe_required") is not True:
        raise ValueError("missing actual strict typed GPU execution mode")
    if cm.get("rd_dispatch_mode") != "batch" or not cm.get("rd_device_name"):
        raise ValueError("missing same-device aggregate receipt")
    records = cm.get("rd_batch_frames", [])
    if len(records) != 135:
        raise ValueError("missing typed batch receipts")
    w, h = rm["width"], rm["height"]
    textures = {t["key"]: (ref/t["file"]).read_bytes()
                for t in json.loads((ref/"textures_manifest.json").read_text())["textures"]}
    groups = _sampled_series(ri)
    results = []
    for i, (r,c,rp,cp,stats) in enumerate(zip(ri,ci,rf,cf,records,strict=True)):
        if not diff_draw_plans(r,c).ok:
            raise ValueError(f"sampled frame {i}: strict Stage 1")
        if not _sampled_batch_matches(r,stats):
            raise ValueError(f"sampled frame {i}: image ownership or command/copy boundary wrong")
        result = diff_rgba8_buffers(rp,cp,w,h,mode="2d_exact",max_lsb=1)
        if not result.ok:
            raise ValueError(f"sampled frame {i}: strict Stage 2 failed: {result.to_dict()}")
        u = wipe_command(r)["uniforms"]
        if u["wipe_type"] in (200,210,211,215):
            expected, _ = moving_rect_pixels(r,u,textures,w,h)
            verify_rectangle_pixels(expected,rp,cp,w,h,i)
        results.append(result)
    failures = []
    for key, series in groups.items():
        drift = check_feedback_drift([results[i] for i,_ in series])
        if not drift.ok: failures.append((key, drift.reason))
    print(f"SAMPLED_WIPE {w}x{h} stage2={len(results)}/135 byte_exact={sum(d.max_abs_diff == 0 for d in results)} "
          f"stage3={len(groups)-len(failures)}/{len(groups)} qualified_sequences")
    for key,reason in failures:
        print(f"SAMPLED_WIPE_TEMPORAL_FAIL {key}: {reason}")
    if failures:
        raise ValueError("strict sampled-target temporal residuals remain; no qualification")


# Existing rich WGPU ordinary producers. 43/44 are actual WIPE1 + Overlay
# continuation plans, unchanged. Other selected ordinary main scenes are
# wrapped in a fixed-front endpoint solely to test typed destination/source
# semantics against their independently verified ordinary frame.
RICH_IMAGE_CASES = (2,11,12,13,14,15,*range(31,47),*range(53,59))
RICH_OVERLAY_GROUPS = {2:1,31:1,32:2,33:1,34:1,35:1,36:1,37:2,38:1,39:1,40:1,41:1,42:1,43:2,44:2,45:1,46:1}


def _fixed_front_wrapper(plan: dict) -> dict:
    p = copy.deepcopy(plan)
    if any(c["kind"] == "wipe_composite" for x in p["passes"] for c in x["commands"]):
        return p
    main = p["passes"].pop()
    if main["render_target"] != "swapchain" or main["name"] != "main":
        raise ValueError("expected existing rich ordinary main pass")
    main.update(name="wipe_current", render_target="rt_current")
    for cmd in main["commands"]:
        cmd.update(pass_name="wipe_current", render_target="rt_current")
    black = [0.,0.,0.,1.]
    p["passes"] += [
        {"name":"wipe_under","render_target":"rt_under","commands":[],"clear_color":black}, main,
        {"name":"wipe_next","render_target":"rt_next","commands":[],"clear_color":[0.,0.,0.,0.]},
        {"name":"wipe_composite","render_target":"swapchain","clear_color":black,"commands":[{
         "kind":"wipe_composite","pass_name":"wipe_composite","render_target":"swapchain",
         "blend_state":{"alpha_blend":False,"alpha_test":False,"blend":"Normal","blend_code":0,"culling":False},
         "depth_state":{"depth_test":False,"depth_write":False},"scissor_rect":None,"transform":None,
         "texture_keys":{"current":"rt_current","next":"rt_next","under":"rt_under","mask":None},
         "uniforms":{"is_page_wipe":False,"option":[],"progress":0.5,"random_seed":0,"wipe_type":1}}]}]
    return p


def stage_sampled_rich_reference(ref: Path, staged: Path) -> None:
    manifest, plans, _ = _load_sequence(ref)
    if manifest["frame_count"] != 59 or manifest.get("native_texture_frames") is not None:
        raise ValueError("wrong existing rich WGPU reference")
    selected = tuple(i for i,p in enumerate(plans) if any(
        c["kind"] in ("mesh_3d","emote_sprite") or (c["kind"]=="sprite_2d" and c["blend_state"].get("blend_code")==5)
        for x in p["passes"] for c in x["commands"]))
    if selected != RICH_IMAGE_CASES:
        raise ValueError(f"unexpected rich producer control coverage {selected}")
    if ref.resolve() == staged.resolve() or (staged.exists() and any(staged.iterdir())):
        raise ValueError("rich reference output must be independent and empty")
    staged.mkdir(parents=True,exist_ok=True)
    (staged/"manifest.json").write_text(json.dumps(dict(manifest,frame_count=len(selected),
        frame_indices=[manifest["frame_indices"][i] for i in selected],
        sampled_rich_selected_indices=list(selected))))
    tex_manifest = json.loads((ref/"textures_manifest.json").read_text())
    for entry in tex_manifest["textures"]:
        name = entry["file"]
        if Path(name).name != name: raise ValueError("unexpected nested authored texture filename")
        shutil.copyfile(ref/name,staged/name)
    shutil.copyfile(ref/"textures_manifest.json",staged/"textures_manifest.json")
    for n,i in enumerate(selected):
        (staged/f"frame_{n}_ir.json").write_text(json.dumps(_fixed_front_wrapper(plans[i])))
        shutil.copyfile(ref/f"frame_{i}_fb.rgba",staged/f"frame_{n}_fb.rgba")
    print(f"[OK] rich image producers {len(selected)} existing reference frames; 2 real WIPE and fixed-front wrapped ordinary scenes")


def verify_sampled_rich(ref: Path, cand: Path, baseline: Path) -> None:
    rm, ri, _ = _load_sequence(ref)
    cm, ci, cp = _load_sequence(cand)
    bm, _, bp = _load_sequence(baseline)
    selected = rm.get("sampled_rich_selected_indices", [])
    if selected != list(RICH_IMAGE_CASES) or bm["frame_count"] != 59 or bm.get("execution_backend") != "rd_vulkan":
        raise ValueError("missing prior full actual WGPU-verified Godot baseline")
    if (rm["width"],rm["height"]) != (bm["width"],bm["height"]) or any(rm[k]!=cm[k] for k in ("width","height","frame_count","frame_indices")):
        raise ValueError("rich typed reference manifest mismatch")
    if cm.get("execution_backend")!="rd_vulkan" or cm.get("sampled_wipe_required") is not True or cm.get("rd_dispatch_mode")!="batch":
        raise ValueError("missing required typed actual GPU receipt")
    if not cm.get("rd_device_name") or cm["rd_device_name"]!=bm.get("rd_device_name"):
        raise ValueError("ordinary and typed device mismatch")
    records=cm.get("rd_batch_frames",[])
    if len(records)!=len(selected): raise ValueError("missing rich typed records")
    for n,i in enumerate(selected):
        if not diff_draw_plans(ri[n],ci[n]).ok or bp[i]!=cp[n]:
            d=diff_rgba8_buffers(bp[i],cp[n],rm["width"],rm["height"],mode="2d_exact",max_lsb=1)
            raise ValueError(f"rich frame {i}: exact ordinary-to-typed producer mismatch {d.to_dict()}")
        stats=records[n]
        emote=i in (12,13,14,15)
        images=RICH_OVERLAY_GROUPS.get(i,0)
        expected={"sampled_wipe_targets":2,"typed_emote_targets":int(emote),
                  "retained_image_versions":int(emote),"image_copies":images,
                  "copies":images+int(i in (43,44)),"clears":2+int(emote),
                  "readbacks":1,"submits":1,"syncs":1,"active":False,"pending":0,"deferred":0}
        if any(type(stats.get(k)) is not type(v) or stats[k]!=v for k,v in expected.items()):
            raise ValueError(f"rich frame {i}: wrong necessary snapshots/typed versions/lifetime")
        if emote and stats.get("same_version_reuse") is not True:
            raise ValueError(f"rich frame {i}: exact unchanged image version not proven")
        if i==15 and (stats.get("feedback_preflight_refusal") is not True
                      or stats.get("feedback_failure_rollback") is not True):
            raise ValueError("actual early malformed effect refusal and late retained feedback rollback not proven")
    print(f"[OK] {len(selected)} exact ordinary-to-typed rich producer frames; "
          "7 mesh, 4 versioned E-mote (+ same-version, early refusal and late feedback rollback), "
          "all real Overlay controls; no conversion copy or intermediate CPU readback")


# The same authored ordinary Overlay commands, exposed through an actual
# alpha-over WIPE family with both affected scenes transparent. WIPE1
# deliberately ignores UNDER and would be a vacuous all-transparent test.
UNDER_OVERLAY_CASES = tuple(i for i in RICH_IMAGE_CASES if i in RICH_OVERLAY_GROUPS and i not in (43,44))


def _under_overlay_plan(plan: dict, move: dict) -> dict:
    p = copy.deepcopy(plan)
    if len(p["passes"]) != 4 or any("target_version" in x for x in p["passes"]):
        raise ValueError("expected independent ordinary Overlay source")
    under, current, nxt, composite = p["passes"]
    if ([x["render_target"] for x in p["passes"]] != ["rt_under", "rt_current", "rt_next", "swapchain"]
            or under["commands"] or nxt["commands"]
            or not any(c["kind"] == "sprite_2d" and c["blend_state"].get("blend_code") == 5
                       for c in current["commands"])):
        raise ValueError("missing exact ordinary Overlay producer")
    if (move["uniforms"].get("wipe_type") != 200 or move["texture_keys"].get("mask") is not None
            or [move["texture_keys"].get(k) for k in ("under", "current", "next")]
            != ["rt_under", "rt_current", "rt_next"]):
        raise ValueError("UNDER requires genuine type200 alpha-over compositor with explicit scene bindings")
    under["commands"] = current["commands"]
    under["clear_color"] = current["clear_color"]
    for cmd in under["commands"]:
        cmd.update(pass_name="wipe_under", render_target="rt_under")
    current["commands"] = []
    current["clear_color"] = nxt["clear_color"] = [0., 0., 0., 0.]
    composite["commands"] = [copy.deepcopy(move)]
    return p


def _under_visibility(frames: list[bytes]) -> tuple[int, int, int]:
    # Opaque black is observable and a real Overlay case here. A separate
    # source case has partial alpha. Refuse transparent/vacuous output,
    # but never discard either authored color/alpha semantic.
    if any(not pixels or any(a == 0 for a in pixels[3::4]) for pixels in frames):
        raise ValueError("UNDER independent ordinary reference must be nonblank with nonzero alpha")
    visible = sum(len(p) // 4 for p in frames)
    partial = sum(0 < a < 255 for p in frames for a in p[3::4])
    opaque_black = sum(all(p[k:k+4] == bytes((0, 0, 0, 255)) for k in range(0, len(p), 4)) for p in frames)
    if partial == 0 or opaque_black == 0:
        raise ValueError("UNDER source lost partial-alpha or opaque-black coverage")
    return visible, partial, opaque_black


def stage_under_overlay_reference(rich: Path, staged: Path, sampled_move: Path) -> None:
    rm, rp, rf = _load_sequence(rich)
    sm, sp, _ = _load_sequence(sampled_move)
    if (rm.get("sampled_rich_selected_indices") != list(RICH_IMAGE_CASES)
            or rm["frame_count"] != len(RICH_IMAGE_CASES) or sm["frame_count"] != 135
            or (rm["width"], rm["height"]) != (sm["width"], sm["height"])):
        raise ValueError("UNDER requires both existing actual generated rich and sampled references")
    _sampled_series(sp)
    move = next((wipe_command(p) for p in sp if wipe_command(p)["uniforms"]["wipe_type"] == 200
                 and wipe_command(p)["texture_keys"].get("mask") is None), None)
    if (move is None or len(UNDER_OVERLAY_CASES) != 15
            or sum(RICH_OVERLAY_GROUPS[i] for i in UNDER_OVERLAY_CASES) != 17):
        raise ValueError("missing actual alpha-over/Overlay coverage")
    if staged.resolve() in (rich.resolve(), sampled_move.resolve()) or (staged.exists() and any(staged.iterdir())):
        raise ValueError("UNDER output must be an independent empty directory")
    selected = [RICH_IMAGE_CASES.index(i) for i in UNDER_OVERLAY_CASES]
    visible, partial, black = _under_visibility([rf[i] for i in selected])
    manifest = dict(rm, frame_count=len(selected), frame_indices=[rm["frame_indices"][i] for i in selected],
                    sampled_under_selected_indices=list(UNDER_OVERLAY_CASES))
    del manifest["sampled_rich_selected_indices"]
    staged.mkdir(parents=True, exist_ok=True)
    (staged / "manifest.json").write_text(json.dumps(manifest))
    textures = json.loads((rich / "textures_manifest.json").read_text())
    for entry in textures["textures"]:
        name = entry["file"]
        if Path(name).name != name:
            raise ValueError("unexpected nested authored texture filename")
        shutil.copyfile(rich / name, staged / name)
    shutil.copyfile(rich / "textures_manifest.json", staged / "textures_manifest.json")
    for n, i in enumerate(selected):
        (staged / f"frame_{n}_ir.json").write_text(json.dumps(_under_overlay_plan(rp[i], move)))
        (staged / f"frame_{n}_fb.rgba").write_bytes(rf[i])
    print(f"[OK] 15 constructed visible UNDER Overlay controls from actual generated source; "
          f"nonzero alpha={visible}, partial alpha={partial}, opaque black frames={black}")


def verify_under_overlay(ref: Path, candidate: Path, baseline: Path, resident_report: Path | None = None) -> None:
    rm, ri, rf = _load_sequence(ref)
    cm, ci, cp = _load_sequence(candidate)
    bm, _, bp = _load_sequence(baseline)
    selected = rm.get("sampled_under_selected_indices")
    if (selected != list(UNDER_OVERLAY_CASES) or bm["frame_count"] != 59 or bm.get("execution_backend") != "rd_vulkan"
            or rm["frame_indices"] != [bm["frame_indices"][i] for i in selected]
            or (rm["width"], rm["height"]) != (bm["width"], bm["height"])
            or any(rm[k] != cm[k] for k in ("width", "height", "frame_count", "frame_indices"))):
        raise ValueError("missing exact independently verified ordinary UNDER reference scope")
    if (cm.get("execution_backend") != "rd_vulkan" or cm.get("sampled_wipe_required") is not True
            or cm.get("rd_dispatch_mode") != "batch" or not cm.get("rd_device_name")
            or cm["rd_device_name"] != bm.get("rd_device_name")):
        raise ValueError("missing exact typed local GPU UNDER baseline")
    records = cm.get("rd_batch_frames", [])
    if len(records) != len(selected):
        raise ValueError("missing UNDER frame receipts")
    _under_visibility(rf)
    for n, i in enumerate(selected):
        if not diff_draw_plans(ri[n], ci[n]).ok or rf[n] != bp[i] or rf[n] != cp[n]:
            raise ValueError(f"UNDER frame {i}: exact nonblank independent ordinary output failed")
        expected = {"sampled_wipe_targets": 2, "typed_emote_targets": 0, "retained_image_versions": 0,
                    "clears": 2, "copies": RICH_OVERLAY_GROUPS[i], "image_copies": 0, "readbacks": 1,
                    "submits": 1, "syncs": 1, "active": False, "pending": 0, "deferred": 0}
        stats = records[n]
        if any(type(stats.get(k)) is not type(v) or stats[k] != v for k, v in expected.items()):
            raise ValueError(f"UNDER frame {i}: exact necessary baseline snapshots/lifetime failed")
    if resident_report is not None:
        report = json.loads((resident_report / "manifest.json").read_text())
        expected = {"ok": True, "actual_main_graph": True, "direct_resident_storage": True,
                    "direct_raw_capture_not_displayed": True, "exact_frames": 15, "frame_indices": list(range(15)),
                    "copies": 17, "image_copies": 17, "direct_image_presentations": 15, "buffer_resolves": 0,
                    "ordinary_cpu_readbacks": 0, "explicit_local_submits": 0, "explicit_local_syncs": 0,
                    "explicit_async_captures": 19, "capture_bound_verified": True, "cpu_fallback_rebound": False,
                    "failed_spare_generation_invalidated": 1, "unqualified_history_indices": [],
                    "clear_only_direct_exact": True, "clear_only_explicit_capture": 1,
                    "direct_legacy_pipeline_absent": True, "direct_wipe_pipeline_compiled": True}
        session = report.get("session", {})
        scene_expected = {"ok": True, "cpu_submissions": 0, "direct_write_receipts": 5,
                          "same_size_target_and_wrapper_reused": True, "rejected_frame_retained": True,
                          "source_binding": "generated_static_descriptor_set"}
        if (any(type(report.get(k)) is not type(v) or report[k] != v for k, v in expected.items())
                or report.get("device") != cm["rd_device_name"] or type(session) is not dict
                or any(type(session.get(k)) is not type(v) or session[k] != v for k, v in scene_expected.items())):
            raise ValueError("UNDER direct exact image/copy/scene receipt failed")
        print("[OK] 15 actual direct UNDER exact nonblank controls, 17 required image snapshots, no resolve/readback/fence")
    else:
        print("[OK] 15 exact nonblank UNDER ordinary→typed buffer baseline frames; 17 necessary snapshots")


def _verify_native_transparent_pixels(rm, ri, rf, cm, ci, cp, blend: int) -> None:
    """Independent native source/physical pixel gate, separate from Godot owner receipts."""
    if blend not in range(5) or (rm["width"], rm["height"], rm["frame_count"]) != (64, 48, 7):
        raise ValueError("missing actual native transparent WIPE source extent")
    if rm["frame_indices"] != list(range(1, 8)) or any(rm[k] != cm[k] for k in
            ("width", "height", "frame_count", "frame_indices")):
        raise ValueError("actual transparent frame order differs")
    # The native producer builds opaque blue UNDER and, in both moving
    # scenes, alpha96 Normal then an overlapping independently alpha96
    # sprite carrying the selected real OBJECT.BLEND. Two alpha96 layers
    # must saturating-add to 192 (not source-over alpha156). These
    # independently computed overlap outputs include opaque blue UNDER.
    overlap = ((42, 68, 49, 255), (68, 68, 49, 255), (68, 0, 49, 255),
               (42, 0, 49, 255), (68, 68, 49, 255))[blend]
    at = 4 * (16 * 64 + 16)
    if len(set(rf)) < 3 or tuple(rf[0][at:at+4]) != overlap:
        raise ValueError("missing independently calculated nonblank transparent overlap/progress")
    for n, plan in enumerate(ri):
        passes = plan["passes"]
        if len(passes) != 4 or [p["render_target"] for p in passes] != [
                "rt_under", "rt_current", "rt_next", "swapchain"]:
            raise ValueError("not the actual native order-limited four-pass source")
        if [len(p["commands"]) for p in passes] != [1, 2, 2, 1]:
            raise ValueError("missing actual independent overlapping moving layers")
        if any(p["clear_color"] != [0., 0., 0., 0.] for p in passes[1:3]):
            raise ValueError("moving source targets are not independently transparent")
        for p in passes[1:3]:
            if [c["blend_state"]["blend_code"] for c in p["commands"]] != [0, blend]:
                raise ValueError("actual native OBJECT.BLEND producer differs")
        command = passes[-1]["commands"][0]
        if command["kind"] != "wipe_composite" or command["uniforms"]["wipe_type"] != 200:
            raise ValueError("missing real authored native WIPE200")
        if rf[n][-4:] != bytes([0, 0, 200, 255]) or not diff_draw_plans(plan, ci[n]).ok or rf[n] != cp[n]:
            raise ValueError(f"actual transparent blend {blend} frame {n}: native WGPU pixels/IR not exact")


def verify_native_transparent_alpha(ref: Path, candidate: Path, blend: int,
                                    resident_report: Path | None = None) -> None:
    """Independent actual native semitransparent ordinary OBJECT.BLEND 0–4."""
    rm, ri, rf = _load_sequence(ref)
    cm, ci, cp = _load_sequence(candidate)
    _verify_native_transparent_pixels(rm, ri, rf, cm, ci, cp, blend)
    if (cm.get("execution_backend") != "rd_vulkan" or cm.get("sampled_wipe_required") is not True
            or cm.get("rd_dispatch_mode") != "batch" or not cm.get("rd_device_name")):
        raise ValueError("missing required typed local actual GPU path")
    records = cm.get("rd_batch_frames", [])
    if len(records) != 7:
        raise ValueError("missing exact transparent typed local receipts")
    for plan, stats in zip(ri, records):
        if not _sampled_batch_matches(plan, stats):
            raise ValueError("transparent typed local dispatch/batch/owner lifetime differs")
    if resident_report is not None:
        report = json.loads((resident_report / "manifest.json").read_text())
        wanted = {"ok": True, "actual_main_graph": True, "direct_resident_storage": True,
                  "direct_raw_capture_not_displayed": True, "exact_frames": 7,
                  "frame_indices": list(range(7)), "dispatches": 42,
                  "explicit_async_captures": 11, "reference_fallback_frames": 0,
                  "direct_image_presentations": 7, "buffer_resolves": 0, "copies": 0, "image_copies": 0,
                  "ordinary_cpu_readbacks": 0, "explicit_local_submits": 0, "explicit_local_syncs": 0,
                  "capture_bound_verified": True, "cpu_fallback_rebound": False,
                  "failed_spare_generation_invalidated": 1, "unqualified_history_indices": [],
                  "clear_only_direct_exact": True, "clear_only_explicit_capture": 1,
                  "direct_legacy_pipeline_absent": True, "direct_wipe_pipeline_compiled": True,
                  "direct_under_role_validated": True}
        scene = report.get("session", {})
        scene_wanted = {"ok": True, "cpu_submissions": 0, "direct_write_receipts": 5,
                        "same_size_target_and_wrapper_reused": True, "rejected_frame_retained": True,
                        "source_binding": "generated_static_descriptor_set"}
        if (any(type(report.get(k)) is not type(v) or report[k] != v for k, v in wanted.items())
                or report.get("device") != cm["rd_device_name"] or type(scene) is not dict
                or any(type(scene.get(k)) is not type(v) or scene[k] != v for k, v in scene_wanted.items())):
            raise ValueError("missing exact actual transparent direct image/scene receipt")
        print(f"[OK] native transparent blend {blend}: 7 WGPU=typed local=direct frames byte-exact, no conversion copy/CPU fallback")
    else:
        print(f"[OK] native transparent blend {blend}: 7 actual WGPU→typed local frames byte-exact")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ref", type=Path)
    parser.add_argument("cand", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--lifecycle", action="store_true")
    mode.add_argument("--stage-sampled-reference", action="store_true")
    mode.add_argument("--stage-sampled-candidate", action="store_true")
    mode.add_argument("--verify-sampled", action="store_true")
    mode.add_argument("--verify-complete-typed", action="store_true")
    mode.add_argument("--stage-sampled-rich-reference", action="store_true")
    mode.add_argument("--verify-sampled-rich", action="store_true")
    mode.add_argument("--stage-under-overlay-reference",action="store_true")
    mode.add_argument("--verify-under-overlay",action="store_true")
    mode.add_argument("--verify-transparent-alpha",action="store_true")
    parser.add_argument("--blend",type=int,choices=range(5))
    parser.add_argument("--baseline",type=Path)
    parser.add_argument("--resident-report",type=Path)
    args = parser.parse_args()
    if args.stage_sampled_candidate:
        if args.baseline is None: parser.error("sampled candidate stage requires exact selected input reference")
        stage_sampled_candidate(args.ref,args.cand,args.baseline)
    elif args.verify_complete_typed:
        verify(args.ref,args.cand,strict_all=True)
    elif args.stage_under_overlay_reference:
        if args.baseline is None: parser.error("UNDER stage requires the existing actual sampled move reference")
        stage_under_overlay_reference(args.ref,args.cand,args.baseline)
    elif args.verify_transparent_alpha:
        if args.blend is None:
            parser.error("--verify-transparent-alpha requires --blend 0..4")
        verify_native_transparent_alpha(args.ref, args.cand, args.blend, args.resident_report)
    elif args.verify_under_overlay:
        if args.baseline is None: parser.error("UNDER requires independently verified ordinary GPU baseline")
        verify_under_overlay(args.ref,args.cand,args.baseline,args.resident_report)
    elif args.verify_sampled_rich:
        if args.baseline is None: parser.error("rich typed verification requires prior exact ordinary GPU baseline")
        verify_sampled_rich(args.ref,args.cand,args.baseline)
    else:
        (verify_lifecycle if args.lifecycle else stage_sampled_reference if args.stage_sampled_reference else verify_sampled if args.verify_sampled else stage_sampled_rich_reference if args.stage_sampled_rich_reference else verify)(args.ref, args.cand)
