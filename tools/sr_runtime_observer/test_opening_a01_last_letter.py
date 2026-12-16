"""Generated controls for the terminal original letter-only plan."""
import json
from pathlib import Path
import struct
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image, ImageDraw

from hosted_opening import read_report
import native_story_trigger as native
from opening_escape_stable import Acquired, Interval, NS_MS
from opening_letter_route import Bracket, State
import test_native_story_trigger as fixture
from opening_a01_last_letter import ERASES, PLAN, SCOPE_MS, TIMER, WAITS, published, run, stamp_state


class Route:
    def __init__(self, *, bad_ink=None, bad_clear=None, bad_timer=False, stale_timer=False, late_marker=None):
        self.now = 0
        self.approved = []
        self.bad_ink, self.bad_clear = bad_ink, bad_clear
        self.bad_timer, self.stale_timer = bad_timer, stale_timer
        self.late_marker = late_marker
        self.pos = 0
        self.timer_captures = 0
        self.blank = Image.new("L",(640,480),70)

    def sleep(self, seconds):
        self.now += round(seconds*1000)*NS_MS

    def bracket(self, image, label, *, stale=False):
        lo = self.now
        self.sleep(.004)
        back = 10*NS_MS if stale else 0
        return Bracket(Acquired(Interval(lo-back,self.now-back),image),label,label)

    def sample_wait(self):
        pc = WAITS[self.pos]
        state = State(pc,"wait",(520,72))
        frame = self.blank.copy()
        draw = ImageDraw.Draw(frame)
        if pc != self.late_marker:
            draw.rectangle((520,72,535,85),fill=240)
        if pc in ERASES and pc != self.bad_ink:
            _, y, _, _ = ERASES[pc].area
            for x in (87,161,310):
                for yy in (y+1,y+12):
                    draw.rectangle((x,yy,x+12,yy+4),fill=235)
        return self.bracket(frame,state)

    def sample_erase(self, spec):
        self.assert_owned(spec.opcode_pc)
        label = ERASES[648 if spec.opcode_pc == 536 else 536].label if self.bad_clear == spec.opcode_pc else spec.label
        return self.bracket(self.blank,label)

    def assert_owned(self, pc):
        assert self.approved[-1] == pc

    def sample_timer(self):
        self.assert_owned(688)
        self.timer_captures += 1
        stamp = None if self.bad_timer else ("timer",TIMER.parked_pc)
        return self.bracket(None,stamp,stale=self.stale_timer)

    def click(self, approve, **options):
        before=approve()
        pc = WAITS[self.pos]
        assert pc != 718
        assert bool(options) == (pc in ERASES)
        self.approved.append(pc)
        self.pos += 1
        down=Interval(self.now,self.now+2*NS_MS)
        self.sleep(.06)
        up=Interval(self.now,self.now+2*NS_MS)
        self.sleep(.003)
        return before,(down,up),()

    def execute(self, ceiling=SCOPE_MS):
        return run(self.sample_wait,self.sample_erase,self.sample_timer,self.click,lambda:None,
                   clock=lambda:self.now,sleep=self.sleep,outer_limit=ceiling*NS_MS)


class LastLetterTests(unittest.TestCase):
    def test_fixed_plan_clicks_seven_waits_never_during_timer_or_at_terminal(self):
        self.assertEqual(WAITS,(536,556,596,626,648,668,688,718))
        self.assertEqual([s.text_cells for s in PLAN],[6,55,48,16,19,10,5])
        self.assertLess(sum(s.budget_ms for s in PLAN),SCOPE_MS)
        route=Route()
        row=route.execute()
        self.assertEqual(row["stage"],"a01_prefix_through_718")
        self.assertEqual(route.approved,list(WAITS[:-1]))
        self.assertEqual(set(row["erases"]),{"536","648"})
        self.assertGreaterEqual(route.timer_captures,2)
        self.assertEqual(row["timer_696"],"parked_observed")

    def test_optics_timer_stale_clocks_and_wrong_marker_stop_without_next_gesture(self):
        for options, stage, pc, clicks in (
            ({"bad_ink":536},"story_clear_old_ink_unobserved",536,[]),
            ({"bad_clear":536},"story_clear_optical_unobserved",536,[536]),
            ({"bad_clear":648},"story_clear_optical_unobserved",648,[536,556,596,626,648]),
            ({"bad_timer":True},"last_letter_timer_unobserved",718,list(WAITS[:-1])),
            ({"stale_timer":True},"last_letter_clock",718,list(WAITS[:-1])),
            ({"late_marker":596},"last_letter_wait_unobserved",596,[536,556]),
        ):
            with self.subTest(options=options):
                route=Route(**options)
                self.assertEqual(route.execute(),{"status":"NOT_RUN","stage":stage,"expected_pc":pc})
                self.assertEqual(route.approved,clicks)
        route=Route()
        self.assertEqual(route.execute(ceiling=40)["status"],"NOT_RUN")
        self.assertFalse(route.approved)

    def test_native_source_pin_requires_exact_wait_types_and_coherent_code_lease(self):
        for pc,kind,pending,expected in (
            (536,1,0,("wait",536)),(536,0,0,None),(554,0,0,("erase",536)),
            (666,0,0,("erase",648)),(666,0,1,None),
            (696,1,0,None),(698,0,0,("timer",698)),(700,0,0,None),
            (718,1,0,("wait",718)),(720,1,0,None),
        ):
            with self.subTest(pc=pc,kind=kind):
                _,vm,code,fields,pins=fixture.NativeStoryFixture().fixture(1,pc,kind,pending)
                read=lambda a,_:fields.get(a,b"")
                with patch.object(native,"CODE_PIN",pins):
                    self.assertEqual(stamp_state(read),expected)
                    orig=fields[code]
                    fields[code]=bytes(len(orig))
                    self.assertIsNone(stamp_state(read))
                    fields[code]=orig
                    fields[vm+0x68]=struct.pack("<I",pc+2)
                    self.assertIsNone(stamp_state(read))

    def test_terminal_publication_needs_both_erases_and_typed_timer(self):
        good=Route().execute()
        with tempfile.TemporaryDirectory() as folder:
            path=Path(folder)/"report.json"
            for row, ok in (
                (good,True), (dict(good, timer_696=False),False),
                (dict(good, erases={"536":good["erases"]["536"]}),False),
                (dict(good, media="/tmp/evidence"),False),
                ({"status":"OBSERVED","stage":"a01_prefix_through_536","erase":good["erases"]["536"]},False),
                ({"status":"NOT_RUN","stage":"last_letter_timer_unobserved","expected_pc":718},True),
                ({"status":"NOT_RUN","stage":"last_letter_timer_unobserved","expected_pc":688},False),
            ):
                path.write_text(json.dumps(row))
                self.assertEqual(published(2,path,read_report),row if ok else None)
                self.assertIsNone(published(0,path,read_report))
