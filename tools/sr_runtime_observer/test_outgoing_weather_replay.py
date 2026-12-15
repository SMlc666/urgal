import dataclasses
import unittest

from outgoing_weather_replay import ANCHORS, NS, SAMPLES, Plane, Sample, Take, Terminal, q7_rgb, replay

R = dataclasses.replace
ORIGIN = NS
KEY = "a01-uniform"


def compose(take, tick, outgoing, incoming):
    a = take.anchor
    rule = bytes(a.roi[2] * a.roi[3]) if a.kernel == 14 else None
    return q7_rgb(a, tick, outgoing, incoming, rule=rule)


def observation(role, *, key=KEY, frozen_output=False, unchanged=False, contamination=False):
    anchor = ANCHORS[key]
    difference = 0 if unchanged else 111
    n = anchor.roi[2] * anchor.roi[3]
    frozen = bytes([64, 64, 64]) * n
    distinct = 48
    rows = []
    for tick in SAMPLES:
        stamp = ORIGIN + tick * NS // 30
        # Move the feature to different neighboring pixels each tick; other
        # pixels and both stage endpoints deliberately remain the same.
        prefix = tick * 3
        fresh = frozen[:prefix] + bytes([64 + difference, 64, 64]) * distinct + frozen[prefix + distinct * 3:]
        incoming = bytes([192, 192, 192]) * n
        operator = bytes(n) if anchor.kernel == 14 else None
        shown = q7_rgb(anchor, tick, frozen if frozen_output else fresh, incoming, rule=operator)
        if contamination:
            shown = shown[:-3] + bytes([255, 1, 2])  # irrelevant where the models agree
        rows.append(Sample(tick, Plane(tick, stamp, fresh), Plane(tick, stamp, incoming), Plane(tick, stamp, shown)))
    own = "1" if role in ("original", "port-before") else "2"
    return Take(role, own * 40, own * 32, own * 64, anchor, "normal-no-skip-no-script-rain", (640, 480),
                anchor.wait_pc, None if anchor.wait_pc is None else ORIGIN - 10_000_000,
                "logical-fixed-step-v1", ORIGIN, 0, Plane(0, ORIGIN, frozen), tuple(rows),
                Terminal(anchor.terminal, ORIGIN + anchor.terminal * NS // 30, anchor.new_stage, False, True))


def run(left, right, *, key=KEY, scope="synthetic"):
    # Fixtures are built here, not deserialized from untrusted role claims.
    return replay(key, scope, left, right, verify_take=lambda s, t: s == scope and t in (left, right),
                  compositor=compose)


class WeatherReplayTest(unittest.TestCase):
    def test_positive_each_anchor(self):
        for key in ANCHORS:
            with self.subTest(key=key):
                a, b = (observation(r, key=key) for r in ("original", "port"))
                self.assertEqual(run(a, b, key=key)["status"], "SAMPLED_LIVE_IN_BOTH")

    def test_frozen_output_despite_matching_endpoints(self):
        original = observation("original")
        port = observation("port", frozen_output=True)
        self.assertEqual(original.frozen, port.frozen)
        self.assertEqual(original.terminal, port.terminal)
        self.assertEqual((run(original, port)["status"], run(original, port)["comparison"]),
                         ("SAMPLED_OUTGOING_FROZEN", "FAIL"))

    def test_port_regression_not_native_pair(self):
        old = observation("port-before", frozen_output=True)
        new = observation("port-after")
        out = run(old, new, scope="port-regression")
        self.assertEqual((out["status"], out["matrix"], out["coverage_credit"]),
                         ("PORT_REGRESSION_REPAIRED", "NOT_RUN", "NONE"))
        self.assertEqual(run(old, new)["reason"], "unverified_route_or_role")

    def test_pair_requires_verified_clock_and_bank_admission(self):
        a, b = (observation(r) for r in ("original", "port"))
        self.assertEqual(replay(KEY, "paired-replay", a, b)["reason"], "missing_verified_bank_replay")
        self.assertEqual(run(a, b, scope="paired-replay")["reason"], "unverified_release_or_clock")
        a, b = (R(t, clock="calibrated-monotonic-v1") for t in (a, b))
        out = replay(KEY, "paired-replay", a, b, verify_take=lambda _, t: t is a, compositor=compose)
        self.assertEqual(out["reason"], "unverified_bank_replay")

    def test_unchanged_candidate_bank_is_not_a_negative_or_positive(self):
        for a, b in ((observation("original"), observation("port", unchanged=True)),
                     (observation("original", frozen_output=True), observation("port"))):
            self.assertEqual(run(a, b)["status"], "NOT_RUN")

    def test_only_pixels_where_predictions_differ_vote(self):
        self.assertEqual(run(observation("original"), observation("port", contamination=True))["status"],
                         "SAMPLED_LIVE_IN_BOTH")

    def test_partial_motion_and_unknown_pixels_do_not_vote(self):
        a, b = (observation(r) for r in ("original", "port"))
        frozen = observation("port", frozen_output=True)
        s = b.interior[0]
        bad = bytes([0, 0, 255]) * 16 + s.visible.rgb[48:]
        for new_first in (frozen.interior[0], R(s, visible=R(s.visible, rgb=bad))):
            take = R(b, interior=(new_first, *b.interior[1:]))
            self.assertEqual(run(a, take)["reason"], "insufficient_distinguishing_interior")

    def test_missing_banks_short_roi_wrong_phase_clock_stage_and_terminal(self):
        a, b = (observation(r) for r in ("original", "port"))
        s = b.interior[0]
        clones = (
            (R(b, interior=()), "missing_required_interior"),
            (R(b, client_size=(1280, 960)), "unverified_route_or_role"),
            (R(b, anchor=R(b.anchor, old_stage=24)), "unverified_route_or_role"),
            (R(b, display="simple"), "unverified_route_or_role"),
            (R(b, input_wait_pc=999), "unverified_route_or_role"),
            (R(b, observed_release_ns=None), "unverified_release_or_clock"),
            (R(b, terminal=R(b.terminal, target_presented=False)), "unverified_terminal"),
            (R(b, terminal=R(b.terminal, old_bank_present=True)), "unverified_terminal"),
            (R(b, terminal=R(b.terminal, tick=16)), "unverified_terminal"),
            (R(b, interior=(R(s, incoming=None), *b.interior[1:])), "missing_bank_or_roi"),
            (R(b, interior=(R(s, incoming=R(s.incoming, tick=3)), *b.interior[1:])), "missing_bank_or_roi"),
            (R(b, interior=(R(s, incoming=R(s.incoming, rgb=b"bad")), *b.interior[1:])), "missing_bank_or_roi"),
            (R(b, interior=(R(s, incoming=R(s.incoming, stamp_ns=s.incoming.stamp_ns + NS // 30)),
                            *b.interior[1:])), "unaligned_plane"),
            (R(b, interior=(R(s, incoming=R(s.incoming, stamp_ns=s.incoming.stamp_ns + 11_000_000)),
                            *b.interior[1:])), "unaligned_plane_join"),
        )
        for take, why in clones:
            with self.subTest(why=why, sample=take.interior[:1] != b.interior[:1]):
                self.assertEqual(run(a, take)["reason"], why)

    def test_no_build_run_or_event_alias(self):
        a, b = (observation(r) for r in ("original", "port"))
        for field in ("build", "run_id", "event_id"):
            self.assertEqual(run(a, R(b, **{field: getattr(a, field)}))["reason"], "non_independent_takes")

    def test_output_does_not_include_verifier_error(self):
        a, b = (observation(r) for r in ("original", "port"))

        def bad(*_):
            raise OSError("/private/capture.raw")

        self.assertEqual(replay(KEY, "synthetic", a, b, verify_take=bad, compositor=compose),
                         {"status": "NOT_RUN", "comparison": "NOT_RUN", "matrix": "NOT_RUN", "coverage_credit": "NONE",
                          "reason": "invalid_private_replay"})


if __name__ == "__main__":
    unittest.main()
