"""Generated handoff controls. No X11, game, private hosted resources or public credit."""
from copy import deepcopy
from dataclasses import replace
import json
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import hosted_original_five_rehearsal as m
from hosted_story_actor_motion import EFFECTS, NOT_RUN, _OriginalFiveGrant, _issue_original_five
from opening_a01_ordinary_batch_ledger import Lease, Refused
from opening_a01_actor_tail_diagnostic import prefix
from opening_escape_stable import Unobserved
from test_opening_a01_original_five_arm import JoinedGenerated
from xrecord_escape import KEY_PRESS, KEY_RELEASE

OBSERVED = {"status":"OBSERVED","stage":m.actor.SUCCESS,"effects":{
    **NOT_RUN,"status":"OBSERVED","effects":dict.fromkeys(EFFECTS,"OBSERVED")}}


class Harness:
    def __init__(self):
        self.generated = JoinedGenerated()
        self.window = self.generated.snap.window
        self.before = replace(self.generated.snap.closed,window=self.window)
        self.process = SimpleNamespace(pid=self.window.expected_pid)
        self.fixture, self.disposed = Mock(return_value=True),Mock(return_value=True)
        self.verify_process, self.check = Mock(),Mock()
        self.verify_process.return_value = None
        self.output = m.DETAIL + json.dumps(self.generated.snap.plan).encode("ascii")
        self.attempt = m.Attempt(self.process,self.window,0,self.output,fixture_live=self.fixture,disposed=self.disposed)

    def run(self, closed=None, twice=False, *, partial=False, fault=None):
        motion=deepcopy(OBSERVED["effects"])
        if partial:
            motion["status"]="PARTIAL"
            motion["effects"]["feather"]="NOT_RUN"
        receipt=self.before if closed is None else closed
        def at_actor(obs,run,game,process,xid,*,effects,original_five_tail):
            assert process is self.process and xid == str(self.window.xid) and effects is True
            key,tail=original_five_tail
            deliver=lambda grant:tail(grant,self.check,self.verify_process)
            if fault=="forged":
                deliver(_OriginalFiveGrant(key,receipt,motion))
            else:
                _issue_original_five((object() if fault=="wrong_key" else key,deliver),receipt,motion)
            if twice:
                _issue_original_five((key,deliver),receipt,motion)
            return {**OBSERVED,"effects":deepcopy(motion) if fault=="copied_row" else motion}

        with patch.object(m.actor,"capture",side_effect=at_actor):
            return self.attempt.capture(object(),object(),object())

    def local_arm(self, closed, plan, checkpoint, **callbacks):
        assert closed is self.before and checkpoint is self.check
        assert callbacks["verify_plan"](plan) and not callbacks["verify_plan"](dict(plan))
        epoch = Lease("original",closed.scope,closed.window,object())
        assert callbacks["verify_fixture"](epoch) is True
        assert callbacks["verify_receiver"](epoch) is True
        assert not callbacks["verify_fixture"](replace(epoch,scope=object()))
        with self.generated.open() as (batch,tap):
            return self.generated.run(batch,tap)


class HostedOriginalFiveRehearsalTests(unittest.TestCase):
    def test_preclose_plan_parser_accepts_only_fixed_detail_and_success(self):
        h = Harness()
        self.assertEqual(m.vetted_plan(0,b"Godot Engine v4.7.stable.official - https://godotengine.org\n\n" + h.output),
                         h.generated.snap.plan)
        bad = [(2,h.output),(False,h.output),(0,h.output+b"\nextra"),(0,b"x"*(m.PLAN_LIMIT+1)),
               (0,h.output.replace(b'"provenance":',b'"provenance":0,"provenance":')),
               (0,h.output.replace(b'1262',b'1264'))]
        for rc,out in bad:
            with self.subTest(rc=rc,head=out[:30]),self.assertRaises(Unobserved):
                m.vetted_plan(rc,out)

    def test_passive_callback_passes_exact_receiver_to_generated_five_and_no_sixth(self):
        h = Harness()
        with patch.object(m,"observe_original_five",side_effect=h.local_arm) as arm:
            self.assertTrue(h.attempt.after_teardown(h.run(),h.check))
        self.assertEqual(arm.call_count,1)
        self.assertEqual(h.generated.issued,[KEY_PRESS,KEY_RELEASE]*5)
        self.assertFalse(h.attempt.after_teardown(OBSERVED,h.check))

    def test_bound_partial_runs_exact_five_without_upgrading_any_effect(self):
        h=Harness()
        with patch.object(m,"observe_original_five",side_effect=h.local_arm) as arm:
            row=h.run(partial=True)
            self.assertEqual(row["effects"]["status"],"PARTIAL")
            self.assertEqual(row["effects"]["effects"]["feather"],"NOT_RUN")
            self.assertTrue(h.attempt.after_teardown(row,h.check))
        arm.assert_called_once()
        self.assertEqual(h.generated.issued,[KEY_PRESS,KEY_RELEASE]*5)

    def test_forged_wrong_attempt_or_copied_partial_cannot_credit_dialogue(self):
        for fault in ("forged","wrong_key","copied_row"):
            h=Harness()
            with self.subTest(fault=fault),patch.object(m,"observe_original_five",side_effect=h.local_arm) as arm:
                row=h.run(partial=True,fault=fault)
                self.assertFalse(h.attempt.after_teardown(row,h.check))
                if fault=="copied_row":
                    arm.assert_called_once()  # Valid live grant; final public row did not match.
                else:
                    arm.assert_not_called()
                    self.assertEqual(h.generated.issued,[])

    def test_changed_receiver_dead_fixture_and_missing_passive_never_reach_arm(self):
        for fault in ("desktop","dead","no_close"):
            h=Harness()
            with self.subTest(fault=fault),patch.object(m,"observe_original_five") as arm:
                if fault == "desktop":
                    h.window.desktop_binding = (42,99)
                    row=h.run()
                elif fault == "dead":
                    h.fixture.side_effect = [True,False]
                    row=h.run()
                else:
                    with patch.object(m.actor,"capture",return_value=OBSERVED):
                        row=h.attempt.capture(object(),object(),object())
                self.assertFalse(h.attempt.after_teardown(row,h.check))
                self.assertEqual(h.attempt.diagnostic(row),{
                    "reason":{"desktop":"arm_scope","dead":"fixture_lease_lost",
                              "no_close":"passive_callback_absent"}[fault],
                    **({"prelude_stage":"passive_observed_without_callback"} if fault == "no_close" else {})})
                arm.assert_not_called()
        h=Harness()
        absent={"status":"NOT_RUN","stage":"actor_timer_unobserved"}
        with patch.object(m.actor,"capture",return_value=absent),patch.object(m,"observe_original_five") as arm:
            self.assertIs(h.attempt.capture(object(),object(),object()),absent)
            self.assertEqual(h.attempt.diagnostic(absent),
                             {"reason":"actor_endpoint_unverified","prelude_stage":"actor_timer_unobserved"})
            arm.assert_not_called()

    def test_active_diagnosis_preserves_phase_not_counter_and_never_retries(self):
        for fault,reason,phase,events,edge in (
            ("source_capture_slow","acquisition_span","source_approval",[],1),
            ("late_before_down","authorization_freshness","down_receipt",[],1),
            ("same_tick_down","trace_same_marker_tick","down_receipt",[KEY_PRESS],1),
            ("no_up","input_unverified","up_receipt",[KEY_PRESS,KEY_RELEASE],1),
            ("skip","target_cursor","target_readback",[KEY_PRESS,KEY_RELEASE],1),
            ("modal","target_cursor","target_readback",[KEY_PRESS,KEY_RELEASE],1),
            ("end","trace_end_unverified","trace_end",[KEY_PRESS,KEY_RELEASE]*5,None)):
            h=Harness()
            h.generated.fault=fault
            if fault=="end":
                h.generated.server.fault="no_end"
            with self.subTest(fault=fault),patch.object(m,"observe_original_five",side_effect=h.local_arm) as arm:
                row=h.run()
                self.assertFalse(h.attempt.after_teardown(row,h.check))
                self.assertEqual(h.attempt.diagnostic(row),
                                 {"reason":reason,"phase":phase,**({"edge":edge} if edge is not None else {})})
                self.assertEqual(h.generated.issued,events)
                with self.assertRaises(Unobserved):
                    h.run()
                arm.assert_called_once()

    def test_lost_live_fixture_and_stale_bridge_refusal_are_distinct(self):
        h=Harness()
        def fixture_loses(closed,plan,checkpoint,**providers):
            token=Lease("original",closed.scope,closed.window,object())
            h.fixture.return_value=False
            self.assertFalse(providers["verify_fixture"](token))
            exc=Refused("batch_trace_receiver")
            exc.original_five_phase,exc.original_five_edge="source_approval",2
            raise exc
        with patch.object(m,"observe_original_five",side_effect=fixture_loses) as arm:
            row = h.run()
            self.assertFalse(h.attempt.after_teardown(row,h.check))
            self.assertEqual(h.attempt.diagnostic(row),
                             {"reason":"fixture_lease_lost","phase":"source_approval","edge":2})
            self.assertEqual(h.generated.issued,[])
            arm.assert_called_once()
        for fault in ("receipt_age","receipt_interval","receipt_owner","receipt_wait"):
            h=Harness()
            def broken_receipt(*args,**kw):
                try:
                    raise prefix(fault)
                except Unobserved:
                    raise Refused("native_batch_receipt")
            with self.subTest(fault=fault),patch.object(m,"observe_original_five",side_effect=broken_receipt):
                row=h.run()
                self.assertFalse(h.attempt.after_teardown(row,h.check))
                self.assertEqual(h.attempt.diagnostic(row),{"reason":fault})
                self.assertEqual(h.generated.issued,[])

    def test_cancelled_before_close_or_after_arm_is_not_a_retry(self):
        for stop_at in (1,2):
            h=Harness()
            h.check.side_effect = [None]*(stop_at-1) + [RuntimeError("stop")] + [None]
            with self.subTest(stop_at=stop_at),patch.object(m,"observe_original_five",side_effect=h.local_arm) as arm:
                with self.assertRaisesRegex(RuntimeError,"stop"):
                    h.run()
                self.assertEqual(arm.call_count,stop_at-1)
                self.assertFalse(h.attempt.after_teardown(OBSERVED,h.check))
                with self.assertRaises(Unobserved):
                    h.run()

    def test_refusal_duplicate_tail_and_lost_teardown_cannot_produce_success(self):
        for fault in ("refused","duplicate","teardown","actor"):
            h=Harness()
            with self.subTest(fault=fault),patch.object(m,"observe_original_five",
                    side_effect=Refused("batch_trace_late") if fault=="refused" else h.local_arm) as arm:
                if fault == "duplicate":
                    with self.assertRaises(Unobserved):
                        h.run(twice=True)
                    row=OBSERVED
                else:
                    row=h.run()
                if fault == "teardown":
                    h.disposed.return_value = False
                if fault == "actor":
                    row = {**row,"effects":NOT_RUN}
                self.assertFalse(h.attempt.after_teardown(row,h.check))
                with self.assertRaises(Unobserved):
                    h.run()
                self.assertEqual(arm.call_count,1)


if __name__ == "__main__":
    unittest.main()
