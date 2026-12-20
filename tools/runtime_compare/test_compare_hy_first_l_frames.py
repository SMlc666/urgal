"""Generated scalar trace fixtures. No stock runtime or authored media."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import compare_hy_first_l_frames as compare


def build(source="original", *, shift=0, delayed=0, flat=False, natural=False, followup=225,
          missing_note=None, score=None):
    header = {**compare.HEADER, "source": source}
    dy = {} if flat or natural else {v + delayed: y for v, y in ((50, 13), (75, 7), (100, 3))}
    rows = [dict(kind="frame", seq=i, t_us=shift + t*1000, note_dy=dy.get(t, 0))
            for i, t in enumerate(range(0, followup + 1, 25))]
    for row in rows:
        if row["t_us"] == shift + (missing_note if missing_note is not None else -1)*1000:
            del row["note_dy"]

    def anchor(name, t, **fields):
        return dict(kind="anchor", name=name, t_us=shift + t*1000, action_id="first_l", **fields)

    if not natural:
        rows.append(anchor("input_received", 30))
    rows += [anchor("judgment", 40, score_delta=(0 if natural else 35) if score is None else score),
             anchor("window_end", followup + 1)]
    return header, sorted(rows, key=lambda r: r["t_us"])


def trace(*args, **kwargs):
    return compare.validate(*build(*args, **kwargs))


class FrameComparatorTests(unittest.TestCase):
    def test_natural_and_flat_controls_are_not_equated(self):
        result = compare.analyze(trace(natural=True, followup=100))
        self.assertEqual(result["native_outcome"], "natural_miss")
        self.assertEqual(result["score_delta"], 0)
        self.assertIsNone(result["input_to_judgment_us"])
        self.assertEqual(result["issues"], ["flat_followup_short"])
        pair = compare.compare(trace(natural=True, followup=100),
                               trace("godot", natural=True, followup=100))
        self.assertEqual(pair["relation"], "natural_judgment_agrees_visual_unverified")

        bounce, flat = trace(shift=1_000_000), trace("godot", shift=876_000_000, flat=True)
        result = compare.compare(bounce, flat)
        self.assertEqual(result["relation"], "observed_difference")
        self.assertEqual(result["original"]["score_delta"], result["godot"]["score_delta"])
        self.assertEqual(result["original"]["motion"], "observed_excursion_return")
        self.assertEqual(result["godot"]["motion"], "observed_flat")
        self.assertEqual(result["original"]["peak_note_dy"], 13)  # no port staircase required
        self.assertEqual(result["original"]["input_to_return_us"], 95_000)

    def test_delay_is_not_erased_by_anchor_alignment(self):
        result = compare.compare(trace(shift=1_000), trace("godot", shift=100_000_000, delayed=25))
        self.assertEqual(result["relation"], "observed_timing_difference")
        self.assertEqual(result["godot_minus_original_us"]["input_to_judgment_us"], 0)
        self.assertEqual(result["godot_minus_original_us"]["input_to_first_visual_change_us"], 25_000)
        self.assertEqual(result["godot_minus_original_us"]["judgment_to_first_visual_change_us"], 25_000)
        self.assertEqual(result["godot_minus_original_us"]["input_to_return_us"], 25_000)
        self.assertEqual(result["original"]["observed_displacement_changes"],
                         [(20_000, 13), (45_000, 7), (70_000, 3), (95_000, 0)])

    def test_subsample_timing_jitter_stays_visible_without_regression_claim(self):
        header, rows = build("godot", shift=400_000)
        for row in rows:
            if row["kind"] == "frame" or row.get("name") == "judgment":
                row["t_us"] += 1
        result = compare.compare(trace(), compare.validate(header, rows))
        self.assertEqual(result["relation"], "no_resolved_difference_observed")
        self.assertEqual(result["resolved_timing_differences"], [])
        self.assertEqual(result["godot_minus_original_us"]["input_to_first_visual_change_us"], 1)
        self.assertEqual(result["godot_minus_original_us"]["input_to_judgment_us"], 1)

    def test_missing_sample_key_anchor_or_tail_does_not_count_flat(self):
        for values, issue in (({"missing_note": 75, "flat": True}, "note_sample_unobserved"),
                              ({"followup": 200, "flat": True}, "flat_followup_short"),
                              ({"score": 35, "natural": True}, "input_anchor_missing")):
            row = compare.analyze(trace(**values))
            self.assertEqual(row["motion"], "inconclusive")
            self.assertIn(issue, row["issues"])

    def test_late_unknown_after_verified_recovery_does_not_erase_positive_prefix(self):
        result = compare.analyze(trace(missing_note=225))
        self.assertEqual(result["motion"], "observed_excursion_return")
        self.assertEqual(result["issues"], ["note_sample_unobserved_after_recovery"])
        self.assertEqual(result["qualified_through_judgment_us"], 160_000)
        for args in ({"missing_note": 150}, {"missing_note": 225, "flat": True}):
            result = compare.analyze(trace(**args))
            self.assertEqual(result["motion"], "inconclusive")
            self.assertEqual(result["issues"], ["note_sample_unobserved"])

    def test_matched_return_does_not_qualify_a_missing_tail(self):
        result = compare.compare(trace(missing_note=175), trace("godot"))
        self.assertEqual(result["original"]["motion"], "observed_excursion_return")
        self.assertEqual(result["original"]["qualified_through_judgment_us"], 110_000)
        self.assertEqual(result["godot"]["qualified_through_judgment_us"], 185_000)
        self.assertEqual(result["relation"], "inconclusive")
        self.assertIn("visual_tail_unobserved", result["visual_limits"])

    def test_two_scored_flat_traces_do_not_prove_a_bounce(self):
        result = compare.compare(trace(flat=True), trace("godot", flat=True))
        self.assertEqual(result["original"]["score_delta"], 35)
        self.assertEqual(result["godot"]["score_delta"], 35)
        self.assertEqual(result["original"]["motion"], "observed_flat")
        self.assertEqual(result["godot"]["motion"], "observed_flat")
        self.assertEqual(result["relation"], "inconclusive")
        self.assertIn("scored_bounce_unverified", result["visual_limits"])

    def test_identical_trajectory_sampled_on_different_cadences_is_not_a_defect(self):
        def sampled(source, frames, short):
            header, rows = build(source)
            spans = ((41, 56, 16),) if short else (
                (41, 56, 16), (56, 70, 12), (70, 84, 8), (84, 100, 4))
            rows = [r for r in rows if r["kind"] != "frame"]
            rows.extend(dict(kind="frame", seq=i, t_us=t*1000,
                             note_dy=next((y for a, b, y in spans if a <= t < b), 0))
                        for i, t in enumerate(frames))
            return compare.validate(header, sorted(rows, key=lambda r: r["t_us"]))

        for short in (False, True):
            with self.subTest(short=short):
                result = compare.compare(sampled("original", range(0, 226, 25), short),
                                         sampled("godot", range(0, 226, 20), short))
                self.assertEqual(result["relation"], "inconclusive")
                self.assertEqual(result["differences"], [])
                self.assertIn("displacement_sampling_unaligned", result["visual_limits"])

    def test_aligned_mismatch_is_a_resolved_visual_difference(self):
        header, rows = build("godot")
        next(r for r in rows if r.get("seq") == 2)["note_dy"] = -13
        result = compare.compare(trace(), compare.validate(header, rows))
        self.assertEqual(result["relation"], "observed_difference")
        self.assertIn("aligned_note_displacement", result["differences"])

    def test_explicit_gap_skipped_sequence_physical_time_gap_each_refuse(self):
        header, records = build(flat=True)
        for mode, issue in (("explicit", "producer_reported_gap"), ("sequence", "frame_sequence_gap"),
                            ("physical", "temporal_coverage_missing")):
            if mode == "explicit":
                case = [*records[:2], {"kind": "gap", "t_us": 25_000}, *records[2:]]
            elif mode == "sequence":
                case = [r for r in records if r.get("seq") != 3]
            else:
                case = [dict(r, seq=r["seq"]-2) if r.get("seq", 0) > 5 else r for r in records
                        if r.get("seq") not in (4, 5)]
            summary = compare.analyze(compare.validate(header, case))
            self.assertEqual(summary["motion"], "inconclusive")
            self.assertIn(issue, summary["issues"])

    def test_unmatched_return_or_displacement_before_judgment_are_not_a_bounce(self):
        header, rows = build(followup=125)
        self.assertEqual(compare.analyze(compare.validate(header, rows))["issues"], ["return_unverified"])
        header, rows = build()
        for row in rows:
            if row.get("name") == "judgment":
                row["t_us"] = 55_000
        rows.sort(key=lambda r: r["t_us"])
        result = compare.analyze(compare.validate(header, rows))
        self.assertEqual(result["issues"], ["visual_precedes_judgment"])
        self.assertEqual(result["judgment_to_first_visual_change_us"], -5000)

    def test_fixed_schema_wrong_surface_and_stale_frames_refuse(self):
        header, rows = build()
        with self.assertRaisesRegex(compare.TraceError, "trace_header"):
            compare.validate(dict(header, surface="after_ready"), rows)
        case = [dict(row, t_us=0) if row.get("seq") == 1 else row for row in rows]
        with self.assertRaisesRegex(compare.TraceError, "frame_order"):
            compare.validate(header, case)
        with self.assertRaisesRegex(compare.TraceError, "comparison_sources"):
            compare.compare(trace(), trace())

    def test_cli_packet_jsonl_and_fixed_error(self):
        a, ar = build(shift=40_000_000)
        b, br = build("godot", flat=True)
        import compare_hy_first_l_frames as module
        with tempfile.TemporaryDirectory() as directory:
            x, y = (Path(directory)/name for name in ("first", "second"))
            x.write_text("\n".join(json.dumps(r) for r in [a, *ar]), encoding="utf-8")
            y.write_text(compare.PREFIX + json.dumps(dict(b, records=br)), encoding="utf-8")
            def invoke():
                return subprocess.run([sys.executable, "-B", module.__file__, x, y],
                                      capture_output=True, text=True, check=False)
            good = invoke()
            self.assertEqual(good.returncode, 1)
            self.assertEqual(json.loads(good.stdout)["relation"], "observed_difference")
            y.write_text('{"records":[],"records":[]}', encoding="utf-8")
            bad = invoke()
            self.assertEqual(bad.returncode, 2)
            self.assertEqual(json.loads(bad.stdout), {"relation": "inconclusive", "error": "duplicate_field"})


if __name__ == "__main__":
    unittest.main()
