"""Generated composition through typed memory, RGB and the XRecord parser.

No X server, Wine, real game image, or host authority runs in these tests.
"""
from contextlib import contextmanager
import unittest
from unittest.mock import Mock, patch

import opening_a01_actor_tail_bridge as bridge
import opening_a01_native_batch_readbacks as readbacks
import opening_a01_original_five_arm as arm
from opening_a01_ordinary_batch_ledger import Refused
from opening_a01_original_five_diagnostic import refusal
import native_story_trigger as native
from test_opening_a01_batch_pointer_trace import FakeServer
from test_opening_a01_native_batch_readbacks import Rehearsal
from xrecord_escape import KEY_PRESS, KEY_RELEASE


class JoinedGenerated:
    def __init__(self, fault=None):
        self.snap = Rehearsal()
        self.server = FakeServer("no_end" if fault=="end" else None)
        self.server.r,self.server.window = self.snap.r,self.snap.window
        self.server.root = self.snap.window.desktop_binding[0]
        self.server.x.XDefaultRootWindow.return_value = self.server.root
        self.snap.window.xid = 0x100026
        self.snap.window.env = {"XAUTHORITY":"/generated-only/auth"}
        self.fault,self.next_page,self.issued = fault,0,[]
        self.pending_reads = 0

    def send(self,kind,check_send_clock):
        check_send_clock()
        h = self.server
        self.issued.append(kind)
        if kind == KEY_RELEASE:
            if self.fault == "no_up" and self.next_page == 0:
                return
            self.next_page += 1
            self.snap.mem[native.SNAP] = b"\0"
            if self.fault == "modal" and self.next_page == 1:
                self.snap.mem[self.snap.avg+0x88] = bytes([1])+bytes(7)
        edge_button_tick = h.tap._expected[2] if self.fault == "same_tick_down" and kind == KEY_PRESS else None
        h.queue.append(lambda:h.pointer(kind,tick=edge_button_tick))

    def after_capture(self,batch,**options):
        if self.fault == "source_capture_slow" and batch._sequence == 1:
            self.snap.wall_ms = 57
        row = self.unwrapped(**options)
        if options.get("pending_edge") is not None and row is None:
            self.pending_reads += 1
            page = self.next_page
            self.snap.mem[native.SNAP] = b"\1"
            self.snap.cursor(arm.WAITS[page+1] if self.fault=="skip" and page==1 else arm.WAITS[page])
            self.snap.page=page
        return row

    @contextmanager
    def open(self):
        h,r = self.snap,self.snap.r
        with (self.server.open() as tap,
              patch.object(native,"CODE_PIN",h.pins),
              patch.object(readbacks,"record_scope",side_effect=lambda _win:r.advance(1)),
              patch.object(readbacks,"_bind",return_value=h.api),
              patch.object(bridge,"checked_hierarchy",side_effect=h.hierarchy),
              patch.object(readbacks.Display,"grab",lambda view,app:h.frame(view,app)),
              readbacks.native_batch_readbacks(h.closed,h.plan,r.lease,
                 verify_plan=lambda plan:plan == r.expected, verify_process=h.process,
                 verify_trace=tap.verifies,clock=lambda:r.now) as batch):
            if self.fault in ("late_before_down","late_before_up"):
                normal_arm=tap.arm
                def late(kind):
                    normal_arm(kind)
                    if kind == (KEY_PRESS if self.fault=="late_before_down" else KEY_RELEASE):
                        r.advance(80)
                tap.arm=late
            self.unwrapped=batch.readback
            batch.readback=lambda **opts:self.after_capture(batch,**opts)
            yield batch,tap

    def run(self,batch,tap):
        r=self.snap.r
        return arm._drive(batch,tap,self.send,lambda:None,clock=lambda:r.now,
                          sleep=lambda seconds:r.advance(round(seconds*1000)))


class OriginalFiveTests(unittest.TestCase):
    def test_bounded_tick_failure_is_not_conflated_with_early_stale_or_dispatch_failure(self):
        for internal,label in (
            ("unobserved","trace_tick_not_advanced"),
            ("dispatch","trace_tick_dispatch_unqualified"),
            ("early_delivery","trace_tick_early_delivery"),
            ("stale_delivery","trace_tick_stale_delivery"),
        ):
            with self.subTest(internal=internal):
                error=Refused("batch_trace_tick_barrier_"+internal)
                error.original_five_phase,error.original_five_edge="down_receipt",1
                self.assertEqual(refusal(error),{"reason":label,"phase":"down_receipt","edge":1})
    def test_independent_sender_checks_ready_then_unchanged_freshness_before_fake(self):
        tap=Mock()
        tap.root,tap.ctrl,tap.data=20,21,22
        tap.window.display=":91"
        tap.error=False
        tap.x11.XOpenDisplay.return_value=23
        tap.x11.XDefaultRootWindow.return_value=20
        tap.xtst.XTestQueryExtension.return_value=1
        tap.xtst.XTestFakeButtonEvent.return_value=1
        calls=[]
        tap.prepare_dispatch.side_effect=lambda kind:calls.append(("proof",kind))
        tap.xtst.XTestFakeButtonEvent.side_effect=lambda *_:calls.append(("fake",None)) or 1
        with arm._sender(tap,lambda:None) as send:
            def stale():
                calls.append(("stale",None))
                raise Refused("readback_stale")
            with self.assertRaisesRegex(Refused,"readback_stale"):
                send(KEY_PRESS,stale)
            self.assertEqual(calls,[("proof",KEY_PRESS),("stale",None)])
            tap.xtst.XTestFakeButtonEvent.assert_not_called()
        calls.clear()
        tap.prepare_dispatch.side_effect=lambda _: (_ for _ in ()).throw(Refused("barrier_unverified"))
        with arm._sender(tap,lambda:None) as send:
            with self.assertRaisesRegex(Refused,"barrier_unverified"):
                send(KEY_PRESS,lambda:calls.append(("fresh",None)))
        self.assertEqual(calls,[])
        tap.xtst.XTestFakeButtonEvent.assert_not_called()

    def test_joined_mock_inputs_visible_targets_and_same_stream_end(self):
        h=JoinedGenerated()
        with h.open() as (batch,tap):
            self.assertEqual(h.run(batch,tap),
                {"checked_prefix_edges":5,"failure_ordinal":None,"stage":"MODEL_SEALED"})
            self.assertEqual(h.issued,[KEY_PRESS,KEY_RELEASE]*5)
            self.assertEqual(h.pending_reads,5)
            self.assertEqual([row.sequence for row in tap._events],list(range(1,11)))
            self.assertEqual(h.snap.page,5)
            self.assertEqual(tap.state,"sealed")
        h.server.xt.XTestFakeButtonEvent.assert_not_called()

    def test_negative_cases_never_issue_the_next_gesture_or_credit_completion(self):
        for fault,label,sends,counters in (
            ("late_before_down","readback_stale",[],0),
            ("late_before_up","native_five_hold_stale",[KEY_PRESS],0),
            ("no_up","batch_trace_late",[KEY_PRESS,KEY_RELEASE],0),
            ("skip","native_five_cursor",[KEY_PRESS,KEY_RELEASE],0),
            ("modal","native_batch_transition",[KEY_PRESS,KEY_RELEASE],0),
            ("end","batch_trace_end",[KEY_PRESS,KEY_RELEASE]*5,5),
        ):
            with self.subTest(fault=fault):
                h=JoinedGenerated(fault)
                with h.open() as (batch,tap):
                    with self.assertRaisesRegex(Refused,label):
                        h.run(batch,tap)
                    self.assertEqual(h.issued,sends)
                    self.assertEqual(batch.ledger.summary()["checked_prefix_edges"],counters)
                    self.assertEqual(batch.ledger.summary()["stage"],label)
                    with self.assertRaises(Refused):
                        batch.readback()
                    self.assertEqual(h.issued,sends)
                h.server.xt.XTestFakeButtonEvent.assert_not_called()
