"""Only generated native receipt shapes; no process, keyboard or original launch."""
from dataclasses import replace
from unittest import TestCase

import opening_free_play_first_hit as optics
import opening_native_first_l_offline as m
from opening_escape_stable import Interval, NS_MS, Unobserved
from test_opening_free_play_first_hit import Pixels
from test_opening_free_play_pair import frame


def span(a,b):
    return Interval(a*NS_MS,b*NS_MS)


def fixture(great=True):
    owner = m.Scope(10,20,30,40,50,60)
    first, second = m.Row(m.NOTE_PCM,6,41,0,0), m.Row(m.NEXT_PCM,5,42,0,0)
    current = m.NOTE_PCM-700 if great else m.NOTE_PCM-2700
    pre_cursor = current-900
    before = m.Snapshot(span(1899,1902),owner,3,0,0,252,pre_cursor-200,0,20,0,first,second)
    picked = replace(before,interval=span(1910,1912),previous_pcm=pre_cursor)
    tier, score, gauge, streak = (m.GREAT,35,21,1) if great else (m.GOOD,8,20,0)
    committed = replace(picked,interval=span(1912,1914),score=score,gauge=gauge,streak=streak,
                        first=replace(first,draw=5))
    key = m.InputPair(owner,0x26,span(1905,1909),span(1930,1935))
    return before,[key],m.Candidate(picked,0x4415CD,0x26,0x80,6,0,tier,current),m.Commit(committed,0x44198E,-1)


class Receipt(TestCase):
    def test_exact_source_edge_rules_include_late_plus_one(self):
        target=m.NOTE_PCM
        expected=(
            (-2000,0,0,m.GREAT),(-2000,-1764,1764,m.GREAT),(-2000,-1765,1765,m.GOOD),
            (1763,1900,1764,m.GREAT),(1764,1900,1765,m.GOOD),(-7200,-7056,7056,m.GOOD),
            (-7300,-7057,7057,m.BAD),(7055,7200,7056,m.GOOD),(7056,7200,7057,m.BAD),
            (-14200,-14112,14112,m.BAD),(14112,14200,14113,0),
        )
        for a,b,distance,tier in expected:
            self.assertEqual(m.distance(target+a,target+b),distance)
            self.assertEqual(m.tier(target+a,target+b),tier)

    def test_source_only_correct_and_reconciled_great_good_commit_shapes(self):
        self.assertEqual(m.native_judgment(*fixture()),("great",35))
        self.assertEqual(m.native_judgment(*fixture(False)),("good",8))
        with self.assertRaisesRegex(Unobserved,"first_l_source"):
            m.verify_sources(b"wrong binary",b"fake chart")

    def test_no_key_wrong_key_repeat_key_lift_and_fallback_cannot_pass(self):
        before, keys, pick, done=fixture()
        for wrong in ([],keys*2,[replace(keys[0],scan=0x25)],[replace(keys[0],up=span(1904,1905))]):
            with self.assertRaisesRegex(Unobserved,"first_l_input"):
                m.native_judgment(before,wrong,pick,done)
        for wrong in (replace(pick,scan=0x25),replace(pick,data=0),replace(pick,pc=0x44162A),
                      replace(pick,slot=1),replace(pick,lane=5)):
            with self.assertRaisesRegex(Unobserved,"first_l_native_dispatch"):
                m.native_judgment(before,keys,wrong,done)

    def test_wrong_stage_auto_hard_recycled_role_chart_and_note_are_rejected(self):
        before,keys,pick,done=fixture()
        for bad in (dict(stage=2),dict(stage=4),dict(manual_flag=1),dict(rank=1),dict(count=251)):
            with self.assertRaisesRegex(Unobserved,"first_l_stage"):
                m.native_judgment(before,keys,replace(pick,state=replace(pick.state,**bad)),done)
        for field in ("process","window","thread","epoch","unit","chart"):
            owner=replace(pick.state.owner,**{field:91})
            with self.assertRaisesRegex(Unobserved,"first_l_owner"):
                m.native_judgment(before,keys,replace(pick,state=replace(pick.state,owner=owner)),done)
        for field in ("pcm","lane","auto"):
            wrong=replace(pick.state.first,**{field:2})
            with self.assertRaisesRegex(Unobserved,"first_l_row"):
                m.native_judgment(before,keys,replace(pick,state=replace(pick.state,first=wrong)),done)

    def test_motion_or_time_or_other_score_cannot_substitute_for_native_commit(self):
        before, keys, pick, done=fixture()
        for now in (pick.state.previous_pcm-1,pick.state.previous_pcm+7057):
            with self.assertRaisesRegex(Unobserved,"first_l_native_cursor"):
                m.native_judgment(before,keys,replace(pick,current_pcm=now),done)
        for state in (replace(done.state,score=0), replace(done.state,score=8),
                      replace(done.state,first=replace(done.state.first,draw=0)),
                      replace(done.state,first=replace(done.state.first,draw=3))):
            with self.assertRaisesRegex(Unobserved,"first_l_native_commit"):
                m.native_judgment(before,keys,pick,replace(done,state=state))
        with self.assertRaisesRegex(Unobserved,"first_l_native_commit"):
            m.native_judgment(before,keys,pick,replace(done,candidate_left=m.GREAT))
        with self.assertRaisesRegex(Unobserved,"first_l_native_tier"):
            m.native_judgment(before,keys,replace(pick,tier=m.GOOD),done)
        with self.assertRaisesRegex(Unobserved,"first_l_interval"):
            m.native_judgment(before,keys,replace(pick,state=replace(pick.state,interval=span(1907,1909))),done)


class Optics(TestCase):
    @classmethod
    def setUpClass(cls):
        cls.p=Pixels()

    def shot_set(self, xs=(238,232,226,219,213,205,198), y=(16,12,8,4,0,0,0), score=35):
        entry=[frame(t,self.p.first.sample(x)) for t,x in ((100,629),(162,616),(224,603))]
        approach=[frame(t,self.p.render(x)) for t,x in ((1810,258),(1853,247),(1886,241))]
        after=[frame(t,self.p.render(x,offset,score)) for t,x,offset in
               zip((1916,1943,1975,2008,2040,2080,2114),xs,y,strict=True)]
        return entry,approach,after

    def test_native_judged_and_optical_bounce_are_separate_answers(self):
        for args,want in (({},optics.BOUNCE),({"xs":(None,)*7},optics.NO_NOTE),
                          ({"y":(0,)*7},optics.FROZEN_Y),({"y":(16,)*7},optics.INCOMPLETE_BOUNCE)):
            self.assertEqual(m.reconcile(self.p.ref,*fixture(),*self.shot_set(**args)),
                             m.Result("offline_fixture_consistent","great",35,want))

    def test_wrong_optical_award_or_postoptical_native_commit_never_confirms(self):
        with self.assertRaisesRegex(Unobserved,"first_l_optical_score"):
            m.reconcile(self.p.ref,*fixture(),*self.shot_set(score=8))
        before,keys,pick,done=fixture()
        late=replace(done,state=replace(done.state,interval=span(1918,1920)))
        with self.assertRaisesRegex(Unobserved,"first_l_optical_order"):
            m.reconcile(self.p.ref,before,keys,pick,late,*self.shot_set())
        with self.assertRaisesRegex(Unobserved,"first_l_input"):
            m.reconcile(self.p.ref,before,[],pick,done,*self.shot_set())
