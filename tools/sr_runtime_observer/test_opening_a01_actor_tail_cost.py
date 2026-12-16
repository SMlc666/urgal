"""Generated scope-call counts and refusal diagnostics; no X or game process."""
from contextlib import nullcontext
from dataclasses import replace
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from PIL import ImageDraw

import hosted_story_actor_motion as original_passive
import hosted_story_next_line_pair as report
import opening_a01_first_actor as actor_route
import opening_port_actor_route as port_route
import opening_escape_x11 as window_scope
import opening_a01_actor_tail as leaf
import opening_a01_actor_tail_bridge as bridge
import opening_a01_actor_tail_x11 as xrecord
import opening_native_actor_passive as interval_gate
import opening_port_actor_passive as port
import opening_a01_env12 as env_route
from opening_a01_env12 import Sample
from opening_escape_stable import Interval, NS_MS, Unobserved
from test_opening_a01_actor_tail import Generated
from test_opening_a01_actor_tail_bridge import PrivateRole


class ScopeEquivalence(unittest.TestCase):
    def test_each_rgb_capture_check_is_single_and_still_brackets_the_app_frame(self):
        for role in ("original","port"):
            with self.subTest(role=role):
                r = PrivateRole(role)
                rows = []
                xr = Mock()
                owned = Mock()
                window_checks = Mock()
                oracle = Mock(return_value=False)
                def app_frame(view,window):
                    self.assertIs(window,r.window)
                    rows.append(window.xid)
                    return r.g.pages[1 if r.moved else 0]
                # The helper sets its own lower-level transport mocks, so
                # substitute only the checked function after it calls original/port.
                actual = getattr(bridge,role)
                def enter(closed,checkpoint,process,*,clock):
                    with (patch.object(bridge,"record_scope",window_checks),
                          patch.object(bridge,"_app_image",app_frame),
                          patch.object(bridge.OwnedScope,"check",owned),
                          patch.object(xrecord,"record_scope",xr),
                          patch.object(bridge,"checked_hierarchy",side_effect=lambda *a,**k:
                              oracle(*a,**k) or False)):
                        return actual(closed,checkpoint,process,clock=clock)
                with patch.object(bridge,role,side_effect=enter):
                    result = r.go()
                self.assertEqual(result["status"],"OBSERVED")
                self.assertEqual(r.delivery.calls,[2,3,"seal"])
                self.assertGreater(len(rows),3)
                # Every frame still has BOTH independent same-window image
                # checks. XRecord keeps its own separate exact owner checks.
                expected_window_checks = len(rows)*2 + int(role=="original")
                self.assertEqual(window_checks.call_count,expected_window_checks)
                self.assertEqual(oracle.call_count,len(rows)*2)
                self.assertGreater(xr.call_count,2)
                self.assertEqual(owned.call_count,
                    expected_window_checks+xr.call_count if role=="port" else 0)
                # Initial XRecord binding + XRecord boundary checks, along
                # with one live process identity check per capture boundary.
                self.assertEqual(r.verify.call_count,expected_window_checks+xr.call_count)
                for call in (*window_checks.call_args_list,*xr.call_args_list):
                    self.assertIs(call.args[0],r.window)

    def test_latest_process_x_scope_and_port_owner_remain_independent_refusals(self):
        for role,fail in (("original","process"),("original","xscope"),("port","owner"),("port","xscope")):
            with self.subTest(role=role,fail=fail):
                r = PrivateRole(role)
                actual = getattr(bridge,role)
                calls = []
                def stop_process():
                    calls.append("process")
                    if fail=="process":
                        raise Unobserved("actor_scope")
                def stop_xscope(window):
                    calls.append("xscope")
                    self.assertIs(window,r.window)
                    if fail=="xscope":
                        raise Unobserved("input_scope")
                def stop_owner():
                    calls.append("owner")
                    if fail=="owner":
                        raise Unobserved("ordinary_scope")
                def enter(closed,checkpoint,_process,*,clock):
                    # These failures are injected only at the XRecord-side
                    # checks; keep the bridge's initial capture intact.
                    original_process = Mock(return_value=None)
                    def start_seed(window,seed,capture,verify,checkpoint):
                        with patch.object(xrecord,"record_scope",stop_xscope):
                            return xrecord.observe_owned(window,seed,capture,verify,checkpoint)
                    def process():
                        return stop_process() if active else original_process()
                    def owner(_owned_scope):
                        if active:
                            stop_owner()
                    active = False
                    def go_x(*args,**kwargs):
                        nonlocal active
                        active = True
                        return start_seed(*args,**kwargs)
                    with patch.object(bridge,"observe_owned",go_x),patch.object(bridge.OwnedScope,"check",owner):
                        return actual(closed,checkpoint,process,clock=clock)
                with patch.object(bridge,role,side_effect=enter),self.assertRaises(Unobserved):
                    r.go()
                self.assertEqual(r.delivery.calls,[])
                r.recorder.assert_not_called()
                self.assertIn("process",calls)


    def test_only_tail_callback_gets_process_check_existing_passive_keeps_full_guard(self):
        for role in ("original","port"):
            with self.subTest(role=role):
                r = PrivateRole(role)
                window = r.window
                process = Mock(pid=7,poll=Mock(return_value=None))
                obs = Mock(owned_anchor=Mock(return_value=True))
                window.expected_pid = process.pid
                run = Path("/generated_actor_cost")
                tail = Mock()
                prov = SimpleNamespace(scope=r.g.scope)
                passive_guard = Mock()
                live_owner = Mock()
                def observe(*a,passive_effects,**kw):
                    return passive_effects(r.closed.terminal)
                def motion(*a,after_close,**kw):
                    # Test exact shipped route contracts. The passive and
                    # tail verifiers are each evaluated with the same live
                    # process/receiver, but only passive calls X ownership.
                    args = a[-1]
                    self.assertTrue(callable(args))
                    args()
                    count = passive_guard.call_count
                    owner_count = live_owner.call_count
                    tail.side_effect = lambda closed,checkpoint,verify_process: verify_process()
                    after_close(r.closed)
                    obs.owned_anchor.assert_called_with(process)
                    self.assertEqual(passive_guard.call_count,count)
                    self.assertEqual(live_owner.call_count,owner_count)
                    return {"status":"OBSERVED"}
                with patch.object(actor_route,"observe",side_effect=observe), \
                     patch.object(bridge.OwnedScope,"check",live_owner):
                    if role=="original":
                        def env_prefix(*a,after_env12,**kw):
                            return after_env12(window,r.owner,lambda:None,prov)
                        with (patch.object(env_route,"capture",env_prefix),
                              patch.object(original_passive,"capture_motion",motion),
                              patch.object(window_scope,"record_scope",passive_guard)):
                            result=actor_route.capture(obs,run,run/"game",process,str(window.xid),effects=True,tail=tail)
                            self.assertEqual(passive_guard.call_count,3)  # route entry, passive, route exit
                    else:
                        r.projection.path=run/"port"/"letter-state"
                        r.projection.env12_enabled=True
                        with (patch.object(env_route,"observe_once",return_value=prov),
                              patch.object(port_route,"record_scope",passive_guard),
                              patch.object(Path,"exists",return_value=False),
                              patch.object(Path,"is_symlink",return_value=False)):
                            result=port_route.capture_after_ordinary(obs,run,process,window,r.projection,r.owner,
                                {"status":"OBSERVED","stage":port_route.SUCCESS},passive=motion,tail=tail)
                            self.assertEqual(passive_guard.call_count,2)  # route entry, passive
                            self.assertEqual(live_owner.call_count,2)
                self.assertEqual(result["status"],"OBSERVED")
                tail.assert_called_once()


class DownRefusals(unittest.TestCase):
    def test_final_down_predicates_only_add_fixed_refusal_details(self):
        for fault,want in (("identity","down_approval_identity"),("age","down_approval_age"),
                           ("deadline","down_source_deadline"),("typed","down_source_wait"),
                           ("optical","down_source_optical"),("support","down_source_support"),
                           ("audit","down_audit_unverified"),("sample_age","down_sample_age")):
            with self.subTest(fault=fault):
                r=Generated("source_lost" if fault=="typed" else None)
                original_sample=r.sample
                def sample():
                    row=original_sample()
                    if getattr(r,"pre_down_sample",False) and fault in ("optical","support"):
                        image=row.image.copy()
                        pen=ImageDraw.Draw(image)
                        box=(612,452,632,472) if fault=="optical" else (300,259,313,270)
                        pen.rectangle(box,fill=0)
                        return replace(row,image=image)
                    return row
                r.sample=sample
                def act(approve,before_down):
                    row=approve()
                    r.pre_down_sample=True
                    if fault=="age":
                        r.advance(56)
                    if fault=="deadline":
                        r.now=r.audit_begin+150*NS_MS
                    before_down(replace(row) if fault=="identity" else row)
                    self.fail("refusal must occur before authorization")
                r.act=act
                orig_audit=r.verify_audit
                def audit(*args):
                    if getattr(r,"pre_down_sample",False):
                        if fault=="audit":
                            return False
                        if fault=="sample_age":
                            r.advance(56)
                    return orig_audit(*args)
                r.verify_audit=audit
                with (patch.object(leaf,"PRE_MS",150 if fault=="deadline" else leaf.PRE_MS),
                      self.assertRaisesRegex(Unobserved,"^tail_down_unverified$") as reason):
                    r.run()
                self.assertEqual(reason.exception.diagnostic,want)
                self.assertEqual(r.sent,0)
                fixed=report.refusal("original","tail_down_unverified",want)
                self.assertEqual(report.fixed("original",fixed),fixed)
                self.assertIsNone(report.fixed("original",dict(fixed,diagnostic="private string")))


class PassiveSamplerRefusals(unittest.TestCase):
    def test_wait_focus_cover_and_body_failures_preserve_existing_refusal(self):
        for fault,detail in (("focus","port_sample_focus_before"),("wait","port_sample_wait_before"),
                             ("cover","port_sample_hierarchy_after"),("body","port_sample_body")):
            with self.subTest(fault=fault):
                r = PrivateRole("port")
                listener=Mock(state="ready",context=1,error=False,pair=SimpleNamespace(invalid=False))
                note=Mock()
                anchor_passes=[False]
                def focus(*_,**__):
                    if anchor_passes[0] and fault=="focus":
                        raise Unobserved("input_scope")
                listener.check_clear.side_effect=focus
                listener.pump.side_effect=lambda _:r.g.advance(1)
                hits=0
                def cover(*_,**__):
                    nonlocal hits
                    hits+=1
                    return fault=="cover" and hits==4
                def projection(*_,**__):
                    return None if fault=="wait" and anchor_passes[0] else 1162
                def render(*_):
                    return r.g.pages[int(fault=="body" and anchor_passes[0])]
                real_passive=interval_gate.passive
                def run(*a,**kw):
                    anchor_passes[0]=True
                    return real_passive(*a,**kw)
                with (patch.object(port,"recorder",return_value=nullcontext(listener)),
                      patch.object(port,"checked_hierarchy",side_effect=cover),
                      patch.object(port,"_pixels",side_effect=render),
                      patch.object(bridge.RoomProjection,"read",side_effect=projection),
                      patch.object(bridge.OwnedScope,"check"),patch.object(port,"passive",side_effect=run)):
                    callback = Mock()
                    capture=port.capture_motion(r.window,r.projection,r.owner,r.g.scope,r.closed.terminal,lambda:None,
                                                r.verify,clock=lambda:r.g.now,sleep=r.g.sleep,after_close=callback,
                                                tail_diagnostic=note)
                self.assertEqual(capture["reason"],"actor_effect_bracket")
                self.assertEqual(note.call_args.args,(detail,))
                callback.assert_not_called()
                listener.send.assert_not_called()
                attempt=report.Attempt("port",Mock(),7)
                attempt.note_passive(note.call_args.args[0])
                route={"status":"OBSERVED","stage":"a01_first_actor_through_1162","effects":capture}
                self.assertEqual(attempt.after_teardown(object(),route).row["diagnostic"],detail)

    def test_sample_clock_failures_leave_optical_receipt_unqualified(self):
        for fault,expected in (("wide","port_sample_width"),("gap","port_sample_cadence"),
                               ("late","port_sample_delivery_age"),("typed","port_sample_typed_bracket"),
                               ("image","port_sample_frame_shape")):
            with self.subTest(fault=fault):
                r=PrivateRole("port")
                note=Mock()
                prior=r.g.now
                endpoint=interval_gate.Endpoint(r.g.scope,Interval(prior-NS_MS,prior))
                begin=prior+(81 if fault=="gap" else 0)*NS_MS
                end=begin+(56 if fault=="wide" else 2)*NS_MS
                def sample():
                    r.g.now=end+(81 if fault=="late" else 0)*NS_MS
                    return Sample(r.g.scope,Interval(begin,end),interval_gate.WAIT,
                                  None if fault=="typed" else interval_gate.WAIT,
                                  None if fault=="image" else r.g.pages[0])
                row=interval_gate.passive(endpoint,sample,lambda _:True,lambda:None,
                                          clock=lambda:r.g.now,sleep=r.g.sleep,role="port",sample_diagnostic=note)
                self.assertEqual(row["reason"],"actor_effect_bracket")
                note.assert_called_once_with(expected)
