"""Generated 1162 -> 1184 controller tests; zero application/X events."""
from dataclasses import replace
import unittest
from unittest.mock import patch

from PIL import ImageDraw

import opening_a01_actor_tail as leaf
from opening_a01_env12 import Sample
from opening_escape_stable import Interval, NS_MS, Unobserved
from test_opening_a01_room_ordinary import Model as RoomModel


class Generated:
    def __init__(self, fault=None, role="original"):
        self.now = 10000 * NS_MS
        self.scope = object()
        self.role = role
        self.fault = fault
        self.sent = 0
        self.post_samples = 0
        self.audit_begin = self.now
        self.pair = None
        self.pages = RoomModel().pages[:2]
        for row in self.pages:
            ImageDraw.Draw(row).rectangle((285,255,329,280),fill=(230,100,120))
        settled = leaf.Wait(1162)
        terminal = Sample(self.scope,Interval(self.now-6700*NS_MS,self.now-6699*NS_MS),settled,settled,self.pages[0])
        self.seed = leaf.ClosedActorAperture(role,self.scope,terminal,self.now)
        if fault == "stale_lineage":
            self.seed = replace(self.seed,passive_done_ns=self.now-1700*NS_MS)

    def advance(self, ms):
        self.now += ms * NS_MS

    def sleep(self, seconds):
        self.advance(round(seconds * 1000))

    def sample(self):
        lo = self.now
        self.advance(2)
        owner = self.scope if self.fault != "wrong_scope" else object()
        post = bool(self.sent)
        page = self.pages[int(post)]
        stamp = leaf.Wait(1184 if post else 1162)
        if post:
            self.post_samples += 1
        if self.fault == "wrong_clock":
            stamp = replace(stamp,calendar=(11,27,18,7))
        elif self.fault == "source_lost" and hasattr(self,"pre_down_sample") and not post:
            stamp = leaf.Wait(1184)
        elif post and self.fault == "skipped":
            stamp = leaf.Wait(1206)
        elif post and (self.fault == "old_source" or (self.fault == "regress" and self.post_samples > 1)):
            stamp = leaf.Wait(1162)
        elif post and self.fault == "stale_image":
            page = self.pages[0]
        elif post and self.fault in ("actor_lost","missing_book","room_lost"):
            page = page.copy()
            region = {"actor_lost":(300,259,313,270),"missing_book":(612,452,632,472),
                      "room_lost":(460,150,500,196)}[self.fault]
            ImageDraw.Draw(page).rectangle(region,fill=(0,0,0))
        return Sample(owner,Interval(lo,self.now),stamp,stamp,page)

    def owner(self, owner):
        return owner is self.scope and self.fault != "lost_owner"

    def verify_audit(self, scope, _begin):
        return scope is self.scope and not (self.fault == "unarmed" or
                    self.fault == "audit_lost_before_down" and hasattr(self,"pre_down_sample"))

    def act(self, approve, before_down):
        a = approve()
        if self.fault == "duplicate_approval":
            approve()
        self.pre_down_sample = True
        if self.fault == "stale_before_down":
            self.advance(70)
        if self.fault == "no_check":
            return None
        before_down(a)
        down = Interval(self.now,self.now+2*NS_MS)
        self.advance(60)
        up = Interval(self.now,self.now+2*NS_MS)
        self.advance(3)
        self.sent += 1
        self.pair = leaf.OnePair(self.scope,a,down,up)
        return None if self.fault == "no_ack" else self.pair

    def seal(self, _):
        self.advance(1)
        start = (self.pair.down.begin if self.fault == "audit_gap" else self.audit_begin)
        return leaf.SealedAudit(self.scope,Interval(start,self.now),self.pair.down,self.pair.up,
                                self.fault != "repeat_or_competing")

    def run(self):
        return leaf.observe(self.seed,self.sample,self.owner,self.act,self.verify_audit,self.seal,lambda:None,
                           clock=lambda:self.now,sleep=self.sleep)


class TailTest(unittest.TestCase):
    def test_exact_role_local_pair_reaches_typed_and_optical_leaf(self):
        for role in leaf.ROLES:
            r = Generated(role=role)
            self.assertEqual(r.run(),
                {"stage":"a01_1162_to_1184","role":role,"status":"OBSERVED",
                 "typed_wait":"OBSERVED","body_turnover":"OBSERVED","coverage_credit":"NONE"})
            self.assertEqual(r.sent,1)

    def test_negative_controls_fail_before_authorization(self):
        for fault,label in (
            ("wrong_scope","tail_scope"), ("lost_owner","tail_scope"),
            ("wrong_clock","tail_source_wait"), ("stale_lineage","tail_prefix_unverified"),
            ("stale_before_down","tail_down_unverified"), ("source_lost","tail_down_unverified"),
            ("duplicate_approval","tail_repeat_approval"), ("unarmed","tail_input_audit"),
            ("audit_lost_before_down","tail_down_unverified"), ("no_check","tail_pair_unverified"),
        ):
            with self.subTest(fault=fault):
                r = Generated(fault)
                with self.assertRaisesRegex(Unobserved,f"^{label}$"):
                    r.run()
                self.assertEqual(r.sent,0)

    def test_public_receipt_cannot_arm_and_closed_passive_must_precede_click(self):
        r = Generated()
        for fake in ({"status":"OBSERVED","stage":"a01_first_actor_through_1162"},
                    replace(r.seed,passive_done_ns=r.now+1)):
            r.seed = fake
            with self.assertRaisesRegex(Unobserved,"tail_prefix_unverified"):
                r.run()
        self.assertEqual(r.sent,0)

    def test_bad_result_never_makes_a_second_click(self):
        for fault,label in (
            ("no_ack","tail_pair_unverified"), ("skipped","tail_skipped_or_regressed"),
            ("regress","tail_skipped_or_regressed"), ("old_source","tail_target_wait"),
            ("stale_image","tail_target_optical"), ("missing_book","tail_target_optical"),
            ("actor_lost","tail_target_optical"), ("room_lost","tail_target_optical"),
            ("audit_gap","tail_input_audit"), ("repeat_or_competing","tail_input_audit"),
        ):
            with self.subTest(fault=fault):
                r = Generated(fault)
                with patch.object(leaf,"POST_MS",250), self.assertRaisesRegex(Unobserved,f"^{label}$"):
                    r.run()
                self.assertEqual(r.sent,1)
