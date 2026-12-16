import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

from PIL import Image, ImageDraw

import hosted_opening as opening
from hosted_title_click import ClickEdge, paired, published
from hosted_title_mix import Refused
from opening_click_anchor import ClickAnchors, HOVERED, HOVER_BOX, LOAD_CONTEXT, MODAL, OTHER, TITLE
from opening_escape_stable import Unobserved
from opening_hover_sound import BURST, QUIET
from opening_letter_x11 import ACTUATION_TARGETS, BUTTON_PRESS, BUTTON_RELEASE, BUTTON1_MASK, DATA_LOAD, decode_button
from xrecord_escape import FROM_SERVER, KEY_PRESS, KEY_RELEASE, PACKET


class ClickTest(unittest.TestCase):
    def anchors(self):
        title = Image.new("RGB",(640,480),(20,36,76))
        hover = title.copy()
        ImageDraw.Draw(hover).rectangle((25,HOVER_BOX[1],170,HOVER_BOX[3]),fill=(190,170,140))
        modal = Image.new("RGBA",(640,480),(80,60,40,128))
        for rect in LOAD_CONTEXT:
            ImageDraw.Draw(modal).rectangle(rect,fill=(135,160,184,255))
        return ClickAnchors(title,hover,modal), title, hover, modal

    def test_distinguishes_owned_frame_phases_from_artifacts(self):
        ref, title, hover, modal = self.anchors()
        compose = lambda im: Image.alpha_composite(title.convert("RGBA"),im)
        self.assertEqual(ref.observe(title),TITLE)
        self.assertEqual(ref.observe(hover),HOVERED)
        self.assertEqual(ref.observe(compose(modal)),MODAL)
        cursor = hover.copy()
        x,y = DATA_LOAD
        ImageDraw.Draw(cursor).rectangle((x,y,x+32,y+33),fill=(255,255,255))
        self.assertEqual(ref.observe(cursor),HOVERED)
        for boundary in LOAD_CONTEXT:
            broken = modal.copy()
            ImageDraw.Draw(broken).rectangle(boundary,fill=(80,60,40,128))
            self.assertEqual(ref.observe(compose(broken)),OTHER)
        unrelated = title.copy()
        for rect in LOAD_CONTEXT:
            ImageDraw.Draw(unrelated).rectangle(rect,fill=(135,160,184))
        self.assertEqual(ref.observe(unrelated),OTHER)  # modal-appearance art pasted over an intact title
        self.assertEqual(ref.observe(Image.new("RGB", (640,480))),OTHER)
        with self.assertRaises(ValueError):
            ClickAnchors(title,title,modal)
        with self.assertRaises(ValueError):
            ClickAnchors(title,hover,modal.convert("RGB"))

    def test_exact_click_and_unchanged_quiet_control(self):
        click = Mock(side_effect=lambda approve: approve())
        state = Mock(side_effect=[HOVERED]*4+[OTHER,MODAL,MODAL,MODAL])
        edge = ClickEdge(state,click,actuating=True)
        edge.observe()
        edge.trigger_once()
        edge.observe()
        edge.observe()
        edge.observe()
        edge.observe()
        edge.finish()
        click.assert_called_once()
        with self.assertRaisesRegex(Refused,"click_repeated_edge"):
            edge.trigger_once()
        click.reset_mock()
        edge = ClickEdge(Mock(return_value=HOVERED),click,actuating=False)
        edge.observe()
        edge.trigger_once()
        edge.finish()
        click.assert_not_called()
        edge.stage.return_value = MODAL
        with self.assertRaisesRegex(Refused,"click_hover_unverified"):
            edge.finish()
        self.assertIn(DATA_LOAD,ACTUATION_TARGETS)

    def test_packet_requires_data_load_position_and_original_receiver(self):
        x,y = DATA_LOAD
        def receipt(kind, mask, *, window=0x200002, yy=y):
            packet = PACKET[0].pack(kind,1,0,9,2,window,0,x,yy,x,yy,mask,1,0)
            import sys
            return decode_button(category=FROM_SERVER,client_base=0x200000,
                                 swapped=sys.byteorder=="big",words=8,raw=packet,
                                 owner=0x200000,window=0x200002,root=2,target=DATA_LOAD)[0]
        self.assertEqual(receipt(BUTTON_PRESS,0).kind,KEY_PRESS)
        self.assertEqual(receipt(BUTTON_RELEASE,BUTTON1_MASK).kind,KEY_RELEASE)
        self.assertIsNone(receipt(BUTTON_PRESS,0,yy=y+1))
        self.assertIsNone(receipt(BUTTON_RELEASE,BUTTON1_MASK,window=0x200003))
        self.assertIsNone(receipt(BUTTON_RELEASE,0))

    def test_visual_and_input_fail_closed(self):
        edge = ClickEdge(Mock(return_value=HOVERED),Mock(),actuating=True)
        edge.trigger_once()
        edge.observe()
        with self.assertRaisesRegex(Refused,"click_modal_unverified"):
            edge.finish()
        edge.stage.return_value = MODAL
        edge.observe()
        edge.stage.return_value = OTHER
        with self.assertRaisesRegex(Refused,"click_modal_unverified"):
            edge.observe()
        edge = ClickEdge(Mock(return_value=HOVERED),Mock(side_effect=Unobserved("record_unverified")),actuating=True)
        with self.assertRaisesRegex(Refused,"click_input_unverified"):
            edge.trigger_once()

    def test_report_scope_and_missing_effect_are_separate(self):
        base = {"enabled_click":BURST,"enabled_idle":QUIET,"muted_click":QUIET}
        rows = {"original":base,"port":dict(base)}
        good = dict(status=paired(rows),**rows)
        self.assertEqual(good["status"],"BOTH_CLICK_ASSOCIATED_BURSTS_OBSERVED")
        rows["port"]["enabled_click"] = QUIET
        self.assertEqual(paired(rows),"NO_PORT_CLICK_ASSOCIATED_BURST_OBSERVED_IN_WINDOW")
        rows["port"]["enabled_idle"] = BURST
        self.assertEqual(paired(rows),"NOT_RUN")
        d = Path(self.enterContext(tempfile.TemporaryDirectory()))
        f = d/"report"
        good["port"] = dict(base)
        fail = {"status":"NOT_RUN","role":"port","arm":"enabled_click","stage":"click_modal_unverified"}
        for record in (good,fail):
            f.write_text(json.dumps(record),encoding="ascii")
            self.assertEqual(published(2,f,opening.read_report),record)
            self.assertIsNone(published(0,f,opening.read_report))
            f.write_text(json.dumps(dict(record,pcm="private")),encoding="ascii")
            self.assertIsNone(published(2,f,opening.read_report))

    def test_protected_cache_miss_never_downloads_launches_or_seals(self):
        import opening_zip_cache as cache
        folder = Path(self.enterContext(tempfile.TemporaryDirectory()))
        for name in ("godot","urgal-gdown/bin/python","urgal-opening-audio-monitor"):
            executable = folder/name
            executable.parent.mkdir(mode=0o700,parents=True,exist_ok=True)
            executable.touch(mode=0o700)
        env = {"RUNNER_TEMP":str(folder),"GODOT_BIN":str(folder/"godot"),
               "SR_OPENING_DRIVE_FILE_ID":"A"*24,opening.CACHE_ONLY_NAME:"1",opening.NOSYNC_NAME:"1"}
        with patch.dict(opening.os.environ,env,clear=True), \
                patch.object(opening.sys,"argv",["hosted_opening.py",opening.TITLE_CLICK_MODE]), \
                patch.object(opening,"pins",return_value={"reference_mode":"native-calibration","original_zip_sha256":"1"*64}), \
                patch.object(cache.OriginalCache,"restore",return_value=False) as restore, \
                patch.object(cache.OriginalCache,"seal") as seal, \
                patch.object(opening,"fetch") as fetch, patch.object(opening.subprocess,"run") as run, \
                patch("sys.stdout",io.StringIO()) as out:
            self.assertEqual(opening.main(),2)
            restore.assert_called_once()
            for item in (fetch,run,seal):
                item.assert_not_called()
            self.assertEqual(out.getvalue(),"ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified\n")
