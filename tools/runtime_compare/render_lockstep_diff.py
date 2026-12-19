#!/usr/bin/env python3
"""Dual-Backend Lockstep Differential Verification Harness for Urgal / Siglus.

Implements the 3-stage verification protocol documented in docs/SIGLUS_RENDER_MATRIX.md:
  - Stage 1: Logic / Command-Graph Diff on Schema v1 normalized draw-plan JSONs.
  - Stage 2: RGBA8 Pixel Diff with strict 2D/Wipe (<= 1 LSB) and 3D/E-mote
    (interior-strict + edge-seam-bounded) gates, plus optional 4-panel diagnostic PNG.
  - Stage 3: Multi-Frame Feedback Drift Gate over virtual-clock FrameCapture sequences.

Zero non-stdlib runtime dependencies; Pillow (PIL) is strictly optional for PNG output.
"""

from __future__ import annotations

import argparse
from dataclasses import asdict, dataclass, field
import json
import math
from pathlib import Path
import sys
from typing import Any, Mapping, Sequence

try:
    from PIL import Image as _PILImage  # type: ignore[import-not-found]
except ImportError:  # pragma: no cover - tested via mock
    _PILImage = None


def _is_number(val: Any) -> bool:
    return isinstance(val, (int, float)) and not isinstance(val, bool)


def _is_valid_int(val: Any) -> bool:
    return isinstance(val, int) and not isinstance(val, bool)


def _is_valid_nonneg_int(val: Any) -> bool:
    return _is_valid_int(val) and val >= 0


def _is_valid_nonneg_finite_float(val: Any) -> bool:
    return _is_number(val) and math.isfinite(float(val)) and float(val) >= 0.0


def _sanitize_for_json(val: Any) -> Any:
    """Convert non-finite floats to explicit strings so json.dumps(allow_nan=False) never fails."""
    if isinstance(val, float) and not math.isfinite(val):
        if math.isnan(val):
            return "NaN"
        return "Infinity" if val > 0.0 else "-Infinity"
    if isinstance(val, Mapping):
        return {k: _sanitize_for_json(v) for k, v in val.items()}
    if isinstance(val, list):
        return [_sanitize_for_json(v) for v in val]
    if isinstance(val, tuple):
        return [_sanitize_for_json(v) for v in val]
    return val


def _dump_json(payload: Any) -> str:
    return json.dumps(_sanitize_for_json(payload), indent=2, sort_keys=True, allow_nan=False)


# ---------------------------------------------------------------------------
# Stage 1: Logic / Command-Graph Diff
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class Divergence:
    path: str
    reason: str
    ref_value: Any
    cand_value: Any


@dataclass(frozen=True)
class Stage1Result:
    ok: bool
    first_divergence_path: str | None = None
    reason: str | None = None
    ref_value: Any = None
    cand_value: Any = None
    divergences: list[dict[str, Any]] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def _diff_values(
    ref: Any,
    cand: Any,
    path: str,
    float_eps: float,
    out: list[Divergence],
    max_divergences: int,
) -> None:
    if len(out) >= max_divergences:
        return

    # Strictly separate bool from int/float (Python bool subclasses int).
    if isinstance(ref, bool) or isinstance(cand, bool):
        if type(ref) is not type(cand) or ref != cand:
            out.append(Divergence(path, "bool mismatch", ref, cand))
        return

    if _is_number(ref) and _is_number(cand):
        rf = float(ref)
        cf = float(cand)
        if not math.isfinite(rf) or not math.isfinite(cf):
            out.append(Divergence(path, "non-finite float", ref, cand))
            return
        if isinstance(ref, int) and isinstance(cand, int):
            if ref != cand:
                out.append(Divergence(path, "int mismatch", ref, cand))
            return
        if abs(rf - cf) > float_eps:
            out.append(
                Divergence(
                    path,
                    f"float diff {abs(rf - cf):.6g} exceeds eps {float_eps:.6g}",
                    rf,
                    cf,
                )
            )
        return

    if type(ref) is not type(cand):
        out.append(
            Divergence(
                path,
                f"type mismatch ({type(ref).__name__} vs {type(cand).__name__})",
                ref,
                cand,
            )
        )
        return

    if isinstance(ref, Mapping):
        ref_keys = sorted(ref.keys())
        cand_keys = sorted(cand.keys())
        if ref_keys != cand_keys:
            missing = [k for k in ref_keys if k not in cand]
            extra = [k for k in cand_keys if k not in ref]
            out.append(
                Divergence(
                    path,
                    f"key set mismatch (missing={missing}, extra={extra})",
                    ref_keys,
                    cand_keys,
                )
            )
            return
        for k in ref_keys:
            child_path = f"{path}.{k}" if path else str(k)
            _diff_values(ref[k], cand[k], child_path, float_eps, out, max_divergences)
            if len(out) >= max_divergences:
                return
        return

    if isinstance(ref, (list, tuple)):
        if len(ref) != len(cand):
            out.append(
                Divergence(
                    path,
                    f"length mismatch ({len(ref)} vs {len(cand)})",
                    len(ref),
                    len(cand),
                )
            )
            return
        for idx, (rv, cv) in enumerate(zip(ref, cand)):
            _diff_values(rv, cv, f"{path}[{idx}]", float_eps, out, max_divergences)
            if len(out) >= max_divergences:
                return
        return

    if ref != cand:
        out.append(Divergence(path, "value mismatch", ref, cand))


def diff_draw_plans(
    ref_plan: Mapping[str, Any] | str,
    cand_plan: Mapping[str, Any] | str,
    *,
    float_eps: float = 1e-5,
    max_divergences: int = 16,
) -> Stage1Result:
    """Compare two normalized Schema v1 draw-plan dicts (or JSON strings)."""
    if not _is_valid_nonneg_finite_float(float_eps):
        raise ValueError(f"float_eps must be a finite non-negative number, got {float_eps!r}")
    if not _is_valid_int(max_divergences) or max_divergences < 1:
        raise ValueError(f"max_divergences must be an integer >= 1, got {max_divergences!r}")
    eps = float(float_eps)

    if isinstance(ref_plan, str):
        ref_plan = json.loads(ref_plan)
    if isinstance(cand_plan, str):
        cand_plan = json.loads(cand_plan)
    if not isinstance(ref_plan, Mapping) or not isinstance(cand_plan, Mapping):
        return Stage1Result(
            ok=False,
            first_divergence_path="",
            reason="both plans must be JSON objects",
            ref_value=type(ref_plan).__name__,
            cand_value=type(cand_plan).__name__,
        )

    divergences: list[Divergence] = []

    # Enforce required Schema v1 top-level fields on both plans.
    for req_key in ("schema_version", "logical_size", "passes"):
        if req_key not in ref_plan or req_key not in cand_plan:
            divergences.append(
                Divergence(
                    req_key,
                    f"missing required top-level key '{req_key}'",
                    ref_plan.get(req_key),
                    cand_plan.get(req_key),
                )
            )
            break

    if not divergences:
        ref_sv = ref_plan["schema_version"]
        cand_sv = cand_plan["schema_version"]
        if not _is_valid_int(ref_sv) or ref_sv != 1 or not _is_valid_int(cand_sv) or cand_sv != 1:
            divergences.append(
                Divergence(
                    "schema_version",
                    "schema_version must equal integer 1 in both plans",
                    ref_sv,
                    cand_sv,
                )
            )

    if not divergences:
        _diff_values(
            ref_plan["logical_size"],
            cand_plan["logical_size"],
            "logical_size",
            eps,
            divergences,
            max_divergences,
        )

    if not divergences:
        _diff_values(ref_plan, cand_plan, "", eps, divergences, max_divergences)

    if not divergences:
        return Stage1Result(ok=True)

    first = divergences[0]
    return Stage1Result(
        ok=False,
        first_divergence_path=first.path,
        reason=first.reason,
        ref_value=first.ref_value,
        cand_value=first.cand_value,
        divergences=[asdict(d) for d in divergences],
    )


# ---------------------------------------------------------------------------
# Stage 2: RGBA8 Pixel Diff & Optional 4-Panel Diagnostic PNG
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class Stage2Result:
    ok: bool
    mode: str
    width: int
    height: int
    max_abs_diff: int
    mean_abs_diff: float
    mismatch_pixel_count: int
    interior_max_abs_diff: int
    interior_mismatch_count: int
    edge_max_abs_diff: int
    edge_mismatch_count: int
    edge_mismatch_ratio: float
    first_failure_xy: tuple[int, int] | None = None
    reason: str | None = None

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def _to_rgba_bytes(buf: bytes | bytearray | memoryview | Sequence[int], expected_len: int, name: str) -> bytes:
    if isinstance(buf, (bytes, bytearray, memoryview)):
        raw = bytes(buf)
    else:
        checked = bytearray()
        for idx, v in enumerate(buf):
            if not _is_valid_int(v) or v < 0 or v > 255:
                raise ValueError(f"{name}[{idx}]: expected int in 0..255, got {v!r}")
            checked.append(v)
        raw = bytes(checked)
    if len(raw) != expected_len:
        raise ValueError(f"{name}: expected {expected_len} RGBA8 bytes, got {len(raw)}")
    return raw


def _compute_edge_mask(
    ref_bytes: bytes,
    width: int,
    height: int,
    gradient_threshold: int,
) -> bytearray:
    """Identify edge/seam pixels ONLY from Oracle ref_bytes via 4-neighbor max gradient + 1px dilation."""
    raw_edge = bytearray(width * height)
    stride = width * 4

    for y in range(height):
        row_off = y * stride
        for x in range(width):
            idx = y * width + x
            p = row_off + x * 4
            is_edge = False
            for nx, ny in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)):
                if nx < 0 or nx >= width or ny < 0 or ny >= height:
                    continue
                np_off = ny * stride + nx * 4
                for ch in range(4):
                    if abs(ref_bytes[p + ch] - ref_bytes[np_off + ch]) >= gradient_threshold:
                        is_edge = True
                        break
                if is_edge:
                    break
            if is_edge:
                raw_edge[idx] = 1

    # 1px 4-connected dilation so rasterization seam neighbors are included.
    dilated = bytearray(raw_edge)
    for y in range(height):
        for x in range(width):
            if raw_edge[y * width + x]:
                if x > 0:
                    dilated[y * width + (x - 1)] = 1
                if x + 1 < width:
                    dilated[y * width + (x + 1)] = 1
                if y > 0:
                    dilated[(y - 1) * width + x] = 1
                if y + 1 < height:
                    dilated[(y + 1) * width + x] = 1
    return dilated


def diff_rgba8_buffers(
    ref_rgba: bytes | bytearray | memoryview | Sequence[int],
    cand_rgba: bytes | bytearray | memoryview | Sequence[int],
    width: int,
    height: int,
    *,
    mode: str = "2d_wipe",
    max_lsb: int = 1,
    interior_max_lsb: int = 1,
    edge_max_lsb: int = 32,
    max_edge_mismatch_ratio: float = 0.02,
    edge_gradient_threshold: int = 24,
) -> Stage2Result:
    """Compare two RGBA8 pixel buffers under 2d_wipe or 3d_emote lockstep gates."""
    if not _is_valid_int(width) or not _is_valid_int(height) or width <= 0 or height <= 0:
        raise ValueError(f"width and height must be positive ints, got ({width!r}, {height!r})")
    if mode not in ("2d_wipe", "2d_exact", "3d_emote"):
        raise ValueError(f"unsupported pixel diff mode '{mode}' (expected '2d_wipe', '2d_exact', or '3d_emote')")
    if not _is_valid_nonneg_int(max_lsb) or not _is_valid_nonneg_int(interior_max_lsb):
        raise ValueError("max_lsb and interior_max_lsb must be non-negative ints")
    if not _is_valid_nonneg_int(edge_max_lsb) or not _is_valid_nonneg_int(edge_gradient_threshold):
        raise ValueError("edge_max_lsb and edge_gradient_threshold must be non-negative ints")
    if not _is_valid_nonneg_finite_float(max_edge_mismatch_ratio) or float(max_edge_mismatch_ratio) > 1.0:
        raise ValueError(
            f"max_edge_mismatch_ratio must be a finite float in [0.0, 1.0], got {max_edge_mismatch_ratio!r}"
        )

    total_pixels = width * height
    expected_len = total_pixels * 4
    ref_bytes = _to_rgba_bytes(ref_rgba, expected_len, "ref_rgba")
    cand_bytes = _to_rgba_bytes(cand_rgba, expected_len, "cand_rgba")

    edge_mask = (
        _compute_edge_mask(ref_bytes, width, height, edge_gradient_threshold)
        if mode == "3d_emote"
        else bytearray(total_pixels)
    )

    max_abs = 0
    total_abs = 0
    mismatch_pixels = 0
    interior_max = 0
    interior_mismatches = 0
    edge_max = 0
    edge_mismatches = 0
    first_interior_fail_xy: tuple[int, int] | None = None
    first_edge_mag_fail_xy: tuple[int, int] | None = None
    first_edge_mismatch_xy: tuple[int, int] | None = None

    strict_gate = max_lsb if mode in ("2d_wipe", "2d_exact") else interior_max_lsb

    for idx in range(total_pixels):
        p = idx * 4
        d0 = abs(ref_bytes[p] - cand_bytes[p])
        d1 = abs(ref_bytes[p + 1] - cand_bytes[p + 1])
        d2 = abs(ref_bytes[p + 2] - cand_bytes[p + 2])
        d3 = abs(ref_bytes[p + 3] - cand_bytes[p + 3])
        px_max = max(d0, d1, d2, d3)
        total_abs += d0 + d1 + d2 + d3

        if px_max > max_abs:
            max_abs = px_max
        if px_max > strict_gate:
            mismatch_pixels += 1

        if edge_mask[idx]:
            if px_max > edge_max:
                edge_max = px_max
            if px_max > strict_gate:
                edge_mismatches += 1
                if first_edge_mismatch_xy is None:
                    first_edge_mismatch_xy = (idx % width, idx // width)
            if px_max > edge_max_lsb and first_edge_mag_fail_xy is None:
                first_edge_mag_fail_xy = (idx % width, idx // width)
        else:
            if px_max > interior_max:
                interior_max = px_max
            if px_max > strict_gate:
                interior_mismatches += 1
                if first_interior_fail_xy is None:
                    first_interior_fail_xy = (idx % width, idx // width)

    mean_abs = total_abs / float(expected_len)
    edge_ratio = edge_mismatches / float(total_pixels)

    ok = True
    reason: str | None = None
    first_fail_xy: tuple[int, int] | None = None
    if mode in ("2d_wipe", "2d_exact"):
        if max_abs > max_lsb:
            ok = False
            first_fail_xy = first_interior_fail_xy
            reason = (
                f"{mode} gate failed: max_abs_diff={max_abs} > {max_lsb} "
                f"({mismatch_pixels}/{total_pixels} pixels, first={first_fail_xy})"
            )
    else:
        if interior_max > interior_max_lsb:
            ok = False
            first_fail_xy = first_interior_fail_xy
            reason = (
                f"3d_emote interior gate failed: interior_max_abs_diff={interior_max} > {interior_max_lsb} "
                f"({interior_mismatches} interior pixels, first={first_fail_xy})"
            )
        elif edge_max > edge_max_lsb:
            ok = False
            first_fail_xy = first_edge_mag_fail_xy
            reason = (
                f"3d_emote edge magnitude gate failed: edge_max_abs_diff={edge_max} > {edge_max_lsb} "
                f"(first={first_fail_xy})"
            )
        elif edge_ratio > float(max_edge_mismatch_ratio):
            ok = False
            first_fail_xy = first_edge_mismatch_xy
            reason = (
                f"3d_emote edge ratio gate failed: edge_mismatch_ratio={edge_ratio:.5f} > "
                f"{float(max_edge_mismatch_ratio):.5f} ({edge_mismatches}/{total_pixels} pixels, "
                f"first={first_fail_xy})"
            )

    return Stage2Result(
        ok=ok,
        mode=mode,
        width=width,
        height=height,
        max_abs_diff=max_abs,
        mean_abs_diff=mean_abs,
        mismatch_pixel_count=mismatch_pixels,
        interior_max_abs_diff=interior_max,
        interior_mismatch_count=interior_mismatches,
        edge_max_abs_diff=edge_max,
        edge_mismatch_count=edge_mismatches,
        edge_mismatch_ratio=edge_ratio,
        first_failure_xy=first_fail_xy,
        reason=reason,
    )


def write_diagnostic_png(
    ref_rgba: bytes | bytearray | memoryview | Sequence[int],
    cand_rgba: bytes | bytearray | memoryview | Sequence[int],
    width: int,
    height: int,
    output_path: str | Path,
    *,
    mode: str = "2d_wipe",
    max_lsb: int = 1,
    interior_max_lsb: int = 1,
    edge_max_lsb: int = 32,
    edge_gradient_threshold: int = 24,
    amplify: int = 16,
) -> dict[str, Any]:
    """Write a 2x2 diagnostic PNG (Ref / Cand / Amplified AbsDiff / Gate Mask).

    Returns {"written": False, "reason": "..."} gracefully when Pillow is absent.
    """
    if not _is_valid_int(width) or not _is_valid_int(height) or width <= 0 or height <= 0:
        raise ValueError(f"width and height must be positive ints, got ({width!r}, {height!r})")
    if mode not in ("2d_wipe", "2d_exact", "3d_emote"):
        raise ValueError(f"unsupported pixel diff mode '{mode}' (expected '2d_wipe', '2d_exact', or '3d_emote')")
    if not _is_valid_int(amplify) or amplify < 1:
        raise ValueError(f"amplify must be an int >= 1, got {amplify!r}")

    if _PILImage is None:
        return {"written": False, "reason": "Pillow (PIL) is not installed"}

    total_pixels = width * height
    expected_len = total_pixels * 4
    ref_bytes = _to_rgba_bytes(ref_rgba, expected_len, "ref_rgba")
    cand_bytes = _to_rgba_bytes(cand_rgba, expected_len, "cand_rgba")
    edge_mask = (
        _compute_edge_mask(ref_bytes, width, height, edge_gradient_threshold)
        if mode == "3d_emote"
        else bytearray(total_pixels)
    )
    strict_gate = max_lsb if mode in ("2d_wipe", "2d_exact") else interior_max_lsb

    diff_buf = bytearray(expected_len)
    mask_buf = bytearray(expected_len)
    for idx in range(total_pixels):
        p = idx * 4
        d0 = abs(ref_bytes[p] - cand_bytes[p])
        d1 = abs(ref_bytes[p + 1] - cand_bytes[p + 1])
        d2 = abs(ref_bytes[p + 2] - cand_bytes[p + 2])
        d3 = abs(ref_bytes[p + 3] - cand_bytes[p + 3])
        px_max = max(d0, d1, d2, d3)

        # Overlay alpha-channel diff (d3) onto RGB so pure-alpha mismatches remain visible.
        diff_buf[p] = min(255, max(d0, d3) * amplify)
        diff_buf[p + 1] = min(255, max(d1, d3) * amplify)
        diff_buf[p + 2] = min(255, max(d2, d3) * amplify)
        diff_buf[p + 3] = 255

        if px_max <= strict_gate:
            # Green: passes strict LSB gate.
            mask_buf[p : p + 4] = b"\x20\xa0\x40\xff"
        elif edge_mask[idx] and px_max <= edge_max_lsb:
            # Yellow: 3D/E-mote edge seam within allowed bound.
            mask_buf[p : p + 4] = b"\xe0\xc0\x20\xff"
        else:
            # Red: gate violation.
            mask_buf[p : p + 4] = b"\xe0\x20\x20\xff"

    ref_img = _PILImage.frombytes("RGBA", (width, height), ref_bytes)
    cand_img = _PILImage.frombytes("RGBA", (width, height), cand_bytes)
    diff_img = _PILImage.frombytes("RGBA", (width, height), bytes(diff_buf))
    mask_img = _PILImage.frombytes("RGBA", (width, height), bytes(mask_buf))

    canvas = _PILImage.new("RGBA", (width * 2, height * 2))
    canvas.paste(ref_img, (0, 0))
    canvas.paste(cand_img, (width, 0))
    canvas.paste(diff_img, (0, height))
    canvas.paste(mask_img, (width, height))

    out_path = Path(output_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out_path)
    return {"written": True, "path": str(out_path)}


# ---------------------------------------------------------------------------
# Stage 3: Multi-Frame Feedback Drift Gate
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class Stage3Result:
    ok: bool
    frame_count: int
    peak_max_abs_diff: int
    net_max_delta: int
    net_mean_delta: float
    mean_slope: float
    peak_max_delta: int = 0
    peak_mean_delta: float = 0.0
    first_drift_frame: int | None = None
    reason: str | None = None

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def _extract_frame_metrics(entry: Stage2Result | Mapping[str, Any], idx: int) -> tuple[bool, int, float]:
    if isinstance(entry, Stage2Result):
        raw_ok: Any = entry.ok
        raw_max: Any = entry.max_abs_diff
        raw_mean: Any = entry.mean_abs_diff
    elif isinstance(entry, Mapping):
        raw_ok = entry.get("ok", True)
        if "max_abs_diff" not in entry:
            raise ValueError(f"frame {idx}: missing required field 'max_abs_diff'")
        raw_max = entry["max_abs_diff"]
        raw_mean = entry["mean_abs_diff"] if "mean_abs_diff" in entry else raw_max
    else:
        raise ValueError(f"frame {idx}: expected Stage2Result or mapping, got {type(entry).__name__}")

    if not isinstance(raw_ok, bool):
        raise ValueError(f"frame {idx}: 'ok' must be bool, got {raw_ok!r}")
    if not _is_valid_nonneg_int(raw_max):
        raise ValueError(f"frame {idx}: 'max_abs_diff' must be a non-negative int, got {raw_max!r}")
    if not _is_valid_nonneg_finite_float(raw_mean):
        raise ValueError(f"frame {idx}: 'mean_abs_diff' must be a finite non-negative float, got {raw_mean!r}")

    return raw_ok, raw_max, float(raw_mean)


def _linear_slope(values: Sequence[float]) -> float:
    n = len(values)
    if n < 2:
        return 0.0
    x_mean = (n - 1) / 2.0
    y_mean = sum(values) / float(n)
    num = 0.0
    den = 0.0
    for i, y in enumerate(values):
        dx = i - x_mean
        num += dx * (y - y_mean)
        den += dx * dx
    return num / den if den > 0.0 else 0.0


def check_feedback_drift(
    frame_diffs: Sequence[Stage2Result | Mapping[str, Any]],
    *,
    max_frame_lsb: int = 1,
    max_drift_delta: float = 0.25,
    max_upward_slope: float = 0.05,
    max_max_delta: int = 0,
) -> Stage3Result:
    """Validate a multi-frame virtual-clock FrameCapture sequence against upward drift."""
    if not _is_valid_nonneg_int(max_frame_lsb):
        return Stage3Result(
            ok=False,
            frame_count=0,
            peak_max_abs_diff=0,
            net_max_delta=0,
            net_mean_delta=0.0,
            mean_slope=0.0,
            reason=f"invalid threshold max_frame_lsb={max_frame_lsb!r} (expected non-negative int)",
        )
    if not _is_valid_nonneg_int(max_max_delta):
        return Stage3Result(
            ok=False,
            frame_count=0,
            peak_max_abs_diff=0,
            net_max_delta=0,
            net_mean_delta=0.0,
            mean_slope=0.0,
            reason=f"invalid threshold max_max_delta={max_max_delta!r} (expected non-negative int)",
        )
    if not _is_valid_nonneg_finite_float(max_drift_delta):
        return Stage3Result(
            ok=False,
            frame_count=0,
            peak_max_abs_diff=0,
            net_max_delta=0,
            net_mean_delta=0.0,
            mean_slope=0.0,
            reason=f"invalid threshold max_drift_delta={max_drift_delta!r} (expected finite non-negative float)",
        )
    if not _is_valid_nonneg_finite_float(max_upward_slope):
        return Stage3Result(
            ok=False,
            frame_count=0,
            peak_max_abs_diff=0,
            net_max_delta=0,
            net_mean_delta=0.0,
            mean_slope=0.0,
            reason=f"invalid threshold max_upward_slope={max_upward_slope!r} (expected finite non-negative float)",
        )

    if isinstance(frame_diffs, (str, bytes, bytearray)) or not isinstance(frame_diffs, Sequence):
        return Stage3Result(
            ok=False,
            frame_count=0,
            peak_max_abs_diff=0,
            net_max_delta=0,
            net_mean_delta=0.0,
            mean_slope=0.0,
            reason="frame_diffs must be a sequence of frame diff entries",
        )

    if not frame_diffs:
        return Stage3Result(
            ok=False,
            frame_count=0,
            peak_max_abs_diff=0,
            net_max_delta=0,
            net_mean_delta=0.0,
            mean_slope=0.0,
            first_drift_frame=None,
            reason="empty frame sequence",
        )

    drift_delta_limit = float(max_drift_delta)
    upward_slope_limit = float(max_upward_slope)

    max_series: list[int] = []
    mean_series: list[float] = []
    first_fail_frame: int | None = None
    fail_reason: str | None = None

    for idx, entry in enumerate(frame_diffs):
        try:
            frame_ok, f_max, f_mean = _extract_frame_metrics(entry, idx)
        except ValueError as exc:
            return Stage3Result(
                ok=False,
                frame_count=len(frame_diffs),
                peak_max_abs_diff=max(max_series) if max_series else 0,
                net_max_delta=0,
                net_mean_delta=0.0,
                mean_slope=0.0,
                peak_max_delta=0,
                peak_mean_delta=0.0,
                first_drift_frame=idx,
                reason=f"invalid frame metrics: {exc}",
            )
        max_series.append(f_max)
        mean_series.append(f_mean)
        if not frame_ok or f_max > max_frame_lsb:
            if first_fail_frame is None:
                first_fail_frame = idx
                fail_reason = (
                    f"frame {idx} failed per-frame gate (ok={frame_ok}, "
                    f"max_abs_diff={f_max}, limit={max_frame_lsb})"
                )

    peak_max = max(max_series)
    net_max_delta = max_series[-1] - max_series[0]
    peak_max_delta = peak_max - max_series[0]
    net_mean_delta = mean_series[-1] - mean_series[0]
    peak_mean_delta = max(mean_series) - mean_series[0]
    slope = _linear_slope(mean_series)

    if fail_reason is None and net_max_delta > max_max_delta:
        base = max_series[0]
        first_fail_frame = next(
            (i for i, v in enumerate(max_series) if v - base > max_max_delta),
            len(max_series) - 1,
        )
        fail_reason = (
            f"max_abs_diff drifted upward by {net_max_delta} "
            f"(limit={max_max_delta}, first_frame={first_fail_frame})"
        )
    elif fail_reason is None and peak_max_delta > max_max_delta:
        base = max_series[0]
        first_fail_frame = next(
            (i for i, v in enumerate(max_series) if v - base > max_max_delta),
            len(max_series) - 1,
        )
        fail_reason = (
            f"mid-sequence peak max_abs_diff drifted upward by {peak_max_delta} "
            f"(limit={max_max_delta}, first_frame={first_fail_frame})"
        )
    elif fail_reason is None and net_mean_delta > drift_delta_limit:
        base_m = mean_series[0]
        first_fail_frame = next(
            (i for i, v in enumerate(mean_series) if v - base_m > drift_delta_limit),
            len(mean_series) - 1,
        )
        fail_reason = (
            f"mean_abs_diff drifted upward by {net_mean_delta:.5f} "
            f"(limit={drift_delta_limit:.5f}, first_frame={first_fail_frame})"
        )
    elif fail_reason is None and peak_mean_delta > drift_delta_limit:
        base_m = mean_series[0]
        first_fail_frame = next(
            (i for i, v in enumerate(mean_series) if v - base_m > drift_delta_limit),
            len(mean_series) - 1,
        )
        fail_reason = (
            f"mid-sequence peak mean_abs_diff drifted upward by {peak_mean_delta:.5f} "
            f"(limit={drift_delta_limit:.5f}, first_frame={first_fail_frame})"
        )
    elif fail_reason is None and slope > upward_slope_limit:
        first_fail_frame = next(
            (i for i in range(1, len(mean_series)) if mean_series[i] > mean_series[i - 1]),
            len(mean_series) - 1,
        )
        fail_reason = (
            f"upward drift slope {slope:.5f}/frame exceeds limit {upward_slope_limit:.5f}/frame"
        )

    return Stage3Result(
        ok=fail_reason is None,
        frame_count=len(frame_diffs),
        peak_max_abs_diff=peak_max,
        net_max_delta=net_max_delta,
        net_mean_delta=net_mean_delta,
        mean_slope=slope,
        peak_max_delta=peak_max_delta,
        peak_mean_delta=peak_mean_delta,
        first_drift_frame=first_fail_frame,
        reason=fail_reason,
    )


# ---------------------------------------------------------------------------
# CLI Entry Point
# ---------------------------------------------------------------------------


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Urgal Dual-Backend Render Lockstep Diff Harness")
    sub = parser.add_subparsers(dest="stage", required=True)

    p1 = sub.add_parser("stage1", help="Diff two normalized draw-plan JSON files")
    p1.add_argument("ref_json", type=Path)
    p1.add_argument("cand_json", type=Path)
    p1.add_argument("--eps", type=float, default=1e-5)

    p2 = sub.add_parser("stage2", help="Diff two raw RGBA8 binary frame files")
    p2.add_argument("ref_rgba", type=Path)
    p2.add_argument("cand_rgba", type=Path)
    p2.add_argument("--width", type=int, required=True)
    p2.add_argument("--height", type=int, required=True)
    p2.add_argument("--mode", choices=("2d_wipe", "2d_exact", "3d_emote"), default="2d_wipe")
    p2.add_argument("--max-lsb", type=int, default=1)
    p2.add_argument("--interior-max-lsb", type=int, default=1)
    p2.add_argument("--edge-max-lsb", type=int, default=32)
    p2.add_argument("--max-edge-mismatch-ratio", type=float, default=0.02)
    p2.add_argument("--edge-gradient-threshold", type=int, default=24)
    p2.add_argument("--diagnostic-png", type=Path, default=None)

    p3 = sub.add_parser("stage3", help="Check multi-frame feedback drift from JSON array")
    p3.add_argument("series_json", type=Path)
    p3.add_argument("--max-frame-lsb", type=int, default=1)
    p3.add_argument("--max-drift-delta", type=float, default=0.25)
    p3.add_argument("--max-upward-slope", type=float, default=0.05)
    p3.add_argument("--max-max-delta", type=int, default=1)

    args = parser.parse_args(argv)
    try:
        if args.stage == "stage1":
            res = diff_draw_plans(
                args.ref_json.read_text(encoding="utf-8"),
                args.cand_json.read_text(encoding="utf-8"),
                float_eps=args.eps,
            )
            print(_dump_json(res.to_dict()))
            return 0 if res.ok else 1

        if args.stage == "stage2":
            ref_b = args.ref_rgba.read_bytes()
            cand_b = args.cand_rgba.read_bytes()
            res = diff_rgba8_buffers(
                ref_b,
                cand_b,
                args.width,
                args.height,
                mode=args.mode,
                max_lsb=args.max_lsb,
                interior_max_lsb=args.interior_max_lsb,
                edge_max_lsb=args.edge_max_lsb,
                max_edge_mismatch_ratio=args.max_edge_mismatch_ratio,
                edge_gradient_threshold=args.edge_gradient_threshold,
            )
            payload = res.to_dict()
            if args.diagnostic_png is not None:
                payload["diagnostic_png"] = write_diagnostic_png(
                    ref_b,
                    cand_b,
                    args.width,
                    args.height,
                    args.diagnostic_png,
                    mode=args.mode,
                    max_lsb=args.max_lsb,
                    interior_max_lsb=args.interior_max_lsb,
                    edge_max_lsb=args.edge_max_lsb,
                    edge_gradient_threshold=args.edge_gradient_threshold,
                )
            print(_dump_json(payload))
            return 0 if res.ok else 1

        series = json.loads(args.series_json.read_text(encoding="utf-8"))
        res3 = check_feedback_drift(
            series,
            max_frame_lsb=args.max_frame_lsb,
            max_drift_delta=args.max_drift_delta,
            max_upward_slope=args.max_upward_slope,
            max_max_delta=args.max_max_delta,
        )
        print(_dump_json(res3.to_dict()))
        return 0 if res3.ok else 1
    except (ValueError, KeyError, json.JSONDecodeError, OSError) as exc:
        print(
            _dump_json(
                {
                    "error": str(exc),
                    "error_type": type(exc).__name__,
                    "ok": False,
                }
            )
        )
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
