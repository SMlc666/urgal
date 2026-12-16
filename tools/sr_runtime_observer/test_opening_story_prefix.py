import unittest
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from PIL import Image, ImageDraw
from native_story_trigger import CLEAR_WAITS, EXTENDED_WAITS, PREFIX_WAITS
from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved
from opening_letter_route import (Bracket, INTERLUDE_ACTIONS, INTERLUDE_CLOSE,
                                  INTERLUDE_TEXT, State)
from hosted_opening import read_report
import opening_story_prefix as prefix
from opening_story_prefix import _run


def frame(pc, label=True):
    if pc == 174:
        image = Image.new("RGB", (640, 480))
        draw = ImageDraw.Draw(image)
        for area in (INTERLUDE_CLOSE, INTERLUDE_ACTIONS):
            draw.rectangle(area, fill=(5, 55, 100))
            draw.rectangle((area[0], area[1], area[0]+4, area[1]+4), fill=(255, 255, 255))
        draw.rectangle(INTERLUDE_TEXT, fill=(255, 255, 255))
        return State(pc, "interlude"), image if label else Image.new("RGB", image.size)
    book = (520, 72)
    image = Image.new("L", (640, 480))
    if label:
        ImageDraw.Draw(image).rectangle((520, 72, 539, 91), fill=255)
    return State(pc, "wait", book), image


class Route:
    def __init__(self, behavior=None, *, extend=False):
        self.now = 1_000 * NS_MS
        self.cursor = 0
        self.approved = 0
        self.behavior = behavior
        self.during_approval = False
        self.extend = extend
        self.plan = EXTENDED_WAITS if extend else PREFIX_WAITS
        self.images = {pc: frame(pc, behavior != "dark") for pc in self.plan}

    def sleep(self, seconds):
        self.now += round(seconds * 1000) * NS_MS

    def sample(self):
        state, image = self.images[self.plan[self.cursor]]
        start = self.now
        self.sleep(.001)
        if self.during_approval and self.behavior == "ownership":
            raise Unobserved("input_scope")
        after = None if (self.behavior == "torn" and self.cursor == 2) else state
        return Bracket(Acquired(Interval(start, self.now), image), state, after)

    def click(self, approve):
        self.during_approval = True
        try:
            prior = approve()
        finally:
            self.during_approval = False
        self.approved += 1
        base = self.now + (121 if self.behavior == "stale" else 1)*NS_MS
        self.now = base + 62*NS_MS
        if self.behavior == "skip":
            self.cursor += 2
        elif self.behavior != "stuck":
            self.cursor += 1
        return prior, (Interval(base, base+NS_MS), Interval(base+61*NS_MS, self.now)), ()

    def run(self, diagnostic=None):
        return _run(self.sample, self.click, lambda: None,
                    clock=lambda: self.now, sleep=self.sleep, diagnostic_272=diagnostic, extend=self.extend)


class StoryPrefixTests(unittest.TestCase):
    def test_eight_waits_seven_paired_clicks_no_terminal_click(self):
        route = Route()
        self.assertEqual(route.run(), "a01_prefix_through_342")
        self.assertEqual(route.approved, 7)

    def test_refusals_never_actuate_again(self):
        for behavior, stage, approved, pc in (
            ("dark", "story_prefix_wait_unobserved", 0, 134),
            ("skip", "story_prefix_skipped_wait", 1, 174),
            ("torn", "story_prefix_wait_unobserved", 2, 210),
            ("stuck", "story_prefix_wait_unobserved", 1, 174),
            ("stale", "story_prefix_input_clock", 1, 134),
            ("ownership", "story_prefix_ownership", 0, 134),
        ):
            with self.subTest(behavior=behavior):
                route = Route(behavior)
                with self.assertRaisesRegex(prefix.PrefixRefusal, "^"+stage+"$") as caught:
                    route.run()
                self.assertEqual(caught.exception.expected_pc, pc)
                self.assertEqual(route.approved, approved)


    def test_callback_never_reads_memory_or_inputs_on_invalid_opening_archive(self):
        with patch.object(prefix, "opening_refs", return_value=object()), \
             patch.object(prefix.opening_pair, "inspect", side_effect=ValueError), \
             patch.object(prefix, "VirtualOpeningWindow") as window, \
             patch.object(prefix, "owned_wait") as owned:
            self.assertEqual(prefix.receipt(None, Path("/private"), None, None, None),
                             {"status": "NOT_RUN", "stage": "story_prefix_opening"})
            window.assert_not_called()
            owned.assert_not_called()


    def test_publisher_rejects_non_fixed_or_extra_fields(self):
        with TemporaryDirectory() as root:
            path = Path(root)/"report.json"
            for row, expected in (
                (prefix.OBSERVED, prefix.OBSERVED),
                ({"status": "NOT_RUN", "stage": "story_prefix_input_clock", "expected_pc": 174},
                 {"status": "NOT_RUN", "stage": "story_prefix_input_clock", "expected_pc": 174}),
                ({"status": "NOT_RUN", "stage": "story_prefix_input_clock"}, None),
                ({"status": "NOT_RUN", "stage": "story_prefix_input_clock", "expected_pc": 372}, None),
                ({"status": "NOT_RUN", "stage": "story_prefix_input_clock", "expected_pc": "174"}, None),
                ({"status": "NOT_RUN", "stage": "story_prefix_input_clock", "expected_pc": True}, None),
                ({"status": "NOT_RUN", "stage": "story_prefix_opening", "expected_pc": 134}, None),
                ({"status": "OBSERVED", "stage": "a01_prefix_through_342", "private": "/tmp/media"}, None),
                ({"status": "NOT_RUN", "stage": "/tmp/media"}, None),
                ({"status": "PASS", "stage": "full_game"}, None),
            ):
                path.write_text(json.dumps(row))
                self.assertEqual(prefix.published(2, path, read_report), expected)
                self.assertIsNone(prefix.published(0, path, read_report))


    def test_callback_publishes_only_expected_pc_on_first_stale_input(self):
        from contextlib import nullcontext
        from unittest.mock import Mock

        def stale(*_):
            return Route("stale").run()

        with patch.object(prefix, "opening_refs"), patch.object(prefix.opening_pair, "inspect"), \
             patch.dict("os.environ", {"DISPLAY": ":99"}), patch.object(prefix, "VirtualOpeningWindow"), \
             patch.object(prefix, "record_scope"), patch.object(prefix, "owned_wait", return_value=nullcontext(object())), \
             patch.object(prefix, "observe_a01_prefix", side_effect=stale):
            self.assertEqual(prefix.receipt(Mock(), Path("/private"), Path("/private/game"), Mock(pid=42), 31),
                             {"status": "NOT_RUN", "stage": "story_prefix_input_clock", "expected_pc": 134})


    def test_pc272_dark_or_missing_pixels_remain_refused_and_never_click(self):
        for optical, label in ((Image.new("L",(640,480)),"target_black_frame"),
                               (Image.new("L",(640,480),30),"target_marker_pixels_missing")):
            route=Route()
            route.images[272]=(State(272,"wait",(120,168)),optical)
            with self.assertRaisesRegex(prefix.PrefixRefusal,"story_prefix_wait_unobserved") as row:
                route.run(lambda: self.fail("typed-only probe may not replace exact optical frame"))
            self.assertEqual(route.approved,4)
            self.assertEqual(row.exception.expected_pc,272)
            self.assertEqual(row.exception.probe,{"seen":[label],"last":label})

    def test_pc272_progress_can_be_distinguished_from_stationary_prior_without_retry(self):
        for labels in (["previous_click_wait"], ["previous_click_wait","between_waits","target_other_mode"]):
            route=Route()
            route.images[272]=(None,None)
            codes=iter(labels)
            last=labels[-1]
            calls=[]
            def sample():
                calls.append(None)
                return next(codes,last)

            with self.assertRaisesRegex(prefix.PrefixRefusal,"story_prefix_wait_unobserved") as row:
                route.run(sample)
            self.assertEqual(route.approved,4)
            self.assertLessEqual(len(calls),18)
            self.assertEqual(row.exception.probe,{"seen":sorted(labels),"last":last})

    def test_pc272_probe_keeps_one_observation_near_deadline(self):
        probe = prefix.Probe272(lambda: "between_waits", 10_000 * NS_MS)
        for ms in range(0, 10_000, 25):
            state, image = (None, None) if ms < 9_500 else frame(272, False)
            bracket = Bracket(Acquired(Interval(ms * NS_MS, (ms + 1) * NS_MS), image), state, state)
            probe.take(bracket, False)
        self.assertEqual(probe.budget, 0)
        self.assertEqual(probe.result()["last"], "target_black_frame")
        self.assertEqual(probe.result()["seen"], ["between_waits", "target_black_frame"])

    def test_exact_probe_is_not_a_route_pass_or_eligible_for_other_checkpoints(self):
        with TemporaryDirectory() as root:
            path=Path(root)/"report.json"
            probe={"seen":["between_waits","target_marker_hidden"],"last":"target_marker_hidden"}
            base={"status":"NOT_RUN","stage":"story_prefix_wait_unobserved","expected_pc":272}
            for fields, good in (
                ({"pc272_probe":probe},True),
                ({"expected_pc":270,"pc272_probe":probe},False),
                ({"expected_pc":302,"pc272_probe":probe},False),
                ({"status":"OBSERVED","pc272_probe":probe},False),
                ({"pc272_probe":dict(probe,last="vm_unverified")},False),
                ({"pc272_probe":dict(probe,seen=["between_waits","/tmp/frame"])},False),
                ({"pc272_probe":dict(probe,ms=12)},False),
            ):
                row=dict(base,**fields)
                path.write_text(json.dumps(row))
                self.assertEqual(prefix.published(2,path,read_report),row if good else None)


    def test_pc272_source_budget_fits_53_cells_but_not_a_cached_or_unstable_frame(self):
        # Keep the native source timing independent from the production
        # threshold. 53 cells x 5 30Hz ticks, rounded up to milliseconds.
        nominal_ms=(53*5*1000+29)//30

        class DelayedRoute(Route):
            def __init__(self, late=False):
                super().__init__()
                self.late=late
                self.eligible_at=0

            def click(self, approve):
                before, pair, frames=super().click(approve)
                if self.cursor == 4:
                    down,up=pair
                    # Normal reveal starts on down. The forced-late control
                    # shows a valid-looking marker but less than 80ms remains.
                    self.eligible_at=(up.end+9_960*NS_MS if self.late
                                      else down.begin+nominal_ms*NS_MS)
                return before, pair, frames

            def sample(self):
                if self.cursor == 4 and self.now < self.eligible_at:
                    start=self.now
                    self.sleep(.001)
                    return Bracket(Acquired(Interval(start,self.now),None),None,None)
                return super().sample()

        old=DelayedRoute()
        with patch.object(prefix,"PC272_WAIT_MS",8500):
            with self.assertRaisesRegex(prefix.PrefixRefusal,"story_prefix_wait_unobserved") as old_row:
                old.run(lambda: "after_text_268")
        self.assertEqual((old_row.exception.expected_pc,old.approved),(272,4))

        current=DelayedRoute()
        self.assertEqual(current.run(lambda: "after_text_268"),"a01_prefix_through_342")
        self.assertEqual(current.approved,7)

        late=DelayedRoute(late=True)
        with self.assertRaisesRegex(prefix.PrefixRefusal,"story_prefix_wait_unobserved") as late_row:
            late.run(lambda: "target_unbracketed")
        self.assertEqual((late_row.exception.expected_pc,late.approved),(272,4))


    def test_extended_plan_fits_authored_ticks_and_refuses_wrong_marker_without_retry(self):
        class ExtendedRoute(Route):
            def __init__(self, wrong=False):
                super().__init__(extend=True)
                self.eligible_at=0
                self.wrong=wrong

            def click(self, approve):
                before, (down,up), samples=super().click(approve)
                pc=self.plan[self.cursor]
                # Independent source bound: number of 30Hz ticks needed by
                # each line at 5 ticks/cell. A fourth source case at 444
                # also checks there is no twelfth click.
                cells={372:34,402:30,424:21,444:12}.get(pc,0)
                self.eligible_at=down.begin + ((cells*5*1000+29)//30)*NS_MS
                return before, (down,up), samples

            def sample(self):
                if self.now < self.eligible_at:
                    lo=self.now
                    self.sleep(.001)
                    return Bracket(Acquired(Interval(lo,self.now),None),None,None)
                if self.wrong and self.plan[self.cursor] == 402:
                    st,im=frame(402,label=False)
                    lo=self.now
                    self.sleep(.001)
                    return Bracket(Acquired(Interval(lo,self.now),im),st,st)
                return super().sample()

        full=ExtendedRoute()
        self.assertEqual(full.run(),"a01_prefix_through_444")
        self.assertEqual(full.approved,11)
        wrong=ExtendedRoute(wrong=True)
        with self.assertRaisesRegex(prefix.PrefixRefusal,"story_prefix_wait_unobserved") as caught:
            wrong.run()
        self.assertEqual((caught.exception.expected_pc,wrong.approved),(402,9))

    def test_publisher_keeps_extended_scope_distinct(self):
        with TemporaryDirectory() as root:
            path=Path(root)/"report.json"
            for row, old_ok, next_ok in (
                (prefix.OBSERVED,True,False),
                (prefix.OBSERVED_EXTENDED,False,True),
                ({"status":"NOT_RUN","stage":"story_prefix_wait_unobserved","expected_pc":444},False,True),
                ({"status":"NOT_RUN","stage":"story_prefix_wait_unobserved","expected_pc":446},False,False),
            ):
                path.write_text(json.dumps(row))
                self.assertEqual(prefix.published(2,path,read_report),row if old_ok else None)
                self.assertEqual(prefix.published(2,path,read_report,extend=True),row if next_ok else None)


    def test_clear_scope_requires_owned_clear_and_admits_no_blind_next_click(self):
        from test_opening_story_clear import pictures
        from opening_story_clear import LABEL

        class ClearRoute(Route):
            def __init__(self, *, no_ink=False, no_erase=False):
                super().__init__()
                self.plan=CLEAR_WAITS
                self.images={pc:frame(pc) for pc in self.plan}
                ink,blank=pictures()
                # The same approved frame needs both old lower-page ink and
                # the distinct live NovelWait marker.
                approved=blank.copy() if no_ink else ink.copy()
                ImageDraw.Draw(approved).rectangle((520,72,539,91),fill=255)
                self.images[444]=(State(444,"wait",(520,72)),approved)
                self.next=approved if no_erase else blank
                self.with_capture=0

            def click(self, approve, **options):
                prior,pair,_=super().click(approve)
                if options:
                    self.with_capture+=1
                    self.assert_scope(options)
                return prior,pair,()

            def assert_scope(self, options):
                assert set(options)=={"sample"} and self.plan[self.cursor]==484

            def clear_sample(self):
                lo=self.now
                self.sleep(.001)
                return Bracket(Acquired(Interval(lo,self.now),self.next),LABEL,LABEL)

            def run(self, *, stop=False):
                return _run(self.sample,self.click,lambda:None,clock=lambda:self.now,
                            sleep=self.sleep,clear_sample=self.clear_sample,stop_at_clear=stop)

        route=ClearRoute()
        result=route.run()
        self.assertEqual(result["stage"],"a01_prefix_through_536")
        self.assertEqual((route.approved,route.with_capture),(14,1))
        route=ClearRoute()
        result=route.run(stop=True)
        self.assertEqual(result["stage"],"a01_pc444_erase")
        self.assertEqual((route.approved,route.with_capture),(12,1))
        self.assertEqual(route.plan[route.cursor],484)  # no PC484 observation or click
        for changes,approved,stage in (({"no_ink":True},11,"story_clear_old_ink_unobserved"),
                                       ({"no_erase":True},12,"story_clear_optical_unobserved")):
            route=ClearRoute(**changes)
            with self.assertRaisesRegex(prefix.PrefixRefusal,"^"+stage+"$") as caught:
                route.run()
            self.assertEqual((caught.exception.expected_pc,route.approved),(444,approved))

    def test_publisher_requires_bounded_clear_receipt_only_in_the_clear_scope(self):
        with TemporaryDirectory() as root:
            path=Path(root)/"report.json"
            good={"status":"OBSERVED","stage":"a01_prefix_through_536","erase":{
                "first_sample_from_down_ms":[8,14], "first_sample_from_up_ms":[-48,-41], "relation":"held"}}
            for row,eligible in (
                (good,True), (prefix.OBSERVED_EXTENDED,False),
                (dict(good,erase=dict(good["erase"],relation="after_release")),False),
                ({"status":"NOT_RUN","stage":"story_clear_optical_unobserved","expected_pc":444},True),
                ({"status":"NOT_RUN","stage":"story_clear_optical_unobserved","expected_pc":484},False),
            ):
                path.write_text(json.dumps(row))
                self.assertEqual(prefix.published(2,path,read_report,clear=True),row if eligible else None)
                self.assertIsNone(prefix.published(2,path,read_report) if row!=prefix.OBSERVED else None)
