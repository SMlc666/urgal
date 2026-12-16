"""Generated PC444 intervention controls; no original inputs, assets or display."""
from contextlib import nullcontext
from unittest import TestCase
from unittest.mock import patch

from PIL import Image, ImageDraw

import opening_letter_x11 as action
from opening_escape_stable import NS_MS, Unobserved
from opening_letter_route import State
from opening_story_clear import CONTROLS, INK, LABEL, HeldRefusal, held_pixels, observe, valid_receipt
from test_opening_story_clear import pictures, shot, span
from test_opening_story_prefix import Route
from opening_story_prefix import PrefixRefusal, _run
from native_story_trigger import EXTENDED_WAITS
from xrecord_escape import EdgePair, KeyReceipt, KEY_PRESS, KEY_RELEASE


class LongClearTests(TestCase):
    def setUp(self):
        self.ink, self.clear = pictures()
        self.wait = State(444, "wait", (520, 240))
        ImageDraw.Draw(self.ink).rectangle((520, 240, 533, 249), fill=240)
        self.before = shot(0, 5, self.ink, self.wait, self.wait)
        self.down, self.up = span(10, 12), span(230, 233)

    def series(self, *, old):
        image, label = (self.ink, self.wait) if old else (self.clear, LABEL)
        return [shot(n, n+4, image, label, label) for n in (18, 42, 66, 90, 114, 138, 162, 186, 207)]

    def result(self, *, old):
        frames = self.series(old=old)
        held = held_pixels(self.before, self.down, self.up, frames)
        now = 240 * NS_MS
        def sleep(seconds):
            nonlocal now
            now += round(1000*seconds)*NS_MS
        def sample():
            start = now//NS_MS
            sleep(.002)
            return shot(start, start+2, self.clear)
        return observe(self.before, self.down, self.up, [*frames, shot(235, 237, self.clear)],
                       sample, lambda: None, clock=lambda: now, sleep=sleep, held=held)

    def test_retained_late_vs_erased_late_with_independent_pixels_and_bounds(self):
        for old, kind, relation in ((True, "old_ink", "after_release"), (False, "erased", "held")):
            with self.subTest(kind=kind):
                row = self.result(old=old)
                self.assertEqual((row["late_held_pixels"], row["relation"]), (kind, relation))
                self.assertTrue(valid_receipt(row, long_hold=True))
                self.assertFalse(valid_receipt(row))  # Not credited by the standard mode.
                self.assertFalse(valid_receipt(dict(row, late_held_pixels="forged"), long_hold=True))
                self.assertFalse(valid_receipt(dict(row, first_sample_from_down_ms=[0,1]), long_hold=True))

    def test_coverage_refusal_names_the_actual_gate(self):
        series = self.series(old=True)
        side_fade = self.clear.copy()
        side_fade.paste(90,CONTROLS[0])
        central_fade = self.clear.copy()
        central_fade.paste(95,INK)
        no_marker = self.ink.copy()
        no_marker.paste(70,(520,240,540,260))
        no_ink = self.clear.copy()
        ImageDraw.Draw(no_ink).rectangle((520,240,533,249),fill=240)
        bad = {
            "sample_count": series[:3],
            "sample_width": [shot(18,59,self.ink,self.wait,self.wait), *series[2:]],
            "sample_gap": series[:1]+series[5:],
            "sample_order": [*series[:-1], shot(232,234,self.ink,self.wait,self.wait)],
            "late_count": series[:5],
            "late_spacing": [*series[:-1], shot(195,199,self.ink,self.wait,self.wait)],
            "tail_gap": [*series[:6], shot(156,160,self.ink,self.wait,self.wait)],
            "typed_window": [*series[:-1], shot(207,211,self.ink,self.wait,State(424,"wait",self.wait.book))],
            "image_geometry": [*series[:-1], shot(207,211,Image.new("L",(10,10)),LABEL,LABEL)],
            "center_art": [*series[:-1], shot(207,211,central_fade)],
            "side_art": [*series[:-1], shot(207,211,side_fade)],
            "clear_ink": [*series[:-1], shot(207,211,self.ink)],
            "wait_marker": [*series[:-1], shot(207,211,no_marker,self.wait,self.wait)],
            "wait_ink": [*series[:-1], shot(207,211,no_ink,self.wait,self.wait)],
            "late_disagrees": [*series[:-1], shot(207,211,self.clear)],
            "ink_reappeared": [shot(18,22,self.clear), *series[1:]],
        }
        for reason, frames in bad.items():
            with self.subTest(reason=reason), self.assertRaises(HeldRefusal) as caught:
                held_pixels(self.before, self.down, self.up, frames)
            self.assertEqual(caught.exception.reason,reason)
        with self.assertRaises(HeldRefusal) as caught:
            held_pixels(self.before, self.down, span(228,230), series)
        self.assertEqual(caught.exception.reason,"edge_duration")
        bright = self.ink.point(lambda value: max(value,180))
        bright_series = [shot(f.acquisition.interval.begin//NS_MS,f.acquisition.interval.end//NS_MS,
                              bright,self.wait,self.wait) for f in series]
        with self.assertRaises(HeldRefusal) as caught:
            held_pixels(shot(0,5,bright,self.wait,self.wait),self.down,self.up,bright_series)
        self.assertEqual(caught.exception.reason,"center_reference")

    def test_whole_route_dispatches_long_hold_only_at_target_and_never_again(self):
        for old in (True, False):
            with self.subTest(old=old):
                route = Route(extend=True)
                route.images[444] = self.wait, self.ink
                previous = []
                def ordinary(approve, **options):
                    self.assertEqual(options, {})
                    previous.append(route.plan[route.cursor])
                    return route.click(approve)
                def long(approve):
                    pre = approve()
                    previous.append(route.plan[route.cursor])
                    base = route.now//NS_MS + 1
                    frames = []
                    for n in (8, 32, 56, 80, 104, 128, 152, 176, 197):
                        state = self.wait if old else LABEL
                        image = self.ink if old else self.clear
                        frames.append(shot(base+n,base+n+4,image,state,state))
                    route.now = (base+228)*NS_MS
                    return pre, (span(base,base+2),span(base+220,base+223)), frames, shot(
                        base+225,base+227,self.clear)
                def clear():
                    begin = route.now//NS_MS
                    route.sleep(.002)
                    return shot(begin,begin+2,self.clear)
                row = _run(route.sample,ordinary,lambda:None,clock=lambda:route.now,
                           sleep=route.sleep,clear_sample=clear,stop_at_clear=True,hold_click=long)
                self.assertEqual(previous,list(EXTENDED_WAITS))
                self.assertEqual(row["status"],"OBSERVED")
                self.assertEqual(row["erase"]["late_held_pixels"],"old_ink" if old else "erased")

    def test_refusal_after_proven_pair_only_and_no_retry(self):
        for input_failed in (False,True):
            route = Route(extend=True)
            route.images[444] = self.wait,self.ink
            calls = []
            def hold(approve):
                pre = approve()
                calls.append("hold")
                if input_failed:
                    raise Unobserved("input_scope")
                start = route.now//NS_MS+1
                route.now = (start+226)*NS_MS
                return pre, (span(start,start+2),span(start+220,start+223)), [], shot(
                    start+224,start+226,self.clear)
            def after():
                self.fail("refused input must not reach the erase observer")
            with self.subTest(input_failed=input_failed), self.assertRaises(PrefixRefusal) as caught:
                _run(route.sample,route.click,lambda:None,clock=lambda:route.now,sleep=route.sleep,
                     clear_sample=after,stop_at_clear=True,hold_click=hold)
            self.assertEqual(calls,["hold"])
            self.assertEqual(caught.exception.expected_pc,444)
            self.assertEqual(caught.exception.held_reason,None if input_failed else "sample_count")
            self.assertEqual(str(caught.exception),"story_prefix_ownership" if input_failed
                             else "story_clear_held_coverage")

    def test_short_bogus_duplicate_wrong_receiver_and_unarmed_cleanup_fail_pair(self):
        def edge(kind, tick, *, window=11):
            return KeyReceipt(10, window, 12, 1, kind, tick)
        def pair(cls, *, ticks=220, wrong=False, duplicate=False, armed=True):
            result = cls()
            self.assertTrue(result.arm(KEY_PRESS, 10*NS_MS))
            result.event(edge(KEY_PRESS, 100), 12*NS_MS)
            if duplicate:
                result.event(edge(KEY_PRESS, 101), 13*NS_MS)
            elif armed:
                self.assertTrue(result.arm(KEY_RELEASE, 230*NS_MS))
            result.event(edge(KEY_RELEASE, 100+ticks, window=22 if wrong else 11), 233*NS_MS)
            return result.result()
        self.assertEqual(pair(action._LongHoldPair), (self.down, self.up))
        self.assertIsNone(pair(EdgePair))
        for options in ({"ticks": 60}, {"wrong": True}, {"duplicate": True}, {"armed": False}):
            self.assertIsNone(pair(action._LongHoldPair, **options))

    def actuate_generated(self, *, duration=2, lose=False, prepare_delay=0,
                          port=False, direct_delay=0, direct_failure=False):
        from opening_first_route import OwnedOpeningWindow
        now, calls, pieces = [10*NS_MS], [], []
        class Mouse:
            error = False
            def pump(self, deadline):
                now[0] = max(now[0],deadline)
            def check_clear(self, *, focus):
                assert focus
            def check_button(self, held):
                assert not held
            def check_held_focus(self):
                if lose and now[0] >= 220*NS_MS:
                    raise Unobserved("input_scope")
            def send(self, kind):
                calls.append(("eligible",kind))
                t=now[0]
                self.pair.arm(kind,t)
                now[0]+=2*NS_MS
                self.pair.event(KeyReceipt(10,11,12,1,kind,t//NS_MS),now[0])
                return t
            def _send_unchecked(self, kind):
                calls.append(("cleanup",kind))
        def sample():
            start=now[0]//NS_MS
            width=duration if type(duration) is int else duration[min(len(pieces),len(duration)-1)]
            now[0]+=width*NS_MS
            pieces.append(start)
            return shot(start,start+width,self.ink,self.wait,self.wait)
        checks = [0]
        def scope(_):
            checks[0] += 1
            if checks[0] == 2:
                now[0] += prepare_delay * NS_MS
        window = object.__new__(OwnedOpeningWindow) if port else None
        if port:
            window.role,window.depth = "port",24
        direct_log = []
        class Direct:
            def __init__(self, _):
                direct_log.append(("setup",now[0]))
                now[0] += NS_MS
            def check(self):
                direct_log.append(("guard",now[0]))
                now[0] += direct_delay*NS_MS
                if direct_failure:
                    raise Unobserved("input_scope")
        with patch.object(action.time, "monotonic_ns", lambda:now[0]), \
                patch.object(action, "recorder", lambda *a,**k:nullcontext(Mouse())), \
                patch.object(action, "record_scope", scope), patch.object(action,"_PortReleaseScope",Direct):
            run = lambda: action.actuate_story_clear_hold(window,lambda:self.before,lambda:None,sample)
            if lose or direct_failure:
                with self.assertRaisesRegex(Unobserved,"input_scope"):
                    run()
                result = None
            elif prepare_delay and not port:
                with self.assertRaises(action.StoryClearTimingRefusal) as caught:
                    run()
                self.assertEqual(caught.exception.reason,"release_preparation_limit")
                result = None
            else:
                result = run()
        self.assertEqual(calls,[("eligible",KEY_PRESS),("eligible" if result else "cleanup",KEY_RELEASE)])
        if port:
            self.assertEqual(checks[0],1)  # No subprocess-backed check at release.
            self.assertEqual([what for what,_ in direct_log],["setup","guard"])
            if result:
                _,(down,up),_,_ = result
                self.assertLessEqual(direct_log[0][1],down.begin)
                self.assertEqual(direct_log[1][1]-down.begin,220*NS_MS)
                self.assertEqual(up.begin-direct_log[1][1],direct_delay*NS_MS)
        else:
            self.assertEqual(direct_log,[])
        return result,pieces

    def test_actual_actuator_sends_one_pair_or_cleanup_only_on_failed_focus(self):
        for lose in (False, True):
            with self.subTest(lost=lose):
                result,pieces = self.actuate_generated(lose=lose)
                self.assertGreaterEqual(len(pieces),8)
                if result is not None:
                    _, (down,up), frames, after = result
                    self.assertEqual(held_pixels(self.before,down,up,frames),"old_ink")
                    self.assertGreaterEqual(after.acquisition.interval.begin,up.end)

    def test_slow_acquisitions_still_leave_a_verified_gap_before_next_sample(self):
        for durations in (15, 24, (35,35,35,35,15)):
            with self.subTest(durations=durations):
                (before,(down,up),frames,_),_ = self.actuate_generated(duration=durations)
                spans = [row.acquisition.interval for row in frames]
                self.assertTrue(all(b.begin-a.end >= 12*NS_MS for a,b in zip(spans,spans[1:])))
                self.assertEqual(up.begin-down.begin,220*NS_MS)
                self.assertEqual(held_pixels(before,down,up,frames),"old_ink")

    def test_exact_port_release_guard_reuses_connection_and_times_out_closed(self):
        old,_ = self.actuate_generated(prepare_delay=41)
        self.assertIsNone(old)
        faster,_ = self.actuate_generated(port=True,prepare_delay=41,direct_delay=4)
        before,(down,up),frames,_ = faster
        self.assertEqual(up.begin-down.begin,224*NS_MS)
        self.assertEqual(held_pixels(before,down,up,frames),"old_ink")
        lost,_ = self.actuate_generated(port=True,direct_delay=4,direct_failure=True)
        self.assertIsNone(lost)

    def test_long_acquisitions_without_two_late_samples_are_still_refused(self):
        (before,(down,up),frames,_),_ = self.actuate_generated(duration=39)
        self.assertEqual(up.begin-down.begin,220*NS_MS)
        with self.assertRaises(HeldRefusal) as caught:
            held_pixels(before,down,up,frames)
        self.assertEqual(caught.exception.reason,"late_count")

    def test_timing_reason_identifies_release_preparation_and_not_cleanup_evidence(self):
        result,_ = self.actuate_generated(prepare_delay=41)
        self.assertIsNone(result)

    def test_timing_reason_names_observer_gate_only_for_long_hold(self):
        cases = {
            "sample_width": (shot(15,71,self.clear),100,None),
            "sample_order": (shot(11,14,self.clear),100,None),
            "sample_gap": (shot(133,134,self.clear),200,None),
            "sample_future": (shot(45,55,self.clear),54,None),
            "sample_deadline": (shot(50,54,self.clear),100,52*NS_MS),
        }
        for reason,(bracket,now,deadline) in cases.items():
            for held in ("old_ink",None):
                with self.subTest(reason=reason,held=held), self.assertRaises(Unobserved) as caught:
                    observe(self.before,self.down,self.up,[bracket],lambda:None,lambda:None,
                            clock=lambda:now*NS_MS,sleep=lambda _:None,deadline_ns=deadline,held=held)
                self.assertEqual(str(caught.exception),action.TIMING_STAGE)
                self.assertEqual(getattr(caught.exception,"reason",None),reason if held else None)

    def test_receipt_relation_change_and_defensive_bounds_have_separate_reasons(self):
        series = self.series(old=True)
        series[-2] = shot(186,190,self.clear)
        series[-1] = shot(207,211,self.clear)
        held = held_pixels(self.before,self.down,self.up,series)
        self.assertEqual(held,"erased")
        later = [*series, shot(234,237,None,None,None),
                 shot(250,253,self.clear), shot(287,290,self.clear)]
        with self.assertRaises(action.StoryClearTimingRefusal) as caught:
            observe(self.before,self.down,self.up,later,lambda:None,lambda:None,
                    clock=lambda:300*NS_MS,sleep=lambda _:None,held=held)
        self.assertEqual(caught.exception.reason,"receipt_edge_relation")
        with self.assertRaises(action.StoryClearTimingRefusal) as caught:
            observe(self.before,self.down,span(100,102),
                    [shot(105,108,self.clear),shot(145,148,self.clear)],lambda:None,lambda:None,
                    clock=lambda:300*NS_MS,sleep=lambda _:None,held="old_ink")
        self.assertEqual(caught.exception.reason,"receipt_bounds")

    def test_detached_post_up_bracket_refuses_without_optical_credit(self):
        route = Route(extend=True)
        route.images[444] = self.wait,self.ink
        def hold(approve):
            pre = approve()
            start = route.now//NS_MS+1
            route.now = (start+226)*NS_MS
            return pre, (span(start,start+2),span(start+220,start+223)), [], shot(
                start+221,start+224,self.clear)
        with self.assertRaises(PrefixRefusal) as caught:
            _run(route.sample,route.click,lambda:None,clock=lambda:route.now,sleep=route.sleep,
                 clear_sample=lambda:self.fail("unverified erase"),stop_at_clear=True,hold_click=hold)
        self.assertEqual((caught.exception.expected_pc,caught.exception.timing_reason),
                         (444,"post_release_order"))


class HoldScope(TestCase):
    def test_held_refusal_cannot_be_exposed_as_a_short_or_original_only_prefix(self):
        import hosted_story_clear_pair as pair
        import opening_story_prefix as prefix
        row = {"status": "NOT_RUN", "stage": "story_clear_held_coverage", "expected_pc": 444,
               "held_reason": "sample_width"}
        self.assertIsNone(prefix.validate_row(row, clear=True))
        self.assertFalse(pair.valid_side(row))
        self.assertTrue(pair.valid_side(row, long_hold=True))
        self.assertFalse(pair.valid_side(dict(row, held_reason="/tmp/frame"), long_hold=True))
        self.assertFalse(pair.valid_side(dict(row, expected_pc=424), long_hold=True))
        self.assertFalse(pair.valid_side(dict(row, stage="story_prefix_ownership"), long_hold=True))
        self.assertFalse(pair.valid_side({k:v for k,v in row.items() if k != "held_reason"}, long_hold=True))

    def test_timing_reason_is_allowlisted_only_on_matched_long_hold_refusal(self):
        import hosted_story_clear_pair as pair
        import opening_story_prefix as prefix
        old = {"status":"NOT_RUN","stage":action.TIMING_STAGE,"expected_pc":444}
        row = dict(old,timing_reason="release_preparation_limit")
        self.assertTrue(pair.valid_side(old))
        self.assertTrue(pair.valid_side(old,long_hold=True))
        self.assertEqual(prefix.validate_row(old,clear=True),old)
        self.assertIsNone(prefix.validate_row(row,clear=True))
        self.assertFalse(pair.valid_side(row))
        self.assertTrue(pair.valid_side(row,long_hold=True))
        for bad in (dict(row,expected_pc=424),dict(row,timing_reason="/tmp/frame"),
                    dict(row,stage="story_prefix_ownership"),dict(row,held_reason="sample_width")):
            self.assertFalse(pair.valid_side(bad,long_hold=True))
