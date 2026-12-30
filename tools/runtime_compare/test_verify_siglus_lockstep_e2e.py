#!/usr/bin/env python3
"""Unit tests for tools/runtime_compare/verify_siglus_lockstep_e2e.py."""

from __future__ import annotations

import contextlib
import io
import json
import copy
from pathlib import Path
import sys
import tempfile
import unittest

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

import render_lockstep_diff as rld  # noqa: E402
import verify_siglus_lockstep_e2e as e2e
import verify_siglus_global_wipe_controls as global_wipe  # noqa: E402


def _make_ir_frame(width: int, height: int, frame_index: int) -> dict:
    return {
        "schema_version": 1,
        "logical_size": [width, height],
        "passes": [
            {
                "name": "main",
                "render_target": "swapchain",
                "clear_color": [0.0, 0.0, 0.0, 1.0],
                "commands": [
                    {
                        "kind": "sprite_2d",
                        "pass_name": "main",
                        "render_target": "swapchain",
                        "scissor_rect": None,
                        "blend_state": {
                            "alpha_blend": True,
                            "alpha_test": False,
                            "blend": "Normal",
                            "blend_code": 0,
                            "culling": False,
                        },
                        "depth_state": {"depth_test": False, "depth_write": False},
                        "texture_keys": {"tex0": "siglus_stage_0"},
                        "transform": {
                            "explicit_height": height,
                            "explicit_width": width,
                            "x": 0,
                            "y": 0,
                            "z": 0.0,
                        },
                        "uniforms": {
                            "alpha": 255,
                            "frame_index": frame_index,
                            "mesh_kind": "sprite_quad",
                            "sorter_layer": 0,
                            "sorter_order": 0,
                            "sprite_id": 1,
                        },
                    }
                ],
            }
        ],
    }


def _write_sequence(
    seq_dir: Path,
    width: int,
    height: int,
    frame_count: int,
    *,
    pixel_offset_by_frame: dict[int, int] | None = None,
    ir_x_offset_by_frame: dict[int, int] | None = None,
) -> None:
    seq_dir.mkdir(parents=True, exist_ok=True)
    pixel_offset_by_frame = pixel_offset_by_frame or {}
    ir_x_offset_by_frame = ir_x_offset_by_frame or {}

    frame_indices = list(range(1, frame_count + 1))
    manifest = {
        "width": width,
        "height": height,
        "frame_count": frame_count,
        "frame_indices": frame_indices,
    }
    (seq_dir / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")

    for i in range(frame_count):
        ir = _make_ir_frame(width, height, frame_indices[i])
        if i in ir_x_offset_by_frame:
            ir["passes"][0]["commands"][0]["transform"]["x"] += ir_x_offset_by_frame[i]
        (seq_dir / f"frame_{i}_ir.json").write_text(json.dumps(ir), encoding="utf-8")

        base_r = (frame_indices[i] * 17 + 65) & 0xFF
        delta = pixel_offset_by_frame.get(i, 0)
        r = max(0, min(255, base_r + delta))
        rgba = bytes([r, 120, 80, 255]) * (width * height)
        (seq_dir / f"frame_{i}_fb.rgba").write_bytes(rgba)


class DispatchBatchEvidenceTests(unittest.TestCase):
    def test_exact_batch_evidence_rejects_pixels_work_and_forged_fences(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            sync, batch = root / "sync", root / "batch"
            for directory in (sync, batch):
                _write_sequence(directory, 2, 2, 3)
            def manifest(directory, mode):
                data = json.loads((directory / "manifest.json").read_text())
                data.update(capture_origin="reference_plan_replay", execution_backend="rd_vulkan",
                            rd_device_name="generated test device", rd_dispatch_mode=mode)
                data["rd_batch_frames"] = [dict(dispatches=2, copies=1, submits=3 if mode == "synchronous" else 1,
                    syncs=3 if mode == "synchronous" else 1, readbacks=1, peak_upload_bytes=8,
                    peak_retired_bytes=0, elapsed_us=50, pending=0, deferred=0, active=False) for _ in range(3)]
                return data
            ref, cand = manifest(sync, "synchronous"), manifest(batch, "batch")
            def put(directory, data):
                (directory / "manifest.json").write_text(json.dumps(data))
            put(sync, ref)
            put(batch, cand)
            report = e2e.verify_dispatch_batch_sequences(sync, batch)
            self.assertEqual(report["explicit_syncs"], {"synchronous": 9, "batch": 3})
            self.assertEqual(report["exact_frames"], 3)
            self.assertEqual(report["reduced_frames"], 3)
            for name, value in (("dispatches", 1), ("copies", 0), ("readbacks", 2), ("syncs", 0),
                                ("active", True), ("deferred", 1), ("pending", 1), ("elapsed_us", True)):
                with self.subTest(name=name):
                    old = cand["rd_batch_frames"][1][name]
                    cand["rd_batch_frames"][1][name] = value
                    put(batch, cand)
                    with self.assertRaises(ValueError):
                        e2e.verify_dispatch_batch_sequences(sync, batch)
                    cand["rd_batch_frames"][1][name] = old
            put(batch, cand)
            pixels = batch / "frame_1_fb.rgba"
            original = pixels.read_bytes()
            pixels.write_bytes(bytes([original[0] + 1]) + original[1:])
            with self.assertRaisesRegex(ValueError, "RGBA8"):
                e2e.verify_dispatch_batch_sequences(sync, batch)
            pixels.write_bytes(original)
            ir = batch / "frame_1_ir.json"
            ir.write_text(ir.read_text() + " ")
            with self.assertRaisesRegex(ValueError, "exact plan"):
                e2e.verify_dispatch_batch_sequences(sync, batch)
            ir.write_bytes((sync / ir.name).read_bytes())
            for row in cand["rd_batch_frames"]:
                row.update(submits=3, syncs=3)
            put(batch, cand)
            with self.assertRaisesRegex(ValueError, "no actual frame reduced"):
                e2e.verify_dispatch_batch_sequences(sync, batch)
            for row in cand["rd_batch_frames"]:
                row.update(submits=0, syncs=0)
            put(batch, cand)
            with self.assertRaisesRegex(ValueError, "did not submit"):
                e2e.verify_dispatch_batch_sequences(sync, batch)


    def test_compute_only_fence_evidence_accepts_exact_zero_raster_counters(self) -> None:
        # Actual shared RD batch now exposes a complete raster counter
        # schema. Compute-only A/B cannot hide a raster list or permit
        # arbitrary new fields, missing counters or mixed producer schemas.
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            sync, batch = root / "sync", root / "batch"
            manifests = []
            for directory, mode in ((sync, "synchronous"), (batch, "batch")):
                _write_sequence(directory, 2, 2, 2)
                data = json.loads((directory / "manifest.json").read_text())
                data.update(capture_origin="reference_plan_replay", execution_backend="rd_vulkan",
                            rd_device_name="generated shared RD device", rd_dispatch_mode=mode)
                data["rd_batch_frames"] = [dict(dispatches=2, copies=1,
                    draw_lists=0, draw_calls=0, raster_commands=0,
                    submits=3 if mode == "synchronous" else 1,
                    syncs=3 if mode == "synchronous" else 1, readbacks=1,
                    peak_upload_bytes=8, peak_retired_bytes=0, elapsed_us=50,
                    pending=0, deferred=0, active=False) for _ in range(2)]
                manifests.append(data)

            def write() -> None:
                for directory, data in zip((sync, batch), manifests):
                    (directory / "manifest.json").write_text(json.dumps(data))
            write()
            report = e2e.verify_dispatch_batch_sequences(sync, batch)
            self.assertEqual(report["explicit_syncs"], {"synchronous": 6, "batch": 2})
            exact = copy.deepcopy(manifests)
            for key in ("draw_lists", "draw_calls", "raster_commands"):
                for invalid in (1, -1, False, 0.0, None):
                    manifests[1]["rd_batch_frames"][1][key] = invalid
                    write()
                    with self.assertRaisesRegex(ValueError, "fence evidence"):
                        e2e.verify_dispatch_batch_sequences(sync, batch)
                    manifests[:] = copy.deepcopy(exact)
                del manifests[1]["rd_batch_frames"][1][key]
                write()
                with self.assertRaisesRegex(ValueError, "fence evidence"):
                    e2e.verify_dispatch_batch_sequences(sync, batch)
                manifests[:] = copy.deepcopy(exact)
            manifests[1]["rd_batch_frames"][1]["unexpected_counter"] = 0
            write()
            with self.assertRaisesRegex(ValueError, "fence evidence"):
                e2e.verify_dispatch_batch_sequences(sync, batch)
            manifests[:] = copy.deepcopy(exact)
            for key in ("draw_lists", "draw_calls", "raster_commands"):
                del manifests[1]["rd_batch_frames"][1][key]
            write()
            with self.assertRaisesRegex(ValueError, "fence evidence"):
                e2e.verify_dispatch_batch_sequences(sync, batch)
            # Historical exact compute schema is still intentionally valid,
            # but only when both repeats use that same complete producer.
            manifests[:] = copy.deepcopy(exact)
            for data in manifests:
                for row in data["rd_batch_frames"]:
                    for key in ("draw_lists", "draw_calls", "raster_commands"):
                        del row[key]
            write()
            self.assertEqual(e2e.verify_dispatch_batch_sequences(sync,batch)["exact_frames"],2)


    def test_compute_only_rejects_nonzero_or_incomplete_typed_image_counters(self) -> None:
        # Exact #887 command batch snapshot schema. Legacy compute comparison
        # may neither silently drop new counters nor count image work as SSBO
        # operations. The producer's complete two extra fields must be zero.
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            sync, batch = root / "sync", root / "batch"
            manifests = []
            for directory, mode in ((sync, "synchronous"), (batch, "batch")):
                _write_sequence(directory, 2, 2, 2)
                data = json.loads((directory / "manifest.json").read_text())
                fences = 3 if mode == "synchronous" else 1
                data.update(capture_origin="reference_plan_replay", execution_backend="rd_vulkan",
                            rd_device_name="generated counter evidence", rd_dispatch_mode=mode)
                data["rd_batch_frames"] = [dict(dispatches=2, copies=1, image_copies=0, clears=0,
                    draw_lists=0, draw_calls=0, raster_commands=0, submits=fences, syncs=fences,
                    readbacks=1, peak_upload_bytes=8, peak_retired_bytes=0,
                    elapsed_us=0, pending=0, deferred=0, active=False) for _ in range(2)]
                manifests.append(data)

            def verify():
                for directory, data in zip((sync, batch), manifests):
                    (directory / "manifest.json").write_text(json.dumps(data))
                return e2e.verify_dispatch_batch_sequences(sync, batch)

            self.assertEqual(verify()["explicit_syncs"], {"synchronous": 6, "batch": 2})
            exact = copy.deepcopy(manifests)
            for key in ("image_copies", "clears"):
                for value in (1, -1, False, 0.0, None):
                    with self.subTest(key=key, value=value):
                        # Even if both A/B sides add the same image operation,
                        # this particular compute-only experiment must refuse.
                        for data in manifests:
                            data["rd_batch_frames"][1][key] = value
                        with self.assertRaisesRegex(ValueError, "fence evidence"):
                            verify()
                        manifests[:] = copy.deepcopy(exact)
                del manifests[0]["rd_batch_frames"][0][key]
                with self.assertRaisesRegex(ValueError, "fence evidence"):
                    verify()
                manifests[:] = copy.deepcopy(exact)
            # Mixing individually known complete schemas is also invalid.
            for row in manifests[1]["rd_batch_frames"]:
                del row["image_copies"]
                del row["clears"]
            with self.assertRaisesRegex(ValueError, "fence evidence"):
                verify()
            manifests[:] = copy.deepcopy(exact)
            manifests[0]["rd_batch_frames"][0]["unmeasured_operation"] = 0
            with self.assertRaisesRegex(ValueError, "fence evidence"):
                verify()


    def test_balanced_same_device_full_replay_order_and_warm_exclusion(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            names = ("warm-sync", "warm-batch", "sync-a", "batch-a", "batch-b", "sync-b")
            measured = {"sync-a": [10, 20], "sync-b": [30, 40], "batch-a": [8, 12], "batch-b": [18, 22]}
            def write(directory, mode, times, index=None):
                _write_sequence(directory, 2, 2, 2)
                info = json.loads((directory / "manifest.json").read_text())
                info.update(capture_origin="reference_plan_replay", execution_backend="rd_vulkan",
                            rd_device_name="generated device", rd_dispatch_mode=mode)
                info["rd_batch_frames"] = [dict(dispatches=2, copies=1, submits=3 if mode == "synchronous" else 1,
                    syncs=3 if mode == "synchronous" else 1, readbacks=1, peak_upload_bytes=8,
                    peak_retired_bytes=0, elapsed_us=t, pending=0, deferred=0, active=False) for t in times]
                if index is not None:
                    info.update(rd_dispatch_session="generated process:device", rd_dispatch_replay_index=index)
                (directory / "manifest.json").write_text(json.dumps(info))
            cold = root / "cold"
            write(cold, "batch", [99999, 99999])
            for index, name in enumerate(names):
                write(root / name, "synchronous" if "sync" in name else "batch",
                      measured.get(name, [50000, 60000]), index)
            report = e2e.verify_balanced_dispatch_sequences(cold, root)
            self.assertEqual(report["median_total_renderer_us"], {"synchronous": 50, "batch": 30})
            self.assertEqual(report["pooled_p95_renderer_us"], {"synchronous": 40, "batch": 22})
            originals = {}
            for name in ("sync-b", "batch-b"):
                path = root / name / "manifest.json"
                originals[path] = path.read_text()
                changed = json.loads(originals[path])
                for row in changed["rd_batch_frames"]:
                    row.update(draw_lists=0, draw_calls=0, raster_commands=0)
                path.write_text(json.dumps(changed))
            with self.assertRaisesRegex(ValueError, "different compute fence schema"):
                e2e.verify_balanced_dispatch_sequences(cold, root)
            for path, text in originals.items():
                path.write_text(text)
            manifest = root / "batch-b" / "manifest.json"
            valid = manifest.read_text()
            for key, value in (("rd_dispatch_session", "different device instance"), ("rd_dispatch_replay_index", 3)):
                info = json.loads(valid)
                info[key] = value
                manifest.write_text(json.dumps(info))
                with self.assertRaisesRegex(ValueError, "single real device"):
                    e2e.verify_balanced_dispatch_sequences(cold, root)
            manifest.write_text(valid)
            # Same leaked pixels in both members of one pair would pass its
            # isolated exact comparison, but not the complete reset series.
            for name in ("sync-b", "batch-b"):
                pixel = root / name / "frame_1_fb.rgba"
                data = pixel.read_bytes()
                pixel.write_bytes(bytes([data[0] + 1]) + data[1:])
            with self.assertRaisesRegex(ValueError, "independently reset warm baseline"):
                e2e.verify_balanced_dispatch_sequences(cold, root)


class VerifySiglusLockstepE2ETests(unittest.TestCase):
    def test_2d_exact_mode_supported_directly(self) -> None:
        ref = bytes([10, 20, 30, 255]) * 4
        cand_ok = bytes([11, 20, 30, 255]) * 4
        cand_bad = bytes([13, 20, 30, 255]) * 4
        res_ok = rld.diff_rgba8_buffers(ref, cand_ok, 2, 2, mode="2d_exact", max_lsb=1)
        self.assertTrue(res_ok.ok)
        self.assertEqual(res_ok.mode, "2d_exact")
        res_bad = rld.diff_rgba8_buffers(ref, cand_bad, 2, 2, mode="2d_exact", max_lsb=1)
        self.assertFalse(res_bad.ok)
        self.assertEqual(res_bad.max_abs_diff, 3)

    def test_matching_6_frame_sequence_passes_all_stages_and_negative_checks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ref_dir = root / "ref"
            cand_dir = root / "cand"
            _write_sequence(ref_dir, 16, 12, 6)
            _write_sequence(cand_dir, 16, 12, 6)

            report = e2e.verify_lockstep_sequences(ref_dir, cand_dir)
            self.assertTrue(report["ok"])
            self.assertTrue(report["stage1_ok"])
            self.assertTrue(report["stage2_ok"])
            self.assertTrue(report["stage3_ok"])
            self.assertEqual(report["frame_count"], 6)
            neg = report["negative_checks"]
            self.assertTrue(neg["ok"])
            self.assertTrue(neg["stage1_ir_perturbation_caught"])
            self.assertTrue(neg["stage2_pixel_3lsb_caught"])
            self.assertGreaterEqual(neg["stage2_max_abs_diff"], 3)
            self.assertTrue(neg["stage3_mid_spike_caught"])

    def test_generated_mesh_requirement_cannot_pass_with_missing_controls(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_sequence(root / "ref", 16, 12, 4)
            _write_sequence(root / "cand", 16, 12, 4)
            report = e2e.verify_lockstep_sequences(
                root / "ref", root / "cand", require_generated_mesh=True,
            )
            self.assertTrue(report["stage2_ok"])
            self.assertFalse(report["ok"])
            self.assertFalse(report["generated_mesh_controls"]["ok"])
            self.assertIn("32x32", report["generated_mesh_controls"]["missing_controls"])

    def test_stage1_ir_divergence_fails_closed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ref_dir = root / "ref"
            cand_dir = root / "cand"
            _write_sequence(ref_dir, 16, 12, 4)
            _write_sequence(cand_dir, 16, 12, 4, ir_x_offset_by_frame={2: 5})

            report = e2e.verify_lockstep_sequences(ref_dir, cand_dir)
            self.assertFalse(report["ok"])
            self.assertFalse(report["stage1_ok"])
            self.assertFalse(report["stage1"][2]["ok"])
            self.assertTrue(report["stage2_ok"])
            self.assertTrue(report["stage3_ok"])

    def test_stage2_3lsb_pixel_error_fails_closed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ref_dir = root / "ref"
            cand_dir = root / "cand"
            _write_sequence(ref_dir, 16, 12, 4)
            _write_sequence(cand_dir, 16, 12, 4, pixel_offset_by_frame={1: 3})

            report = e2e.verify_lockstep_sequences(ref_dir, cand_dir)
            self.assertFalse(report["ok"])
            self.assertTrue(report["stage1_ok"])
            self.assertFalse(report["stage2_ok"])
            self.assertFalse(report["stage3_ok"])
            self.assertEqual(report["stage2"][1]["max_abs_diff"], 3)

    def test_stage3_mid_sequence_drift_fails_even_when_per_frame_stage2_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ref_dir = root / "ref"
            cand_dir = root / "cand"
            _write_sequence(ref_dir, 16, 12, 6)
            # Frame 3 has +1 LSB error (passes Stage-2 max_lsb=1, fails Stage-3 max_max_delta=0).
            _write_sequence(cand_dir, 16, 12, 6, pixel_offset_by_frame={3: 1})

            report = e2e.verify_lockstep_sequences(ref_dir, cand_dir)
            self.assertFalse(report["ok"])
            self.assertTrue(report["stage1_ok"])
            self.assertTrue(report["stage2_ok"])
            self.assertFalse(report["stage3_ok"])

    def test_manifest_rejects_non_increasing_or_duplicate_frame_indices(self) -> None:
        for bad_indices in ([1, 2, 2, 4], [1, 3, 2, 4]):
            with tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                ref_dir = root / "ref"
                cand_dir = root / "cand"
                _write_sequence(ref_dir, 8, 8, 4)
                _write_sequence(cand_dir, 8, 8, 4)
                manifest_path = ref_dir / "manifest.json"
                manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
                manifest["frame_indices"] = bad_indices
                manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
                with self.assertRaisesRegex(ValueError, "strictly increasing"):
                    e2e.verify_lockstep_sequences(ref_dir, cand_dir)

    def test_manifest_mismatch_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ref_dir = root / "ref"
            cand_dir = root / "cand"
            _write_sequence(ref_dir, 16, 12, 4)
            _write_sequence(cand_dir, 16, 12, 3)

            report = e2e.verify_lockstep_sequences(ref_dir, cand_dir)
            self.assertFalse(report["ok"])
            self.assertIn("manifest mismatch", report["error"])

    def test_launcher_provenance_and_missing_draw_are_not_self_comparisons(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ref_dir = root / "ref"
            cand_dir = root / "cand"
            _write_sequence(ref_dir, 8, 8, 3)
            _write_sequence(cand_dir, 8, 8, 3)
            with self.assertRaisesRegex(ValueError, "different captures"):
                e2e.verify_lockstep_sequences(ref_dir, ref_dir)
            manifest_path = cand_dir / "manifest.json"
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            manifest["capture_origin"] = "reference_plan_replay"
            manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "production Urgal launcher"):
                e2e.verify_lockstep_sequences(ref_dir, cand_dir, expect_launcher=True)
            manifest["capture_origin"] = "urgal_launcher_cpu"
            manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
            report = e2e.verify_lockstep_sequences(ref_dir, cand_dir, expect_launcher=True, require_draw_omission=True)
            self.assertTrue(report["ok"])
            self.assertTrue(report["negative_checks"]["dropped_candidate_draw"]["ok"])

            # Two receipt sets from clear-only scenes can be equal, but that
            # cannot prove a missing command would have been caught.
            for sequence in (ref_dir, cand_dir):
                for i in range(3):
                    path = sequence / f"frame_{i}_ir.json"
                    ir = json.loads(path.read_text(encoding="utf-8"))
                    ir["passes"][0]["commands"] = []
                    path.write_text(json.dumps(ir), encoding="utf-8")
            report = e2e.verify_lockstep_sequences(
                ref_dir, cand_dir, expect_launcher=True, require_draw_omission=True, run_negative_checks=False
            )
            self.assertTrue(report["stage1_ok"])
            self.assertFalse(report["ok"])
            self.assertEqual(report["negative_checks"]["dropped_candidate_draw"]["reason"], "no candidate draw command")

    def test_cli_main_exit_codes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ref_dir = root / "ref"
            cand_dir = root / "cand"
            _write_sequence(ref_dir, 8, 8, 6)
            _write_sequence(cand_dir, 8, 8, 6)

            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = e2e.main([str(ref_dir), str(cand_dir)])
            self.assertEqual(rc, 0)
            parsed = json.loads(buf.getvalue())
            self.assertTrue(parsed["ok"])

            # Missing directory returns exit code 2
            buf2 = io.StringIO()
            with contextlib.redirect_stdout(buf2):
                rc2 = e2e.main([str(ref_dir), str(root / "does_not_exist")])
            self.assertEqual(rc2, 2)


class TestIndependentRectangleReference(unittest.TestCase):
    @staticmethod
    def _scene(w: int, h: int) -> tuple[dict, dict]:
        passes = []
        textures = {"new": bytes((230, 180, 20, 255)), "old": bytes((175, 30, 110, 255))}
        for name, key in (("wipe_current", "new"), ("wipe_next", "old")):
            commands = []
            for x, y, rw, rh in ((0, 0, w//2, h//2), (w//2, 0, w-w//2, h//2),
                                (0, h//2, w//2, h-h//2), (w//2, h//2, w-w//2, h-h//2)):
                commands.append({"kind": "sprite_2d", "blend_state": {"blend_code": 0},
                    "scissor_rect": None, "texture_keys": {"tex0": key, "mask": None},
                    "transform": {"fit": "PixelRect", "src_clip": None, "rotate": 0,
                                  "scale_x": 1, "scale_y": 1, "x": x, "y": y,
                                  "explicit_width": rw, "explicit_height": rh},
                    "uniforms": {"alpha": 255, "tr": 255, **dict.fromkeys(
                        ("mono","reverse","bright","dark","color_rate","color_add_r",
                         "color_add_g","color_add_b","mask_mode","wipe_fx_mode"), 0)}})
            passes.append({"name": name, "commands": commands})
        return {"passes": passes}, textures

    def test_shared_inclusive_move_boundary_is_not_an_oracle_exception(self) -> None:
        w, h = 7, 5
        ir, textures = self._scene(w, h)
        u = {"wipe_type": 200, "progress": .5, "option": [2, 2, 2]}
        expected, _ = global_wipe.moving_rect_pixels(ir, u, textures, w, h)
        wrong = bytearray(expected)
        for y in range(h):
            off = (w*y + w//2)*4
            self.assertEqual(expected[off:off+4], textures["new"])
            wrong[off:off+4] = textures["old"]
        global_wipe.verify_rectangle_pixels(expected, expected, expected, w, h, 117)
        with self.assertRaisesRegex(ValueError, "rectangle reference failed"):
            global_wipe.verify_rectangle_pixels(expected, bytes(wrong), expected, w, h, 117)

    def test_custom_anchor_inclusive_top_cannot_disappear(self) -> None:
        w, h = 7, 7
        ir, textures = self._scene(w, h)
        u = {"wipe_type": 210, "progress": .5, "option": [11, 1, 3, 3]}
        expected, _ = global_wipe.moving_rect_pixels(ir, u, textures, w, h)
        wrong = bytearray(expected)
        for x in range(1,5):
            off = (w+x)*4  # y=1; centre y=1.5 equals the inclusive top.
            self.assertNotEqual(expected[off:off+4], textures["old"])
            wrong[off:off+4] = textures["old"]
        global_wipe.verify_rectangle_pixels(expected, expected, expected, w, h, 137)
        with self.assertRaisesRegex(ValueError, "rectangle reference failed"):
            global_wipe.verify_rectangle_pixels(expected, bytes(wrong), expected, w, h, 137)
        with self.assertRaisesRegex(ValueError, "rectangle candidate failed"):
            global_wipe.verify_rectangle_pixels(expected, expected, bytes(wrong), w, h, 137)

    def test_type215_inclusive_midpoint_top_row_is_not_an_oracle_exception(self) -> None:
        # Actual Vulkan baseline lost row 0 for both existing matrix extents.
        # Exact logical midpoint top=1/2 includes every pixel center on it.
        for w, h in ((64, 48), (65, 49)):
            ir, textures = self._scene(w, h)
            for mode in (0, 1, 2):
                for direction in (0, 1):
                    u = {"wipe_type": 215, "progress": .5,
                         "option": [mode, direction, 0, 1, 65, 8]}
                    expected, edges = global_wipe.moving_rect_pixels(ir, u, textures, w, h)
                    self.assertEqual(edges[0][1], .5)
                    moving, base = ((textures["new"], textures["old"]) if direction == 0
                                    else (textures["old"], textures["new"]))
                    first = moving if mode == 0 else bytes(round((a+b)/2) for a,b in zip(moving, base))
                    self.assertEqual(expected[:4*w], first * w)
                    # Old normalized shader exposed the entire unmoved base row.
                    wrong = base * w + expected[4*w:]
                    global_wipe.verify_rectangle_pixels(expected, expected, expected, w, h, 215)
                    for ref, cand, role in ((wrong, expected, "reference"),
                                            (expected, wrong, "candidate")):
                        with self.assertRaisesRegex(ValueError, "rectangle " + role + " failed"):
                            global_wipe.verify_rectangle_pixels(expected, ref, cand, w, h, 215)

    def test_independent_and_pairwise_keep_existing_one_lsb_limit(self) -> None:
        expected = bytes((100, 100, 100, 255))
        plus = bytes((101, 100, 100, 255))
        minus = bytes((99, 100, 100, 255))
        global_wipe.verify_rectangle_pixels(expected, plus, expected, 1, 1, 0)
        with self.assertRaisesRegex(ValueError, "renderer pair failed"):
            global_wipe.verify_rectangle_pixels(expected, plus, minus, 1, 1, 0)


class TestTypedSampledCoverage(unittest.TestCase):
    def test_all_sequence_families_and_progress_required(self):
        from fractions import Fraction
        plans = []
        for kind,count in global_wipe.SAMPLED_CASE_COUNTS.items():
            for opt in range(count):
                for i in range(1,6):
                    plans.append({"passes":[{"commands":[{"kind":"wipe_composite", "uniforms":{
                        "wipe_type":kind, "option":[opt], "random_seed":opt,
                        "progress":global_wipe.wipe_clock_ticks(Fraction(i,6))}}]}]})
        self.assertEqual(len(plans),135)
        self.assertEqual(len(global_wipe._sampled_series(plans)),27)
        with self.assertRaisesRegex(ValueError,"incomplete|missing or reordered"):
            global_wipe._sampled_series(plans[:-1])
        reordered = list(plans)
        reordered[1],reordered[2] = reordered[2],reordered[1]
        with self.assertRaisesRegex(ValueError,"missing or reordered"):
            global_wipe._sampled_series(reordered)

    def test_receipt_does_not_count_copies_fallback_or_extra_boundary(self):
        plan = {"passes":[{"commands":[{"kind":"sprite_2d"}]*8+[{"kind":"wipe_composite"}]}]}
        # This literal is a unit-test receipt, not an actual GPU result.
        good = {"sampled_wipe_targets":2,"typed_emote_targets":0,"retained_image_versions":0,"clears":2,"copies":0,"image_copies":0,"readbacks":1,"submits":1,
                "syncs":1,"active":False,"pending":0,"deferred":0,"dispatches":9}
        self.assertTrue(global_wipe._sampled_batch_matches(plan,good))
        for k,v in (("sampled_wipe_targets",0),("copies",1),("clears",0),("syncs",2),
                    ("readbacks",3),("deferred",1),("active",True),("pending",1),
                    ("copies",False),("active",0)):
            with self.subTest(key=k,value=v):
                self.assertFalse(global_wipe._sampled_batch_matches(plan,dict(good,**{k:v})))
        without = dict(good)
        del without["sampled_wipe_targets"]
        self.assertFalse(global_wipe._sampled_batch_matches(plan,without))


class TestActualResidentLauncher(unittest.TestCase):
    def test_resident_manifest_refuses_fallback_and_missing_native_receipts(self):
        row={"generation":1,"native_flags":2,"virtual_clock_ms":16,"direct_image_presentations":1,
             "buffer_resolves":0,"readbacks":0,"submits":0,"syncs":0,"copies":0,"image_copies":0,"clears":1,"dispatches":1}
        manifest={"capture_origin":"urgal_launcher_gpu_resident","cpu_submissions":0,"resident_retired":True,
                  "device":"unit receipt only","frame_count":2,"native_step_ms":16,"frame_indices":[1,2],
                  "resident_rows":[row,dict(row,generation=2,virtual_clock_ms=32)]}
        e2e.verify_resident_launcher_manifest(manifest)
        for key,bad in (("native_flags",3),("native_flags",18),("generation",7),("virtual_clock_ms",17),
                        ("buffer_resolves",1),("copies",1),("readbacks",1),("submits",1),("syncs",1),
                        ("clears",0),("direct_image_presentations",0),("native_flags",True)):
            broken=copy.deepcopy(manifest)
            broken["resident_rows"][0][key]=bad
            with self.assertRaisesRegex(ValueError,"invalid direct ownership"):
                e2e.verify_resident_launcher_manifest(broken)
        for key,bad in (("cpu_submissions",1),("resident_retired",False),("device",""),("resident_rows",[row]),
                        ("capture_origin","reference_plan_replay"),("frame_indices",[1,3])):
            broken=copy.deepcopy(manifest);broken[key]=bad
            with self.assertRaisesRegex(ValueError,"complete actual native resident launcher"):
                e2e.verify_resident_launcher_manifest(broken)


class TestCompleteTypedStage(unittest.TestCase):
    def test_selected_receipts_are_exact_slice_not_synthetic(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);full=root/"full";selected=root/"selected";candidate=root/"candidate"
            _write_sequence(full,1,1,637)
            _write_sequence(selected,1,1,135)
            fm=json.loads((full/"manifest.json").read_text())
            sm=json.loads((selected/"manifest.json").read_text())
            indices=list(range(1,538,4))
            fm.update(execution_backend="rd_vulkan",sampled_wipe_required=True,
                      rd_dispatch_mode="batch",rd_device_name="source-only unit receipt",
                      rd_batch_frames=[{"dispatches":i} for i in range(637)])
            sm.update(frame_indices=[fm["frame_indices"][i] for i in indices],
                      sampled_wipe_selected_indices=indices)
            for n,i in enumerate(indices):
                (selected/f"frame_{n}_ir.json").write_bytes((full/f"frame_{i}_ir.json").read_bytes())
            def manifests():
                (full/"manifest.json").write_text(json.dumps(fm))
                (selected/"manifest.json").write_text(json.dumps(sm))
            manifests()
            with contextlib.redirect_stdout(io.StringIO()):
                global_wipe.stage_sampled_candidate(full,candidate,selected)
            got=json.loads((candidate/"manifest.json").read_text())
            self.assertEqual(got["rd_batch_frames"],[fm["rd_batch_frames"][i] for i in indices])
            self.assertEqual(got["frame_indices"],sm["frame_indices"])
            self.assertEqual((candidate/"frame_3_fb.rgba").read_bytes(),(full/f"frame_{indices[3]}_fb.rgba").read_bytes())
            rd=fm["rd_batch_frames"];fm["rd_batch_frames"]=rd[:-1];manifests()
            with self.assertRaisesRegex(ValueError,"complete actual typed"):
                global_wipe.stage_sampled_candidate(full,root/"bad1",selected)
            fm["rd_batch_frames"]=rd;sm["sampled_wipe_selected_indices"]=[indices[0]]+indices[:-1];manifests()
            with self.assertRaisesRegex(ValueError,"complete actual typed"):
                global_wipe.stage_sampled_candidate(full,root/"bad2",selected)
            sm["sampled_wipe_selected_indices"]=indices;manifests()
            wrong=json.loads((selected/"frame_3_ir.json").read_text())
            wrong["passes"][0]["commands"][0]["transform"]["x"]=7
            (selected/"frame_3_ir.json").write_text(json.dumps(wrong))
            with self.assertRaisesRegex(ValueError,"exact original source plans"):
                global_wipe.stage_sampled_candidate(full,root/"bad3",selected)


class TestTypedUnderCoverage(unittest.TestCase):
    def test_authored_under_overlay_transformation_does_not_use_unobservable_wipe(self):
        original = _make_ir_frame(2,2,1)
        original["passes"][0]["commands"][0]["blend_state"]["blend_code"] = 5
        original["passes"][0]["commands"][0]["blend_state"]["blend"] = "Overlay"
        fixed = global_wipe._fixed_front_wrapper(original)
        move = copy.deepcopy(global_wipe.wipe_command(fixed))
        move["uniforms"]["wipe_type"] = 200
        before = copy.deepcopy(fixed)
        p = global_wipe._under_overlay_plan(fixed,move)
        self.assertEqual(fixed,before)
        under,current,nxt,composite=p["passes"]
        self.assertEqual(len(under["commands"]),1)
        self.assertEqual(under["commands"][0]["render_target"],"rt_under")
        self.assertEqual(under["clear_color"],fixed["passes"][1]["clear_color"])
        self.assertEqual(current["commands"],[])
        self.assertEqual(current["clear_color"],[0.,0.,0.,0.])
        self.assertEqual(nxt["clear_color"],[0.,0.,0.,0.])
        self.assertEqual(composite["commands"],[move])
        move["uniforms"]["wipe_type"]=1
        with self.assertRaisesRegex(ValueError,"alpha-over"):
            global_wipe._under_overlay_plan(fixed,move)

    def test_under_requires_exact_independent_visible_and_snapshot_receipts(self):
        # Unit-test metadata only, not any assertion of actual GPU work.
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);ref=root/"ref";cand=root/"cand";base=root/"baseline";report=root/"resident"
            selected=list(global_wipe.UNDER_OVERLAY_CASES)
            self.assertEqual((len(selected),sum(global_wipe.RICH_OVERLAY_GROUPS[i] for i in selected)),(15,17))
            for d,count in ((ref,15),(cand,15),(base,59)): _write_sequence(d,2,2,count)
            report.mkdir()
            manifests=[json.loads((d/"manifest.json").read_text()) for d in (ref,cand,base)]
            rm,cm,bm=manifests
            rm["sampled_under_selected_indices"]=selected
            rm["frame_indices"]=cm["frame_indices"]=[bm["frame_indices"][i] for i in selected]
            cm.update(execution_backend="rd_vulkan",sampled_wipe_required=True,rd_dispatch_mode="batch",
                      rd_device_name="unit-test receipt")
            bm.update(execution_backend="rd_vulkan",rd_device_name="unit-test receipt")
            cm["rd_batch_frames"]=[]
            for n,i in enumerate(selected):
                data=(base/f"frame_{i}_fb.rgba").read_bytes()
                if i==35: data=data[:3]+bytes([85])+data[4:]
                if i==41: data=bytes((0,0,0,255))*4
                (base/f"frame_{i}_fb.rgba").write_bytes(data)
                for d in (ref,cand):(d/f"frame_{n}_fb.rgba").write_bytes(data)
                cm["rd_batch_frames"].append(dict(sampled_wipe_targets=2,typed_emote_targets=0,retained_image_versions=0,
                    clears=2,copies=global_wipe.RICH_OVERLAY_GROUPS[i],image_copies=0,readbacks=1,
                    submits=1,syncs=1,active=False,pending=0,deferred=0))
            good=dict(ok=True,actual_main_graph=True,direct_resident_storage=True,direct_raw_capture_not_displayed=True,
                      exact_frames=15,frame_indices=list(range(15)),copies=17,image_copies=17,direct_image_presentations=15,
                      buffer_resolves=0,ordinary_cpu_readbacks=0,explicit_local_submits=0,explicit_local_syncs=0,
                      explicit_async_captures=19,capture_bound_verified=True,cpu_fallback_rebound=False,
                      failed_spare_generation_invalidated=1,unqualified_history_indices=[],device="unit-test receipt",
                      clear_only_direct_exact=True,clear_only_explicit_capture=1,
                      direct_legacy_pipeline_absent=True,direct_wipe_pipeline_compiled=True,
                      session=dict(ok=True,cpu_submissions=0,direct_write_receipts=5,
                                   same_size_target_and_wrapper_reused=True,rejected_frame_retained=True,
                                   source_binding="generated_static_descriptor_set"))
            direct=copy.deepcopy(good)
            def verify():
                for d,m in zip((ref,cand,base),manifests): (d/"manifest.json").write_text(json.dumps(m))
                (report/"manifest.json").write_text(json.dumps(direct))
                global_wipe.verify_under_overlay(ref,cand,base,report)
            with contextlib.redirect_stdout(io.StringIO()): verify()
            for key,value in (("image_copies",16),("copies",18),("buffer_resolves",1),("explicit_local_syncs",1),
                              ("ordinary_cpu_readbacks",1),("direct_image_presentations",14),("image_copies",True)):
                direct[key]=value
                with self.assertRaisesRegex(ValueError,"image/copy/scene"): verify()
                direct=copy.deepcopy(good)
            cm["rd_batch_frames"][0]["copies"]=0
            with self.assertRaisesRegex(ValueError,"baseline snapshots"): verify()
            cm["rd_batch_frames"][0]["copies"]=global_wipe.RICH_OVERLAY_GROUPS[selected[0]]
            for d,i in ((ref,0),(cand,0),(base,selected[0])): (d/f"frame_{i}_fb.rgba").write_bytes(bytes(16))
            with self.assertRaisesRegex(ValueError,"nonblank"): verify()


if __name__ == "__main__":
    unittest.main()
