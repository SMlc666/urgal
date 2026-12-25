import unittest
from dataclasses import replace

from hy_first_l_provenance import (Attempt, Edge, NativeCommit, Poll, buffered_great_refusal,
                                   coarse_bucket_great_observed, certify)


class FirstLProof(unittest.TestCase):
    def setUp(self):
        self.attempt = Attempt(9, 1010, 1040, True, True)
        self.down, self.up = Edge(0x26, True, 1012, 70), Edge(0x26, False, 1015, 73)
        self.pre = Poll(9, 21, 0, 1008, 0, ())
        self.p0 = Poll(9, 22, 0, 1020, 0, (self.down,))
        self.p1 = Poll(9, 22, 1, 1021, 0, (self.up,))
        self.p2 = Poll(9, 22, 2, 1022, 0, ())
        self.polls = (self.pre, self.p0, self.p1, self.p2)
        self.hit = NativeCommit(9, 22, "buffered_edge", 3, 0, 35, 5, (0, 0, self.down))
        self.timeout = NativeCommit(9, 22, "timeout", 0, 0, 0, 1)

    def test_coarse_bucket_exact_native_advisory_never_attribution(self):
        d, u = replace(self.down, tick=1004), replace(self.up, tick=1004)
        polls = (replace(self.pre, coarse_tick=1004),
                 replace(self.p0, edges=(d,), coarse_tick=1016),
                 replace(self.p1, edges=(u,), coarse_tick=1016),
                 replace(self.p2, coarse_tick=1016))
        hit = replace(self.hit, consumed=(0, 0, d))
        check = coarse_bucket_great_observed
        self.assertEqual(buffered_great_refusal(polls, hit), "edge_tick_before_empty")
        self.assertTrue(check(polls, hit, 1004, 1004))
        self.assertFalse(certify(replace(self.attempt, lower_tick=1004), polls, hit).attributed_hit)
        for before, after in ((None,1004),(1004,None),(1003,1004),(1004,1005),(True,1004)):
            self.assertFalse(check(polls,hit,before,after))
        for bad in (
            (replace(polls[0], coarse_tick=None),*polls[1:]),
            (replace(polls[0], coarse_tick=1008),*polls[1:]),
            (*polls[:2],replace(polls[2],coarse_tick=1003),polls[3]),
            (*polls[:2],replace(polls[2],coarse_tick=1004+65),polls[3]),
            (*polls[:2],replace(polls[2],coarse_tick=1004+0x80000000),polls[3]),
            (*polls[:2],replace(polls[2],coarse_tick=None),polls[3]),
            (*polls[:2],replace(polls[2],edges=(replace(u,tick=1005),)),polls[3]),
            (*polls[:2],replace(polls[2],edges=(u,d)),polls[3]),
            (*polls[:2],replace(polls[2],edges=(replace(u,sequence=d.sequence),)),polls[3]),
            (*polls[:2],replace(polls[2],edges=(replace(u,scan=0x27),)),polls[3]),
            (replace(polls[0],edges=(d,)),*polls[1:]),
            polls[:-1],
        ):
            self.assertFalse(check(bad,hit,1004,1004))
        self.assertFalse(check(polls,replace(hit,consumed=(1,0,d)),1004,1004))
        # An edge in the same WinMM bucket uses the existing observation,
        # not an invented coarse-clock exception or attributed receipt.
        eq = replace(d,tick=1008)
        duplicate = (*polls[:1],replace(polls[1],edges=(eq,)),*polls[2:])
        self.assertFalse(check(duplicate,replace(hit,consumed=(0,0,eq)),1004,1004))

    def test_same_frame_reused_slot_requires_exact_poll_and_edge(self):
        hit = certify(self.attempt, self.polls, self.hit)
        self.assertEqual((hit.delivery, hit.judgment, hit.attributed_hit, hit.score_after,
                          hit.release_observed, hit.motion),
                         ("delivered", "buffered_hit", True, 35, True, "unresolved"))
        for bad_link in ((1, 0, self.down), (1, 0, self.up), (0, 0, self.up), (0, 1, self.down),
                         (False, False, self.down), (0, 0, replace(self.down, down=1))):
            with self.subTest(link=bad_link):
                p = certify(self.attempt, self.polls, replace(self.hit, consumed=bad_link))
                self.assertEqual((p.delivery, p.judgment, p.attributed_hit, p.score_after),
                                 ("delivered", "buffered_hit", False, 35))

    def test_real_hit_is_still_not_our_l_with_a_stale_or_boundary_timestamp(self):
        for stamp in (1009, 1010, 1040, 1041):
            with self.subTest(stamp=stamp):
                down = replace(self.down, tick=stamp)
                polls = (self.pre, replace(self.p0, edges=(down,)), self.p1, self.p2)
                p = certify(self.attempt, polls, replace(self.hit, consumed=(0, 0, down)))
                self.assertEqual((p.delivery, p.judgment, p.attributed_hit, p.score_after),
                                 ("stale_or_ambiguous", "buffered_hit", False, 35))

    def test_tick_and_sequence_wrap_and_nonconsecutive_sequence_are_valid(self):
        flags = replace(self.attempt, lower_tick=0xfffffffe, upper_tick=0x14)
        d, u = replace(self.down, tick=0xffffffff, sequence=0xffffffff), replace(self.up, tick=0, sequence=2)
        polls = (replace(self.pre, tick=0xfffffffc), replace(self.p0, tick=0, edges=(d,)),
                 replace(self.p1, tick=1, edges=(u,)), replace(self.p2, tick=2))
        self.assertTrue(certify(flags, polls, replace(self.hit, consumed=(0, 0, d))).attributed_hit)
        bad = (*polls[:2], replace(polls[2], edges=(replace(u, sequence=0xffffffff),)), polls[3])
        self.assertEqual(certify(flags, bad, self.hit).delivery, "edge_order_unverified")

    def test_lost_and_overflow_are_not_empty_or_valid_records(self):
        for hr, reason in ((1, "overflow"), (0x8007001e, "device_lost"), (0x8007000c, "not_acquired")):
            with self.subTest(hr=hr):
                polls = (self.pre, replace(self.p0, hresult=hr), self.p1, self.p2)
                p = certify(self.attempt, polls, self.hit)
                self.assertEqual((p.judgment, p.delivery, p.attributed_hit), ("buffered_hit", reason, False))

    def test_expiry_remains_timeout_if_later_poll_in_same_frame_sees_l(self):
        p = certify(self.attempt, self.polls, self.timeout)
        self.assertEqual((p.delivery, p.judgment, p.attributed_hit), ("delivered", "timeout", False))
        empty = replace(self.p0, edges=())
        p = certify(self.attempt, (self.pre, empty), self.timeout)
        self.assertEqual((p.delivery, p.judgment, p.attributed_hit), ("not_observed", "timeout", False))

    def test_missing_drain_device_change_extra_edge_and_missing_fence_refuse(self):
        for polls, expected in (
            (self.polls[:-1], "closing_drain_unverified"),
            ((self.pre, self.p0, self.p2), "poll_trace_unverified"),
            ((self.pre, replace(self.p0, generation=10), self.p1, self.p2), "poll_trace_unverified"),
            ((self.pre, self.p0, replace(self.p1, edges=(self.down,)), self.p2), "foreign_or_extra_edge"),
        ):
            with self.subTest(expected=expected):
                p = certify(self.attempt, polls, self.hit)
                self.assertEqual((p.delivery, p.attributed_hit), (expected, False))
        for field in ("owned_one_dose", "qualified_fence"):
            p = certify(replace(self.attempt, **{field: False}), self.polls, self.hit)
            self.assertEqual((p.delivery, p.judgment, p.attributed_hit),
                             ("attempt_unqualified", "buffered_hit", False))

    def test_release_does_not_have_to_appear_in_the_hit_frame(self):
        polls = (self.pre, self.p0, replace(self.p1, edges=()))
        p = certify(self.attempt, polls, self.hit)
        self.assertEqual((p.attributed_hit,p.release_observed), (True,False))

    def test_foreign_commit_and_out_of_bounds_fences_never_credit_a_hit(self):
        result = certify(self.attempt, self.polls, replace(self.hit, generation=10))
        self.assertEqual((result.delivery, result.judgment, result.attributed_hit), ("delivered","unverified",False))
        for fence in (replace(self.attempt, upper_tick=3011), replace(self.attempt, upper_tick=1009)):
            result = certify(fence, self.polls, self.hit)
            self.assertEqual((result.delivery, result.judgment, result.attributed_hit),
                             ("attempt_unqualified","buffered_hit",False))


    def test_observed_tick_sanity_is_separate_from_complete_buffer_structure(self):
        # Keep every non-timing record identical; only event timestamps vary.
        def trial(pre_tick, first, second):
            d, u = replace(self.down, tick=first), replace(self.up, tick=second)
            polls = (replace(self.pre, tick=pre_tick),
                     replace(self.p0, tick=(pre_tick+1)&0xffffffff, edges=(d,)),
                     replace(self.p1, tick=(pre_tick+2)&0xffffffff, edges=(u,)),
                     replace(self.p2, tick=(pre_tick+3)&0xffffffff))
            return polls, replace(self.hit, consumed=(0, 0, d))

        for pre, first, second, reason in (
            (1008, 1008, 1072, None), (1008, 1072, 1072, None),
            (0xfffffffe, 0xffffffff, 0, None),
            (1008, 1007, 1008, "edge_tick_before_empty"),
            (0, 0xffffffff, 0, "edge_tick_before_empty"),
            (1008, 1073, 1074, "edge_tick_beyond_span"),
            (0xfffffffe, 63, 64, "edge_tick_beyond_span"),
            (1008, 1008+0x80000000, 1009+0x80000000, "edge_tick_half_wrap"),
        ):
            with self.subTest(reason=reason, pre=pre, first=first, second=second):
                polls, commit = trial(pre, first, second)
                self.assertEqual(buffered_great_refusal(polls, commit), reason)
                if reason is None:
                    continue
                # Timing cannot disguise a missing or contaminated event,
                # an unrelated immutable down copy, or an unclosed drain.
                self.assertEqual(buffered_great_refusal(polls, replace(commit, consumed=(1, 0, polls[1].edges[0]))),
                                 "consumed_copy_unverified")
                self.assertEqual(buffered_great_refusal(polls[:-1], commit), "buffer_unverified")
                self.assertEqual(buffered_great_refusal((polls[0], polls[1], replace(polls[2], edges=())), commit),
                                 "release_unobserved")
                extra = replace(polls[2], edges=(*polls[2].edges, polls[1].edges[0]))
                self.assertEqual(buffered_great_refusal((*polls[:2], extra, polls[-1]), commit), "buffer_unverified")
                bad_order = replace(polls[2], edges=(replace(polls[2].edges[0], sequence=polls[1].edges[0].sequence),))
                self.assertEqual(buffered_great_refusal((*polls[:2], bad_order, polls[-1]), commit), "edge_order_unverified")
