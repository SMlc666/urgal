"""Continue to fail closed: diagnostics must never replace any approval."""
from dataclasses import replace
import io
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from PIL import ImageDraw

import hosted_story_next_line_pair as report
import opening_a01_actor_tail as leaf
import opening_a01_actor_tail_bridge as bridge
import opening_port_actor_passive as passive
from opening_a01_actor_tail_diagnostic import prefix
from opening_escape_stable import Interval, NS_MS, Unobserved
from test_hosted_story_actor_pair import roles
from test_opening_a01_actor_tail_bridge import PrivateRole


class FailureProof(unittest.TestCase):
    def assert_prefix(self, action, detail):
        with self.assertRaisesRegex(Unobserved,"^tail_prefix_unverified$") as failure:
            action()
        self.assertEqual(failure.exception.diagnostic,detail)

    def test_receipt_predicates_remain_pre_down(self):
        fixture = PrivateRole("original")
        c = fixture.closed
        black = c.terminal.image.copy()
        ImageDraw.Draw(black).rectangle((0,0,639,479),fill=0)
        tests = (
            (object(),"receipt_shape"),
            (replace(c,scope=object()),"receipt_owner"),
            (replace(c,terminal=replace(c.terminal,before=1184)),"receipt_wait"),
            (replace(c,terminal=replace(c.terminal,interval=Interval(0,56*NS_MS))),"receipt_interval"),
            (replace(c,done_ns=fixture.g.now-151*NS_MS),"receipt_age"),
            (replace(c,terminal=replace(c.terminal,image=black)),"receipt_room"),
            (replace(c,terminal=replace(c.terminal,image=black.convert("L"))),"receipt_image"),
        )
        for receipt,detail in tests:
            with self.subTest(detail=detail), patch.object(bridge,"observe_owned") as observer:
                self.assert_prefix(lambda:bridge.original(receipt,lambda:None,fixture.verify,
                                                          clock=lambda:fixture.g.now),detail)
                observer.assert_not_called()

    def test_source_capture_split_before_new_input_stream(self):
        fixture = PrivateRole("original")
        c = fixture.closed
        begin = fixture.g.now
        clean = replace(c.terminal,interval=Interval(begin,begin+NS_MS),
                        before=leaf.Wait(1162),after=leaf.Wait(1162))
        lost_marker = clean.image.copy()
        ImageDraw.Draw(lost_marker).rectangle((611,450,639,479),fill=(0,0,0))
        changed_support = clean.image.copy()
        ImageDraw.Draw(changed_support).rectangle((300,259,313,270),fill=(0,0,0))
        tests = (
            (replace(clean,before=None,after=None),1,"source_wait_missing"),
            (replace(clean,before=None),1,"source_wait_torn"),
            (replace(clean,before=leaf.Wait(1184),after=leaf.Wait(1184)),1,"source_wait_other"),
            (replace(clean,interval=Interval(begin,begin+56*NS_MS)),56,"source_interval"),
            (replace(clean,interval=Interval(begin-NS_MS,begin)),1,"source_age"),
            (clean,151,"source_age"),
            (replace(clean,image=lost_marker),1,"source_marker"),
            (replace(clean,image=changed_support),1,"source_support"),
            (replace(clean,image=fixture.g.pages[1]),1,"source_body"),
        )
        for sample,age,detail in tests:
            with self.subTest(detail=detail), patch.object(bridge,"observe_owned") as observer:
                self.assert_prefix(lambda:bridge._continue(c,lambda:sample,fixture.verify,lambda:None,
                                                           lambda:begin+age*NS_MS),detail)
                observer.assert_not_called()

    def test_report_keeps_known_prefix_diagnostic_never_arbitrary_payload(self):
        fixture = PrivateRole("original")
        fixture.window.expected_pid = 7
        child = Mock(pid=7,poll=Mock(return_value=None))
        scope = object()
        route = roles(scope)["original"].route
        path = Mock()
        path.open.side_effect = lambda *_: io.BytesIO()
        for source,expected in ((prefix("source_interval"),"source_interval"), (prefix("receipt_age"),"receipt_age"),
                                (Unobserved("tail_prefix_unverified"),None)):
            if expected is None:
                source.diagnostic = "private exception string"
            attempt = report.Attempt("original",child,fixture.window.xid)
            with patch.object(bridge,"original",side_effect=source):
                attempt(fixture.closed,lambda:None,lambda:None)
            row = attempt.after_teardown(scope,route).row
            self.assertEqual(row.get("diagnostic"),expected)
            self.assertEqual(row["reason"],"tail_prefix_unverified")
        original = report.refusal("original","tail_prefix_unverified","source_age")
        good = report._reduce({"original":original,"port":report.refusal("port","passive_unqualified","route_room")})
        self.assertEqual(report.published(2,path,lambda _:good),good)
        for bad in ("raw extra detail",True,"port_passive_sampling"):
            row = dict(good,original=dict(original,diagnostic=bad))
            self.assertIsNone(report.published(2,path,lambda _:row))

    def test_prior_route_passive_and_callback_failure_are_separate(self):
        scope = object()
        known = roles(scope)["original"].route
        port_good = dict(known,effects=dict(passive.PORT_UNOBSERVED,status="OBSERVED",
                                           effects=dict.fromkeys(passive.EFFECTS,"OBSERVED")))
        not_run = dict(known,effects=dict(passive.PORT_UNOBSERVED,reason="port_actor_image"))
        partial = roles(scope)["port"].route
        cases = (
            (None,None,False,"route_unvalidated"),
            ({"status":"NOT_RUN","stage":"port_actor_scope"},None,False,"route_scope"),
            ({"status":"NOT_RUN","stage":"actor_wait_lost"},None,False,"route_actor"),
            ({"status":"NOT_RUN","stage":"env_timer_unobserved"},None,False,"route_env12"),
            ({"status":"NOT_RUN","stage":"ordinary_wait_unobserved","expected_pc":956},None,False,"route_room"),
            (not_run,"port_passive_sampling",False,"port_actor_image"),
            (not_run,"port_passive_recorder_start",False,"port_passive_recorder_start"),
            (not_run,"port_passive_record_end",False,"port_passive_record_end"),
            (partial,"port_passive_ended",False,"passive_partial"),
            (port_good,"port_passive_record_end_unverified",False,"port_passive_record_end_unverified"),
            (port_good,"port_passive_recorder_cleanup",False,"port_passive_recorder_cleanup"),
            (port_good,"port_passive_callback_ready",False,"port_passive_callback_ready"),
            (port_good,None,False,"callback_absent"),
            (port_good,None,True,"callback_result_missing"),
            (None,"port_passive_callback_ready",True,"callback_started_route_rejected"),
        )
        for row,gate,called,detail in cases:
            with self.subTest(detail=detail):
                attempt = report.Attempt("port",Mock(),7)
                attempt.started = called
                attempt.note_passive(gate)
                actual = attempt.after_teardown(scope,row).row
                self.assertEqual(actual,report.refusal("port","passive_unqualified",detail))
                self.assertIsNone(attempt.result)
