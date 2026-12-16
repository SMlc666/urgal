"""Generated original scope/route controls. No protected role is launched."""
import json
from pathlib import Path
from struct import pack
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from PIL import ImageDraw

import hosted_opening
import native_story_trigger
import opening_a01_first_actor as actor
from opening_a01_env12 import ActionProof, Sample
from opening_escape_stable import Interval, NS_MS, Unobserved
from test_opening_a01_room_ordinary import Model as RoomModel
import test_native_story_trigger


class Route:
    def __init__(self,fault=None):
        self.now = 200*NS_MS
        self.scope = object()
        self.fault = fault
        self.steps = []
        self.up = None
        self.frames = RoomModel().pages
        self.proof = ActionProof(self.scope,Interval(1,2),Interval(3,4),Interval(5,6),
                                 Interval(7,8),Interval(self.now-2,self.now-1))

    def sleep(self,s):
        self.now += round(s*1000)*NS_MS

    def acquire(self):
        n = len(self.steps)
        pc = actor.WAITS[n]
        role = self.scope
        before = after = pc
        image = self.frames[n].copy()
        if n and (self.now-self.up)//NS_MS < 70:
            before = after = actor.WAITS[n-1]
            image = self.frames[n-1].copy()
        if n == 6 and 70 <= (self.now-self.up)//NS_MS < (300 if self.fault == "early_timer" else 1350):
            before = after = actor.TIMER_PC
            image = None
            if self.fault == "no_timer":
                before = after = None
        if pc == 1112 and self.fault == "suppress_book" and before == pc:
            ImageDraw.Draw(image).rectangle((612,452,631,471),fill=(22,22,22))
        if pc == 1162 and before == pc and self.fault not in ("suppress_actor", "wrong_actor_type"):
            ImageDraw.Draw(image).rectangle((252,92,386,294),fill=(156,51,148))
        if pc == 1162 and before == pc and self.fault == "wrong_actor_type":
            before = after = None
        if pc == 1162 and before == pc and self.fault == "replace_background":
            ImageDraw.Draw(image).rectangle((109,109,136,273),fill=(200,60,200))
        if self.fault == "wrong_owner" and n == 0:
            role = object()
        start = self.now
        self.sleep(.003)
        return Sample(role,Interval(start,self.now),before,after,image)

    def click(self,approve):
        approved=approve()
        pc=approved.before
        if self.fault == "double_approval":
            approve()
        d=Interval(self.now,self.now+2*NS_MS)
        self.sleep(.06)
        u=Interval(self.now,self.now+2*NS_MS)
        self.sleep(.003)
        self.steps.append(pc)
        self.up=u.end
        return approved,(d,u),()

    def run(self):
        return actor.observe(self.proof,self.scope,self.acquire,self.click,lambda:None,
                             clock=lambda:self.now,sleep=self.sleep)


class FirstActorTests(unittest.TestCase):
    def test_seven_ordinary_pairs_never_timer_or_terminal(self):
        route=Route()
        self.assertEqual(route.run(),{"status":"OBSERVED","stage":actor.SUCCESS,"effects":actor.EFFECT_STATUS})
        self.assertEqual(route.steps,list(actor.WAITS[:-1]))
        self.assertIn(1112,route.steps)
        self.assertNotIn(actor.TIMER_PC,route.steps)
        self.assertNotIn(1162,route.steps)

    def test_refusals_never_authorize_extra_input(self):
        for fault,reason,count in (
            ("wrong_owner","actor_scope",0),("double_approval","actor_input_unverified",0),
            ("no_timer","actor_timer_unobserved",6),("early_timer","actor_timer_early",6),
            ("suppress_book","actor_wait_unobserved",6),
            ("suppress_actor","actor_visibility_unobserved",7),
            ("wrong_actor_type","actor_wait_unobserved",7),
            ("replace_background","actor_visibility_unobserved",7),
        ):
            with self.subTest(fault=fault):
                route=Route(fault)
                with self.assertRaisesRegex(Unobserved,f"^{reason}$"):
                    route.run()
                self.assertEqual(route.steps,list(actor.WAITS[:count]))

    def test_serialized_prior_result_never_starts(self):
        r=Route()
        r.proof={"status":"OBSERVED","stage":"a01_env12_selected_through_994"}
        with self.assertRaisesRegex(Unobserved,"actor_prefix_unverified"):
            r.run()
        self.assertFalse(r.steps)

    def test_native_stage_actor_env_and_timer_are_exact(self):
        for pc,kind,bg,slots,env,expected in (
            (994,1,1260,(-1,-1,-1),12,994), (994,1,1260,(-1,-1,-1),13,None),
            (1112,1,1260,(-1,-1,-1),-1,1112), (1112,1,1260,(-1,90,-1),-1,None),
            (1072,2,1260,(-1,-1,-1),12,1072), (1072,1,1260,(-1,-1,-1),12,None),
            (1162,1,1260,(-1,90,-1),-1,1162), (1162,1,1260,(-1,-1,-1),-1,None),
            (1162,1,265,(-1,90,-1),-1,None), (1162,1,1260,(90,-1,-1),-1,None),
            (1162,1,1260,(1,90,-1),-1,None), (1796,1,1260,(-1,90,-1),-1,None),
        ):
            with self.subTest(pc=pc, bg=bg, slots=slots):
                _,_,_,rows,pins=test_native_story_trigger.NativeStoryFixture().fixture(1,pc,kind,0)
                rows.update({actor.BG:pack("<i",bg),actor.ACTORS:pack("<iii",*slots),actor.ENV:pack("<i",env)})
                with patch.object(native_story_trigger,"CODE_PIN",pins):
                    self.assertEqual(actor.native_stamp(lambda a,_:rows.get(a,b"")),expected)

    def test_only_scoped_fixed_report_can_publish(self):
        with TemporaryDirectory() as d:
            p=Path(d)/"report.json"
            best={"status":"OBSERVED","stage":actor.SUCCESS,"effects":actor.EFFECT_STATUS}
            for row,ok in ((best,True),({**best,"effects":{"status":"OBSERVED"}},False),
                           ({"status":"OBSERVED","stage":"a01_env12_selected_through_994"},False),
                           ({"status":"NOT_RUN","stage":"env_timer_unobserved"},True),
                           ({"status":"NOT_RUN","stage":"actor_timer_early"},True)):
                p.write_text(json.dumps(row))
                self.assertEqual(actor.published(2,p,hosted_opening.read_report),row if ok else None)
                self.assertIsNone(actor.published(0,p,hosted_opening.read_report))
