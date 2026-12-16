"""Generated controls for a single original-only room handoff."""
import json
from pathlib import Path
import struct
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image, ImageDraw

from hosted_opening import read_report
from opening_escape_stable import Acquired, Interval, NS_MS
from opening_letter_route import Bracket, State
import opening_a01_room_handoff as room
import native_story_trigger as native
import test_native_story_trigger as fixture


def pictures():
    old = Image.new("RGB",(640,480),(115,86,44))
    ImageDraw.Draw(old).rectangle((160,120,175,135),fill=(250,250,250))
    art = Image.new("RGB",old.size,(100,78,56))
    pen = ImageDraw.Draw(art)
    for box,c in zip(room.ART,((202,205,209),(148,110,70),(172,148,38),(24,56,105))):
        pen.rectangle(box,fill=c)
    final = art.copy()
    pen = ImageDraw.Draw(final)
    pen.rectangle((50,322,595,446),fill=(30,49,89))
    pen.rectangle((573,410,597,457),fill=(30,52,96))
    for x,y,w,h in ((78,344,145,4),(583,330,8,3),(582,419,8,3)):
        pen.rectangle((x,y,x+w,y+h),fill=(237,240,245))
    return old,art,final


class Model:
    def __init__(self, *, missing=None, optics=None, stale=False, bad_input=False, retro=False):
        self.now = 0
        self.clicks = 0
        self.missing, self.optics, self.stale, self.bad_input, self.retro = missing,optics,stale,bad_input,retro
        self.old,self.art,self.final=pictures()

    def sleep(self, s):
        self.now += round(s*1000)*NS_MS

    def frame(self, photo, state):
        start=self.now
        self.sleep(.003)
        return Bracket(Acquired(Interval(start,self.now),photo),state,state)

    def novel(self):
        return self.frame(self.old,State(718,"wait",(160,120)))

    def after(self):
        assert self.clicks == 1
        ms=(self.now-self.up)//NS_MS
        token = (room.HIDE if ms < 100 else room.FIRST_TIMER if ms < 320 else
                 room.STAGE if ms < 450 else room.ROOM_TIMER if ms < 690 else room.ROOM_PC)
        if self.retro and 417 < ms < 450:
            token=room.FIRST_TIMER
        if token == self.missing:
            token=None
        image=None
        if token == room.ROOM_PC:
            image=self.final
            if self.optics == "letter": image=self.old
            if self.optics == "black": image=Image.new("RGB",(640,480))
            if self.optics == "no_panel": image=self.art
            if self.optics == "panel_only":
                image=self.final.copy()
                image.paste((35,35,35), (0,0,640,315))
        return self.frame(image,token)

    def click(self, approve, *, sample):
        assert self.clicks == 0 and sample == self.after
        before=approve()
        self.clicks += 1
        d=Interval(self.now,self.now+2*NS_MS)
        self.sleep(.06)
        u=Interval(self.now-(200*NS_MS if self.bad_input else 0),self.now+2*NS_MS)
        self.sleep(.003)
        self.up=self.now
        if self.stale:
            f=Bracket(Acquired(Interval(d.begin-3*NS_MS,d.begin-NS_MS),None),room.HIDE,room.HIDE)
            return before,(d,u),(f,)
        return before,(d,u),()

    def run(self):
        return room._transition(self.novel,self.after,self.click,lambda:None,clock=lambda:self.now,sleep=self.sleep)


class RoomHandoffTests(unittest.TestCase):
    def test_one_owned_click_and_distinct_typed_then_visual_phases(self):
        r=Model()
        self.assertEqual(r.run(),{"status":"OBSERVED","stage":room.SUCCESS})
        self.assertEqual(r.clicks,1)

    def test_missing_phases_stale_clock_and_weak_optics_refuse_without_retry(self):
        for options, stage in (
            ({"missing":room.HIDE},"room_hide_unobserved"),
            ({"missing":room.FIRST_TIMER},"room_first_timer_unobserved"),
            ({"missing":room.STAGE},"room_commit_unobserved"),
            ({"missing":room.ROOM_TIMER},"room_second_timer_unobserved"),
            ({"missing":room.ROOM_PC},"room_ordinary_wait_unobserved"),
            ({"optics":"letter"},"room_art_unobserved"),
            ({"optics":"black"},"room_art_unobserved"),
            ({"optics":"no_panel"},"room_panel_unobserved"),
            ({"optics":"panel_only"},"room_art_unobserved"),
            ({"stale":True},"room_capture_clock"),
            ({"bad_input":True},"room_input_unverified"),
            ({"retro":True},"room_state_regressed"),
        ):
            r=Model(**options)
            with self.subTest(options=options):
                self.assertEqual(r.run(),{"status":"NOT_RUN","stage":stage})
                self.assertEqual(r.clicks,1)
        r=Model()
        r.old=Image.new("RGB",(640,480))
        self.assertEqual(r.run(),{"status":"NOT_RUN","stage":"room_novel_wait_unobserved"})
        self.assertEqual(r.clicks,0)

    def test_source_state_requires_pinned_coherent_native_code(self):
        for pc, kind, expected in (
            (718,1,718),(720,0,720),(726,0,None),(736,0,736),(748,0,None),
            (750,0,750),(758,0,758),(790,0,None),(790,1,790),(792,1,None),
        ):
            with self.subTest(pc=pc,kind=kind):
                _,vm,code,fields,pins=fixture.NativeStoryFixture().fixture(1,pc,kind,0)
                read=lambda a,_: fields.get(a,b"")
                with patch.object(native,"CODE_PIN",pins):
                    self.assertEqual(room.stamp_state(read),expected)
                    orig=fields[code]
                    fields[code]=bytes(len(orig))
                    self.assertIsNone(room.stamp_state(read))
                    fields[code]=orig
                    fields[vm+0x68]=struct.pack("<I",pc+2)
                    self.assertIsNone(room.stamp_state(read))

    def test_bounded_receipt_rejects_claims_from_last_letter_or_unknown_stage(self):
        with tempfile.TemporaryDirectory() as folder:
            path=Path(folder)/"report.json"
            for row,truth in (
                ({"status":"OBSERVED","stage":room.SUCCESS},True),
                ({"status":"OBSERVED","stage":room.SUCCESS,"media":"raw"},False),
                ({"status":"NOT_RUN","stage":"room_commit_unobserved"},True),
                ({"status":"NOT_RUN","stage":"last_letter_timer_unobserved","expected_pc":718},True),
                ({"status":"NOT_RUN","stage":"room_ordinary_optics_unobserved","pc":790},False),
                ({"status":"OBSERVED","stage":"a01_prefix_through_718"},False),
            ):
                path.write_text(json.dumps(row))
                self.assertEqual(room.published(2,path,read_report),row if truth else None)
                self.assertIsNone(room.published(0,path,read_report))
