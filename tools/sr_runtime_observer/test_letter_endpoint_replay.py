"""Generated independent separating controls for optional letter replay."""
from dataclasses import replace
import unittest

from letter_endpoint_replay import Binding, Click, Frame, MS, References, SIZES, Take, Unobserved, replay


def make(role, delay=0):
    base = 1 if role == "original" else 5
    key = Binding(role, str(base) * 24, str(base + 1) * 24, str(base + 2) * 64)
    body, cell, book = SIZES
    lit = bytes(117 + base + (i % 19) for i in range(body))
    tone = bytes(x // 2 for x in lit)
    no_glyph, no_book = bytes([59 + base]) * cell, bytes([61 + base]) * book
    glyph = no_glyph[:120] + bytes([210 + base]) * 81 + no_glyph[201:]
    ink = no_book[:150] + bytes([189 + base]) * 90 + no_book[240:]
    refs = References(role, key.build, str(base + 3) * 24, lit, tone, no_glyph, glyph, no_book, ink)
    mid = bytes(x * 3 // 4 for x in lit)
    samples = ((10,78,False,mid,no_glyph,no_book), (20,78,False,lit,no_glyph,no_book),
               (35,86,False,lit,no_glyph,no_book), (65,132,False,tone,no_glyph,no_book),
               (85,132,False,tone,glyph,no_book), (105,132,False,tone,glyph,no_book),
               (145,132,False,tone,glyph,no_book), (180,134,True,tone,glyph,ink),
               (200,134,True,tone,glyph,ink), (240,140,False,tone,glyph,no_book))
    f = tuple(Frame(key, (ms + (delay if i >= 3 else 0)) * MS, pc, w, body_now, c, b)
              for i, (ms, pc, w, body_now, c, b) in enumerate(samples))
    clicks = (
        Click(key, format(base + 5, "x") * 24, 5, 6, (118+delay)*MS, (119+delay)*MS, (125+delay)*MS, False),
        Click(key, format(base + 6, "x") * 24, 8, 9, (211+delay)*MS, (212+delay)*MS, (215+delay)*MS, True),
    )
    return Take(key, refs, MS, f, clicks)


def mutate(t, i, **kwargs):
    return replace(t, frames=t.frames[:i] + (replace(t.frames[i], **kwargs),) + t.frames[i + 1:])


def score(a, b, scope="generated"):
    return replay(scope, a, b, verify_take=lambda actual, _: actual == "generated")


class LetterEndpoints(unittest.TestCase):
    def setUp(self):
        self.a, self.b = make("original"), make("port")

    def refused(self, b, why):
        v = score(self.a, b)
        self.assertEqual((v["status"], v["first"], v["coverage_credit"]), ("NOT_RUN", why, "NONE"))

    def test_scope_and_separate_witnesses(self):
        v = score(self.a, self.b)
        self.assertEqual((v["status"], v["input"], v["coverage_credit"]),
                         ("SAMPLED_INTERVALS_WITHIN_TOLERANCE", "observed_reject_and_accept_in_both", "NONE"))
        self.assertEqual(v["sampled_endpoints_ms"]["port"], {
            "full": [9,21], "glyph": [64,86], "book": [144,181],
            "rejected_dispatch": [118,120], "accepted_dispatch": [211,213],
        })
        self.assertEqual(score(self.a, self.b, "recorded")["first"], "no_verified_producer")
        self.assertEqual(replay("recorded", self.a, self.b)["first"], "no_verified_producer")

    def test_calibrated_intervals_not_nearest_frame_or_book_time(self):
        diff = score(self.a, make("port", 140))
        self.assertEqual((diff["status"], diff["first"]), ("SAMPLED_INTERVAL_DIFFERENCE", "full_to_glyph"))
        self.assertEqual(diff["delta_bound_ms"], [106, 174])
        overlapping = make("port", 100)
        self.refused(overlapping, "timing_bounds_overlap_tolerance")
        uncertain = score(self.a, overlapping)
        self.assertEqual((uncertain["evidence_scope"], uncertain["sampled_endpoints_ms"]["port"]["full"]),
                         ("generated", [9, 21]))
        coarse = replace(self.b, error_ns=5*MS)
        coarse = mutate(coarse, 2, ns=22*MS)
        coarse = mutate(coarse, 3, ns=24*MS)
        self.refused(coarse, "endpoint_intervals_overlap")
        self.refused(mutate(self.b, 9, ns=500*MS), "sparse_or_reversed_samples")

    def test_intermediate_tone_and_unchanged_glyph_cannot_pass(self):
        self.refused(mutate(self.b, 1, body=self.b.refs.toned), "full_asset_not_observed")
        self.refused(mutate(self.b, 3, body=self.b.frames[0].body), "glyph_not_separated_from_tone")
        missing = self.b
        for i in range(4, len(missing.frames)):
            missing = mutate(missing, i, cell=self.b.refs.no_glyph)
        self.refused(missing, "glyph_not_observed")
        ambiguous = replace(self.b, refs=replace(self.b.refs, first_book=self.b.refs.no_book))
        self.refused(ambiguous, "indistinct_reference_planes")
        self.refused(mutate(self.b, 2, cell=self.b.refs.first_glyph), "contradictory_earlier_ink")

    def test_book_alone_is_never_click_ready(self):
        self.refused(replace(self.b, clicks=()), "actual_clicks_unobserved")
        r, c = self.b.clicks
        self.refused(replace(self.b, clicks=(r, replace(c, accepted=False))), "actual_click_decisions_unobserved")
        self.refused(mutate(self.b, 9, pc=134, waiting=True), "book_click_did_not_advance")
        self.refused(replace(self.b, clicks=(r, replace(c, dispatch_ns=241*MS))), "click_not_between_witnesses")

    def test_role_reference_origin_capture_and_input_mixing(self):
        self.refused(replace(self.b, refs=self.a.refs), "reused_role_evidence")
        self.refused(replace(self.b, refs=replace(self.b.refs, role="original")), "unbound_reference_or_capture")
        self.refused(replace(self.b, key=replace(self.b.key, origin=self.a.key.origin)), "reused_role_evidence")
        self.refused(mutate(self.b, 7, key=self.a.key), "unbound_frame")
        r, c = self.b.clicks
        self.refused(replace(self.b, clicks=(r, replace(c, key=self.a.key))), "unbound_click")
        self.refused(replace(self.b, clicks=(r, replace(c, uid=self.a.clicks[0].uid))), "reused_input_evidence")

    def test_failed_authority_does_not_surface_custom_exception(self):
        def rejected(_, __):
            raise Unobserved("private verifier detail")
        v = replay("recorded", self.a, self.b, verify_take=rejected)
        self.assertEqual((v["status"], v["first"], v["coverage_credit"]),
                         ("NOT_RUN", "no_verified_producer", "NONE"))


if __name__ == "__main__":
    unittest.main()
