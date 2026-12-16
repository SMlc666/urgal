"""Generated protocol and terminal original-only marker controls."""

import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, patch

import hosted_story_room_pair as pair
from hosted_opening import read_report
from opening_escape_stable import NS_MS, Unobserved


class RoomPairReport(unittest.TestCase):
    def test_both_owned_receipts_need_exact_endpoint_and_fixed_reason(self):
        seen=pair.SIDE_SUCCESS
        failed={"status":"NOT_RUN","stage":"ordinary_marker_unobserved","expected_pc":790}
        with TemporaryDirectory() as tmp:
            fp=Path(tmp)/"report"
            good=pair.paired({"original":seen,"port":failed})
            fp.write_text(json.dumps(good),encoding="ascii")
            self.assertEqual(good["status"],"NOT_RUN")
            self.assertEqual(pair.published(2,fp,read_report),good)
            self.assertIsNone(pair.published(0,fp,read_report))
            for forged in (dict(good,status="OBSERVED"),dict(good,port=dict(failed,expected_pc=956)),
                           dict(good,nonce="private"),dict(good,original=dict(seen,pixels="private")),
                           dict(good,original={"status":"OBSERVED","stage":"a01_ordinary_through_956"}),
                           dict(good,original={"status":"NOT_RUN","stage":"room_pair_restore_before_port"})):
                fp.write_text(json.dumps(forged),encoding="ascii")
                self.assertIsNone(pair.published(2,fp,read_report))
            exact=pair.paired({"original":seen,"port":seen})
            fp.write_text(json.dumps(exact),encoding="ascii")
            self.assertEqual(exact["status"],"OBSERVED")
            self.assertEqual(pair.published(2,fp,read_report),exact)

    def test_native_extra_check_only_settles_pc790_no_advance(self):
        window,native,checkpoint=Mock(),Mock(),Mock()

        def through_room(*_args,after_room):
            return after_room(window,native,checkpoint)

        with patch.object(pair.room,"capture",side_effect=through_room), patch.object(pair,"record_scope"), \
             patch.object(pair.ordinary,"_settle") as settle, patch.object(pair.ordinary,"_advance") as advance:
            self.assertEqual(pair.capture_original(Mock(),Mock(),Mock(),Mock(),"91"),pair.SIDE_SUCCESS)
            args=settle.call_args.args
            kw=settle.call_args.kwargs
            self.assertEqual(args[1:3],(790,checkpoint))
            self.assertIsNone(kw["outgoing"])
            self.assertEqual(kw["limit"]-kw["lower"],1600*NS_MS)
            settle.side_effect=Unobserved("ordinary_marker_unobserved")
            self.assertEqual(pair.capture_original(Mock(),Mock(),Mock(),Mock(),"91"),
                             {"status":"NOT_RUN","stage":"ordinary_marker_unobserved","expected_pc":790})
            advance.assert_not_called()

    def test_ordinary_pair_needs_both_exact_endpoints_and_rejects_cross_mode_receipt(self):
        success=pair.ORDINARY_SUCCESS
        failed={"status":"NOT_RUN","stage":"ordinary_skipped_wait","expected_pc":912}
        with TemporaryDirectory() as tmp:
            path=Path(tmp)/"r"
            for port,status in ((success,"OBSERVED"),(failed,"NOT_RUN")):
                good=pair.paired({"original":success,"port":port},through_956=True)
                self.assertEqual((good["stage"],good["status"]),(pair.ORDINARY_STAGE,status))
                path.write_text(json.dumps(good))
                self.assertEqual(pair.published(2,path,read_report,through_956=True),good)
                self.assertIsNone(pair.published(2,path,read_report))
                self.assertIsNone(pair.published(0,path,read_report,through_956=True))
                for forged in (pair.SIDE_SUCCESS, dict(failed,expected_pc=994),dict(success, audio="claimed")):
                    path.write_text(json.dumps(dict(good,port=forged)))
                    self.assertIsNone(pair.published(2,path,read_report,through_956=True))

    def test_original_extended_dispatch_is_the_existing_ordinary_route_without_continuation(self):
        original=Mock(pid=53)
        wanted=pair.ORDINARY_SUCCESS
        with patch.object(pair.ordinary,"capture",return_value=wanted) as route, \
                patch.object(pair.room,"capture") as handoff:
            args=(Mock(),Mock(),Mock(),original,"97")
            self.assertEqual(pair.capture_original(*args,through_956=True),wanted)
            route.assert_called_once_with(*args)
            handoff.assert_not_called()
