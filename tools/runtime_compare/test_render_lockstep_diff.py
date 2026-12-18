#!/usr/bin/env python3
"""Unit tests for tools/runtime_compare/render_lockstep_diff.py."""

from __future__ import annotations

import contextlib
import copy
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

import render_lockstep_diff as rld  # noqa: E402


def _sample_plan() -> dict:
    return {
        "schema_version": 1,
        "logical_size": [1280, 720],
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
                        "scissor_rect": {"left": 0, "top": 0, "right": 640, "bottom": 360},
                        "blend_state": {
                            "blend": "Normal",
                            "blend_code": 0,
                            "alpha_blend": True,
                            "alpha_test": False,
                            "culling": False,
                        },
                        "depth_state": {"depth_test": False, "depth_write": False},
                        "texture_keys": {"tex0": "bg_001.g00", "mask": None},
                        "transform": {"x": 10, "y": 20, "z": 0.0, "scale": [1.0, 1.0, 1.0]},
                        "uniforms": {"alpha": 255, "wipe_fx_params": [0.5, 0.25, 0.0, 1.0]},
                    }
                ],
            }
        ],
    }


def _solid_rgba(width: int, height: int, rgba: tuple[int, int, int, int]) -> bytearray:
    return bytearray(bytes(rgba) * (width * height))


class Stage1DrawPlanDiffTests(unittest.TestCase):
    def test_identical_plans_pass(self) -> None:
        ref = _sample_plan()
        cand = copy.deepcopy(ref)
        res = rld.diff_draw_plans(ref, cand)
        self.assertTrue(res.ok)
        self.assertIsNone(res.first_divergence_path)

    def test_float_within_epsilon_passes_and_outside_fails(self) -> None:
        ref = _sample_plan()
        cand = copy.deepcopy(ref)
        cand["passes"][0]["commands"][0]["uniforms"]["wipe_fx_params"][0] = 0.5 + 5e-6
        self.assertTrue(rld.diff_draw_plans(ref, cand, float_eps=1e-5).ok)

        cand["passes"][0]["commands"][0]["uniforms"]["wipe_fx_params"][0] = 0.5 + 5e-4
        res = rld.diff_draw_plans(ref, cand, float_eps=1e-5)
        self.assertFalse(res.ok)
        self.assertEqual(
            res.first_divergence_path,
            "passes[0].commands[0].uniforms.wipe_fx_params[0]",
        )

    def test_pass_count_and_render_target_divergence(self) -> None:
        ref = _sample_plan()
        cand = copy.deepcopy(ref)
        cand["passes"].append(
            {"name": "extra", "render_target": "rt_extra", "clear_color": None, "commands": []}
        )
        res = rld.diff_draw_plans(ref, cand)
        self.assertFalse(res.ok)
        self.assertEqual(res.first_divergence_path, "passes")

        cand2 = copy.deepcopy(ref)
        cand2["passes"][0]["render_target"] = "rt_current"
        res2 = rld.diff_draw_plans(ref, cand2)
        self.assertFalse(res2.ok)
        self.assertEqual(res2.first_divergence_path, "passes[0].render_target")

    def test_scissor_blend_depth_texture_divergences(self) -> None:
        ref = _sample_plan()

        cand_sc = copy.deepcopy(ref)
        cand_sc["passes"][0]["commands"][0]["scissor_rect"]["right"] = 639
        res_sc = rld.diff_draw_plans(ref, cand_sc)
        self.assertFalse(res_sc.ok)
        self.assertEqual(res_sc.first_divergence_path, "passes[0].commands[0].scissor_rect.right")

        cand_bl = copy.deepcopy(ref)
        cand_bl["passes"][0]["commands"][0]["blend_state"]["blend"] = "Add"
        res_bl = rld.diff_draw_plans(ref, cand_bl)
        self.assertFalse(res_bl.ok)
        self.assertEqual(res_bl.first_divergence_path, "passes[0].commands[0].blend_state.blend")

        cand_dp = copy.deepcopy(ref)
        cand_dp["passes"][0]["commands"][0]["depth_state"]["depth_test"] = True
        res_dp = rld.diff_draw_plans(ref, cand_dp)
        self.assertFalse(res_dp.ok)
        self.assertEqual(res_dp.first_divergence_path, "passes[0].commands[0].depth_state.depth_test")

        cand_tx = copy.deepcopy(ref)
        cand_tx["passes"][0]["commands"][0]["texture_keys"]["tex0"] = "bg_002.g00"
        res_tx = rld.diff_draw_plans(ref, cand_tx)
        self.assertFalse(res_tx.ok)
        self.assertEqual(res_tx.first_divergence_path, "passes[0].commands[0].texture_keys.tex0")

    def test_bool_vs_int_and_nan_fail_closed(self) -> None:
        ref = _sample_plan()
        cand = copy.deepcopy(ref)
        cand["passes"][0]["commands"][0]["blend_state"]["alpha_blend"] = 1
        res = rld.diff_draw_plans(ref, cand)
        self.assertFalse(res.ok)
        self.assertEqual(
            res.first_divergence_path,
            "passes[0].commands[0].blend_state.alpha_blend",
        )

        cand_nan = copy.deepcopy(ref)
        cand_nan["passes"][0]["commands"][0]["transform"]["z"] = float("nan")
        res_nan = rld.diff_draw_plans(ref, cand_nan)
        self.assertFalse(res_nan.ok)
        self.assertIn("non-finite", res_nan.reason or "")

    def test_required_schema_fields_and_invalid_params(self) -> None:
        ref = _sample_plan()
        for missing_key in ("schema_version", "logical_size", "passes"):
            bad = copy.deepcopy(ref)
            del bad[missing_key]
            res = rld.diff_draw_plans(bad, bad)
            self.assertFalse(res.ok)
            self.assertEqual(res.first_divergence_path, missing_key)

        bad_sv = copy.deepcopy(ref)
        bad_sv["schema_version"] = 2
        res_sv = rld.diff_draw_plans(bad_sv, bad_sv)
        self.assertFalse(res_sv.ok)
        self.assertEqual(res_sv.first_divergence_path, "schema_version")

        bad_sv_bool = copy.deepcopy(ref)
        bad_sv_bool["schema_version"] = True
        self.assertFalse(rld.diff_draw_plans(bad_sv_bool, bad_sv_bool).ok)

        with self.assertRaises(ValueError):
            rld.diff_draw_plans(ref, ref, float_eps=-1e-5)
        with self.assertRaises(ValueError):
            rld.diff_draw_plans(ref, ref, float_eps=float("nan"))
        with self.assertRaises(ValueError):
            rld.diff_draw_plans(ref, ref, float_eps=float("inf"))
        with self.assertRaises(ValueError):
            rld.diff_draw_plans(ref, ref, max_divergences=0)
        with self.assertRaises(ValueError):
            rld.diff_draw_plans(ref, ref, max_divergences=True)


class Stage2PixelDiffTests(unittest.TestCase):
    def test_2d_wipe_exact_and_1_lsb_pass_2_lsb_fails(self) -> None:
        w, h = 8, 8
        ref = _solid_rgba(w, h, (100, 120, 140, 255))
        cand_ok = bytearray(ref)
        cand_ok[4 * 3 + 1] = 121  # +1 LSB at (3, 0)
        res_ok = rld.diff_rgba8_buffers(ref, cand_ok, w, h, mode="2d_wipe", max_lsb=1)
        self.assertTrue(res_ok.ok)
        self.assertEqual(res_ok.max_abs_diff, 1)

        cand_bad = bytearray(ref)
        # +2 LSB at (2, 3)
        off = (3 * w + 2) * 4
        cand_bad[off] = 102
        res_bad = rld.diff_rgba8_buffers(ref, cand_bad, w, h, mode="2d_wipe", max_lsb=1)
        self.assertFalse(res_bad.ok)
        self.assertEqual(res_bad.max_abs_diff, 2)
        self.assertEqual(res_bad.first_failure_xy, (2, 3))

    def test_3d_emote_interior_strict_and_edge_bounded(self) -> None:
        w, h = 16, 16
        ref = _solid_rgba(w, h, (20, 20, 20, 255))
        # Paint a sharp bright square [4..11, 4..11] so its boundary is an edge.
        for y in range(4, 12):
            for x in range(4, 12):
                p = (y * w + x) * 4
                ref[p : p + 4] = b"\xd0\xd0\xd0\xff"

        # Perturb one edge pixel (4, 8) by +16 LSB: should pass 3d_emote gate.
        cand_edge_ok = bytearray(ref)
        ep = (8 * w + 4) * 4
        cand_edge_ok[ep] = 0xD0 - 16
        res_edge_ok = rld.diff_rgba8_buffers(
            ref,
            cand_edge_ok,
            w,
            h,
            mode="3d_emote",
            interior_max_lsb=1,
            edge_max_lsb=32,
            max_edge_mismatch_ratio=0.05,
        )
        self.assertTrue(res_edge_ok.ok)
        self.assertEqual(res_edge_ok.interior_max_abs_diff, 0)
        self.assertEqual(res_edge_ok.edge_max_abs_diff, 16)

        # Perturb an interior pixel (8, 8) by +2 LSB: must FAIL 3d_emote interior gate.
        cand_int_bad = bytearray(ref)
        ip = (8 * w + 8) * 4
        cand_int_bad[ip] = 0xD0 - 2
        res_int_bad = rld.diff_rgba8_buffers(ref, cand_int_bad, w, h, mode="3d_emote")
        self.assertFalse(res_int_bad.ok)
        self.assertEqual(res_int_bad.first_failure_xy, (8, 8))

        # Perturb edge pixel (4, 8) by +40 LSB (> 32): must FAIL edge magnitude gate.
        cand_edge_bad = bytearray(ref)
        cand_edge_bad[ep] = 0xD0 - 40
        res_edge_bad = rld.diff_rgba8_buffers(
            ref, cand_edge_bad, w, h, mode="3d_emote", edge_max_lsb=32
        )
        self.assertFalse(res_edge_bad.ok)
        self.assertIn("edge magnitude", res_edge_bad.reason or "")
        self.assertEqual(res_edge_bad.first_failure_xy, (4, 8))

    def test_candidate_artifact_cannot_self_certify_as_edge(self) -> None:
        """A sharp bad pixel in cand_rgba on a flat Oracle ref MUST fail the interior gate."""
        w, h = 16, 16
        ref = _solid_rgba(w, h, (50, 50, 50, 255))
        cand = bytearray(ref)
        # +30 LSB spike in the middle of a completely uniform reference region.
        # Under the old buggy edge mask (ref OR cand), this spike exceeded gradient_threshold=24
        # and falsely marked itself as an edge, bypassing interior_max_lsb=1!
        p = (7 * w + 9) * 4
        cand[p] = 80
        res = rld.diff_rgba8_buffers(
            ref,
            cand,
            w,
            h,
            mode="3d_emote",
            interior_max_lsb=1,
            edge_max_lsb=32,
            edge_gradient_threshold=24,
        )
        self.assertFalse(res.ok)
        self.assertIn("interior gate failed", res.reason or "")
        self.assertEqual(res.interior_max_abs_diff, 30)
        self.assertEqual(res.edge_mismatch_count, 0)
        self.assertEqual(res.first_failure_xy, (9, 7))

    def test_edge_mismatch_ratio_failure_and_separate_failure_coords(self) -> None:
        w, h = 16, 16
        ref = _solid_rgba(w, h, (20, 20, 20, 255))
        for y in range(4, 12):
            for x in range(4, 12):
                p = (y * w + x) * 4
                ref[p : p + 4] = b"\xd0\xd0\xd0\xff"

        # Perturb 4 edge pixels by +8 LSB (within edge_max_lsb=32) to trip max_edge_mismatch_ratio.
        cand_ratio = bytearray(ref)
        for x in (4, 5, 6, 7):
            p = (4 * w + x) * 4
            cand_ratio[p] = 0xD0 - 8
        res_ratio = rld.diff_rgba8_buffers(
            ref,
            cand_ratio,
            w,
            h,
            mode="3d_emote",
            interior_max_lsb=1,
            edge_max_lsb=32,
            max_edge_mismatch_ratio=0.01,
        )
        self.assertFalse(res_ratio.ok)
        self.assertIn("edge ratio gate failed", res_ratio.reason or "")
        self.assertEqual(res_ratio.first_failure_xy, (4, 4))

        # When both an earlier edge magnitude failure (4, 4) and a later interior failure (8, 8)
        # exist, interior gate takes precedence and MUST report (8, 8), not (4, 4).
        cand_both = bytearray(ref)
        cand_both[(4 * w + 4) * 4] = 0xD0 - 50  # edge magnitude violation at (4, 4)
        cand_both[(8 * w + 8) * 4] = 0xD0 - 5   # interior violation at (8, 8)
        res_both = rld.diff_rgba8_buffers(ref, cand_both, w, h, mode="3d_emote", edge_max_lsb=32)
        self.assertFalse(res_both.ok)
        self.assertIn("interior gate failed", res_both.reason or "")
        self.assertEqual(res_both.first_failure_xy, (8, 8))

    def test_pure_alpha_difference_and_diagnostic_png_visibility(self) -> None:
        w, h = 4, 4
        ref = _solid_rgba(w, h, (80, 90, 100, 255))
        cand = bytearray(ref)
        # Pure alpha mismatch at (1, 2): RGB identical, alpha differs by 10.
        p = (2 * w + 1) * 4
        cand[p + 3] = 245
        res = rld.diff_rgba8_buffers(ref, cand, w, h, mode="2d_wipe", max_lsb=1)
        self.assertFalse(res.ok)
        self.assertEqual(res.max_abs_diff, 10)
        self.assertEqual(res.first_failure_xy, (1, 2))

        if rld._PILImage is not None:
            with tempfile.TemporaryDirectory() as tmp:
                out_png = Path(tmp) / "alpha_diag.png"
                rld.write_diagnostic_png(ref, cand, w, h, out_png, amplify=16)
                with rld._PILImage.open(out_png) as img:
                    # Bottom-left quadrant (x=1, y=h+2) is the amplified diff panel.
                    px = img.getpixel((1, h + 2))
                    self.assertEqual(px, (160, 160, 160, 255))

    def test_invalid_buffer_size_and_out_of_range_sequence_values_raise(self) -> None:
        with self.assertRaises(ValueError):
            rld.diff_rgba8_buffers(b"\x00\x00", b"\x00\x00", 2, 2)

        valid_seq = [10, 20, 30, 255]
        for bad_seq in ([256, 0, 0, 255], [-1, 0, 0, 255], [True, 0, 0, 255], [1.5, 0, 0, 255]):
            with self.assertRaises(ValueError):
                rld.diff_rgba8_buffers(valid_seq, bad_seq, 1, 1)

    def test_diagnostic_png_optional_pillow_and_validation(self) -> None:
        w, h = 4, 4
        ref = _solid_rgba(w, h, (40, 80, 120, 255))
        cand = bytearray(ref)
        cand[0] = 44
        with tempfile.TemporaryDirectory() as tmp:
            out_png = Path(tmp) / "diag.png"
            with self.assertRaises(ValueError):
                rld.write_diagnostic_png(ref, cand, 0, h, out_png)
            with self.assertRaises(ValueError):
                rld.write_diagnostic_png(ref, cand, w, -1, out_png)
            with self.assertRaises(ValueError):
                rld.write_diagnostic_png(ref, cand, w, h, out_png, mode="bogus")

            # Graceful behavior when Pillow is absent.
            with mock.patch.object(rld, "_PILImage", None):
                res_no_pil = rld.write_diagnostic_png(ref, cand, w, h, out_png)
                self.assertFalse(res_no_pil["written"])
                self.assertFalse(out_png.exists())

            # Real PNG write when Pillow is available.
            if rld._PILImage is not None:
                res_pil = rld.write_diagnostic_png(ref, cand, w, h, out_png)
                self.assertTrue(res_pil["written"])
                self.assertTrue(out_png.exists())
                with rld._PILImage.open(out_png) as img:
                    self.assertEqual(img.size, (w * 2, h * 2))


class Stage3FeedbackDriftTests(unittest.TestCase):
    def test_stable_sequence_passes(self) -> None:
        seq = [
            {"ok": True, "max_abs_diff": 1, "mean_abs_diff": 0.05},
            {"ok": True, "max_abs_diff": 1, "mean_abs_diff": 0.06},
            {"ok": True, "max_abs_diff": 1, "mean_abs_diff": 0.05},
            {"ok": True, "max_abs_diff": 1, "mean_abs_diff": 0.05},
        ]
        res = rld.check_feedback_drift(seq, max_frame_lsb=1, max_drift_delta=0.1, max_upward_slope=0.02)
        self.assertTrue(res.ok)
        self.assertEqual(res.frame_count, 4)

    def test_upward_compounding_drift_fails(self) -> None:
        seq = [
            {"ok": True, "max_abs_diff": 1, "mean_abs_diff": 0.05},
            {"ok": True, "max_abs_diff": 1, "mean_abs_diff": 0.12},
            {"ok": True, "max_abs_diff": 1, "mean_abs_diff": 0.21},
            {"ok": True, "max_abs_diff": 1, "mean_abs_diff": 0.34},
        ]
        res = rld.check_feedback_drift(seq, max_frame_lsb=1, max_drift_delta=0.20, max_upward_slope=0.05)
        self.assertFalse(res.ok)
        self.assertIsNotNone(res.first_drift_frame)
        self.assertGreater(res.mean_slope, 0.05)

    def test_mid_sequence_peak_drift_fails_even_when_tail_recovers(self) -> None:
        # Mean spikes in the middle and returns to 0.05 at the end (net_mean_delta == 0, slope == 0).
        seq_mean_peak = [
            {"ok": True, "max_abs_diff": 1, "mean_abs_diff": 0.05},
            {"ok": True, "max_abs_diff": 1, "mean_abs_diff": 0.40},
            {"ok": True, "max_abs_diff": 1, "mean_abs_diff": 0.05},
        ]
        res_m = rld.check_feedback_drift(
            seq_mean_peak, max_frame_lsb=1, max_drift_delta=0.20, max_upward_slope=0.05
        )
        self.assertFalse(res_m.ok)
        self.assertEqual(res_m.first_drift_frame, 1)
        self.assertIn("mid-sequence peak mean_abs_diff", res_m.reason or "")

        # Max spikes in the middle (0 -> 1 -> 0) with max_max_delta=0.
        seq_max_peak = [
            {"ok": True, "max_abs_diff": 0, "mean_abs_diff": 0.0},
            {"ok": True, "max_abs_diff": 1, "mean_abs_diff": 0.01},
            {"ok": True, "max_abs_diff": 0, "mean_abs_diff": 0.0},
        ]
        res_x = rld.check_feedback_drift(
            seq_max_peak, max_frame_lsb=1, max_max_delta=0, max_drift_delta=0.25
        )
        self.assertFalse(res_x.ok)
        self.assertEqual(res_x.first_drift_frame, 1)
        self.assertIn("mid-sequence peak max_abs_diff", res_x.reason or "")

    def test_nan_inf_and_invalid_metrics_or_thresholds_fail_closed(self) -> None:
        bad_sequences = [
            [{"ok": True, "max_abs_diff": 0, "mean_abs_diff": float("nan")}],
            [{"ok": True, "max_abs_diff": 0, "mean_abs_diff": float("inf")}],
            [{"ok": True, "max_abs_diff": 0, "mean_abs_diff": float("-inf")}],
            [{"ok": True, "max_abs_diff": 0, "mean_abs_diff": -0.1}],
            [{"ok": True, "max_abs_diff": 0, "mean_abs_diff": True}],
            [{"ok": True, "max_abs_diff": True, "mean_abs_diff": 0.0}],
            [{"ok": True, "max_abs_diff": -1, "mean_abs_diff": 0.0}],
            [{"ok": True, "max_abs_diff": 1.5, "mean_abs_diff": 0.0}],
            [{"ok": "yes", "max_abs_diff": 0, "mean_abs_diff": 0.0}],
            [{"ok": True, "mean_abs_diff": 0.0}],
        ]
        for seq in bad_sequences:
            res = rld.check_feedback_drift(seq)
            self.assertFalse(res.ok, f"Expected fail-closed for {seq!r}")
            self.assertIsNotNone(res.reason)

        good_seq = [{"ok": True, "max_abs_diff": 0, "mean_abs_diff": 0.0}]
        self.assertFalse(rld.check_feedback_drift(good_seq, max_drift_delta=float("nan")).ok)
        self.assertFalse(rld.check_feedback_drift(good_seq, max_drift_delta=float("inf")).ok)
        self.assertFalse(rld.check_feedback_drift(good_seq, max_drift_delta=-0.1).ok)
        self.assertFalse(rld.check_feedback_drift(good_seq, max_upward_slope=float("nan")).ok)
        self.assertFalse(rld.check_feedback_drift(good_seq, max_frame_lsb=True).ok)
        self.assertFalse(rld.check_feedback_drift(good_seq, max_max_delta=-1).ok)

    def test_single_frame_lsb_spike_and_empty_fail(self) -> None:
        seq = [
            {"ok": True, "max_abs_diff": 0, "mean_abs_diff": 0.0},
            {"ok": False, "max_abs_diff": 3, "mean_abs_diff": 0.1},
        ]
        res = rld.check_feedback_drift(seq, max_frame_lsb=1)
        self.assertFalse(res.ok)
        self.assertEqual(res.first_drift_frame, 1)

        empty_res = rld.check_feedback_drift([])
        self.assertFalse(empty_res.ok)

    def test_cli_stage1_stage2_stage3_success_and_error_paths(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)

            # Stage 1 pass
            p_ref = tmp_dir / "ref.json"
            p_cand = tmp_dir / "cand.json"
            plan = _sample_plan()
            p_ref.write_text(json.dumps(plan), encoding="utf-8")
            p_cand.write_text(json.dumps(plan), encoding="utf-8")
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = rld.main(["stage1", str(p_ref), str(p_cand)])
            self.assertEqual(rc, 0)
            self.assertTrue(json.loads(buf.getvalue())["ok"])

            # Stage 1 invalid JSON -> structured error JSON & non-zero rc
            p_bad = tmp_dir / "bad.json"
            p_bad.write_text("{not valid json", encoding="utf-8")
            buf_err = io.StringIO()
            with contextlib.redirect_stdout(buf_err):
                rc_err = rld.main(["stage1", str(p_ref), str(p_bad)])
            self.assertNotEqual(rc_err, 0)
            err_payload = json.loads(buf_err.getvalue())
            self.assertFalse(err_payload["ok"])
            self.assertEqual(err_payload["error_type"], "JSONDecodeError")

            # Stage 2 pass with full 3d_emote CLI flags
            w, h = 4, 4
            raw = _solid_rgba(w, h, (60, 70, 80, 255))
            r_bin = tmp_dir / "ref.rgba"
            c_bin = tmp_dir / "cand.rgba"
            r_bin.write_bytes(raw)
            c_bin.write_bytes(raw)
            buf2 = io.StringIO()
            with contextlib.redirect_stdout(buf2):
                rc2 = rld.main([
                    "stage2",
                    str(r_bin),
                    str(c_bin),
                    "--width", "4",
                    "--height", "4",
                    "--mode", "3d_emote",
                    "--interior-max-lsb", "1",
                    "--edge-max-lsb", "24",
                    "--max-edge-mismatch-ratio", "0.05",
                    "--edge-gradient-threshold", "20",
                ])
            self.assertEqual(rc2, 0)
            self.assertTrue(json.loads(buf2.getvalue())["ok"])

            # Stage 2 invalid dimensions -> structured error JSON & non-zero rc
            buf2_err = io.StringIO()
            with contextlib.redirect_stdout(buf2_err):
                rc2_err = rld.main(["stage2", str(r_bin), str(c_bin), "--width", "0", "--height", "4"])
            self.assertNotEqual(rc2_err, 0)
            self.assertFalse(json.loads(buf2_err.getvalue())["ok"])

            # Stage 3 pass & fail with --max-max-delta
            s_path = tmp_dir / "series.json"
            s_path.write_text(
                json.dumps([
                    {"ok": True, "max_abs_diff": 0, "mean_abs_diff": 0.0},
                    {"ok": True, "max_abs_diff": 1, "mean_abs_diff": 0.02},
                ]),
                encoding="utf-8",
            )
            buf3_ok = io.StringIO()
            with contextlib.redirect_stdout(buf3_ok):
                rc3_ok = rld.main(["stage3", str(s_path), "--max-max-delta", "1"])
            self.assertEqual(rc3_ok, 0)
            self.assertTrue(json.loads(buf3_ok.getvalue())["ok"])

            buf3_fail = io.StringIO()
            with contextlib.redirect_stdout(buf3_fail):
                rc3_fail = rld.main(["stage3", str(s_path), "--max-max-delta", "0"])
            self.assertEqual(rc3_fail, 1)
            self.assertFalse(json.loads(buf3_fail.getvalue())["ok"])


if __name__ == "__main__":
    unittest.main()
