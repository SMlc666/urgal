"""Generated original memory/window/tape providers. No game or X input."""
from contextlib import contextmanager
from dataclasses import replace
import struct
import unittest
from unittest.mock import Mock, patch

from hosted_story_actor_motion import (
    ACTORS, BG, PANEL_VTABLE, STAGE_VTABLE, SUBWIN_VTABLE, native_actor_tail_witness,
)
from native_opening_calibration import OwnedVmReader
import native_story_trigger as n
import opening_a01_actor_tail_bridge as shared
import opening_a01_ordinary_batch_ledger as model
import opening_a01_native_batch_readbacks as adapter
from opening_escape_stable import NS_MS
from opening_first_route import VirtualOpeningWindow
from test_native_story_trigger import NativeStoryFixture
from test_opening_a01_ordinary_batch_ledger import Generated, outline


def u32(value):
    return struct.pack("<I",value)


class Rehearsal:
    def __init__(self, plan=None):
        self.r = Generated(plan=outline() if plan is None else plan)
        self.plan = self.r.plan
        self.avg,self.vm,self.code,self.mem,self.pins = NativeStoryFixture().fixture(1,1162,1,0)
        stage,sub,time = 0x731000,0x732000,0x733000
        self.binding = (self.avg,stage,sub,time,bytes((11,27,18,6)))
        self.mem.update({
            0x5E13D4:b"\0",0x5FD114:b"\0",0x5E093C:self.binding[-1],
            BG:u32(1260),ACTORS:struct.pack("<iii",-1,90,-1),
            self.avg+0x55:b"\x03",self.avg+0x88:b"\0"*8,self.avg+0x6c:u32(stage),self.avg+0x74:u32(sub),
            stage:u32(STAGE_VTABLE),stage+0xa1:b"\1",stage+0xdc:u32(265),
            stage+0x1b8:u32(2),stage+0x1d0:u32(5),
            sub:u32(SUBWIN_VTABLE),sub+0xcc:u32(time),sub+0x1f8:u32(1),
            time:u32(PANEL_VTABLE),time+0x25:b"\1",time+0x68:struct.pack("<4i",559,0,81,26),
        })
        self.window = object.__new__(VirtualOpeningWindow)
        self.window.role,self.window.depth,self.window.exact_focus = "original",16,True
        self.window.display,self.window.xid,self.window.desktop_binding = ":91",3002,(3000,3001)
        self.window.expected_pid = 4002
        r = self.r
        r.lease = model.Lease("original",r.lease.scope,self.window,r.lease.recorder)
        self.read = OwnedVmReader(lambda offset,length:self.mem.get(offset,b""))
        self.closed = shared.PassiveClose(self.window,r.lease.scope,
            replace(r.anchor.terminal,before=1162,after=1162),r.anchor.passive_done_ns,self.read,
            native_binding=self.binding)
        self.process = Mock(return_value=None)
        self.scope = Mock()
        self.api = Mock()
        self.api.XDefaultRootWindow.return_value = self.window.desktop_binding[0]
        self.api.XOpenDisplay.return_value = 171
        self.page = 0
        self.view_trace = []
        self.wall_ms = 2
        self.cover = False

    def cursor(self,pc):
        self.mem[n.SNAP+0xda4] = struct.pack("<IIiBB",1,n.BUILD_CRC,pc,0,0)
        self.mem[self.vm+0x68] = u32(pc)

    def hierarchy(self,view,root,desktop,app,*,depth):
        assert (root,desktop,app,depth) == (3000,3001,self.window.xid,16)
        assert view.display == 171
        self.view_trace.append("hierarchy")
        return self.cover

    def frame(self,view,app):
        assert view.display == 171 and app == self.window.xid
        self.view_trace.append("app_rgb565")
        self.r.advance(self.wall_ms)
        return self.r.pages[self.page].tobytes()

    @contextmanager
    def open(self, *, verify=True, lease=None, original_five_fixture=None):
        def grab(view,app):
            return self.frame(view,app)
        with (patch.object(n,"CODE_PIN",self.pins),
              patch.object(adapter,"record_scope",self.scope),
              patch.object(adapter,"_bind",return_value=self.api),
              patch.object(shared,"checked_hierarchy",side_effect=self.hierarchy),
              patch.object(adapter.Display,"grab",grab),
              adapter.native_batch_readbacks(self.closed,self.plan,self.r.lease if lease is None else lease,
                  verify_plan=lambda plan:verify and plan == self.r.expected,
                  verify_process=self.process,
                  verify_trace=lambda row:any(row is t for t in self.r.traces),
                  clock=lambda:self.r.now,original_five_fixture=original_five_fixture) as batch):
            yield batch

    def begin(self, batch):
        first = batch.readback()
        batch.ledger.open(batch.anchor,first,self.r.tape())

    def approve(self,batch,index):
        self.r.advance(80)
        source = self.plan["edges"][index]["from_wait_pc"]
        receipt = batch.readback()
        token = batch.ledger.authorize(receipt,self.r.tape())
        current = batch.readback()
        batch.ledger.preflight(token,current,self.r.tape())
        self.r.issued.append(source)
        return token

    def target(self,batch,index,token,*,verified=True):
        r = self.r
        r.receive()  # Independent generated delivery source; no input method on adapter.
        self.cursor(self.plan["edges"][index]["next_wait_pc"])
        self.page = index+1
        a = batch.readback()
        r.advance(80)
        b = batch.readback()
        batch.ledger.settle(token,a,b,r.tape(attest=verified))


class TestNativeBatchReadbacks(unittest.TestCase):
    def test_original_five_uses_same_drawable_after_one_legacy_check_and_latches_loss(self):
        h=Rehearsal()
        fixture=Mock(return_value=True)
        fresh_guard=Mock()
        with patch("opening_a01_original_five_scope.OriginalFiveScope",return_value=fresh_guard) as scope:
            with h.open(original_five_fixture=fixture) as batch:
                scope.assert_called_once_with(batch._view,h.window,h.r.lease,fixture)
                self.assertEqual(scope.call_args.args[0].display,171)
                h.begin(batch)
                h.approve(batch,0)
                batch.trace_scope()
                self.assertGreater(fresh_guard.check.call_count,6)
                h.scope.assert_called_once_with(h.window)
                fresh_guard.check.side_effect=ValueError("generated stale focus")
                with self.assertRaisesRegex(model.Refused,"native_batch_receiver"):
                    batch.trace_scope()
                with self.assertRaises(model.Refused):
                    batch.readback()
            with self.assertRaisesRegex(model.Refused,"native_batch_receiver"):
                batch.trace_scope()
        h.api.XCloseDisplay.assert_called_once_with(171)

    def test_five_owned_snapshot_pairs_and_end_without_terminal_input(self):
        for plan in (outline(),outline(1162,(12,12,22,12,22))):
            with self.subTest(terminal=plan["last_wait_pc"]):
                h = Rehearsal(plan)
                r = h.r
                with h.open() as batch:
                    h.begin(batch)
                    for i in range(5):
                        token = h.approve(batch,i)
                        h.target(batch,i,token)
                    self.assertEqual(batch.ledger.finish(r.tape(sealed=True)),
                                     {"checked_prefix_edges":5,"failure_ordinal":None,"stage":"MODEL_SEALED"})
                    with self.assertRaises(model.Refused):
                        batch.readback()
                self.assertEqual(r.issued,[edge["from_wait_pc"] for edge in plan["edges"]])
                self.assertNotIn(plan["last_wait_pc"],r.issued)
                self.assertEqual([e.kind for e in r.delivered],["button1_down","button1_up"]*5)
                self.assertEqual(h.view_trace,["hierarchy","app_rgb565","hierarchy"]*21)
                self.assertEqual(h.api.XOpenDisplay.call_count,1)
                h.api.XCloseDisplay.assert_called_once_with(171)
                self.assertTrue(all(c.args == (h.window,) for c in h.scope.call_args_list))

    def test_refuses_before_opening_receiver_and_cannot_reuse_passive_receipt(self):
        for fault,stage in (("forged","outline_unverified"),("wrong_owner","native_batch_receiver"),
                            ("stale_receipt","native_batch_receipt"),("wrong_seed","native_batch_receiver"),
                            ("dead_process","native_batch_receiver")):
            with self.subTest(fault=fault):
                h = Rehearsal(outline(300) if fault == "wrong_seed" else None)
                lease = replace(h.r.lease,receiver=object()) if fault == "wrong_owner" else h.r.lease
                if fault == "stale_receipt":
                    h.r.advance(151)
                if fault == "dead_process":
                    h.process.side_effect = ValueError("not publicly printed")
                with self.assertRaisesRegex(model.Refused,stage),h.open(verify=fault!="forged",lease=lease):
                    self.fail("unqualified adapter must not open")
                h.api.XOpenDisplay.assert_not_called()
                self.assertEqual(h.r.issued,[])
        h = Rehearsal()
        with h.open():
            pass
        with self.assertRaisesRegex(model.Refused,"native_batch_receipt"),h.open():
            self.fail("second use is forbidden")
        self.assertEqual(h.api.XOpenDisplay.call_count,1)

    def test_identity_wait_clock_and_optical_failure_latch_before_next_send(self):
        for fault,stage in (("unexpected","native_batch_cursor"),("clock","native_batch_unsettled"),
                            ("actor","native_batch_unsettled"),("code","native_batch_unsettled"),
                            ("allocation","native_batch_owner"),("cover","native_batch_capture"),
                            ("late","native_batch_readback_clock"),("forged_readback","readback_unverified"),
                            ("lost_process","native_batch_capture"),("stale","readback_stale")):
            with self.subTest(fault=fault):
                h = Rehearsal()
                r = h.r
                with h.open() as batch:
                    h.begin(batch)
                    for i in range(2):
                        h.target(batch,i,h.approve(batch,i))
                    if fault=="unexpected":
                        h.cursor(h.plan["last_wait_pc"]+32)
                    elif fault=="clock":
                        h.mem[0x5E093C]=bytes((11,27,18,7))
                    elif fault=="actor":
                        h.mem[ACTORS]=struct.pack("<iii",-1,-1,-1)
                    elif fault=="code":
                        h.mem[h.code]=bytes(len(h.mem[h.code]))
                    elif fault=="allocation":
                        h.mem[h.code+0x1000]=h.mem[h.code]
                        h.mem[h.vm+0x58]=u32(h.code+0x1000)
                    elif fault=="cover":
                        h.cover=True
                    elif fault=="late":
                        h.wall_ms=56
                    elif fault=="lost_process":
                        h.process.side_effect=ValueError("scope lost")
                    r.advance(80)
                    with self.assertRaisesRegex(model.Refused,stage):
                        fresh=batch.readback()
                        if fault=="stale":
                            r.advance(56)
                        batch.ledger.authorize(replace(fresh) if fault=="forged_readback" else fresh,r.tape())
                    with self.assertRaisesRegex(model.Refused,stage):
                        batch.ledger.authorize(None,None)
                    self.assertEqual(batch.ledger.summary()["failure_ordinal"],3)
                    self.assertEqual(len(r.issued),2)

    def test_outside_delivery_or_recorder_identity_is_not_authority(self):
        for fault in ("unattested","duplicate","new_recorder"):
            with self.subTest(fault=fault):
                h = Rehearsal()
                r = h.r
                with h.open() as batch:
                    h.begin(batch)
                    h.target(batch,0,h.approve(batch,0))
                    if fault=="unattested":
                        token=h.approve(batch,1)
                        with self.assertRaisesRegex(model.Refused,"input_trace_unverified"):
                            h.target(batch,1,token,verified=False)
                        self.assertEqual(len(r.issued),2)
                    else:
                        if fault=="duplicate":
                            r.delivered.extend(r.delivered[:2])
                        r.advance(80)
                        frame=batch.readback()
                        trace=r.tape(lease=replace(r.lease,recorder=object()) if fault=="new_recorder" else r.lease)
                        with self.assertRaisesRegex(model.Refused,"input_trace_unverified"):
                            batch.ledger.authorize(frame,trace)
                        self.assertEqual(len(r.issued),1)
                    self.assertEqual(batch.ledger.summary()["checked_prefix_edges"],1)
                    self.assertEqual(batch.ledger.summary()["failure_ordinal"],2)

    def test_receiver_binding_drift_is_refused_even_after_a_fresh_capture(self):
        for attr,value in (("desktop_binding",(3000,3003)),("expected_pid",4003),("xid",3003)):
            with self.subTest(attr=attr):
                h = Rehearsal()
                with h.open() as batch:
                    h.begin(batch)
                    h.r.advance(80)
                    fresh=batch.readback()
                    setattr(h.window,attr,value)
                    with self.assertRaisesRegex(model.Refused,"native_batch_receiver"):
                        batch.ledger.authorize(fresh,h.r.tape())
                self.assertEqual(h.r.issued,[])

    def test_batch_wait_widening_does_not_touch_single_edge_holder(self):
        h = Rehearsal()
        h.cursor(h.plan["edges"][2]["next_wait_pc"])
        with patch.object(n,"CODE_PIN",h.pins):
            original = native_actor_tail_witness(h.read._read)
        self.assertEqual(original[0],"actor_tail_unexpected")
        with h.open() as batch,self.assertRaisesRegex(model.Refused,"native_batch_cursor"):
            batch.readback()  # Having a valid later cursor cannot replace the first wait.
