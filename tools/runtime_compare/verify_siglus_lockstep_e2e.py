#!/usr/bin/env python3
"""End-to-end 3-stage lockstep verification for Rust Siglus Core sequences.

Consumes two multi-frame sequence directories produced by independent runs of
`test_siglus_rust_core_bridge --dump-sequence <dir> --frames <N>` and verifies:
  - Stage 1: Frame-by-frame Schema v1 Render IR logic equivalence (`diff_draw_plans`)
  - Stage 2: Frame-by-frame RGBA8 pixel determinism (`diff_rgba8_buffers`, mode="2d_exact", max_lsb=1)
  - Stage 3: Multi-frame virtual-clock feedback drift gate (`check_feedback_drift`)
  - Fail-Closed Negative Checks: Controlled IR field drift, +3 LSB pixel error, and
    mid-sequence drift spike MUST all fail (`ok == False`).

Pure Python 3 stdlib (zero third-party runtime dependencies).
"""

from __future__ import annotations

import argparse
import copy
import json
import statistics
from pathlib import Path
import sys
from typing import Any, Sequence, Mapping

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from render_lockstep_diff import (  # noqa: E402
    Stage2Result,
    check_feedback_drift,
    diff_draw_plans,
    diff_rgba8_buffers,
)


def _is_valid_int(val: Any) -> bool:
    return isinstance(val, int) and not isinstance(val, bool)


def _load_manifest(seq_dir: Path) -> dict[str, Any]:
    manifest_path = seq_dir / "manifest.json"
    if not manifest_path.is_file():
        raise ValueError(f"missing manifest.json in {seq_dir}")
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise ValueError(f"manifest.json in {seq_dir} must be a JSON object")
    for key in ("width", "height", "frame_count", "frame_indices"):
        if key not in data:
            raise ValueError(f"manifest.json in {seq_dir} missing required key '{key}'")
    width = data["width"]
    height = data["height"]
    frame_count = data["frame_count"]
    frame_indices = data["frame_indices"]
    if not _is_valid_int(width) or width <= 0 or not _is_valid_int(height) or height <= 0:
        raise ValueError(f"invalid dimensions in {manifest_path}: ({width!r}, {height!r})")
    if not _is_valid_int(frame_count) or frame_count <= 0:
        raise ValueError(f"invalid frame_count in {manifest_path}: {frame_count!r}")
    if not isinstance(frame_indices, list) or len(frame_indices) != frame_count:
        raise ValueError(f"frame_indices length mismatch in {manifest_path}")
    prev_fi: int | None = None
    for idx, fi in enumerate(frame_indices):
        if not _is_valid_int(fi):
            raise ValueError(f"frame_indices[{idx}] must be int in {manifest_path}, got {fi!r}")
        if prev_fi is not None and fi <= prev_fi:
            raise ValueError(
                f"frame_indices must be strictly increasing in {manifest_path}: "
                f"index {idx - 1} ({prev_fi}) >= index {idx} ({fi})"
            )
        prev_fi = fi
    return data


def _load_sequence(seq_dir: Path) -> tuple[dict[str, Any], list[dict[str, Any]], list[bytes]]:
    manifest = _load_manifest(seq_dir)
    frame_count: int = manifest["frame_count"]
    expected_fb_bytes = manifest["width"] * manifest["height"] * 4

    ir_frames: list[dict[str, Any]] = []
    fb_frames: list[bytes] = []
    for i in range(frame_count):
        ir_path = seq_dir / f"frame_{i}_ir.json"
        fb_path = seq_dir / f"frame_{i}_fb.rgba"
        if not ir_path.is_file():
            raise ValueError(f"missing Render IR frame file: {ir_path}")
        if not fb_path.is_file():
            raise ValueError(f"missing RGBA8 framebuffer file: {fb_path}")
        ir_obj = json.loads(ir_path.read_text(encoding="utf-8"))
        if not isinstance(ir_obj, dict):
            raise ValueError(f"{ir_path} must contain a JSON object")
        fb_bytes = fb_path.read_bytes()
        if len(fb_bytes) != expected_fb_bytes:
            raise ValueError(
                f"{fb_path}: expected {expected_fb_bytes} bytes, got {len(fb_bytes)}"
            )
        ir_frames.append(ir_obj)
        fb_frames.append(fb_bytes)
    return manifest, ir_frames, fb_frames


def verify_dispatch_batch_sequences(sync_dir: Path, batch_dir: Path) -> dict[str, Any]:
    """Exact same-device fence-only A/B, in addition to the independent WGPU gates."""
    baseline, _, baseline_pixels = _load_sequence(sync_dir)
    candidate, _, candidate_pixels = _load_sequence(batch_dir)
    keys = ("width", "height", "frame_count", "frame_indices", "rd_device_name")
    for key in keys:
        if baseline.get(key) != candidate.get(key):
            raise ValueError(f"dispatch A/B manifest differs at {key}")
    if not isinstance(baseline.get("rd_device_name"), str) or not baseline["rd_device_name"]:
        raise ValueError("dispatch A/B must identify its actual device")
    for manifest, mode in ((baseline, "synchronous"), (candidate, "batch")):
        if (manifest.get("capture_origin") != "reference_plan_replay"
                or manifest.get("execution_backend") != "rd_vulkan"
                or manifest.get("rd_dispatch_mode") != mode):
            raise ValueError(f"expected an actual isolated RD Vulkan {mode} replay")
        rows = manifest.get("rd_batch_frames")
        if type(rows) is not list or len(rows) != manifest["frame_count"]:
            raise ValueError(f"missing complete {mode} fence measurements")
    counters = ("dispatches", "copies", "submits", "syncs", "readbacks", "peak_upload_bytes",
                "peak_retired_bytes", "elapsed_us", "pending", "deferred")
    # The shared command owner has complete raster and typed-image
    # counters. This ordinary, compute-buffer-only fence experiment must
    # prove that all present extra operation counters are *zero*. Preserve
    # exact earlier schemas, but never allow mixed, partial or unknown
    # counters, typed work, or an unmeasured change in GPU work.
    legacy_fields = {*counters, "active"}
    raster_counters = {"draw_lists", "draw_calls", "raster_commands"}
    image_counters = {"image_copies", "clears"}
    raster_fields = legacy_fields | raster_counters
    current_fields = raster_fields | image_counters
    extra_counters = raster_counters | image_counters
    expected_fields: set[str] | None = None
    total = {"synchronous": 0, "batch": 0}
    times = {"synchronous": [], "batch": []}
    reduced_frames = 0
    for index in range(baseline["frame_count"]):
        if baseline_pixels[index] != candidate_pixels[index]:
            raise ValueError(f"dispatch A/B changes rendered RGBA8 at frame {index}")
        if ((sync_dir / f"frame_{index}_ir.json").read_bytes()
                != (batch_dir / f"frame_{index}_ir.json").read_bytes()):
            raise ValueError(f"dispatch A/B changes its exact plan at frame {index}")
        ref, cand = (manifest["rd_batch_frames"][index] for manifest in (baseline, candidate))
        for row, mode in ((ref, "synchronous"), (cand, "batch")):
            fields = set(row) if type(row) is dict else set()
            if (fields not in (legacy_fields, raster_fields, current_fields)
                    or (expected_fields is not None and fields != expected_fields)
                    or any(not _is_valid_int(row[x]) or row[x] < 0 for x in counters)
                    or any(not _is_valid_int(row[x]) or row[x] != 0
                           for x in fields & extra_counters)
                    or row["active"] is not False or row["pending"] != 0 or row["deferred"] != 0
                    or row["syncs"] != row["submits"]):
                raise ValueError(f"invalid {mode} fence evidence at frame {index}; fields={sorted(fields)}; counters={row!r}")
            expected_fields = fields
            total[mode] += row["syncs"]
            times[mode].append(row["elapsed_us"])
        if any(ref[key] != cand[key] for key in ("dispatches", "copies", "readbacks")):
            raise ValueError(f"dispatch A/B omits or adds GPU work at frame {index}")
        if ref["syncs"] != ref["dispatches"] + ref["copies"] or cand["syncs"] > ref["syncs"]:
            raise ValueError(f"dispatch A/B loses its synchronous reference or regresses at frame {index}")
        if (cand["dispatches"] + cand["copies"] > 0) != (cand["syncs"] > 0):
            raise ValueError(f"dispatch A/B did not submit its recorded work at frame {index}")
        reduced_frames += cand["syncs"] < ref["syncs"]
    if not reduced_frames:
        raise ValueError("no actual frame reduced its submit/sync count")
    return {"ok": True, "exact_frames": baseline["frame_count"], "reduced_frames": reduced_frames,
            "explicit_syncs": total,
            "total_renderer_us": {mode: sum(values) for mode, values in times.items()},
            "p95_renderer_us": {mode: sorted(values)[(95 * len(values) + 99) // 100 - 1]
                                for mode, values in times.items()}}


def verify_balanced_dispatch_sequences(cold_batch_dir: Path, series_dir: Path) -> dict[str, Any]:
    """One actual RD device, two complete warmups, both measured execution orders."""
    names = ("warm-sync", "warm-batch", "sync-a", "batch-a", "batch-b", "sync-b")
    dirs = {name: series_dir / name for name in names}
    manifests = {name: _load_manifest(path) for name, path in dirs.items()}
    identities = [manifests[name].get("rd_dispatch_session") for name in names]
    if (any(not isinstance(value, str) or not value for value in identities)
            or len(set(identities)) != 1
            or any(not _is_valid_int(manifests[name].get("rd_dispatch_replay_index"))
                   or manifests[name]["rd_dispatch_replay_index"] != index
                   for index, name in enumerate(names))):
        raise ValueError("expected a single real device and the complete warm/ABBA replay order")
    warm = verify_dispatch_batch_sequences(dirs["warm-sync"], dirs["warm-batch"])
    pair_a = verify_dispatch_batch_sequences(dirs["sync-a"], dirs["batch-a"])
    pair_b = verify_dispatch_batch_sequences(dirs["sync-b"], dirs["batch-b"])
    # The cold default and every warm repeat must agree too. Comparing just
    # within each pair could hide leaked history affecting both its members.
    cold = verify_dispatch_batch_sequences(dirs["warm-sync"], cold_batch_dir)
    # All same-process warm/ABBA repeats must use the same complete
    # counter schema, not individually valid but different producers.
    fields = set(manifests["warm-sync"]["rd_batch_frames"][0])
    if any(set(manifests[name]["rd_batch_frames"][0]) != fields for name in names[1:]):
        raise ValueError("balanced replay has different compute fence schema")
    _, _, first_pixels = _load_sequence(dirs["warm-sync"])
    for name in names[1:]:
        _, _, current = _load_sequence(dirs[name])
        if current != first_pixels:
            raise ValueError(f"balanced replay differs from its independently reset warm baseline: {name}")
        for index in range(len(first_pixels)):
            file = f"frame_{index}_ir.json"
            if (dirs[name] / file).read_bytes() != (dirs["warm-sync"] / file).read_bytes():
                raise ValueError(f"balanced replay has different input {name}:{index}")
    modes = {"synchronous": ("sync-a", "sync-b"), "batch": ("batch-a", "batch-b")}
    times = {mode: [[row["elapsed_us"] for row in manifests[name]["rd_batch_frames"]]
                    for name in repetitions] for mode, repetitions in modes.items()}
    pooled = {mode: sorted(t for repetition in rows for t in repetition) for mode, rows in times.items()}
    return {"ok": True, "ordered_replays": list(names), "exact_frames_per_replay": len(first_pixels),
            "warmups_excluded": warm, "cold_batch_pair": cold, "sync_then_batch": pair_a,
            "batch_then_sync": pair_b,
            "per_repeat_total_renderer_us": {mode: [sum(repetition) for repetition in rows]
                                             for mode, rows in times.items()},
            "median_total_renderer_us": {mode: statistics.median(map(sum, rows)) for mode, rows in times.items()},
            "pooled_p95_renderer_us": {mode: rows[(95 * len(rows) + 99) // 100 - 1]
                                      for mode, rows in pooled.items()}}


def _mutate_ir_for_negative_check(ir_obj: dict[str, Any]) -> dict[str, Any]:
    mutated = copy.deepcopy(ir_obj)
    passes = mutated.get("passes")
    if isinstance(passes, list) and passes:
        first_pass = passes[0]
        if isinstance(first_pass, dict):
            commands = first_pass.get("commands")
            if isinstance(commands, list) and commands and isinstance(commands[0], dict):
                cmd0 = commands[0]
                transform = cmd0.get("transform")
                if isinstance(transform, dict) and isinstance(transform.get("x"), (int, float)):
                    transform["x"] = transform["x"] + 1
                    return mutated
                uniforms = cmd0.get("uniforms")
                if isinstance(uniforms, dict) and isinstance(uniforms.get("alpha"), int):
                    uniforms["alpha"] = 0 if uniforms["alpha"] > 0 else 255
                    return mutated
    logical_size = mutated.get("logical_size")
    if isinstance(logical_size, list) and logical_size and isinstance(logical_size[0], int):
        logical_size[0] = logical_size[0] + 1
        return mutated
    mutated["__injected_divergence__"] = 1
    return mutated


def _mutate_fb_lsb(fb_bytes: bytes, delta_lsb: int, *, all_pixels: bool = False) -> bytes:
    buf = bytearray(fb_bytes)
    if not buf:
        return bytes(buf)
    if all_pixels:
        for i in range(0, len(buf), 4):
            val = buf[i]
            buf[i] = val + delta_lsb if val + delta_lsb <= 255 else val - delta_lsb
    else:
        val = buf[0]
        buf[0] = val + delta_lsb if val + delta_lsb <= 255 else val - delta_lsb
    return bytes(buf)


def _frame_uses_3d_or_emote(ir_obj: dict[str, Any]) -> bool:
    passes = ir_obj.get("passes")
    if not isinstance(passes, list):
        return False
    for p in passes:
        if not isinstance(p, dict):
            continue
        cmds = p.get("commands")
        if not isinstance(cmds, list):
            continue
        for c in cmds:
            if isinstance(c, dict) and c.get("kind") in ("mesh_3d", "emote_sprite"):
                return True
    return False



def _verify_generated_mesh_controls(
    irs: Sequence[dict[str, Any]], refs: Sequence[bytes], candidates: Sequence[bytes],
    width: int, height: int,
) -> dict[str, Any]:
    """Gate the standard generated tilted mesh controls, not arbitrary 3D scenes.

    Its constant, opaque slate background identifies covered pixels without
    an edge exception. Retain the existing Stage-2/3 gates independently.
    """
    background = bytes((48, 64, 96, 255))
    required = {"8x8", "16x16", "32x32", "alpha", "untextured", "outside_uv", "viewport_edge"}
    seen: set[str] = set()
    reports = []
    for i, ir in enumerate(irs):
        meshes = [c for p in ir["passes"] for c in p["commands"] if c["kind"] == "mesh_3d"]
        if not meshes:
            continue
        if len(meshes) != 1:
            return {"ok": False, "reason": "expected one generated mesh per control"}
        cmd = meshes[0]
        tex = cmd["texture_keys"]
        ref, candidate = refs[i], candidates[i]
        ref_coverage = [j for j in range(0, len(ref), 4) if ref[j:j + 4] != background]
        candidate_coverage = [j for j in range(0, len(candidate), 4) if candidate[j:j + 4] != background]
        labels = (
            {f'{tex.get("image_width")}x{tex.get("image_height")}'}
            if tex.get("tex0") else {"untextured"}
        )
        if any(ref[j + 3] != 255 for j in ref_coverage):
            labels.add("alpha")
        if any(not 0 <= v[k] <= 1 for v in cmd["uniforms"]["mesh_triangles"] for k in (3, 4)):
            labels.add("outside_uv")
        if any((j // 4) % width in (0, width - 1) for j in ref_coverage):
            labels.add("viewport_edge")
        seen.update(labels)
        max_lsb = max(abs(a - b) for a, b in zip(ref, candidate))
        coverage_ok = 0 < len(ref_coverage) < width * height and ref_coverage == candidate_coverage
        untextured_ok = "untextured" not in labels or (
            all(ref[j:j + 4] == bytes((255, 255, 255, 255)) for j in ref_coverage)
            and ref == candidate
        )
        reports.append({
            "frame": i, "controls": sorted(labels), "coverage": len(ref_coverage),
            "coverage_exact": coverage_ok, "max_lsb": max_lsb,
            "ok": coverage_ok and max_lsb <= 2 and untextured_ok,
        })
    missing = sorted(required - seen)
    return {
        "ok": len(reports) == 7 and not missing and all(r["ok"] for r in reports),
        "missing_controls": missing, "frames": reports,
    }


def verify_resident_launcher_manifest(manifest: Mapping[str, Any]) -> None:
    """Require actual scene-owner receipts, not an isolated plan replay."""
    count = manifest.get("frame_count")
    rows = manifest.get("resident_rows")
    step = manifest.get("native_step_ms")
    if (manifest.get("capture_origin") != "urgal_launcher_gpu_resident"
            or type(manifest.get("cpu_submissions")) is not int or manifest["cpu_submissions"] != 0
            or manifest.get("resident_retired") is not True
            or not isinstance(manifest.get("device"), str) or not manifest["device"]
            or type(count) is not int or count < 1
            or type(rows) is not list or len(rows) != count
            or type(step) is not int or not 1 <= step <= 1000
            or manifest.get("frame_indices") != list(range(1, count + 1))):
        raise ValueError("candidate did not come from complete actual native resident launcher ownership")
    fields = {"generation", "native_flags", "virtual_clock_ms", "direct_image_presentations",
              "buffer_resolves", "readbacks", "submits", "syncs", "copies", "image_copies", "clears", "dispatches"}
    for i, row in enumerate(rows):
        if (type(row) is not dict or set(row) != fields
                or any(type(v) is not int or v < 0 for v in row.values())
                or row["generation"] != i + 1 or row["virtual_clock_ms"] != (i + 1) * step
                or row["native_flags"] & 3 != 2 or row["native_flags"] & 16
                or row["direct_image_presentations"] != 1
                or any(row[k] != 0 for k in ("buffer_resolves", "readbacks", "submits", "syncs"))
                or row["copies"] != row["image_copies"] or row["clears"] < 1):
            raise ValueError(f"resident launcher frame {i}: invalid direct ownership, clock, or ordinary work receipt")


def verify_lockstep_sequences(
    ref_dir: str | Path,
    cand_dir: str | Path,
    *,
    float_eps: float = 1e-5,
    max_lsb: int = 1,
    max_drift_delta: float = 0.25,
    max_upward_slope: float = 0.05,
    max_max_delta: int = 0,
    run_negative_checks: bool = True,
    expect_launcher: bool = False,
    expect_resident_launcher: bool = False,
    require_draw_omission: bool = False,
    require_generated_mesh: bool = False,
) -> dict[str, Any]:
    """Run Stage-1, Stage-2, Stage-3, and fail-closed negative verification."""
    ref_path = Path(ref_dir)
    cand_path = Path(cand_dir)
    if ref_path.resolve() == cand_path.resolve():
        raise ValueError("reference and candidate must be different captures")

    ref_manifest, ref_irs, ref_fbs = _load_sequence(ref_path)
    cand_manifest, cand_irs, cand_fbs = _load_sequence(cand_path)
    if expect_launcher and expect_resident_launcher:
        raise ValueError("CPU and resident launcher evidence are separate")
    if expect_launcher and cand_manifest.get("capture_origin") != "urgal_launcher_cpu":
        raise ValueError("candidate did not come from the production Urgal launcher")
    if expect_resident_launcher:
        verify_resident_launcher_manifest(cand_manifest)

    for key in ("width", "height", "frame_count", "frame_indices"):
        if ref_manifest[key] != cand_manifest[key]:
            return {
                "ok": False,
                "error": (
                    f"manifest mismatch on '{key}': "
                    f"ref={ref_manifest[key]!r} vs cand={cand_manifest[key]!r}"
                ),
            }

    width: int = ref_manifest["width"]
    height: int = ref_manifest["height"]
    frame_count: int = ref_manifest["frame_count"]

    stage1_results: list[dict[str, Any]] = []
    stage2_objects: list[Stage2Result] = []
    stage2_2d_objects: list[Stage2Result] = []
    stage2_results: list[dict[str, Any]] = []

    stage1_ok = True
    stage2_ok = True

    for i in range(frame_count):
        s1 = diff_draw_plans(ref_irs[i], cand_irs[i], float_eps=float_eps)
        stage1_results.append({"frame": i, **s1.to_dict()})
        if not s1.ok:
            stage1_ok = False

        is_3d_emote = _frame_uses_3d_or_emote(ref_irs[i]) or _frame_uses_3d_or_emote(cand_irs[i])
        if is_3d_emote:
            # Multi-pass E-mote offscreen Rgba8Unorm bilinear filtering + feedback_history
            # re-sampling can accumulate up to 3 LSB vs Lavapipe fixed-point bilinear.
            # Keep 2d_exact strictly at max_lsb (1 LSB).
            emote_interior_lsb = max(max_lsb, 3)
            s2 = diff_rgba8_buffers(
                ref_fbs[i],
                cand_fbs[i],
                width,
                height,
                mode="3d_emote",
                interior_max_lsb=emote_interior_lsb,
                edge_max_lsb=64,
                max_edge_mismatch_ratio=0.06,
            )
        else:
            s2 = diff_rgba8_buffers(
                ref_fbs[i],
                cand_fbs[i],
                width,
                height,
                mode="2d_exact",
                max_lsb=max_lsb,
            )
            stage2_2d_objects.append(s2)
        stage2_objects.append(s2)
        stage2_results.append({"frame": i, **s2.to_dict()})
        if not s2.ok:
            stage2_ok = False
            samples = []
            for py in range(height):
                for px in range(width):
                    off = (py * width + px) * 4
                    rr = tuple(ref_fbs[i][off:off+4])
                    cc = tuple(cand_fbs[i][off:off+4])
                    d = max(abs(rr[k] - cc[k]) for k in range(4))
                    if d > max_lsb:
                        samples.append((d, px, py, rr, cc))
            samples.sort(key=lambda item: (-item[0], item[2], item[1]))
            print(f"[DIAG] frame {i} top mismatches (total>{max_lsb}: {len(samples)}):", file=sys.stderr)
            for d, px, py, rr, cc in samples[:12]:
                print(f"  ({px},{py}) ref={rr} cand={cc} max_diff={d}", file=sys.stderr)

    stage3_series = stage2_2d_objects if stage2_2d_objects else stage2_objects
    stage3_obj = check_feedback_drift(
        stage3_series,
        max_frame_lsb=max_lsb,
        max_drift_delta=max_drift_delta,
        max_upward_slope=max_upward_slope,
        max_max_delta=max_max_delta,
    )
    stage3_ok = stage3_obj.ok

    negative_checks: dict[str, Any] = {}
    negative_ok = True
    if run_negative_checks:
        # 1. Stage-1 fail-closed check: perturb IR field on frame 0 from ref_irs baseline.
        mutated_ir = _mutate_ir_for_negative_check(ref_irs[0])
        neg_s1 = diff_draw_plans(ref_irs[0], mutated_ir, float_eps=float_eps)
        neg_s1_caught = not neg_s1.ok

        # 2. Stage-2 fail-closed check: inject +3 LSB pixel error on frame 0 from ref_fbs baseline.
        mutated_fb_3lsb = _mutate_fb_lsb(ref_fbs[0], 3, all_pixels=False)
        neg_s2 = diff_rgba8_buffers(
            ref_fbs[0],
            mutated_fb_3lsb,
            width,
            height,
            mode="2d_exact",
            max_lsb=max_lsb,
        )
        neg_s2_caught = (not neg_s2.ok) and (neg_s2.max_abs_diff >= 3)

        # 3. Stage-3 fail-closed check: inject a mid-sequence drift spike from ref_fbs baseline.
        mid_idx = frame_count // 2
        spiked_series = [
            diff_rgba8_buffers(
                ref_fbs[i],
                ref_fbs[i],
                width,
                height,
                mode="2d_exact",
                max_lsb=max_lsb,
            )
            for i in range(frame_count)
        ]
        if frame_count >= 2:
            # +1 LSB across all pixels on the middle frame stays within max_lsb=1
            # per-frame, while triggering mid-sequence peak_max_delta / peak_mean_delta drift.
            spiked_fb = _mutate_fb_lsb(ref_fbs[mid_idx], 1, all_pixels=True)
            spiked_s2 = diff_rgba8_buffers(
                ref_fbs[mid_idx],
                spiked_fb,
                width,
                height,
                mode="2d_exact",
                max_lsb=max_lsb,
            )
            spiked_series[mid_idx] = spiked_s2
        else:
            spiked_fb = _mutate_fb_lsb(ref_fbs[0], 3, all_pixels=False)
            spiked_series[0] = diff_rgba8_buffers(
                ref_fbs[0],
                spiked_fb,
                width,
                height,
                mode="2d_exact",
                max_lsb=max_lsb,
            )
        neg_s3 = check_feedback_drift(
            spiked_series,
            max_frame_lsb=max_lsb,
            max_drift_delta=max_drift_delta,
            max_upward_slope=max_upward_slope,
            max_max_delta=max_max_delta,
        )
        neg_s3_caught = not neg_s3.ok

        negative_ok = neg_s1_caught and neg_s2_caught and neg_s3_caught
        negative_checks = {
            "ok": negative_ok,
            "stage1_ir_perturbation_caught": neg_s1_caught,
            "stage1_first_divergence_path": neg_s1.first_divergence_path,
            "stage2_pixel_3lsb_caught": neg_s2_caught,
            "stage2_max_abs_diff": neg_s2.max_abs_diff,
            "stage3_mid_spike_caught": neg_s3_caught,
            "stage3_reason": neg_s3.reason,
        }

    if require_draw_omission:
        # An actual candidate draw is necessary; changing a metadata field on a
        # clear-only fixture is not a useful dropped-draw negative control.
        omission = {"ok": False, "reason": "no candidate draw command"}
        for i, candidate in enumerate(cand_irs):
            mutant = copy.deepcopy(candidate)
            draw_pass = next((p for p in mutant.get("passes", ()) if p.get("commands")), None)
            if draw_pass is not None:
                draw_pass["commands"].pop(0)
                caught = diff_draw_plans(ref_irs[i], mutant, float_eps=float_eps)
                omission = {"ok": not caught.ok, "frame": i, "path": caught.first_divergence_path}
                break
        negative_checks["dropped_candidate_draw"] = omission
        negative_ok = negative_ok and omission["ok"]
        negative_checks["ok"] = negative_ok

    mesh_controls = (
        _verify_generated_mesh_controls(ref_irs, ref_fbs, cand_fbs, width, height)
        if require_generated_mesh else None
    )
    overall_ok = stage1_ok and stage2_ok and stage3_ok and negative_ok and (
        mesh_controls is None or mesh_controls["ok"]
    )
    return {
        "ok": overall_ok,
        **({"generated_mesh_controls": mesh_controls} if mesh_controls is not None else {}),
        "width": width,
        "height": height,
        "frame_count": frame_count,
        "frame_indices": ref_manifest["frame_indices"],
        "stage1_ok": stage1_ok,
        "stage2_ok": stage2_ok,
        "stage3_ok": stage3_ok,
        "stage1": stage1_results,
        "stage2": stage2_results,
        "stage3": stage3_obj.to_dict(),
        "negative_checks": negative_checks,
    }


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Verify Siglus Rust Core 3-stage lockstep sequences (Stage-1/2/3 + fail-closed checks)."
    )
    parser.add_argument("ref_dir", type=Path, help="Reference sequence directory")
    parser.add_argument("cand_dir", type=Path, help="Candidate sequence directory")
    parser.add_argument("--eps", type=float, default=1e-5)
    parser.add_argument("--max-lsb", type=int, default=1)
    parser.add_argument("--max-drift-delta", type=float, default=0.25)
    parser.add_argument("--max-upward-slope", type=float, default=0.05)
    parser.add_argument("--max-max-delta", type=int, default=0)
    parser.add_argument("--skip-negative-checks", action="store_true")
    parser.add_argument("--expect-launcher", action="store_true")
    parser.add_argument("--expect-resident-launcher", action="store_true")
    parser.add_argument("--require-draw-omission", action="store_true")
    parser.add_argument("--require-generated-mesh", action="store_true")
    dispatch_group = parser.add_mutually_exclusive_group()
    dispatch_group.add_argument("--exact-dispatch-batch-pair", action="store_true", help="require exact same-plan synchronous vs batched RD frames")
    dispatch_group.add_argument("--balanced-dispatch-series", action="store_true", help="verify the cold batch and a warm same-device ABBA series")
    args = parser.parse_args(argv)

    try:
        if args.balanced_dispatch_series:
            report = verify_balanced_dispatch_sequences(args.ref_dir, args.cand_dir)
        elif args.exact_dispatch_batch_pair:
            report = verify_dispatch_batch_sequences(args.ref_dir, args.cand_dir)
        else:
            report = verify_lockstep_sequences(
                args.ref_dir,
                args.cand_dir,
                float_eps=args.eps,
                max_lsb=args.max_lsb,
                max_drift_delta=args.max_drift_delta,
                max_upward_slope=args.max_upward_slope,
                max_max_delta=args.max_max_delta,
                run_negative_checks=not args.skip_negative_checks,
                expect_launcher=args.expect_launcher,
                expect_resident_launcher=args.expect_resident_launcher,
                require_draw_omission=args.require_draw_omission,
                require_generated_mesh=args.require_generated_mesh,
            )
    except (ValueError, KeyError, json.JSONDecodeError, OSError) as exc:
        print(
            json.dumps(
                {"ok": False, "error": str(exc), "error_type": type(exc).__name__},
                indent=2,
                sort_keys=True,
            )
        )
        return 2

    print(json.dumps(report, indent=2, sort_keys=True))
    return 0 if report.get("ok", False) else 1


if __name__ == "__main__":
    raise SystemExit(main())
