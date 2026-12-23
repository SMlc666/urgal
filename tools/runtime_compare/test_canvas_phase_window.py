import os
import unittest
from copy import deepcopy
from pathlib import Path

from canvas_phase_window import compare_closed_canvas_phases, phase_action_tracks
from compare import _json

SCOPE = "generated_two_tracks"
RULES = {"near": ("base", "a", "b"), "far": ("base", "a", "b")}


def window(frames):
    seq = [[i, time, frames[i + 1][0] - time if i + 1 < len(frames) else None, list(phases)]
           for i, (time, *phases) in enumerate(frames)]
    return {"status": "observed", "boundary": "cpu_canvas_submit", "scope": SCOPE,
            "settled_us": frames[-1][0] + 10, "channels": list(RULES), "samples": seq}


class CanvasPhases(unittest.TestCase):
    def setUp(self):
        self.frames = [(-10, "base", "base"), (100, "a", "base"), (150, "a", "a"),
                       (210, "b", "a"), (255, "b", "b"), (310, "base", "base")]
        self.left = window(self.frames)

    def run_window(self, other, **options):
        return compare_closed_canvas_phases(self.left, other, scope=SCOPE,
                                            channels=RULES, max_gap_us=800, **options)

    def test_order_ignores_repeated_submissions_and_interleaving(self):
        other = window([(-1, "base", "base"), (15, "base", "a"), (22, "a", "a"),
                        (23, "a", "a"), (26, "a", "b"), (70, "b", "b"), (80, "b", "base"),
                        (300, "base", "base")])
        report = self.run_window(other)
        self.assertEqual((report["status"], report["timing"]), ("pass", "not_run"))

    def test_shared_action_tracks_do_not_compare_interleaving_or_partial_capture(self):
        same = window([(-1, "base", "base"), (15, "base", "a"), (22, "a", "a"), (26, "a", "b"),
                       (70, "b", "b"), (80, "b", "base"), (300, "base", "base")])
        binding = dict(boundary="cpu_canvas_submit", scope=SCOPE, channels=RULES, max_gap_us=800)
        expected = ({"near": "base.a.b.base", "far": "base.a.b.base"}, None)
        self.assertEqual(phase_action_tracks(self.left, **binding), expected)
        self.assertEqual(phase_action_tracks(same, **binding), expected)
        same["samples"].pop(2)
        self.assertEqual(phase_action_tracks(same, **binding), (None, "invalid"))

    def logical(self, capture, ordinals, far="phase_a"):
        origins = {"near": "fresh", "far": far}
        payload = {"basis": "owned_fixed_step", "through": 7, "origins": origins, "ordinals": ordinals}
        binding = {"boundary": "cpu_canvas_submit", "scope": SCOPE, "channels": RULES, "max_gap_us": 800}
        rules = {**binding, "logical_delivery": {"basis": payload["basis"], "through": payload["through"],
                 "origins": {"near": "fresh", "far": {
                     "phase_a": (("base", "a", "b", "base"), (0, 2, 4, 6)),
                     "phase_b": (("base", "a", "b", "base"), (0, 3, 5, 7)),
                 }}}}
        return {**capture, "logical_delivery": payload}, rules

    def test_logical_delivery_ignores_wall_time_and_normalizes_known_origin(self):
        packet, binding = self.logical(self.left, [0, 1, 2, 3, 4, 6])
        expected = {"near": "base.a.b.base", "far": "base.a.b.base", "delivery_basis": "owned_fixed_step",
                    "near_deliveries": "d0.1.3.6", "far_deliveries": "d0.0.0.0"}
        self.assertEqual(phase_action_tracks(packet, **binding), (expected, None))
        shifted = window([(time + 20 if i else time, *names) for i, (time, *names) in enumerate(self.frames)])
        packet, _ = self.logical(shifted, [0, 1, 2, 3, 4, 6])
        self.assertEqual(phase_action_tracks(packet, **binding), (expected, None))
        normalized, _ = self.logical(self.left, [0, 1, 3, 4, 5, 7], far="phase_b")
        values, _ = phase_action_tracks(normalized, **binding)
        self.assertEqual(values["far_deliveries"], expected["far_deliveries"])
        delayed, _ = self.logical(self.left, [0, 1, 3, 4, 5, 7])
        values, _ = phase_action_tracks(delayed, **binding)
        self.assertEqual(values["far_deliveries"], "d0.1.1.1")

    def test_unverified_delivery_leaves_the_order_and_other_track(self):
        packet, binding = self.logical(self.left, [0, 1, 2, 3, 4, 6], far="other_phase")
        values, why = phase_action_tracks(packet, **binding)
        self.assertEqual((why, values["near"], values["far"], values["near_deliveries"], values["far_deliveries"]),
                         (None, "base.a.b.base", "base.a.b.base", "d0.1.3.6", "unverified"))
        packet.pop("logical_delivery")
        values, why = phase_action_tracks(packet, **binding)
        self.assertEqual((why, values["near_deliveries"], values["far_deliveries"]),
                         (None, "unverified", "unverified"))
        packet, _ = self.logical(deepcopy(self.left), [0, 1, 2, 3, 4, 6])
        packet["samples"][2][3][1] = "b"  # Not the authored sequence; do not align the clock.
        values, why = phase_action_tracks(packet, **binding)
        self.assertEqual((why, values["far"], values["far_deliveries"]),
                         (None, "base.b.a.b.base", "unverified"))

    def test_logical_delivery_rejects_implicit_axis_and_incomplete_or_forged_receipts(self):
        packet, binding = self.logical(self.left, [0, 1, 2, 3, 4, 6])
        legacy = {k: v for k, v in binding.items() if k != "logical_delivery"}
        self.assertEqual(phase_action_tracks(packet, **legacy), (None, "invalid"))
        incomplete = {"status": "incomplete", "scope": SCOPE, "boundary": binding["boundary"],
                      "reason": "capture_gap"}
        self.assertEqual(phase_action_tracks(incomplete, **binding), (None, "capture_gap"))
        for tag, bad in (("ordinals", [0, 1, 0, 3, 4, 6]), ("ordinals", [1, 2, 3, 4, 5, 6]),
                         ("ordinals", [0, 1, 2, 3, 4, 8]), ("ordinals", [0, True, 2, 3, 4, 6]),
                         ("ordinals", [0, 1, 2]), ("through", True), ("through", 8),
                         ("basis", "wall_time"), ("origins", {"unknown": "fresh"})):
            with self.subTest(tag=tag, value=bad):
                altered = {**packet, "logical_delivery": {**packet["logical_delivery"], tag: bad}}
                self.assertEqual(phase_action_tracks(altered, **binding), (None, "invalid"))
        stale = {**packet, "samples": packet["samples"][1:]}
        self.assertEqual(phase_action_tracks(stale, **binding), (None, "invalid"))

    def test_missing_phase_in_one_track_despite_same_endpoints(self):
        for i, label in ((1, "near"), (2, "far")):
            with self.subTest(label=label):
                rows = [tuple("base" if n == i else v for n, v in enumerate(row)) for row in self.frames]
                report = self.run_window(window(rows))
                self.assertEqual(report["status"], "diff")
                self.assertEqual({k: v["status"] for k, v in report["channels"].items()},
                                 {k: "diff" if k == label else "pass" for k in RULES})
                self.assertEqual(report["channels"][label]["first"]["kind"], "missing_event")

    def test_realigned_episode_timing_is_explicit_and_not_just_first_change(self):
        delayed = deepcopy(self.frames)
        delayed[3] = (240, *delayed[3][1:])
        other = window(delayed)
        self.assertEqual(self.run_window(other)["status"], "pass")
        self.assertEqual(self.run_window(other, max_delta_us=30)["status"], "pass")
        result = self.run_window(other, max_delta_us=29)
        self.assertEqual((result["status"], result["timing"]), ("diff", "compared"))
        self.assertEqual(result["channels"]["near"]["first"],
                         {"kind": "late_event", "event": "visual.phase", "side": "right", "step": 2})
        self.assertEqual(result["channels"]["far"]["status"], "pass")

    def test_reordered_pixels_are_not_a_match(self):
        rows = deepcopy(self.frames)
        rows[1], rows[3] = (100, "b", "base"), (210, "a", "a")
        report = self.run_window(window(rows))
        self.assertEqual(report["channels"]["near"]["first"]["kind"], "wrong_payload")

    def test_never_scores_a_missing_scope_gap_or_partial_window(self):
        cases = {
            "without_end": lambda w: w.pop("settled_us"),
            "foreign_scope": lambda w: w.update(scope="another_scene"),
            "wrong_boundary": lambda w: w.update(boundary="presented_window"),
            "dropped_baseline": lambda w: w["samples"].pop(0),
            "dropped_mid": lambda w: w["samples"].pop(2),
            "dropped_end": lambda w: w["samples"].pop(),
            "bare_end": lambda w: w["samples"].pop(0) and w.update(samples=w["samples"][-1:]),
            "phase_gap": lambda w: w["samples"][2].pop(),
            "phase_domain": lambda w: w["samples"][2][3].append("base"),
            "swapped_channels": lambda w: w["channels"].reverse(),
            "extra_media": lambda w: w.update(audio={}),
            "legacy_mixed": lambda w: w.update(mixed_us=2),
            "incomplete": lambda w: w.update(status="incomplete"),
            "invalid_phase": lambda w: w["samples"][2][3].__setitem__(0, "foreign"),
            "out_of_order": lambda w: w["samples"][2].__setitem__(1, 50),
            "unknown_contiguity": lambda w: w["samples"][2].__setitem__(2, None),
            "large_gap": lambda w: w["samples"][2].__setitem__(2, 1000),
            "unbound_end_time": lambda w: w.update(settled_us=2000),
            "false_integer": lambda w: w["samples"][1].__setitem__(0, True),
        }
        for tag, fault in cases.items():
            with self.subTest(tag=tag):
                bad = deepcopy(self.left)
                fault(bad)
                self.assertEqual(self.run_window(bad)["first"],
                                 {"kind": "phase_window_unverified", "side": "right"})
        self.assertEqual(self.run_window(self.left, min_window_us=321)["channels"], {})

    def test_invalid_profile_does_not_reinterpret_a_packet(self):
        report = compare_closed_canvas_phases(self.left, self.left, scope=SCOPE,
                                               channels={"near": ("a", "a")}, max_gap_us=800)
        self.assertEqual(report["first"], {"kind": "phase_scope_unverified"})


@unittest.skipUnless(os.environ.get("URGAL_GENERATED_PHASE_REPORT"), "requires the owned Godot motion matrix")
class GeneratedActorPhaseContract(unittest.TestCase):
    def test_real_actor_pixels_cross_the_closed_phase_contract(self):
        # The already-owned motion matrix wrote this private scratch report.
        # No clock result, raw color or original-path payload is consumed here.
        with Path(os.environ["URGAL_GENERATED_PHASE_REPORT"]).open("rb") as report:
            raw = report.read(16385)
        self.assertLessEqual(len(raw), 16384)
        windows = _json(raw)
        self.assertIs(type(windows), dict)
        self.assertEqual(set(windows), {"reference", "normal", "eye", "feather", "gap"})
        options = dict(scope="hy_generated_actor", max_gap_us=1_000_000,
                       channels={"eye": ("open", "half", "shut"), "feather": ("rest", "first", "second")})
        expected = {
            "normal": ("pass", None, None),
            "eye": ("diff", "missing_event", None),
            "feather": ("diff", None, "missing_event"),
        }
        for name, (status, eye, feather) in expected.items():
            with self.subTest(name=name):
                result = compare_closed_canvas_phases(windows["reference"], windows[name], **options)
                self.assertEqual((result["status"], result["timing"]), (status, "not_run"))
                first = tuple((result["channels"][which]["first"] or {}).get("kind")
                              for which in ("eye", "feather"))
                self.assertEqual(first, (eye, feather))
        self.assertEqual(windows["gap"].get("reason"), "producer_sequence_gap")
        gap = compare_closed_canvas_phases(windows["reference"], windows["gap"], **options)
        self.assertEqual((gap["status"], gap["first"], gap["channels"]), (
            "not_run", {"kind": "phase_window_unverified", "side": "right"}, {}))
