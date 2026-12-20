import unittest

from native.hy_rhythm_receipt import Motion, Row, Tier
from native.hy_sr_rhythm import RhythmUnavailable, decode_message


class NativeRhythmWire(unittest.TestCase):
    def decode(self, *, mode="keyboard", data=None, **fields):
        body = dict(trigger="buffered_edge", tier=3, score_before=0,
                    score_after=35, motion="unresolved")
        return decode_message({"type": "send", "payload": {
            "schema": 1, "event": "hy.rhythm.judgment", "fields": body | fields}},
            data, mode=mode, target=Row(0, 0, 1234, 3))

    def test_first_great_good_bad_and_natural_miss(self):
        for tier, delta in ((Tier.BAD, 0), (Tier.GOOD, 8), (Tier.GREAT, 35)):
            with self.subTest(tier=tier):
                outcome = self.decode(tier=int(tier), score_after=delta)
                self.assertEqual((outcome.tier, outcome.score_delta, outcome.motion),
                                 (tier, delta, Motion.UNRESOLVED))
        self.assertEqual(self.decode(mode="natural", trigger="timeout", tier=0,
                                     score_after=0).tier, Tier.MISS)

    def test_no_wire_claims_for_motion_or_private_row_fields(self):
        for extra in (dict(motion="flat"), dict(motion="bounce"), dict(id=42),
                      dict(ptr=13), dict(tag="FAKE"), dict(data=b"x")):
            with self.subTest(extra=extra), self.assertRaises(RhythmUnavailable):
                self.decode(**extra)

    def test_mode_tier_and_score_fail_closed(self):
        for extra in (dict(tier=True), dict(tier=-1), dict(score_before=1),
                      dict(score_after=0), dict(score_after=36), dict(mode="natural"),
                      dict(trigger="immediate_edge"), dict(trigger="timeout")):
            with self.subTest(extra=extra), self.assertRaises(RhythmUnavailable):
                self.decode(**extra)

    def test_diagnostics_do_not_echo_error_or_message(self):
        for message in ({"type": "error", "description": "private"},
                        {"type": "send", "payload": "private"}):
            with self.assertRaisesRegex(RhythmUnavailable, "^rhythm_message_unavailable$"):
                decode_message(message, None, mode="natural", target=Row(0, 0, 1, 0))


if __name__ == "__main__":
    unittest.main()
