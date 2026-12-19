import io
import json
import unittest

from check_hy_rhythm_port_trajectory import check

_PROFILE = {"rows": [{"clock": 869395, "lane": 6}]}


def _paint(ticks, offsets):
    return [{"tick": t, "submit": n, "dy": y}
            for n, (t, y) in enumerate(zip(ticks, offsets), 1)]


def _receipt(samples, end="return_observed", **overrides):
    initial = samples[0]["dy"] if samples and samples[0]["tick"] == 0 else -1
    motion = {16: "bounced", 0: "stationary_first_draw"}.get(initial, "unresolved")
    body = dict(trigger="key", tier=3, score_before=0, score_after=35, bounce_armed=True,
                motion=motion, first_draw_dy=initial, submit_delta=1,
                paint_evidence=dict(schema=1, profile="hy-sr01-first-l-v1",
                                    end=end, samples=samples))
    body.update(overrides)
    return io.BytesIO(b"HY_RHYTHM_PORT_KEY=" + json.dumps(body).encode() + b"\n")


class KeyedPortPaintTests(unittest.TestCase):
    def test_full_bounce_and_scorer_only_mutant_produce_distinct_results(self):
        bounce = _paint(range(5), (16, 12, 8, 4, 0))
        flat = _paint(range(5), (0, 0, 0, 0, 0))
        for samples, expected, outcome in (
            (bounce, False, "pass"), (flat, False, "diff"),
            (flat, True, "pass"), (bounce, True, "diff"),
        ):
            with self.subTest(expected_flat=expected, outcome=outcome):
                r = check(_receipt(samples), _PROFILE, expect_flat=expected)
                self.assertEqual(r["status"], outcome)
                self.assertEqual(r["native"], "unresolved")

    def test_first_shift_not_a_trajectory(self):
        r = check(_receipt(_paint((0,), (16,)), end="deadline"), _PROFILE)
        self.assertEqual((r["status"], r["trajectory"]), ("not_run", "first_shift_only"))

    def test_coalesced_return_does_not_prove_all_frames(self):
        r = check(_receipt(_paint((0, 2, 4), (16, 8, 0))), _PROFILE)
        self.assertEqual((r["status"], r["trajectory"], r["qualified_ticks"]),
                         ("not_run", "return_observed", (0, 2, 4)))

    def test_partial_flat_is_not_the_flat_negative_control(self):
        r = check(_receipt(_paint((0, 2, 4), (0, 0, 0))), _PROFILE, expect_flat=True)
        self.assertEqual((r["status"], r["trajectory"]), ("not_run", "unresolved"))

    def test_missing_or_out_of_order_render_submit_is_unavailable(self):
        base = _paint(range(5), (16, 12, 8, 4, 0))
        for samples in (base[:2] + [dict(base[2], submit=2)] + base[3:],
                        base[:2] + [dict(base[2], dy=None)] + base[3:],
                        base[:2] + [dict(base[2], dy=12)] + base[3:]):
            with self.subTest(samples=samples):
                self.assertEqual(check(_receipt(samples), _PROFILE)["status"], "not_run")

    def test_wrong_trigger_or_score_is_not_a_keyed_award(self):
        valid = _paint(range(5), (16, 12, 8, 4, 0))
        for overrides in ({"trigger": "timeout"}, {"score_after": 0}, {"score_after": 8}):
            self.assertEqual(check(_receipt(valid, **overrides), _PROFILE)["status"], "not_run")

    def test_first_draw_receipt_has_to_agree_with_pixels(self):
        valid = _paint(range(5), (16, 12, 8, 4, 0))
        cases = ({"motion": "stationary_first_draw"}, {"submit_delta": 2},
                 {"first_draw_dy": 0, "motion": "stationary_first_draw"})
        for overrides in cases:
            self.assertEqual(check(_receipt(valid, **overrides), _PROFILE)["status"], "not_run")
        delayed = [{**record, "submit": record["submit"] + 1} for record in valid]
        self.assertEqual(check(_receipt(delayed), _PROFILE)["status"], "not_run")

    def test_session_change_or_duplicate_disagreement_invalidates_complete_looking_frames(self):
        valid = _paint(range(5), (16, 12, 8, 4, 0))
        for end in ("session_changed", "ambiguous_same_tick"):
            r = check(_receipt(valid, end=end), _PROFILE)
            self.assertEqual((r["status"], r["native"]), ("not_run", "unresolved"))
