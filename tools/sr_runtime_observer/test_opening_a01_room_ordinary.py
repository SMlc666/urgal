"""Generated controls for the ordinary room route without an ENV gesture."""
import json
from pathlib import Path
import struct
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image, ImageDraw

from hosted_opening import read_report
from opening_escape_stable import Acquired, Interval, NS_MS
from opening_letter_route import Bracket
import opening_a01_room_ordinary as ordinary
import native_story_trigger as native
from test_opening_a01_room_handoff import pictures
import test_native_story_trigger as fixture


class Model:
    def __init__(self, *, bad=None, delay=0):
        self.now,self.pos,self.moved_at=0,0,0
        self.bad,self.delay=bad,delay
        self.approved=[]
        self.old,self.art,self.panel=pictures()
        self.pages=[]

        for i in range(len(ordinary.WAITS)):
            frame=self.panel.copy()
            pen=ImageDraw.Draw(frame)
            pen.rectangle((62,333,542,390),fill=(30,49,89))
            x=85 if i%2==0 else 310
            pen.rectangle((x,346,x+85,352),fill=(246,248,249))
            pen.rectangle((615,455,627,467),fill=(254,244,229))
            self.pages.append(frame)

    def sleep(self,s):
        self.now += round(s*1000)*NS_MS

    def frame(self):
        p=self.pos
        if p == 1 and self.now-self.moved_at < self.delay*NS_MS:
            p=0
        stamp=ordinary.WAITS[p]
        image=self.pages[p]
        back=0
        if p==1:
            if self.bad=="art":
                image=self.old
            elif self.bad=="body":
                image=self.art
            elif self.bad=="marker":
                image=image.copy()
                ImageDraw.Draw(image).rectangle((612,452,631,471),fill=(55,75,100))
            elif self.bad=="stale-text":
                image=self.pages[0]
            elif self.bad=="skip":
                stamp=ordinary.WAITS[2]
            elif self.bad=="stale-clock":
                back=200*NS_MS
        if self.bad=="crossed-env" and p==len(ordinary.WAITS)-1:
            stamp=994
        lo=self.now
        self.sleep(.004)
        return Bracket(Acquired(Interval(lo-back,self.now-back),image),stamp,stamp)

    def click(self,approve):
        frame=approve()
        assert self.pos < len(ordinary.EDGES)
        self.approved.append(ordinary.WAITS[self.pos])
        self.pos+=1
        d=Interval(self.now,self.now+2*NS_MS)
        self.sleep(.060)
        u=Interval(self.now,self.now+2*NS_MS)
        self.sleep(.003)
        self.moved_at=u.end
        return frame,(d,u),()

    def run(self):
        return ordinary._advance(self.frame,self.click,lambda:None,clock=lambda:self.now,sleep=self.sleep)


class OrdinaryRoomTest(unittest.TestCase):
    def test_exact_click_budget_uses_speed200_and_never_crosses_env(self):
        self.assertEqual(ordinary.WAITS,(790,812,834,856,868,890,912,934,956))
        self.assertEqual([n for _,_,n in ordinary.EDGES],[31,40,36,23,47,42,32,46])
        for delay in (0,2800):
            r=Model(delay=delay)
            self.assertEqual(r.run(),{"status":"OBSERVED","stage":ordinary.SUCCESS})
            self.assertEqual(r.approved,list(ordinary.WAITS[:-1]))
        r=Model(delay=3090)
        self.assertEqual(r.run()["status"],"NOT_RUN")
        self.assertEqual(r.approved,[790])

    def test_stale_body_wrong_marker_missing_art_and_future_cursor_get_no_second_gesture(self):
        for bad,reason in (
            ("art","ordinary_room_art_unobserved"),("body","ordinary_panel_unobserved"),
            ("marker","ordinary_marker_unobserved"),("stale-text","ordinary_turnover_unobserved"),
            ("skip","ordinary_skipped_wait"),("stale-clock","ordinary_capture_clock"),
        ):
            with self.subTest(bad=bad):
                r=Model(bad=bad)
                self.assertEqual(r.run(),{"status":"NOT_RUN","stage":reason,"expected_pc":812})
                self.assertEqual(r.approved,[790])

    def test_missing_stale_or_reused_actuation_approval_is_uncredited(self):
        for fault in ("missing","substituted","repeated"):
            with self.subTest(fault=fault):
                r=Model()
                def act(approve):
                    if fault=="substituted":
                        approve()
                    if fault=="repeated":
                        approve()
                        approve()
                    return r.click(r.frame)
                row=ordinary._advance(r.frame,act,lambda:None,clock=lambda:r.now,sleep=r.sleep)
                self.assertEqual(row,{"status":"NOT_RUN","stage":"ordinary_input_unverified","expected_pc":790})
                self.assertNotIn(956,r.approved)

    def test_a_later_state_cannot_certify_unacted_terminal(self):
        r=Model(bad="crossed-env")
        self.assertEqual(r.run(),{"status":"NOT_RUN","stage":"ordinary_wait_unobserved","expected_pc":956})
        self.assertEqual(r.approved,list(ordinary.WAITS[:-1]))

    def test_ordinary_native_stamp_binds_code_and_excludes_env_timer_and_its_next_wait(self):
        for pc,kind,result in ((790,1,790),(812,1,812),(956,1,956),(956,0,None),
                               (962,1,None),(964,1,None),(972,1,None),(994,1,None)):
            with self.subTest(pc=pc,kind=kind):
                _,vm,code,fields,pins=fixture.NativeStoryFixture().fixture(1,pc,kind,0)
                read=lambda a,_:fields.get(a,b"")
                with patch.object(native,"CODE_PIN",pins):
                    self.assertEqual(ordinary.stamp_wait(read),result)
                    blob=fields[code]
                    fields[code]=bytes(len(blob))
                    self.assertIsNone(ordinary.stamp_wait(read))
                    fields[code]=blob
                    fields[vm+0x68]=struct.pack("<I",pc+2)
                    self.assertIsNone(ordinary.stamp_wait(read))

    def test_publisher_accepts_only_fixed_observation_or_specific_prior_refusal(self):
        with tempfile.TemporaryDirectory() as folder:
            path=Path(folder)/"report.json"
            for row,yes in (
                ({"status":"OBSERVED","stage":ordinary.SUCCESS},True),
                ({"status":"OBSERVED","stage":"a01_room_wait_790"},False),
                ({"status":"OBSERVED","stage":ordinary.SUCCESS,"audio":"heard"},False),
                ({"status":"NOT_RUN","stage":"ordinary_marker_unobserved","expected_pc":956},True),
                ({"status":"NOT_RUN","stage":"ordinary_marker_unobserved","expected_pc":994},False),
                ({"status":"NOT_RUN","stage":"room_art_unobserved"},True),
            ):
                path.write_text(json.dumps(row))
                self.assertEqual(ordinary.published(2,path,read_report),row if yes else None)
                self.assertIsNone(ordinary.published(0,path,read_report))
