"""Asset-free refusals for route, exact button, typed state and fixed receipts."""

from copy import deepcopy
from pathlib import Path
from tempfile import TemporaryDirectory
import struct
import sys
import unittest
from unittest.mock import patch

from PIL import Image, ImageDraw

import hosted_letter_capture as hosted
import native_opening_calibration as cal
from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved
from opening_letter_route import Bracket, INTERLUDE, State, TARGET, measure, wait_state
from opening_letter_x11 import BUTTON1_MASK, BUTTON_PRESS, BUTTON_RELEASE, decode_button
from xrecord_escape import EdgePair, FROM_SERVER, KEY_PRESS, KEY_RELEASE, PACKET


def interval(begin, end):
    return Interval(begin * NS_MS, end * NS_MS)


def image(*, book=True, glyph=False, next_cell=False, background=False, unrelated=False):
    im = Image.new("L", (640, 480), 67)
    pen = ImageDraw.Draw(im)
    if book:
        pen.rectangle((524, 76, 535, 83), fill=249)
    if glyph:
        pen.rectangle((62, 123, 66, 127), fill=245)
    if next_cell:
        pen.rectangle((83, 123, 87, 127), fill=245)
    if background:
        pen.rectangle((608, 262, 614, 277), fill=245)
    if unrelated:
        pen.rectangle((62, 123, 63, 124), fill=245)
    return im


def make(begin, end, state, *, after=None, **opts):
    return Bracket(Acquired(interval(begin, end), image(**opts)), state,
                   state if after is None else after)


WAIT = State(230, "wait", (520, 72))
PORT_1 = State(250, "reveal", glyphs=1)
NATIVE = State(250, "reveal")


class HistoricalFirstInkAdvisory(unittest.TestCase):
    def test_public_run_first_ink_is_one_candidate_with_two_anchors(self):
        # Public scalar only, run 49730745988 / job 153196022657.
        row = {"original": {"status": "OBSERVED", "down_to_ink_ms": [214, 229],
                            "release_to_ink_ms": [154, 169]},
               "port": {"status": "OBSERVED", "down_to_ink_ms": [164, 180],
                        "release_to_ink_ms": [104, 120]}}
        before = deepcopy(row)
        self.assertEqual(hosted.sampled_advisory(row, run_id="49730745988"), {
            "status": "advisory", "scope": "historical_same_run",
            "source_run_id": "49730745988", "source": "hy_a01_letter_continuation_x11_nosync",
            "window": "owned_app_window_optical", "language": "unmodified_japanese_desktop",
            "anchor": "x_server_button1_down_receipt",
            "metric_semantics": "first_qualified_ink_acquisition_not_actual_onset",
            "comparison_status": "not_run", "current_build_status": "not_run",
            "candidates": [{"metric": "down_to_ink_ms", "original_ms": [214, 229],
                            "port_ms": [164, 180], "earlier_qualified_interval": "port",
                            "minimum_gap_ms": 34, "same_ink_corroboration": {
                "anchor": "x_server_button1_release_receipt", "metric": "release_to_ink_ms",
                "original_ms": [154, 169], "port_ms": [104, 120],
                "earlier_qualified_interval": "port", "minimum_gap_ms": 34}}]})
        self.assertEqual(row, before)
        self.assertIsNotNone(hosted.published(row))
        reverse = {"original": row["port"], "port": row["original"]}
        candidate, = hosted.sampled_advisory(reverse, run_id="1")["candidates"]
        self.assertEqual(candidate["earlier_qualified_interval"], "original")
        self.assertEqual(candidate["same_ink_corroboration"]["earlier_qualified_interval"], "original")
        touch = deepcopy(row)
        touch["original"]["down_to_ink_ms"] = [180, 229]
        self.assertIsNotNone(hosted.published(touch))
        self.assertIsNone(hosted.sampled_advisory(touch, run_id="1"))
        contrary = deepcopy(row)
        contrary["original"]["release_to_ink_ms"] = [100, 115]
        contrary["port"]["release_to_ink_ms"] = [130, 145]
        self.assertIsNotNone(hosted.published(contrary))
        self.assertIsNone(hosted.sampled_advisory(contrary, run_id="1"))
        partial = {"original": {"status": "NOT_RUN", "stage": "first_ink_unobserved"},
                   "port": row["port"]}
        self.assertIsNotNone(hosted.published(partial))
        self.assertIsNone(hosted.sampled_advisory(partial, run_id="1"))
        malformed = deepcopy(row)
        malformed["port"]["release_to_ink_ms"] = [True, 120]
        self.assertIsNone(hosted.sampled_advisory(malformed, run_id="1"))
        for run_id in (None, "", "1/raw"):
            self.assertIsNone(hosted.sampled_advisory(row, run_id=run_id))


class VisualWitness(unittest.TestCase):
    def setUp(self):
        self.clear = make(40, 48, WAIT)
        self.down = interval(60, 62)
        self.release = interval(121, 124)
        self.blank = make(140, 145, State(250, "reveal", glyphs=0), book=False)
        self.first = make(165, 169, PORT_1, book=False, glyph=True)
        self.again = make(178, 181, PORT_1, book=False, glyph=True)

    def run_probe(self, rows, *, port=True):
        return measure(self.clear, self.down, self.release, rows, port=port)

    def test_aligned_input_and_ink(self):
        out = self.run_probe([self.blank, self.first, self.again])
        self.assertEqual(out, {"status": "OBSERVED", "down_to_ink_ms": [78, 109],
                               "release_to_ink_ms": [16, 48]})
        original = self.run_probe([make(140,145,NATIVE,book=False),
                                  make(165,169,NATIVE,book=False,glyph=True),
                                  make(178,181,NATIVE,book=False,glyph=True)], port=False)
        self.assertEqual(original, out)
        self.assertTrue(wait_state(self.clear, 230))
        self.assertFalse(wait_state(self.clear, 228))  # WAIT opcode is not parked cursor.
        self.assertFalse(wait_state(self.clear, 210))
        self.assertFalse(wait_state(make(40,48,WAIT,book=False), 230))
        self.assertFalse(wait_state(make(40,48,State(230,"wait",(520,96))), 230))
        self.assertFalse(wait_state(make(40,48,WAIT,after=State(250,"reveal")), 230))

    def test_pc174_is_ordinary_visible_dialogue_not_a_novel_book(self):
        orig = State(INTERLUDE, "interlude")
        im = Image.new("RGB", (640,480), (11,12,19))
        drawn = ImageDraw.Draw(im)
        drawn.rectangle((64,338,375,346), fill=(246,246,246))
        drawn.rectangle((580,333,590,342), fill=(12,44,130))
        drawn.rectangle((580,419,591,432), fill=(12,44,130))
        drawn.rectangle((583,336,585,338), fill=(242,242,247))
        drawn.rectangle((583,425,587,427), fill=(242,242,247))
        frame = lambda image, before=orig, after=orig: Bracket(
            Acquired(interval(20,30), image), before, after)
        self.assertTrue(wait_state(frame(im), INTERLUDE))
        self.assertFalse(wait_state(frame(im.convert("L")), INTERLUDE))
        self.assertFalse(wait_state(frame(im, after=State(174,"progress")), INTERLUDE))
        self.assertFalse(wait_state(frame(im, State(174,"wait",(520,240))), INTERLUDE))
        self.assertFalse(wait_state(frame(image()), INTERLUDE))
        for area in ((62,333,542,390), (573,322,599,349), (573,397,602,460)):
            spoiled = im.copy()
            ImageDraw.Draw(spoiled).rectangle(area, fill=(12,44,130))
            self.assertFalse(wait_state(frame(spoiled), INTERLUDE))

    def test_signed_release_interval(self):
        early = [make(75, 81, State(250,"reveal",glyphs=0), book=False),
                 make(96, 103, PORT_1, book=False, glyph=True),
                 make(115, 119, PORT_1, book=False, glyph=True)]
        out = self.run_probe(early)
        self.assertEqual(out["down_to_ink_ms"], [13, 43])
        self.assertEqual(out["release_to_ink_ms"], [-49, -18])

    def test_shape_controls_temporal_refusals(self):
        for bad, stage in (
            (make(165,169,PORT_1,book=False,unrelated=True),"first_cell_unverified"),
            (make(165,169,PORT_1,book=False,glyph=True,next_cell=True),"first_cell_unverified"),
            (make(165,169,PORT_1,book=False,glyph=True,background=True),"background_changed"),
            (make(165,169,PORT_1,after=State(250,"reveal",glyphs=2),glyph=True),"reveal_unbracketed"),
            (make(165,169,NATIVE,glyph=True),"reveal_unbracketed"),
            (make(165,169,State(248,"reveal",glyphs=1),glyph=True),"reveal_unbracketed"),
            (make(165,169,WAIT,glyph=True),"reveal_unbracketed"),
            (make(165,221,PORT_1,glyph=True),"capture_clock"),
            (make(270,280,PORT_1,glyph=True),"capture_clock"),
        ):
            with self.subTest(stage=stage, bad=bad):
                with self.assertRaisesRegex(Unobserved, stage):
                    self.run_probe([self.blank,bad,self.again])
        with self.assertRaisesRegex(Unobserved,"first_ink_unobserved"):
            self.run_probe([self.blank,self.first])
        with self.assertRaisesRegex(Unobserved,"reveal_unbracketed"):
            self.run_probe([self.first,self.again])
        with self.assertRaisesRegex(Unobserved,"target_cell_not_blank"):
            self.clear = make(40, 48, WAIT, glyph=True)
            self.run_probe([self.blank,self.first,self.again])

    def test_only_fixed_finite_result_published(self):
        val = self.run_probe([self.blank,self.first,self.again])
        row = {"original":{"status":"NOT_RUN","stage":"exact_vm_wait"},"port":val}
        self.assertEqual(hosted.published(row),row)
        for key, bad in (("down_to_ink_ms",[True,109]), ("release_to_ink_ms",[-50,210]),
                         ("release_to_ink_ms",[80,122]), ("first_glyph","raw")):
            bogus = deepcopy(row)
            bogus["port"][key] = bad
            self.assertIsNone(hosted.published(bogus))
        self.assertIsNone(hosted.published(dict(row, extra="raw")))
        self.assertIsNone(hosted.published(dict(row, original={"status":"NOT_RUN","stage":"raw"})))


class Provenance(unittest.TestCase):
    def test_native_wait_opcode_is_not_accepted_and_reveal_remains_visual(self):
        current = [230,1,b"\1\1\1\1",0,0]
        mem = {cal.SNAP+0x95C:b"a01\0"}
        def read(addr, size):
            pc, kind, _, halted, pending = current
            values = {cal.SNAP:bytes([kind]), cal.SNAP+0xDA4:struct.pack("<IIiBB",1,0x306b85e3,pc,halted,pending)}
            return (mem | values).get(addr,b"")[:size]
        reader = cal.OwnedVmReader(read)
        with patch.object(reader,"novel_wait_geometry",side_effect=lambda:(1,2,3,4,5,1,23,520,72,current[2],"private")):
            self.assertEqual(reader.a01_letter_continuation(), WAIT)
            current[:] = [174,1,b"\1\1\1\1",0,0]
            self.assertEqual(reader.a01_letter_continuation(), State(174,"progress"))
            current[2] = b"\0\1\0\1"
            self.assertEqual(reader.a01_letter_continuation(), State(174,"interlude"))
            current[2] = b"\1\1\1\1"
            current[0] = 228
            self.assertEqual(reader.a01_letter_continuation(), State(228,"progress"))
            current[:] = [250,1,b"\1\1\0\1",0,0]
            self.assertEqual(reader.a01_letter_continuation(), NATIVE)
            current[3] = 1
            self.assertIsNone(reader.a01_letter_continuation())
            current[3] = 0
            mem[cal.SNAP+0x95C] = b"a02\0"
            self.assertIsNone(reader.a01_letter_continuation())

    def test_projection_ignores_unknown_state_symlink_and_oversize(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            fp = root/"letter-state"
            for string, expected in (("wait 230 520 72",WAIT), ("wait 228 520 72",None),
                                     ("reveal 1",PORT_1), ("secret"*40,None), ("reveal 1\n",None),
                                     ("interlude",State(174,"interlude")), ("wait 174 520 240",None)):
                fp.write_text(string, encoding="ascii")
                self.assertEqual(hosted.port_state(fp),expected)
            fp.unlink()
            (root/"other").write_text("reveal 1", encoding="ascii")
            fp.symlink_to(root/"other")
            self.assertIsNone(hosted.port_state(fp))

    def test_core_button_exact_screen_target_client_and_modifiers(self):
        def packet(kind, *, mask=0, x=TARGET[0], child=0, base=0x200000, window=0x200010, swapped=False):
            raw = PACKET[(sys.byteorder == "big")^swapped].pack(
                kind, 1, 0, 22 + int(kind == BUTTON_RELEASE), 0x600, window, child,
                x, TARGET[1], x, TARGET[1], mask, 1, 0)
            return decode_button(category=FROM_SERVER,client_base=base,swapped=swapped,
                                 words=8,raw=raw,owner=0x200000,window=0x200010,root=0x600)
        pair = EdgePair()
        self.assertTrue(pair.arm(KEY_PRESS, 10*NS_MS))
        pair.event(packet(BUTTON_PRESS)[0], 11*NS_MS)
        self.assertTrue(pair.arm(KEY_RELEASE, 65*NS_MS))
        pair.event(packet(BUTTON_RELEASE,mask=BUTTON1_MASK,swapped=True)[0], 66*NS_MS)
        self.assertEqual(pair.result(),(interval(10,11),interval(65,66)))
        for kwargs in ({"x":369}, {"child":0x200012}, {"base":0x300000}, {"window":0x200011},
                       {"mask":16}):
            self.assertIsNone(packet(BUTTON_PRESS,**kwargs)[0])
        self.assertIsNone(packet(BUTTON_PRESS|0x80)[0])
        self.assertIsNone(packet(BUTTON_RELEASE)[0])


class HostedGuards(unittest.TestCase):
    def test_bad_mode_does_not_reach_private_source(self):
        import io
        import hosted_opening as opening
        for cache, nosync in (("0","0"), ("1","0"), ("0","1")):
            with patch.object(opening.sys,"argv",["hosted_opening.py",opening.LETTER_PAIR_MODE]), \
                    patch.dict(opening.os.environ,{opening.CACHE_ONLY_NAME:cache,opening.NOSYNC_NAME:nosync},clear=True), \
                    patch.object(opening,"pins") as pins, patch("sys.stdout",io.StringIO()) as out:
                self.assertEqual(opening.main(),2)
                pins.assert_not_called()
                self.assertIn("CURSOR=source_diagnostic_nosync_invalid",out.getvalue())

    def test_no_second_arm_after_a_missing_authenticated_baseline(self):
        from unittest.mock import Mock
        for role in hosted.ROLES:
            with patch.object(hosted,"opening_refs"), \
                    patch.object(hosted.opening_pair,"inspect",side_effect=ValueError("private path")), \
                    patch.object(hosted,"route") as route:
                row = hosted.receipt(Mock(), Path("/root"), Path("/game"), role, Mock(), "33")
            self.assertEqual(row,{"status":"NOT_RUN","stage":"opening_prefix"})
            route.assert_not_called()

    def test_no_injection_on_skipped_route_stop(self):
        from unittest.mock import Mock
        from PIL import ImageOps
        img = ImageOps.colorize(image(), "#000000", "#ffffff")
        window = Mock()
        window.grab.return_value = img
        with patch.object(hosted,"record_scope"), patch.object(hosted.Window,"command"), \
                patch.object(hosted,"actuate") as act, self.assertRaisesRegex(Unobserved,"wait_order"):
            hosted.route(window,lambda: State(174,"wait",(520,72)),Mock(),Mock(),port=False)
        act.assert_not_called()

    def test_normal_prefix_pass_and_result_survive_probe_refusal(self):
        import json
        import hosted_opening as opening
        with TemporaryDirectory() as tmp:
            report = Path(tmp)/"report"
            scoped = {"original":{"status":"NOT_RUN","stage":"wait_210"},
                      "port":{"status":"OBSERVED","down_to_ink_ms":[130,160],"release_to_ink_ms":[68,100]}}
            row = {"status":"OBSERVED_VISUAL_PASS","scope":"sampled_opening_visual_checkpoints",
                   "checkpoints":opening.EXPECTED_CHECKPOINTS,"vm_wait":"NOT_RUN",
                   "audio":"NOT_RUN","letter_continuation":scoped}
            report.write_text(json.dumps(row),encoding="ascii")
            for both, opted, sidecar in ((True,True,scoped),(False,True,None),(True,False,None)):
                details = {}
                self.assertEqual(opening.published_status(0,report,opening_details=details,
                                                         matched_nosync=both,letter_probe=opted),
                                 ("PASS", "first_visual_pause"))
                self.assertEqual(details.get("letter_continuation"),sidecar)
