import os
from copy import deepcopy
import sys
import unittest
from unittest.mock import patch

from PIL import Image, ImageDraw

import hosted_opening as hosted
from opening_album_exit import Anchors, Interval, NS_MS, Shot, Unobserved, measure, safe_receipt
from opening_letter_x11 import ALBUM_EXIT, decode_button
from xrecord_escape import PACKET


def interval(a,b):
    return Interval(a*NS_MS,b*NS_MS)


def image(color):
    return Image.new("RGB",(640,480),color)


def painted(im,box,shade):
    out=im.copy()
    ImageDraw.Draw(out).rectangle(box,fill=shade)
    return out


class HistoricalSampleAdvisory(unittest.TestCase):
    def test_published_run_113_first_qualified_loading_bounds(self):
        from opening_album_exit import sampled_advisory, KEYS
        from opening_escape_stable import sampled_interval_separations

        # Public scalar only, run 49834943252 / job 153552685499.
        row = {"original": {"status": "OBSERVED", "first_fade_ms": [35, 92],
                            "loading_ms": [68, 125], "noise_ms": [1240, 1285],
                            "stable_title_ms": [2097, 2280]},
               "port": {"status": "OBSERVED", "first_fade_ms": [24, 52],
                        "loading_ms": [24, 52], "noise_ms": [1212, 1241],
                        "stable_title_ms": [2048, 2250]}}
        before = deepcopy(row)
        report = sampled_advisory(row, run_id="49834943252")
        self.assertEqual(report, {
            "status": "advisory", "scope": "historical_same_run",
            "source_run_id": "49834943252", "source": "hy_album_exit_x11_nosync",
            "window": "owned_app_window_optical", "anchor": "x_server_release_receipt",
            "metric_semantics": "qualified_sample_bounds_not_actual_onset",
            "comparison_status": "not_run", "current_build_status": "not_run",
            "candidates": [{"metric": "loading_ms", "original_ms": [68, 125],
                            "port_ms": [24, 52], "earlier_qualified_interval": "port",
                            "minimum_gap_ms": 16}]})
        self.assertEqual(row, before)
        self.assertIsNotNone(safe_receipt(row))  # Existing wire format unchanged.
        reverse = {"original": row["port"], "port": row["original"]}
        self.assertEqual(sampled_advisory(reverse, run_id="1")["candidates"], [
            {"metric": "loading_ms", "original_ms": [24, 52], "port_ms": [68, 125],
             "earlier_qualified_interval": "original", "minimum_gap_ms": 16}])
        overlap = deepcopy(row)
        overlap["original"]["loading_ms"] = [52, 125]  # Touching endpoint is overlap.
        self.assertIsNone(sampled_advisory(overlap, run_id="1"))
        refused = {"status": "NOT_RUN", "stage": "held_button_remains_hover",
                   "native_button": "down_with_pressed_tile",
                   "atlas_button": {"earlier_sample": "hover_tile", "held_sample": "hover_tile"},
                   "release_only": row["original"]}
        partial = {"original": refused, "port": row["port"]}
        self.assertIsNotNone(safe_receipt(partial))
        self.assertIsNone(sampled_advisory(partial, run_id="1"))
        for bad in ([True, 125], [126, 125], [68, 6001]):
            mutated = deepcopy(row)
            mutated["original"]["loading_ms"] = bad
            self.assertIsNone(sampled_advisory(mutated, run_id="1"))
        invalid = dict(row["port"], noise_ms=[None, 1241])
        self.assertIsNone(sampled_interval_separations(row["original"], invalid, KEYS))
        for run_id in (None, 1, "", "00", "١", "1/raw", "1" * 21):
            self.assertIsNone(sampled_advisory(row, run_id=run_id))


class Album(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.title = image((30,145,210))
        cls.album = image((216,200,147))
        cls.held = painted(cls.album,(485,434,511,449),(120,64,70))
        cls.hover = painted(cls.album,(485,434,511,449),(196,96,179))
        hover = painted(cls.title,(60,116,94,130),(230,210,210))
        wait = Image.new("RGB",(240,352))
        draw=ImageDraw.Draw(wait)
        for x in range(1,202,8):
            draw.rectangle((x,4,x+2,40),fill=(226,223,181))
        noise=Image.frombytes("L",(640,480),bytes((x*17+y*33)%256 for y in range(480) for x in range(640)))
        cls.anchor_inputs = (cls.title,hover,cls.album,cls.held,wait,noise.convert("RGB"))
        cls.ref=Anchors(*cls.anchor_inputs,album_hover=cls.hover)
        cls.held_shot=Shot(interval(35,43),cls.held)
        cls.wait0=cls.ref.wait0
        cls.noise=Image.composite(cls.title,cls.wait0,noise.point([
            17*min(15,max(0,m+120-240)) for m in range(256)]))

    def frames(self):
        pairs=[(67,self.held),(95,Image.blend(self.held,self.wait0,.125)),
               (125,Image.blend(self.held,self.wait0,.50)),(153,self.wait0),
               (189,self.noise),(210,self.title),(260,self.title),(310,self.title),(375,self.title)]
        return [Shot(interval(n,n+5),im) for n,im in pairs]

    def score(self,frames,held=None,up=None):
        return measure(self.ref,self.held_shot if held is None else held,interval(22,27),
                       interval(56,61) if up is None else up,frames)

    def test_held_fade_loading_noise_stable_are_independent(self):
        result=self.score(self.frames())
        self.assertEqual(result["first_fade_ms"],[6,44])
        self.assertEqual(result["noise_ms"],[92,138])
        self.assertEqual(result["status"],"OBSERVED")
        self.assertIsNotNone(safe_receipt({"original":result,"port":result}))
        unknown=deepcopy(result)
        unknown["frame"]="private pixel"
        self.assertIsNone(safe_receipt({"original":unknown,"port":result}))

    def test_unheld_direct_cut_unrelated_blend_and_missing_loading_fail(self):
        base=self.frames()
        with self.assertRaisesRegex(Unobserved,"held_button_matches_neutral"):
            self.score(base,held=Shot(interval(35,43),self.album))
        with self.assertRaisesRegex(Unobserved,"noncontiguous_capture|fade_unobserved"):
            self.score([base[0],*base[5:]])
        for position, im in ((1,image((0,0,0))),(4,Image.blend(self.wait0,self.title,.5))):
            rows=base.copy()
            rows[position]=Shot(rows[position].interval,im)
            with self.assertRaises(Unobserved):
                self.score(rows)
        no_wait=base.copy()
        for i,weight in ((1,.125),(2,.5),(3,1.0)):
            no_wait[i]=Shot(no_wait[i].interval,Image.blend(self.held,image((0,0,0)),weight))
        with self.assertRaises(Unobserved):
            self.score(no_wait)
        with self.assertRaisesRegex(Unobserved,"invalid_release_bracket"):
            self.score(base,up=interval(38,42))
        with self.assertRaisesRegex(Unobserved,"stable_title_unverified_short_cohort"):
            self.score(base[:-1])

    def test_first_held_refusal_distinguishes_capture_shape_and_button(self):
        for im, span, reason in (
            (self.held, interval(10,75), "held_acquisition_slow"),
            (image((0,0,0)), interval(35,43), "held_frame_black"),
            (self.title, interval(35,43), "held_album_unverified"),
            (self.album, interval(35,43), "held_button_matches_neutral"),
            (painted(self.album,(485,434,511,449),(80,130,155)),
             interval(35,43), "held_button_unclassified"),
        ):
            with self.subTest(reason=reason), self.assertRaisesRegex(Unobserved, reason):
                self.ref.check_held(Shot(span,im))

    def test_hover_remains_refusal_even_if_entire_release_route_would_pass(self):
        held=Shot(interval(35,43),self.hover)
        before=Shot(interval(14,19),self.hover)
        with self.assertRaisesRegex(Unobserved,"^held_button_remains_hover$"):
            self.ref.check_held(held,before,interval(22,27))
        for stale in (None, Shot(interval(64,69),self.album), Shot(interval(70,74),self.hover),
                      Shot(interval(0,1),self.hover)):
            held_later=Shot(interval(77,85),self.hover)
            with self.subTest(before=stale), self.assertRaisesRegex(
                    Unobserved,"^held_button_matches_hover$"):
                self.ref.check_held(held_later,stale,interval(70,72))
        with self.assertRaisesRegex(Unobserved,"^held_button_matches_hover$"):
            self.score(self.frames(), held=held)
        for code in ("held_button_matches_hover","held_button_remains_hover"):
            side={"status":"NOT_RUN","stage":code}
            self.assertEqual(safe_receipt({"original":side,"port":side})["original"],side)

    def test_hover_cannot_be_learned_from_live_frame_or_an_ambiguous_anchor(self):
        for hover in (None,self.album,self.held):
            ref=Anchors(*self.anchor_inputs,album_hover=hover)
            with self.assertRaisesRegex(Unobserved,"^held_button_unclassified$"):
                ref.check_held(Shot(interval(35,43),self.hover))
            ref.check_held(self.held_shot)
        cursor_only=painted(self.album,(501,445,511,449),(196,96,179))
        self.assertFalse(self.ref.exit_hover_is(cursor_only))

    def test_route_does_not_classify_held_image_before_owned_edge_receipts(self):
        from unittest.mock import Mock
        import hosted_album_exit as album

        window=Mock(grab=Mock(return_value=self.hover))
        self.enterContext(patch.object(album,"record_scope"))
        self.enterContext(patch.object(album.Window,"command"))
        self.enterContext(patch.object(album,"_page_ready"))
        ref=Mock(wraps=self.ref)
        def unverified(_window,_approve,_checkpoint,*,target, sample=None,verify_held=None):
            if target==ALBUM_EXIT:
                verify_held()
                ref.check_held.assert_not_called()
                raise Unobserved("record_unverified")
        with patch.object(album,"actuate",side_effect=unverified):
            with self.assertRaisesRegex(Unobserved,"^record_unverified$"):
                album.route(window,ref,"port",Mock())
        ref.check_held.assert_not_called()

        # A correctly ordered but *unbracketed* sample similarly cannot
        # be reported as a visual hold observation.
        def unbracketed(_window,_approve,_checkpoint,*,target,sample=None,verify_held=None):
            if target==ALBUM_EXIT:
                verify_held()
                return None,(interval(4,5),interval(6,7)),[self.held_shot]
        with patch.object(album,"actuate",side_effect=unbracketed):
            with self.assertRaisesRegex(Unobserved,"^invalid_release_bracket$"):
                album.route(window,ref,"port",Mock())
        ref.check_held.assert_not_called()

    def test_lost_held_scope_only_sends_cleanup_up_without_receipt_or_retry(self):
        from contextlib import contextmanager
        from unittest.mock import Mock
        import opening_letter_x11 as wire
        from xrecord_escape import KEY_PRESS, KEY_RELEASE

        for cause in ("window_owner", "focus"):
            with self.subTest(cause=cause):
                actions=[]
                mouse=Mock(error=False)
                mouse.send.side_effect=lambda kind: actions.append(("verified",kind)) or 0
                mouse._send_unchecked.side_effect=lambda kind: actions.append(("cleanup",kind))
                mouse.check_held_focus.side_effect=(Unobserved("input_scope") if cause=="focus" else None)
                held=Mock(side_effect=lambda: actions.append(("held",None)))
                scope=Mock(side_effect=(None,ValueError("wrong_window_owner"))
                           if cause=="window_owner" else None)

                @contextmanager
                def owned_recorder(*_args,**_kwargs):
                    yield mouse

                with (patch.object(wire,"recorder",owned_recorder),
                      patch.object(wire,"record_scope",scope),
                      patch.object(wire.time,"monotonic_ns",return_value=80*NS_MS)):
                    with self.assertRaisesRegex(Unobserved,"^input_scope$"):
                        wire.actuate(Mock(),Mock(),Mock(),target=ALBUM_EXIT,verify_held=held)
                self.assertEqual(actions,[("verified",KEY_PRESS),("held",None),("cleanup",KEY_RELEASE)])
                mouse.pair.result.assert_not_called()
                self.assertEqual(scope.call_count,2)

    def test_native_button_refusal_is_typed_and_requires_same_bracket(self):
        from unittest.mock import Mock
        import hosted_album_exit as album
        from native_album_held import Snapshot

        owned = (100,200,300)
        pre_state = Snapshot(owned,0,1,1)
        held_state = Snapshot(owned,1,1,2)
        before=Shot(interval(10,12), self.hover)
        for late, moved, detail in ((False,False,"down_with_pressed_tile"),
                                    (True,False,"unverified"),
                                    (False,True,"unverified")):
            with self.subTest(late=late,moved=moved):
                native = Mock(side_effect=[pre_state,held_state,
                              Snapshot((100,200,304),1,1,2) if moved else held_state])
                window=Mock(grab=Mock(return_value=self.hover))
                def eligible(_window,approve,_checkpoint,*,target,sample=None,verify_held=None):
                    if target==ALBUM_EXIT:
                        observed=approve()
                        verify_held()
                        return observed,(interval(22,27),interval(56,61)),[self.held_shot]

                ticks = [13,30,35,43,57 if late else 47]
                with (patch.object(album,"record_scope"), patch.object(album.Window,"command"),
                      patch.object(album,"observe_title"), patch.object(album,"_page_ready"),
                      patch.object(album,"_click_approval",return_value=before),
                      patch.object(album,"actuate",side_effect=eligible),
                      patch.object(album.time,"monotonic_ns",side_effect=[t*NS_MS for t in ticks])):
                    result=album.route(window,self.ref,"original",Mock(),native)
                self.assertEqual(result,{"status":"NOT_RUN","stage":"held_button_remains_hover",
                                         "native_button":detail})
                bare={"status":"NOT_RUN","stage":"held_button_remains_hover"}
                self.assertIsNotNone(safe_receipt({"original":result,"port":bare}))
                self.assertIsNone(safe_receipt({"original":bare,"port":result}))
                self.assertIsNone(safe_receipt({"original":dict(result,native_button="raw"),"port":bare}))
                self.assertIsNone(safe_receipt({"original":dict(result,stage="input_scope"),"port":bare}))

    def test_atlas_disagrees_without_accepting_refused_original_or_stale_early_frame(self):
        from unittest.mock import Mock
        import hosted_album_exit as album
        from opening_album_atlas import ExitAtlas
        from test_opening_album_atlas import sheet

        # Independent raw atlas maps the two colors oppositely to the
        # composed reference on purpose. Reporting it cannot grant parity.
        raw_atlas=sheet((120,64,70),(196,96,179))
        ref=Anchors(*self.anchor_inputs, album_hover=self.hover,
                    exit_atlas=ExitAtlas(raw_atlas, ALBUM_EXIT))
        before=Shot(interval(10,12), self.hover)
        for first, earlier in ((Shot(interval(28,31),self.held),"hover_tile"),
                                (Shot(interval(24,31),self.held),"unverified"),
                                (Shot(interval(28,31),self.title),"unverified"),
                                (None,"unverified")):
            with self.subTest(earlier=earlier, first=first):
                window=Mock(grab=Mock(return_value=self.hover))
                def eligible(_window,approve,_checkpoint,*,target,sample=None,verify_held=None):
                    if target==ALBUM_EXIT:
                        observed=approve()
                        verify_held()
                        raw=[self.held_shot] if first is None else [first,self.held_shot]
                        return observed,(interval(22,27),interval(56,61)),raw
                with (patch.object(album,"record_scope"), patch.object(album.Window,"command"),
                      patch.object(album,"observe_title"), patch.object(album,"_page_ready"),
                      patch.object(album,"_click_approval",return_value=before),
                      patch.object(album,"actuate",side_effect=eligible),
                      patch.object(album.time,"monotonic_ns",side_effect=[35*NS_MS,43*NS_MS])):
                    result=album.route(window,ref,"original",Mock())
                self.assertEqual(result["status"],"NOT_RUN")
                self.assertEqual(result["stage"],"held_button_remains_hover")
                self.assertEqual(result["atlas_button"],{"earlier_sample":earlier,"held_sample":"pressed_tile"})
                bare={"status":"NOT_RUN","stage":"held_button_remains_hover"}
                self.assertIsNotNone(safe_receipt({"original":result,"port":bare}))
                self.assertIsNone(safe_receipt({"original":bare,"port":result}))
                bad=dict(result, atlas_button={"earlier_sample":[12,33,55],"held_sample":"pressed_tile"})
                self.assertIsNone(safe_receipt({"original":bad,"port":bare}))

    def test_hover_release_is_separate_and_requires_same_optical_source(self):
        from opening_album_atlas import ExitAtlas
        from opening_album_exit import measure_hover_release
        from test_opening_album_atlas import sheet

        ref = Anchors(*self.anchor_inputs, album_hover=self.hover, exit_atlas=ExitAtlas(
            sheet((196,96,179),(120,64,70)), ALBUM_EXIT))
        pre, early, held = [Shot(interval(a,b),self.hover) for a,b in ((10,15),(28,31),(35,43))]
        down, up = interval(22,27), interval(56,61)
        frames = self.frames()
        frames[:3] = [Shot(frame.interval, Image.blend(self.hover,self.wait0,w))
                      for frame,w in zip(frames,(0,.125,.50))]
        logical = "down_with_pressed_tile"
        score = measure_hover_release(ref,pre,early,held,down,up,frames,logical)
        self.assertEqual(score,self.score(self.frames()))
        with self.assertRaisesRegex(Unobserved,"held_button_matches_hover"):
            measure(ref,held,down,up,frames)
        changed = painted(self.hover,(12,12,28,26),(216,200,140))
        hover_conflict = painted(self.hover,(465,429,534,454),(120,64,70))
        for candidate,mode,reason in (
                (None,logical,"hover_release_source_unverified"),
                (early,"down_with_other_tile","hover_release_source_unverified"),
                (Shot(interval(23,31),self.hover),logical,"hover_release_source_unverified"),
                (Shot(early.interval,changed),logical,"hover_release_source_changed"),
                (Shot(early.interval,hover_conflict),logical,"hover_release_source_unverified")):
            with self.subTest(candidate=candidate,mode=mode), self.assertRaisesRegex(Unobserved,reason):
                measure_hover_release(ref,pre,candidate,held,down,up,frames,mode)
        with self.assertRaisesRegex(Unobserved,"noncontiguous_capture"):
            measure_hover_release(ref,pre,early,held,down,up,
                                  [Shot(interval(57,59),self.hover),*frames],logical)
        with self.assertRaisesRegex(Unobserved,"unclassified_transition"):
            measure_hover_release(ref,pre,early,held,down,up,
                [*frames[:4],Shot(frames[4].interval,image((43,51,54))),*frames[5:]],logical)
        # A forged receipt cannot bypass outer or nested provenance/type checks.
        outer = {"status":"NOT_RUN","stage":"held_button_remains_hover","native_button":logical,
                 "atlas_button":{"earlier_sample":"hover_tile","held_sample":"hover_tile"},
                 "release_only":score}
        bare = {"status":"NOT_RUN","stage":"route"}
        self.assertIsNotNone(safe_receipt({"original":outer,"port":bare}))
        self.assertIsNone(safe_receipt({"original":bare,"port":outer}))
        self.assertIsNotNone(safe_receipt({"original":dict(outer,stage="held_button_matches_hover"),"port":bare}))
        for fields in ({"native_button":"unverified"}, {"stage":"held_button_matches_neutral"},
                       {"atlas_button":{"earlier_sample":"pressed_tile","held_sample":"hover_tile"}},
                       {"release_only":dict(score, raw="secret")}, {"release_only":dict(score, noise_ms=[1,2])}):
            self.assertIsNone(safe_receipt({"original":dict(outer,**fields),"port":bare}))

    def test_hover_release_before_clock_page_and_atlas_are_independent(self):
        from opening_album_atlas import ExitAtlas
        from opening_album_exit import hover_release_source_refusal
        from test_opening_album_atlas import sheet

        ref = Anchors(*self.anchor_inputs, album_hover=self.hover, exit_atlas=ExitAtlas(
            sheet((196,96,179),(120,64,70)), ALBUM_EXIT))
        early=Shot(interval(128,131),self.hover)
        held=Shot(interval(135,143),self.hover)
        down,up=interval(122,127),interval(156,161)
        for before, reason in (
            (Shot(interval(64,67),self.hover),None),  # exact 55ms pre-end gap
            (Shot(interval(63,66),self.hover),"hover_release_before_clock_unverified"),
            (Shot(interval(65,121),self.hover),"hover_release_before_clock_unverified"),
            (Shot(interval(120,123),self.hover),"hover_release_before_clock_unverified"),
            (Shot(interval(115,119),self.title),"hover_release_before_album_unverified"),
            (Shot(interval(115,119),painted(self.album,(499,441,508,446),(196,96,179))),
             "hover_release_before_atlas_unverified")):
            with self.subTest(reason=reason):
                self.assertEqual(hover_release_source_refusal(ref,before,early,held,down,up,
                    "down_with_pressed_tile"),reason)

    def test_live_hover_only_route_uses_no_further_gesture_and_retains_refusal(self):
        from unittest.mock import Mock
        import hosted_album_exit as album
        from native_album_held import Snapshot
        from opening_album_atlas import ExitAtlas
        from test_opening_album_atlas import sheet

        # Paint composed-only swatches just above the authored tile.
        # Removing them defeats the visual pre-hover mask without altering
        # any independent source or atlas point.
        hover=painted(self.hover,(469,429,513,433),(196,96,179))
        ref = Anchors(*self.anchor_inputs, album_hover=hover, exit_atlas=ExitAtlas(
            sheet((196,96,179),(120,64,70)), ALBUM_EXIT))
        self.assertFalse(ref.exit_hover_is(self.hover))
        self.assertTrue(ref.exit_hover_is(hover))
        early, post = [Shot(interval(a,b),hover) for a,b in ((28,31),(67,72))]
        frames = self.frames()
        frames[:3] = [Shot(frame.interval, Image.blend(hover,self.wait0,w))
                      for frame,w in zip(frames,(0,.125,.50))]
        atlas_pt = ref.exit_atlas.points[0]
        slight = self.hover.copy()
        rgb = slight.getpixel(atlas_pt)
        slight.putpixel(atlas_pt,(rgb[0]+1,*rgb[1:]))
        self.assertEqual(ref.exit_atlas.classify(slight),"hover_tile")
        cursor = painted(self.hover,(499,441,508,446),(230,19,76))
        from opening_letter_x11 import ALBUM_ENTRY
        for before_image, foreign, stage, nested in (
                (hover,False,"held_button_remains_hover","OBSERVED"),
                (self.hover,False,"held_button_matches_hover","OBSERVED"),
                (cursor,False,"held_button_matches_hover","OBSERVED"),
                (slight,False,"held_button_matches_hover","hover_release_source_changed"),
                (self.held,False,"held_button_matches_hover","hover_release_before_atlas_unverified"),
                (self.hover,True,"held_button_matches_hover",None)):
            with self.subTest(foreign=foreign,nested=nested,stage=stage):
                pre=Shot(interval(10,15),before_image)
                native = Mock(side_effect=[Snapshot((4,8,12),0,1,1),
                    Snapshot((4,8,12),1,1,2), Snapshot((4,8,16 if foreign else 12),1,1,2)])
                actions=[]
                def verified(_w,approve,_checkpoint,*,target,sample=None,verify_held=None):
                    actions.append(target)
                    if target == ALBUM_EXIT:
                        before=approve()
                        verify_held()
                        return before,(interval(22,27),interval(56,61)),[early,post]
                window = Mock(grab=Mock(return_value=hover))
                with (patch.object(album,"record_scope"), patch.object(album.Window,"command"),
                      patch.object(album,"observe_title"), patch.object(album,"_page_ready"),
                      patch.object(album,"_click_approval",return_value=pre),
                      patch.object(album,"_after_release",return_value=frames) as read_only,
                      patch.object(album,"actuate",side_effect=verified),
                      patch.object(album.time,"monotonic_ns",side_effect=[t*NS_MS for t in (17,32,35,43,45)])):
                    result = album.route(window, ref, "original", Mock(), native)
                self.assertEqual(actions,[ALBUM_ENTRY,ALBUM_EXIT])
                self.assertEqual(result["status"],"NOT_RUN")
                self.assertEqual(result["stage"],stage)
                self.assertIsNotNone(safe_receipt({"original":result,"port":{"status":"NOT_RUN","stage":"route"}}))
                if nested=="OBSERVED":
                    read_only.assert_called_once()
                    self.assertEqual(result["release_only"]["status"],"OBSERVED")
                else:
                    read_only.assert_not_called()
                    self.assertEqual(result.get("release_only"), None if nested is None else
                                     {"status":"NOT_RUN","stage":nested})

    def test_port_sampling_reports_fixed_clock_faults_without_credit(self):
        down,up = interval(22,27),interval(56,61)
        base = self.frames()
        for code,pos,span in (
            ("capture_frame_too_wide",0,interval(67,123)),  # one over 55ms
            ("capture_gap_too_wide",0,interval(154,159)),  # one over 110ms after hold
            ("capture_gap_too_wide",6,interval(326,331)),  # later gap >110ms
            ("capture_clock_order",0,interval(58,59)),  # overlaps release, not hold
            ("capture_clock_order",1,interval(70,73)),  # overlaps previous sample
            ("capture_clock_order",0,interval(72,72)),
        ):
            with self.subTest(code=code, pos=pos):
                captures = base.copy()
                captures[pos] = Shot(span, captures[pos].image)
                with self.assertRaisesRegex(Unobserved,"^"+code+"$"):
                    measure(self.ref,self.held_shot,down,up,captures,port_capture=True)
                refusal={"status":"NOT_RUN","stage":code}
                self.assertIsNotNone(safe_receipt({"original":self.score(base),"port":refusal}))
                self.assertIsNone(safe_receipt({"original":refusal,"port":self.score(base)}))
        self.assertEqual(measure(self.ref,self.held_shot,down,up,base,port_capture=True),
                         self.score(base))
        late = [*base[:-1], *[Shot(interval(n,n+10),self.title) for n in range(375,6150,85)]]
        with self.assertRaisesRegex(Unobserved,"^capture_deadline$"):
            measure(self.ref,self.held_shot,down,up,late,port_capture=True)
        with self.assertRaisesRegex(Unobserved,"^noncontiguous_capture$"):
            self.score([Shot(interval(67,123),self.held),*base[1:]])

    def test_fast_post_release_sample_contains_read_time_and_owner_checks(self):
        from unittest.mock import Mock
        import hosted_album_exit as album

        for loss, grabbed in (("foreign_owner",False),("focus_after",True),
                              ("stale_authority",True),("ok",True)):
            with self.subTest(loss=loss):
                events=[]
                window=Mock(grab=Mock(side_effect=lambda: events.append("grab") or self.held))
                def check():
                    events.append("owner")
                    count=events.count("owner")
                    if loss=="foreign_owner" or (loss=="focus_after" and count==2):
                        raise ValueError("private window detail")
                def authority(_win):
                    events.append("authority")
                    if loss=="stale_authority" and events.count("authority")==2:
                        raise ValueError("private authority detail")
                owner=Mock(check=Mock(side_effect=check))
                with (patch.object(album,"record_authority",side_effect=authority),
                      patch.object(album.time,"monotonic_ns",side_effect=[67*NS_MS,72*NS_MS])):
                    if loss=="ok":
                        shot=album._port_release_shot(window,owner)
                        self.assertEqual(shot.interval,interval(67,72))
                        self.assertEqual(shot.image.tobytes(),self.held.tobytes())
                    else:
                        with self.assertRaisesRegex(Unobserved,"^input_scope$"):
                            album._port_release_shot(window,owner)
                self.assertEqual(window.grab.called,grabbed)
                self.assertFalse(window.check.called)
                self.assertEqual(events[0:2],["authority","owner"])
                if loss in ("ok","stale_authority"):
                    self.assertEqual(events,["authority","owner","grab","owner","authority"])

    def test_actuate_preserves_early_and_immediate_after_up_order_for_port(self):
        from contextlib import contextmanager
        from unittest.mock import Mock
        import opening_letter_x11 as wire
        from xrecord_escape import KEY_PRESS, KEY_RELEASE

        actions=[]
        up=interval(56,61)
        mouse=Mock(error=False)
        mouse.send.side_effect=lambda kind: actions.append(kind) or (0 if kind==KEY_PRESS else up.begin)
        mouse.pair.result.side_effect=lambda: actions.append("pair") or (interval(0,3),up)
        @contextmanager
        def owned_recorder(*_a,**_k):
            yield mouse
        window=Mock(role="port",depth=24)
        with (patch.object(wire,"record_scope"),patch.object(wire,"recorder",owned_recorder),
              patch.object(wire.time,"monotonic_ns",side_effect=[n*NS_MS for n in (0,10,40,60,65)])):
            result=wire.actuate(window,Mock(return_value="approval"),Mock(),
                sample=lambda: actions.append("early") or "early",target=ALBUM_EXIT,
                verify_held=lambda: actions.append("held"),
                sample_after=lambda: actions.append("first_after_up") or "first")
        self.assertEqual(actions,[KEY_PRESS,"early","held",KEY_RELEASE,"first_after_up","pair"])
        self.assertEqual(result,("approval",(interval(0,3),up),["early","first"]))
        for role,target in (("original",ALBUM_EXIT),("port",wire.ALBUM_ENTRY)):
            with self.subTest(role=role), self.assertRaisesRegex(Unobserved,"^input_scope$"):
                wire.actuate(Mock(role=role,depth=24),Mock(),Mock(),sample=Mock(),
                             target=target,sample_after=Mock())

    def test_port_only_route_keeps_first_post_up_sample_and_final_scope(self):
        from unittest.mock import Mock
        import hosted_album_exit as album

        first = self.frames()[0]
        owner,window=Mock(),Mock(grab=Mock(return_value=self.held))
        actions=[]
        def eligible(_window,approve,_checkpoint,*,target,sample=None,
                     verify_held=None,sample_after=None):
            if target==ALBUM_EXIT:
                approve()
                verify_held()
                actions.append("delivered_up")
                return Shot(interval(10,12),self.hover),(interval(22,27),interval(56,61)),[
                    Shot(interval(28,31),self.held),sample_after()]
        def continue_after(_ref,first_after,_up,shot,_checkpoint):
            self.assertEqual(first_after.interval,first.interval)
            self.assertEqual(first_after.image.tobytes(),first.image.tobytes())
            self.assertEqual(shot().interval,interval(94,99))
            actions.append("continued")
            return [first_after,*self.frames()[1:]]
        with (patch.object(album,"record_scope",side_effect=lambda _w: actions.append("full_scope")),
              patch.object(album,"record_authority"), patch.object(album.Window,"command"),
              patch.object(album,"_page_ready"),
              patch.object(album,"_click_approval",return_value=Shot(interval(10,12),self.hover)),
              patch.object(album,"actuate",side_effect=eligible),
              patch.object(album,"_after_release",side_effect=continue_after),
              patch.object(album.time,"monotonic_ns",side_effect=[n*NS_MS for n in (35,43,67,72,94,99)])):
            result=album.route(window,self.ref,"port",Mock(),release_owner=owner)
        self.assertEqual(result,self.score(self.frames()))
        self.assertEqual(actions[-3:],["delivered_up","continued","full_scope"])
        # Port-only fast checks on first and continued sample, legacy checks for hold.
        self.assertEqual(owner.check.call_count,4)
        self.assertEqual(window.check.call_count,2)

    def test_original_prehover_checks_native_atlas_and_capture_clock_independently(self):
        from unittest.mock import Mock
        import hosted_album_exit as album
        from native_album_held import Snapshot
        from opening_album_atlas import ExitAtlas
        from test_opening_album_atlas import sheet

        ref=Anchors(*self.anchor_inputs,album_hover=self.hover,exit_atlas=ExitAtlas(
            sheet((196,96,179),(120,64,70)),ALBUM_EXIT))
        good=Snapshot((4,8,12),0,1,1)
        for states, pixels, end, reason in (
                ((good,good),self.hover,8,None),
                ((good,good),self.held,8,"exit_prehover_atlas_unverified"),
                ((good,good),self.title,8,"exit_prehover_album_unverified"),
                ((good,Snapshot((4,8,13),0,1,1)),self.hover,8,"exit_prehover_native_unverified"),
                ((good,Snapshot((4,8,12),0,0,0)),self.hover,8,"exit_prehover_native_unverified"),
                ((good,good),self.hover,56,"exit_prehover_clock_unverified")):
            with self.subTest(reason=reason), patch.object(album,"record_scope"):
                window=Mock(grab=Mock(return_value=pixels))
                args=(window,ref,Mock(side_effect=states))
                clock=Mock(side_effect=[n*NS_MS for n in (0,1,6,end)])
                if reason is None:
                    sample, model, _, pts=album._original_hover(*args,clock=clock)
                    self.assertEqual((sample.interval,model),(interval(1,6),good))
                    self.assertEqual(len(pts),len(ref.exit_atlas.points))
                else:
                    with self.assertRaisesRegex(Unobserved,"^"+reason+"$"):
                        album._original_hover(*args,clock=clock)

    def test_original_prehover_waits_for_stable_art_or_refuses_without_input(self):
        from unittest.mock import Mock
        import hosted_album_exit as album

        for sequence, reason in (
                (("neutral","good","good","good"),None),
                (("neutral",),"exit_prehover_atlas_unverified"),
                (("foreign",),"exit_prehover_unstable")):
            with self.subTest(reason=reason):
                clock_ms=[0]
                reads=[]
                def sample(*_a,**_k):
                    pos=len(reads)
                    step=sequence[min(pos,len(sequence)-1)]
                    reads.append(step)
                    start=clock_ms[0]
                    clock_ms[0]+=6
                    if step=="neutral":
                        raise Unobserved("exit_prehover_atlas_unverified")
                    obj="same" if step=="good" else pos
                    return Shot(interval(start,start+5),self.hover),obj,clock_ms[0]*NS_MS,(1,2,3)
                check=Mock()
                with patch.object(album,"_original_hover",side_effect=sample):
                    args=(Mock(),Mock(),Mock(),check,Mock())
                    kwargs=dict(clock=lambda: clock_ms[0]*NS_MS,
                                sleep=lambda s: clock_ms.__setitem__(0,clock_ms[0]+round(s*1000)))
                    if reason is None:
                        self.assertEqual(album._wait_original_hover(*args,**kwargs),("same",(1,2,3)))
                        self.assertEqual(reads,["neutral","good","good","good"])
                        self.assertEqual(check.call_count,7)
                    else:
                        with self.assertRaisesRegex(Unobserved,"^"+reason+"$"):
                            album._wait_original_hover(*args,**kwargs)
                        self.assertLessEqual(clock_ms[0],album.PREHOVER_BUDGET_MS+24)
        with self.assertRaisesRegex(Unobserved,"^exit_prehover_anchor_unavailable$"):
            album._wait_original_hover(Mock(),self.ref,Mock(),Mock(),Mock(),clock=Mock(),sleep=Mock())

    def test_original_prehover_checks_fresh_frame_before_any_down(self):
        from contextlib import contextmanager
        from unittest.mock import Mock
        import opening_letter_x11 as wire
        from xrecord_escape import KEY_PRESS, KEY_RELEASE

        for initial_age, delivered_age in ((55,55),(56,55),(55,56)):
            with self.subTest(initial_age=initial_age,delivered_age=delivered_age):
                actions=[]
                mouse=Mock(error=False)
                window=Mock(role="original",depth=16)
                mouse.send.side_effect=lambda kind: actions.append(kind) or 100*NS_MS
                down_at=45+delivered_age
                mouse.pair.result.return_value=(interval(down_at,down_at+5),interval(160,165))
                @contextmanager
                def owned_recorder(*_a,**_k):
                    yield mouse
                def read_only(verify):
                    verify()
                    actions.append("preflight")
                approve=Mock(side_effect=lambda: actions.append("fresh") or Shot(interval(40,45),self.hover))
                ticks=(0,45+initial_age,110,140,160,170)
                with (patch.object(wire,"record_scope"),patch.object(wire,"recorder",owned_recorder),
                      patch.object(wire.time,"monotonic_ns",side_effect=[n*NS_MS for n in ticks])):
                    opts=dict(target=ALBUM_EXIT,verify_held=lambda: actions.append("hold"),
                              sample=lambda: actions.append("sample"),preflight=read_only)
                    sent=["preflight","fresh",KEY_PRESS,"sample","hold",KEY_RELEASE,"sample"]
                    if (initial_age,delivered_age)==(55,55):
                        wire.actuate(window,approve,Mock(),**opts)
                        self.assertEqual(actions,sent)
                    else:
                        with self.assertRaisesRegex(Unobserved,"^exit_prehover_fresh_unverified$"):
                            wire.actuate(window,approve,Mock(),**opts)
                        self.assertEqual(actions,["preflight","fresh"] if initial_age>55 else sent)
                        if initial_age>55:
                            mouse.send.assert_not_called()
                        mouse._send_unchecked.assert_not_called()
        with self.assertRaisesRegex(Unobserved,"^input_scope$"):
            wire.actuate(Mock(role="port",depth=24),Mock(),Mock(),sample=Mock(),
                         target=ALBUM_EXIT,verify_held=Mock(),preflight=Mock())
        # An unexpected recorded user/button event during the extra dwell
        # stops before approve or any generated down/cleanup.
        mouse=Mock(error=False)
        mouse.pump.side_effect=(None,None,Unobserved("record_sequence_unverified"))
        @contextmanager
        def unexpected_input(*_a,**_k):
            yield mouse
        approval=Mock()
        with (patch.object(wire,"record_scope"),patch.object(wire,"recorder",unexpected_input)):
            with self.assertRaisesRegex(Unobserved,"^record_sequence_unverified$"):
                wire.actuate(Mock(role="original",depth=16),approval,Mock(),sample=Mock(),
                             target=ALBUM_EXIT,verify_held=Mock(),preflight=lambda check: check())
        approval.assert_not_called()
        mouse.send.assert_not_called()
        mouse._send_unchecked.assert_not_called()

        refusal={"status":"NOT_RUN","stage":"exit_prehover_atlas_unverified"}
        basic={"status":"NOT_RUN","stage":"route"}
        self.assertIsNotNone(safe_receipt({"original":refusal,"port":basic}))
        self.assertIsNone(safe_receipt({"original":basic,"port":refusal}))

    def test_original_prehover_fresh_object_change_refuses_exit(self):
        from unittest.mock import Mock
        import hosted_album_exit as album

        win=Mock(role="original",depth=16)
        pressed=[]
        def actuator(_win,approve,_checkpoint,*,target,preflight=None,**_kw):
            if target==ALBUM_EXIT:
                preflight(Mock())
                approve()
                pressed.append(target)
        for mismatch in (("changed",(1,2)),("same",(1,3))):
            with self.subTest(mismatch=mismatch), (patch.object(album,"record_scope")):
                present=Shot(interval(10,14),self.hover)
                with (patch.object(album.Window,"command"),patch.object(album,"observe_title"),
                      patch.object(album,"_page_ready"),patch.object(album,"actuate",side_effect=actuator),
                      patch.object(album,"_wait_original_hover",return_value=("same",(1,2))),
                      patch.object(album,"_original_hover",return_value=(present,mismatch[0],15*NS_MS,mismatch[1]))):
                    with self.assertRaisesRegex(Unobserved,"^exit_prehover_fresh_unverified$"):
                        album.route(win,self.ref,"original",Mock(),Mock(),original_prehover=True)
        self.assertFalse(pressed)

    def test_slow_valid_title_samples_collect_the_required_minimum_cohort(self):
        from unittest.mock import Mock
        import hosted_album_exit as album

        early=self.frames()[:5]
        title=[Shot(interval(ms,ms+8),self.title) for ms in (210,300,390,470)]
        captures=[*early,*title]
        with (patch.object(album.time,"monotonic_ns",return_value=800*NS_MS),
              patch.object(album.time,"sleep")):
            provider=Mock(side_effect=captures[1:])
            samples=album._after_release(self.ref,captures[0],interval(56,61),provider,Mock())
        self.assertEqual(len(samples),len(captures))
        self.assertEqual(self.score(samples)["status"],"OBSERVED")
        with self.assertRaisesRegex(Unobserved,"^stable_title_unverified_short_cohort$"):
            self.score(samples[:-1])

    def test_late_refusal_names_only_the_last_proved_landmark(self):
        base=self.frames()
        source=[Shot(x.interval,self.held) for x in base]
        no_word = Image.blend(self.held, image((0,0,0)), .5)
        for rows, stage in (
            (source, "source"),
            ([base[0], *[Shot(x.interval, no_word) for x in base[1:4]]], "fade"),
            (base[:4], "loading"),
            (base[:5], "noise"),
        ):
            with self.subTest(stage=stage), self.assertRaisesRegex(
                    Unobserved, "stable_title_unverified_after_"+stage):
                self.score(rows)
            status={"status":"NOT_RUN","stage":"stable_title_unverified_after_"+stage}
            self.assertEqual(safe_receipt({"original":status,"port":status})["port"],status)
        bad={"status":"NOT_RUN","stage":"stable_title_unverified_after_raw"}
        self.assertIsNone(safe_receipt({"original":bad,"port":bad}))

    def test_owned_button_decoder_refuses_correct_event_on_chosen_other_target(self):
        bo=sys.byteorder=="big"
        x,y=ALBUM_EXIT
        raw=PACKET[bo].pack(4,1,0,100,2,0x200002,0,x,y,x,y,0,1,0)
        payload={"category":0,"client_base":0x200000,"swapped":False,"words":8,
                 "raw":raw,"owner":0x200000,"window":0x200002,"root":2}
        self.assertIsNotNone(decode_button(**payload,target=ALBUM_EXIT)[0])
        self.assertIsNone(decode_button(**payload,target=(500,440))[0])
        self.assertIsNone(decode_button(**payload)[0])


class RouteGate(unittest.TestCase):
    def test_no_cache_or_nosync_fails_before_source(self):
        for env in ({},{hosted.CACHE_ONLY_NAME:"1"},{hosted.NOSYNC_NAME:"1"}):
            with patch.dict(os.environ,env,clear=True), patch.object(sys,"argv",["x",hosted.ALBUM_EXIT_MODE]), \
                    patch.object(hosted,"pins") as pins,patch.object(hosted,"fetch") as fetch, \
                    patch.object(hosted.subprocess,"run") as launch,patch("builtins.print") as out:
                self.assertEqual(hosted.main(),2)
                pins.assert_not_called()
                fetch.assert_not_called()
                launch.assert_not_called()
                self.assertIn("source_diagnostic_nosync_invalid",out.call_args.args[0])

    def test_album_cold_worker_requires_editor_import_before_any_renderer(self):
        from pathlib import Path
        from tempfile import TemporaryDirectory
        from types import SimpleNamespace
        from unittest.mock import Mock
        import hosted_album_exit as album

        for code in (0, 2):
            with TemporaryDirectory() as folder:
                run = Path(folder)
                boot = SimpleNamespace(enable_subreaper=Mock())
                def launched(*_):
                    private.assert_called_once()
                    self.assertIn("--editor", private.call_args.args[1])
                    self.assertIn("--quit", private.call_args.args[1])
                    return 2
                with (patch.dict(os.environ,{hosted.ALBUM_EXIT_WORKER:"1"},clear=True),
                      patch.dict(sys.modules,{"observe":boot}),
                      patch.object(hosted,"pins",return_value={"reference_mode":"native-calibration",
                                                               "original_zip_sha256":"1"*64}),
                      patch.object(hosted,"check_game") as check_game,
                      patch.object(hosted,"private_child",return_value=code) as private,
                      patch.object(album,"diagnose",side_effect=launched) as diag):
                    self.assertEqual(hosted.inner(run,"fixture-godot"),2)
                    private.assert_called_once()
                    if code == 0:
                        check_game.assert_called_once_with(run/"game")
                        diag.assert_called_once()
                    else:
                        check_game.assert_not_called()
                        diag.assert_not_called()
                        self.assertEqual(album.published(2,run/"report.json",hosted.read_report),
                                         {r:{"status":"NOT_RUN","stage":"anchor_editor_import"}
                                          for r in ("original","port")})

    def test_album_uses_the_existing_canonical_virtual_role_allowlist(self):
        from contextlib import contextmanager, nullcontext
        from io import BytesIO
        from pathlib import Path
        from tempfile import TemporaryDirectory
        from unittest.mock import Mock
        import hosted_album_exit as album
        import hosted_port_room_route as port

        with TemporaryDirectory() as folder:
            root = Path(folder)
            known = []
            release_owner=Mock()
            @contextmanager
            def verified_role(_obs,run,name,role,*_args,virtual):
                self.assertEqual(run,root)
                self.assertEqual(name,role)
                self.assertEqual(virtual,role=="original")
                known.append(role)
                yield Mock(pid=10),42
            # The real owned-role guard refuses the old arbitrary virtual
            # name without provisioning any Wine, audio, or X11 processes.
            with self.assertRaisesRegex(ValueError,"wrong virtual original role"):
                with hosted.owned_role(Mock(),root,"album-exit-original","original",
                                       "godot",root/"game",{},virtual=True):
                    self.fail("unexpected launched role")

            out = BytesIO()
            # Mock only the independently tested anchor extraction/parser,
            # not the actual role handoff arguments under test.
            png = root/"album-anchors"/"wait.png"
            def extract(*_):
                Image.new("RGB",(240,352)).save(png)
                return 0
            with (patch.dict(os.environ,{"DISPLAY":":100"},clear=True),
                  patch.object(album,"Anchors"),patch.object(album,"read_image"),
                  patch.object(album,"VirtualOpeningWindow"),
                  patch.object(album,"OwnedOpeningWindow") as port_window,
                  patch.object(album,"record_scope"),
                  patch.object(port,"_owner_scope",return_value=nullcontext(release_owner)) as x11,
                  patch.object(album,"owned_wait",return_value=nullcontext(Mock())) as witness,
                  patch.object(album,"route",return_value={"status":"NOT_RUN","stage":"title_neutral"}) as routed):
                self.assertEqual(album.diagnose(verified_role,Mock(),extract,Mock(),
                    root,"godot",root/"game",{},out,"a"*64),2)
            self.assertEqual(known,["original","port"])
            witness.assert_called_once_with(10,root/"game"/"SR.exe")
            self.assertEqual([call.args[2] for call in routed.call_args_list], known)
            self.assertIsNotNone(routed.call_args_list[0].args[4])
            self.assertIsNone(routed.call_args_list[1].args[4])
            self.assertIsNone(routed.call_args_list[0].kwargs["release_owner"])
            self.assertIs(routed.call_args_list[1].kwargs["release_owner"],release_owner)
            self.assertIs(routed.call_args_list[0].kwargs["original_prehover"],True)
            self.assertIs(routed.call_args_list[1].kwargs["original_prehover"],False)
            x11.assert_called_once_with(port_window.return_value)

    def test_cache_refusal_never_fetches_launches_or_seals(self):
        import tempfile
        from pathlib import Path
        import opening_zip_cache as cache
        from hosted_album_exit import published

        folder=Path(self.enterContext(tempfile.TemporaryDirectory()))
        for name in ("godot","urgal-gdown/bin/python"):
            p=folder/name
            p.parent.mkdir(mode=0o700,parents=True,exist_ok=True)
            p.touch(mode=0o700)
        env={"RUNNER_TEMP":str(folder),"GODOT_BIN":str(folder/"godot"),
             "SR_OPENING_DRIVE_FILE_ID":"A"*24,hosted.CACHE_ONLY_NAME:"1",hosted.NOSYNC_NAME:"1"}
        old=os.umask(0o077)
        try:
            with patch.dict(os.environ,env,clear=True), patch.object(sys,"argv",["x",hosted.ALBUM_EXIT_MODE]), \
                 patch.object(hosted,"pins",return_value={"reference_mode":"native-calibration","original_zip_sha256":"1"*64}), \
                 patch.object(cache.OriginalCache,"restore",return_value=False) as restore, \
                 patch.object(cache.OriginalCache,"seal") as seal, patch.object(hosted,"fetch") as fetch, \
                 patch.object(hosted.subprocess,"run") as launch,patch("builtins.print") as out:
                self.assertEqual(hosted.main(),2)
                restore.assert_called_once()
                for called in (seal,fetch,launch):
                    called.assert_not_called()
                self.assertIn("source_cache_only_unverified",out.call_args.args[0])
        finally:
            os.umask(old)
        f=folder/"receipt.json"
        f.write_text('{"original":{"status":"NOT_RUN","stage":"anchor_extract"},"port":{"status":"NOT_RUN","stage":"held_source_unverified"}}')
        self.assertIsNotNone(published(2,f,hosted.read_report))
        self.assertIsNone(published(0,f,hosted.read_report))
        f.write_text('{"original":{"status":"NOT_RUN","stage":"anchor_extract","raw":"private"},"port":{"status":"NOT_RUN","stage":"held_source_unverified"}}')
        self.assertIsNone(published(2,f,hosted.read_report))
