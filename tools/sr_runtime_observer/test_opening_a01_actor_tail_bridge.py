"""Same-worker actor-tail bridge: generated role, bytes, and delivered-input fixtures."""
from contextlib import ExitStack, contextmanager, nullcontext
from dataclasses import replace
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from PIL import Image

import hosted_story_actor_motion as native
import opening_a01_actor_tail as leaf
import opening_a01_actor_tail_bridge as m
import opening_a01_actor_tail_x11 as x
import opening_port_actor_passive as port
from opening_a01_env12 import Sample
from opening_escape_stable import Interval, NS_MS, Unobserved
from test_opening_a01_actor_tail import Generated
from test_opening_a01_actor_tail_x11 import Delivery


BINDING = (11,12,13,14,bytes((11,27,18,6)))


class PrivateRole:
    def __init__(self, role, fault=None):
        self.role,self.fault = role,fault
        self.g = Generated(role=role)
        self.window = object.__new__(m.VirtualOpeningWindow if role == "original" else m.OwnedOpeningWindow)
        self.window.role,self.window.depth,self.window.exact_focus = role,16 if role == "original" else 24,True
        self.window.display,self.window.xid,self.window.desktop_binding = ":7",1002,(1000,1001)
        self.delivery = Delivery(self.g,"end" if fault == "missing_input_end" else None)
        self.verify = Mock()
        self.verify.return_value = None
        self.api = Mock()
        self.api.XOpenDisplay.return_value = 10
        self.api.XDefaultRootWindow.return_value = 1000
        self.projection = None
        terminal = replace(self.g.seed.terminal,before=1162,after=1162)
        if role == "original":
            self.owner = m.OwnedVmReader(lambda *_: b"")
        else:
            self.owner = object.__new__(m.OwnedScope)
            self.owner.window,self.owner.root,self.owner.view = self.window,1000,Mock()
            self.owner.api,self.owner.display = self.api,10
            self.projection = object.__new__(m.RoomProjection)
            self.projection.actor_tail = self.projection.actor_motion = True
            self.projection.previous = 21
        self.closed = m.PassiveClose(self.window,self.g.scope,terminal,self.g.now,self.owner,self.projection,
                                     BINDING if role == "original" else ())

    @property
    def moved(self):
        return len(self.delivery.pair.edges) == 2

    def state(self):
        self.g.advance(1)
        pc = 1184 if self.moved else 1162
        if self.fault == "stale_source":
            return None
        if self.fault == "changed_wait":
            return 1184
        return pc

    def native(self, _):
        pc = self.state()
        if pc is None:
            return None
        if self.moved and self.fault == "skipped":
            return "actor_tail_unexpected",(1,11,15,16,3584)
        changed = self.moved and self.fault == "changed_vmid"
        binding = (17,*BINDING[1:]) if self.fault == "changed_owner" else BINDING
        return (pc,binding),(1,11,18 if changed else 15,16,3584)

    def projection_read(self, phase, *, _audit):
        assert phase == "actor_tail"
        if self.fault == "protocol":
            _audit("sequence")
            return None
        if self.fault == "stale_source":
            _audit("stale")
        return self.state()

    def hierarchy(self, view, root, desktop, xid, *, depth):
        assert (root,desktop,xid,depth) == (1000,1001 if self.role == "original" else None,
                                            self.window.xid,self.window.depth)
        return self.fault in ("cover","late_cover") and (self.fault == "cover" or self.moved)

    def go(self):
        def get_image():
            if self.fault == "wrong_source_body":
                return self.g.pages[1]
            return self.g.pages[int(self.moved and self.fault != "old_pixels")]

        with ExitStack() as st:
            st.enter_context(patch.object(m,"record_scope"))
            st.enter_context(patch.object(m,"_caught_x_errors",return_value=nullcontext()))
            st.enter_context(patch.object(m,"checked_hierarchy",side_effect=self.hierarchy))
            st.enter_context(patch.object(m,"_bind",return_value=self.api))
            disp = st.enter_context(patch.object(m,"Display"))
            disp.return_value.grab.side_effect = lambda xid: get_image().tobytes() if xid == self.window.xid else b""
            st.enter_context(patch.object(m,"_pixels",side_effect=lambda api,display,xid:
                get_image() if xid == self.window.xid else None))
            st.enter_context(patch.object(m,"native_actor_tail_witness",side_effect=self.native))
            st.enter_context(patch.object(m.OwnedScope,"check"))
            st.enter_context(patch.object(m.RoomProjection,"read",side_effect=self.projection_read))
            st.enter_context(patch.object(x,"record_scope"))
            self.recorder = st.enter_context(patch.object(x,"recorder",return_value=nullcontext(self.delivery)))
            st.enter_context(patch.object(x,"time",SimpleNamespace(monotonic_ns=lambda:self.g.now,sleep=self.g.sleep)))
            st.enter_context(patch.object(leaf,"POST_MS",250))
            return getattr(m,self.role)(self.closed,lambda:None,self.verify,clock=lambda:self.g.now)


class TestPrivateOwnedRole(unittest.TestCase):
    def test_both_roles_use_one_owned_stream_after_the_typed_rgb_source(self):
        for role in ("original","port"):
            with self.subTest(role=role):
                r = PrivateRole(role)
                row = r.go()
                self.assertEqual((row["status"],row["role"],row["coverage_credit"]),("OBSERVED",role,"NONE"))
                self.assertEqual(r.delivery.calls,[2,3,"seal"])
                self.assertIs(r.recorder.call_args.args[0],r.window)
                if role == "original":
                    r.api.XCloseDisplay.assert_called_once_with(10)
                with self.assertRaisesRegex(Unobserved,"tail_prefix_unverified"):
                    r.go()
                self.assertEqual(r.delivery.calls,[2,3,"seal"])

    def test_refuses_before_recording_or_down(self):
        for role,fault,reason in (
            ("port","late_close","tail_prefix_unverified"),
            ("port","wrong_role","tail_prefix_unverified"),
            ("port","protocol","tail_projection"),
            ("port","stale_source","tail_prefix_unverified"),
            ("original","stale_source","tail_prefix_unverified"),
            ("port","changed_wait","tail_prefix_unverified"),
            ("original","cover","tail_capture_cover"),
            ("port","cover","tail_capture_cover"),
            ("original","changed_owner","tail_scope"),
            ("port","wrong_source_body","tail_prefix_unverified"),
            ("port","disabled","tail_scope"),
        ):
            with self.subTest(role=role,fault=fault):
                r = PrivateRole(role,fault)
                if fault == "late_close":
                    r.g.advance(151)
                elif fault == "wrong_role":
                    r.window.role = "original"
                elif fault == "disabled":
                    r.projection.actor_tail = False
                with self.assertRaisesRegex(Unobserved,reason):
                    r.go()
                r.recorder.assert_not_called()
                self.assertEqual(r.delivery.calls,[])

    def test_invalid_target_never_retries_or_emits_a_second_pair(self):
        for role,fault,error in (
            ("original","changed_vmid","tail_scope"),
            ("original","skipped","tail_skipped_or_regressed"),
            ("original","late_cover","tail_capture_cover"),
            ("port","old_pixels","tail_target_optical"),
            ("port","missing_input_end","tail_input_audit"),
        ):
            with self.subTest(fault=fault):
                r = PrivateRole(role,fault)
                with self.assertRaisesRegex(Unobserved,error):
                    r.go()
                self.assertEqual(r.delivery.calls[:2],[2,3])
                self.assertEqual(r.delivery.calls.count(2),1)
                self.assertEqual(r.delivery.calls.count(3),1)


class TestPassiveClose(unittest.TestCase):
    def test_both_producers_only_handoff_after_drain_close_and_valid_presence(self):
        for role in ("original","port"):
            cases = ("complete","no_end","cleanup_error","partial")
            if role == "port":
                cases += ("cleanup_raise",)
            for context_status in cases:
                with self.subTest(role=role,context_status=context_status):
                    self.check_role(role,context_status)

    def check_role(self,role,context_status):
        r = PrivateRole(role)
        mod = native if role == "original" else port
        listener = Mock(state="ready",context=88,error=False,pair=SimpleNamespace(invalid=False))

        def finish():
            listener.state = "ready" if context_status == "no_end" else "ended"
        listener.finish.side_effect = finish

        @contextmanager
        def recorder(*_,**__):
            try:
                yield listener
            finally:
                listener.state = "closing"  # Actual base Recorder.close resets state.
                listener.context = 0
                listener.error = context_status == "cleanup_error"
                if context_status == "cleanup_raise":
                    raise OSError("private cleanup detail")

        def modeled_passive(endpoint,sample,verify,*_,**__):
            assert verify(endpoint)
            assert verify(endpoint)
            row = native.NOT_RUN if role == "original" else port.PORT_UNOBSERVED
            effects = dict.fromkeys(mod.EFFECTS,"OBSERVED")
            if context_status == "partial":
                effects["blink"] = "NOT_RUN"
            return dict(row,status="PARTIAL" if context_status == "partial" else "OBSERVED",effects=effects)

        def handed(closed):
            self.assertEqual(listener.state,"closing")
            self.assertFalse(listener.context)
            self.assertFalse(listener.error)
            self.assertIs(closed.window,r.window)
            self.assertIs(closed.scope,r.g.scope)
            self.assertIs(closed.terminal,r.closed.terminal)

        callback = Mock(side_effect=handed)
        with (patch.object(mod,"recorder",recorder),
              patch.object(mod,"checked_hierarchy",return_value=False),
              patch.object(mod,"room_art",return_value=True),
              patch.object(mod,"interlude_pixels",return_value=True),
              patch.object(mod,"passive",modeled_passive)):
            common = (r.g.scope,r.closed.terminal,lambda:None,r.verify)
            options = dict(after_close=callback,clock=lambda:r.g.now,sleep=r.g.sleep)
            if role == "port":
                phase = Mock()
                options["tail_diagnostic"] = phase
                with (patch.object(mod,"_pixels",return_value=r.g.pages[0]),
                      patch.object(mod.Book,"live",return_value=True),
                      patch.object(m.RoomProjection,"read",return_value=1162),
                      patch.object(m.OwnedScope,"check")):
                    result = mod.capture_motion(r.window,r.projection,r.owner,*common,**options)
                diagnostics = [entry.args[0] for entry in phase.call_args_list]
                self.assertEqual(diagnostics[:4],["port_passive_adapter_entry","port_passive_recorder_start",
                                                   "port_passive_sampling","port_passive_record_end"])
                self.assertEqual(diagnostics[-1],{
                    "complete":"port_passive_callback_ready","no_end":"port_passive_record_end_unverified",
                    "cleanup_error":"port_passive_recorder_cleanup","partial":"port_passive_ended",
                    "cleanup_raise":"port_passive_recorder_cleanup",
                }[context_status])
            else:
                with (patch.object(mod,"Display") as display,
                      patch.object(mod,"_bind"),
                      patch.object(mod,"stable_native",return_value=BINDING)):
                    display.return_value.grab.return_value = r.g.pages[0].tobytes()
                    result = mod.capture_motion(r.window,r.owner,*common,**options)
        expected = {"partial":"PARTIAL","cleanup_raise":"NOT_RUN"}.get(context_status,"OBSERVED")
        self.assertEqual(result["status"],expected,result)
        self.assertEqual(callback.call_count,int(context_status == "complete"))
        listener.send.assert_not_called()
