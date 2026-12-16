"""Generated PC812 fresh-approval faults: every negative stops before down."""
import io
import os
from pathlib import Path
from contextlib import nullcontext
import stat
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from PIL import ImageDraw

import hosted_port_room_route as port
import hosted_story_actor_pair as actor_pair
import opening_a01_room_ordinary as ordinary
import opening_letter_x11 as input_x11
from opening_escape_stable import Acquired, Interval, NS_MS
from opening_letter_route import Bracket
from test_opening_a01_room_ordinary import Model


class PortActorApprovalLoss(unittest.TestCase):
    def engine(self, reason=None, *, diagnose=True):
        m=Model()
        approving=False

        def frame():
            row=m.frame()
            if m.pos!=1 or not approving or reason is None:
                return row
            a,b=812,812
            aq,bq=None,None
            image=row.acquisition.image
            bounds=row.acquisition.interval
            if reason=="projection_before_missing":
                a,aq=None,"missing"
            elif reason=="projection_after_stale":
                b,bq=None,"stale"
            elif reason=="projection_after_not_ordinary":
                b,bq=None,"not_ordinary"
            elif reason=="projection_changed":
                b=834
            elif reason=="projection_wrong_wait":
                a=b=790
            elif reason=="capture_interval":
                bounds=Interval(bounds.begin,bounds.begin+56*NS_MS)
                m.now=bounds.end
            elif reason=="capture_order":
                bounds=Interval(0,NS_MS)
            elif reason=="dispatch_budget":
                m.now=m.moved_at+3050*NS_MS  # Exact upper bound also refuses.
            elif reason=="room_art":
                image=m.old
            elif reason=="panel":
                image=m.art
            elif reason=="marker":
                image=image.copy()
                ImageDraw.Draw(image).rectangle((612,452,631,471),fill=(55,75,100))
            elif reason=="turnover":
                image=m.pages[0]
            else:
                raise AssertionError(reason)
            return ordinary.PortApprovalBracket(Acquired(bounds,image),a,b,aq,bq)

        def click(approve):
            nonlocal approving
            approving=True
            try:
                return m.click(approve)
            finally:
                approving=False

        row=ordinary._advance(frame,click,lambda:None,clock=lambda:m.now,sleep=m.sleep,
                              diagnose_approval=diagnose)
        return row,m.approved

    def test_each_stop_happens_after_settle_and_before_pc812_down(self):
        for kind in ("projection_before_missing","projection_after_stale","projection_after_not_ordinary",
                     "projection_changed","projection_wrong_wait","capture_interval","capture_order",
                     "dispatch_budget","room_art","panel","marker","turnover"):
            with self.subTest(kind=kind):
                row,approved=self.engine(kind)
                self.assertEqual(row,{"status":"NOT_RUN","stage":"ordinary_wait_lost","expected_pc":812,"reason":kind})
                self.assertEqual(approved,[790])
                self.assertEqual(actor_pair.side_row("port",row),row)
                self.assertIsNone(actor_pair.side_row("original",row))
                self.assertIsNone(ordinary.validate_row(row))
        for diagnose in (False,True):
            row,approved=self.engine(diagnose=diagnose)
            self.assertEqual(row,{"status":"OBSERVED","stage":ordinary.SUCCESS})
            self.assertEqual(approved,list(ordinary.WAITS[:-1]))
        self.assertEqual(self.engine("marker",diagnose=False),
                         ({"status":"NOT_RUN","stage":"ordinary_wait_lost","expected_pc":812},[790]))

    def test_actual_actuator_does_not_send_or_cleanup_on_failed_approval(self):
        mouse=Mock()
        window=Mock()
        def refuse():
            raise ordinary._ApprovalRefusal("dispatch_budget")

        with patch.object(input_x11,"recorder",return_value=nullcontext(mouse)), \
                patch.object(input_x11,"record_scope"), \
                self.assertRaisesRegex(ordinary.Unobserved,"ordinary_wait_lost"):
            input_x11.actuate(window,refuse,Mock())
        mouse.check_button.assert_called_once_with(False)
        mouse.send.assert_not_called()
        mouse._send_unchecked.assert_not_called()

    def test_legacy_and_actor_diagnostics_disagree_only_on_schema(self):
        row={"status":"NOT_RUN","stage":"ordinary_wait_lost","expected_pc":812,
             "reason":"projection_after_stale"}
        for bad in ({"reason":"/private/path"},{"reason":{"age":85}},{"reason":"projection_after_unknown"},
                    {"expected_pc":956},{"expected_pc":972},{"stage":"ordinary_scope"},{"snapshot":"raw"}):
            self.assertIsNone(actor_pair.side_row("port",dict(row,**bad)))
        del row["reason"]
        self.assertEqual(actor_pair.side_row("original",row),row)
        self.assertEqual(actor_pair.side_row("port",row),row)

    def test_actual_decoder_reasons_and_freshness_boundary(self):
        clock=200*NS_MS
        nonce=b"a"*32
        projection=port.RoomProjection(Path("/generated"),nonce.decode(),wall=lambda:clock,
                                       env12_enabled=True,actor_motion=True)

        def read(payload, *, age=0, mode=0o600, failure=None):
            node=SimpleNamespace(st_uid=os.getuid(),st_nlink=1,st_size=len(payload),
                                 st_mode=stat.S_IFREG|mode,st_mtime_ns=clock-age*NS_MS)
            stream=io.BytesIO(payload)
            stream.fileno=lambda:81
            with patch("hosted_story_clear_pair.os.open",return_value=81,side_effect=failure), \
                    patch("hosted_story_clear_pair.os.fdopen",return_value=stream), \
                    patch("hosted_story_clear_pair.os.fstat",return_value=node):
                return projection.read_ordinary_diagnostic()

        def line(seq,payload):return nonce+b" "+str(seq).encode()+b" "+payload
        raw=line(1,b"ordinary 812")
        self.assertEqual(read(raw,age=72),(812,None))
        self.assertEqual(read(raw,age=73),(None,"stale"))
        self.assertEqual(read(raw,age=-1),(None,"future"))
        self.assertEqual(read(raw),(None,"sequence"))  # Same seq with rewritten mtime.
        self.assertEqual(read(raw,failure=FileNotFoundError()),(None,"missing"))
        self.assertEqual(read(raw,failure=OSError()),(None,"read_error"))
        self.assertEqual(read(raw,mode=0o644),(None,"file_rejected"))
        self.assertEqual(read(b"wrong 2 ordinary 812"),(None,"protocol"))
        self.assertEqual(read(line(2,b"other")),(None,"not_ordinary"))
        self.assertEqual(read(line(3,b"ordinary 812")),(812,None))

    def test_actor_bracket_binds_both_qualities_and_keeps_owner_checks(self):
        window,owner,projection=Mock(),Mock(),Mock()
        projection.actor_motion=True
        projection.read_ordinary_diagnostic.side_effect=[(812,None),(None,"stale")]
        bracket=port._bracket(window,projection,"ordinary",clock=lambda:9,owner=owner)
        self.assertIs(type(bracket),ordinary.PortApprovalBracket)
        self.assertEqual((bracket.before,bracket.after_quality),(812,"stale"))
        owner.check.assert_called()
        self.assertEqual(owner.check.call_count,2)
        window.grab.assert_called_once()
        projection.read.assert_not_called()
        projection.actor_motion=False
        projection.read.side_effect=[812,812]
        self.assertIs(type(port._bracket(window,projection,"ordinary",clock=lambda:9,owner=owner)),Bracket)
