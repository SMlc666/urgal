import unittest
from dataclasses import replace

from native.hy_rhythm_receipt import (
    Judgment, Motion, Paint, Result, Row, Score, Tier, Trigger, reduce_note,
)


class ReceiptTests(unittest.TestCase):
    def setUp(self):
        self.row = Row(chart=12, index=25, clock=111500, lane=4)
        self.judgment = Judgment(self.row, 10, 13, Trigger.BUFFERED_EDGE, Tier.GREAT)
        self.score = Score(self.row, 10, 12, Tier.GREAT, 0, 35)

    def paint(self, *ys):
        return tuple(Paint(self.row, 14 + tick, tick, 70, y) for tick, y in enumerate(ys))

    def test_timeout_miss_does_not_need_invented_key(self):
        judgment = replace(self.judgment, trigger=Trigger.TIMEOUT, tier=Tier.MISS)
        score = replace(self.score, tier=Tier.MISS, after=0)
        self.assertEqual(reduce_note(judgment, score, self.paint(70, 70, 70, 70, None)),
                         Result(Tier.MISS, 0, Motion.FLAT_OR_ABSENT))

    def test_keyed_bad_can_bounce_with_zero_score(self):
        judgment = replace(self.judgment, trigger=Trigger.IMMEDIATE_EDGE, tier=Tier.BAD)
        score = replace(self.score, tier=Tier.BAD, after=0)
        self.assertEqual(reduce_note(judgment, score, self.paint(86, 82, 78, 74, 70)),
                         Result(Tier.BAD, 0, Motion.BOUNCE))

    def test_good_without_animation_requires_complete_window(self):
        judgment = replace(self.judgment, tier=Tier.GOOD)
        score = replace(self.score, tier=Tier.GOOD, after=8)
        for samples in ((70, 70, 70, 70, 70), (None, None, None, None, None)):
            with self.subTest(samples=samples):
                self.assertEqual(reduce_note(judgment, score, self.paint(*samples)),
                                 Result(Tier.GOOD, 8, Motion.FLAT_OR_ABSENT))

    def test_great_with_animation_uses_compositor_samples(self):
        self.assertEqual(reduce_note(self.judgment, self.score, self.paint(86, 82, 78, 74, 70)),
                         Result(Tier.GREAT, 35, Motion.BOUNCE))

    def test_score_alone_does_not_prove_motion(self):
        for paints in ((), self.paint(70), self.paint(86), self.paint(70, 70, 70, 70),
                       self.paint(70, 70, 70, 70, 70)[::2]):
            with self.subTest(paints=paints):
                self.assertIs(reduce_note(self.judgment, self.score, paints).motion,
                              Motion.UNRESOLVED)

    def test_end_disappearance_cannot_close_an_unobserved_window(self):
        samples = self.paint(70, 70, 70, 70, None)
        variants = ((samples[-1],), (samples[0], samples[-1]), samples[:2] + samples[3:])
        for paints in variants:
            with self.subTest(paints=paints):
                self.assertIs(reduce_note(self.judgment, self.score, paints).motion,
                              Motion.UNRESOLVED)
        self.assertIs(reduce_note(self.judgment, self.score, samples).motion,
                      Motion.FLAT_OR_ABSENT)

    def test_paint_after_recovery_cannot_recover_a_coalesced_tick(self):
        samples = self.paint(70, 70, 70, 70, None, 70)
        self.assertIs(reduce_note(self.judgment, self.score, samples[:4] + samples[5:]).motion,
                      Motion.UNRESOLVED)

    def test_grid_quantization_does_not_make_same_tick_two_frames(self):
        first = self.paint(86)[0]
        self.assertIs(reduce_note(self.judgment, self.score, (first, replace(first, ordinal=20))).motion,
                      Motion.UNRESOLVED)

    def test_one_shift_and_observed_return_is_motion(self):
        samples = self.paint(86, None, None, None, 70)
        self.assertIs(reduce_note(self.judgment, self.score, (samples[0], samples[-1])).motion,
                      Motion.BOUNCE)

    def test_wrong_note_or_stale_paint_is_not_accepted(self):
        paint = self.paint(86)[0]
        for foreign in (replace(paint, row=replace(self.row, index=26)),
                        replace(paint, ordinal=self.score.ordinal),
                        replace(paint, tick=1)):
            with self.subTest(foreign=foreign), self.assertRaises(ValueError):
                reduce_note(self.judgment, self.score, (foreign,))

    def test_score_must_be_real_same_call_and_tier(self):
        for foreign in (replace(self.score, call=11), replace(self.score, ordinal=14),
                        replace(self.score, tier=Tier.GOOD),
                        replace(self.score, after=0), replace(self.score, after=8),
                        replace(self.score, row=replace(self.row, chart=13))):
            with self.subTest(foreign=foreign), self.assertRaises(ValueError):
                reduce_note(self.judgment, foreign, ())

    def test_score_cap_does_not_turn_keyed_judgment_into_miss(self):
        score = replace(self.score, before=999_999_999, after=999_999_999)
        self.assertEqual(reduce_note(self.judgment, score, ()),
                         Result(Tier.GREAT, 0, Motion.UNRESOLVED))

    def test_timeout_cannot_be_bad_and_buffered_edge_cannot_be_miss(self):
        for judgment in (replace(self.judgment, trigger=Trigger.TIMEOUT, tier=Tier.BAD),
                         replace(self.judgment, tier=Tier.MISS)):
            with self.subTest(judgment=judgment), self.assertRaises(ValueError):
                reduce_note(judgment, self.score, ())


if __name__ == "__main__":
    unittest.main()
