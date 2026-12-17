"""Generated protocol/callback controls only. No live X11, Wine or input."""
from contextlib import contextmanager
import ctypes as c
from dataclasses import replace
import struct
import unittest
from unittest.mock import Mock, patch

from opening_a01_ordinary_batch_ledger import Ledger, Lease
import opening_a01_batch_pointer_trace as m
from opening_escape_stable import NS_MS, Unobserved
from opening_escape_x11 import Intercept, Range, RECORD_END, RECORD_START
from opening_first_route import OwnedOpeningWindow
from test_opening_a01_ordinary_batch_ledger import Generated
from xrecord_escape import FROM_SERVER, KEY_PRESS, KEY_RELEASE, PACKET


class FakeServer:
    def __init__(self,fault=None):
        self.fault=fault
        self.r=Generated("port")
        self.window=object.__new__(OwnedOpeningWindow)
        self.window.role,self.window.depth,self.window.exact_focus="port",24,True
        self.window.display,self.window.xid=":29",0x100026
        self.window.expected_pid,self.window.env=19,{"XAUTHORITY":"/dedicated-test/auth"}
        self.r.lease=Lease("port",self.r.lease.scope,self.window,object())
        self.ctrl_base,self.root=0x400000,500
        self.seq=90
        self.queue=[]
        self.packets=0
        self.range=Range()
        self.x=Mock()
        self.xt=Mock()
        self.x.XDefaultRootWindow.return_value=self.root
        self.x.XSelectInput.return_value=1
        self.x.XGetGeometry.side_effect=self.geometry
        self.x.XNextRequest.side_effect=lambda _ctrl:self.seq
        self.xt.XRecordIdBaseMask.return_value=0xfff00000
        self.xt.XRecordAllocRange.return_value=c.pointer(self.range)
        self.xt.XRecordCreateContext.side_effect=self.create
        self.xt.XRecordQueryVersion.side_effect=self.version
        self.xt.XRecordEnableContextAsync.side_effect=self.start
        self.xt.XRecordDisableContext.side_effect=self.end
        self.owner=Mock(return_value=True)
        self.fixture=Mock(return_value=True)
        self.scope=Mock()
        self.marker_ticks=None

    @property
    def server_now(self):
        return (self.r.now//NS_MS)&m.MASK32

    def event(self,category,*,client=0,raw=b"",words=None,tick=None,seq=0):
        raw_buffer=c.create_string_buffer(raw)
        p=Intercept(client,self.server_now if tick is None else tick,seq,category,0,
                    c.cast(raw_buffer,c.c_void_p) if raw else None,len(raw)//4 if words is None else words)
        self.packets+=1
        self.tap.callback(None,c.pointer(p))

    def pointer(self,kind,*,client=0x100000,xid=None,tick=None,wire_kind=None,modifiers=None):
        press=kind==KEY_PRESS
        x,y=m.TARGET
        payload=PACKET[False].pack(4 if press else 5,1,0,
                      self.server_now if tick is None else tick,self.root,
                      self.window.xid if xid is None else xid,0,x,y,x,y,
                      modifiers if modifiers is not None else 0 if press else 256,1,0)
        if wire_kind is not None:
            payload=bytes([wire_kind])+payload[1:]
        self.event(FROM_SERVER,client=client,raw=payload)

    def marker(self,seq,tick,*,client=None,xid=None):
        self.event(m.FROM_CLIENT,client=self.ctrl_base if client is None else client,
                   seq=seq,tick=tick,raw=struct.pack("=BBHI",m.GET_GEOMETRY,0,2,
                                                    self.window.xid if xid is None else xid))

    def create(self,ctrl,flags,clients,count,ranges,range_count):
        assert flags == 6 and count == 1 and clients._obj.value == m.ALL_CLIENTS
        assert range_count == 1
        entry=ranges._obj.contents
        assert (entry.delivered.first,entry.delivered.last) == (2,10)
        assert (entry.requests.first,entry.requests.last) == (14,14)
        assert (entry.device.first,entry.device.last,entry.started,entry.died)==(0,0,0,0)
        return self.ctrl_base|6

    @staticmethod
    def version(ctrl,major,minor):
        major._obj.value,minor._obj.value=1,13
        return 1

    def start(self,*args):
        self.event(RECORD_START)
        return 1

    def end(self,*args):
        if self.fault=="late_extra":
            self.queue.append(lambda:self.pointer(KEY_PRESS))
        if self.fault!="no_end":
            self.queue.append(lambda:self.event(RECORD_END,words=int(self.fault=="bad_end")))
        return 1

    def geometry(self,_conn,app,root,x,y,w,h,b,depth):
        assert app==self.window.xid
        for ptr, value in zip((root,x,y,w,h,b,depth),(self.root,0,0,640,480,0,self.window.depth)):
            ptr._obj.value=value
        seq=self.seq
        self.seq+=1
        tick=self.server_now if self.marker_ticks is None else next(self.marker_ticks)
        if self.fault=="foreign_marker":
            self.queue.append(lambda:self.event(m.FROM_CLIENT,client=0x700000,words=2))
        elif self.fault=="wrong_seq":
            self.queue.append(lambda:self.marker(seq+1,tick))
        elif self.fault=="preceding_seq":
            self.queue.append(lambda:self.marker(seq-1,tick))
        elif self.fault=="wrong_drawable" or (self.fault=="wrong_barrier_drawable" and seq==91):
            self.queue.append(lambda:self.marker(seq,tick,xid=app+1))
        elif self.fault=="barrier_early_input" and seq==91:
            self.queue.append(lambda:self.pointer(KEY_PRESS))
            self.queue.append(lambda:self.marker(seq,tick))
        elif self.fault=="pre_marker":
            self.queue.append(lambda:self.pointer(KEY_PRESS))
            self.queue.append(lambda:self.marker(seq,tick))
        elif self.fault!="no_marker":
            self.queue.append(lambda:self.marker(seq,tick))
        return 1

    def pump(self, deadline):
        if not self.tap.pair.invalid and self.queue:
            self.r.advance(1)
            self.queue.pop(0)()
        elif not self.queue:
            self.r.now=max(self.r.now,deadline)
        if self.tap.pair.invalid:
            raise Unobserved(self.tap.refusal)

    @contextmanager
    def connection(self,display,factory):
        assert display==self.window.display
        self.tap=factory(self.x,self.xt,2,3)
        self.tap._clock=lambda:self.r.now
        self.tap.pump=self.pump
        self.tap.check_clear=Mock()
        self.tap.check_button=Mock()
        self.tap.check_held_focus=Mock()
        self.tap.start()
        try:
            yield self.tap
        finally:
            self.tap.close()

    @contextmanager
    def open(self, pairs=5, *, original_five_scope=None, port_five_barrier=False):
        with (patch.object(m,"record_connection",side_effect=self.connection) as conn,
              patch.object(m,"record_scope",self.scope)):
            self.conn=conn
            with m.continuous_pointer_trace(self.window,self.r.lease,pairs=pairs,
                                            verify_fixture=self.fixture,verify_receiver=self.owner,
                                            original_five_scope=original_five_scope,port_five_barrier=port_five_barrier) as tap:
                yield tap

    def delivery(self,kind):
        self.tap.arm(kind)
        self.tap.prepare_dispatch(kind)
        self.queue.append(lambda:self.pointer(kind))
        self.tap.receive()

    def pair(self):
        self.delivery(KEY_PRESS)
        self.r.advance(46)
        self.delivery(KEY_RELEASE)


class ContinuousTraceTests(unittest.TestCase):
    def _original(self,fault=None):
        from opening_first_route import VirtualOpeningWindow
        h=FakeServer(fault)
        w=object.__new__(VirtualOpeningWindow)
        w.__dict__.update(h.window.__dict__)
        w.role,w.depth,w.desktop_binding="original",16,(h.root,200)
        h.window=w
        h.r.lease=Lease("original",h.r.lease.scope,w,h.r.lease.recorder)
        return h

    def test_new_tick_is_independently_proved_without_moving_strict_old_watermark(self):
        for first,second in ((100,101),(m.MASK32,0)):
            for candidate,should_accept in ((first,False),(second,True)):
                with self.subTest(first=first,second=second,candidate=candidate):
                    h=self._original()
                    h.marker_ticks=iter((first,first,second))
                    with h.open(original_five_scope=Mock()) as tap:
                        h.r.advance(1)
                        tap.arm(KEY_PRESS)
                        self.assertEqual(h.seq,93)
                        self.assertEqual(tap._expected[2],first)
                        self.assertEqual(tap._dispatch_floor,second)
                        tap.prepare_dispatch(KEY_PRESS)
                        h.queue.append(lambda:h.pointer(KEY_PRESS,tick=candidate))
                        if should_accept:
                            tap.receive()
                            self.assertEqual(len(tap._events),1)
                        else:
                            with self.assertRaisesRegex(Unobserved,"batch_trace_order"):
                                tap.receive()
                            self.assertTrue(tap._same_marker_tick)
                            self.assertEqual(tap._events,[])

    def test_frozen_regressed_wrong_target_or_early_input_never_arms(self):
        from itertools import repeat
        for fault,ticks,want in (
            (None,repeat(100),"batch_trace_tick_barrier_unobserved"),
            (None,iter((100,99)),"batch_trace_marker_clock"),
            ("wrong_barrier_drawable",iter((100,101)),"batch_trace_marker_target"),
            ("barrier_early_input",iter((100,101)),"batch_trace_unexpected"),
        ):
            h=self._original(fault)
            h.marker_ticks=ticks
            with self.subTest(want=want),h.open(original_five_scope=Mock()) as tap:
                h.r.advance(1)
                before=h.r.now
                with self.assertRaisesRegex(Unobserved,want):
                    tap.arm(KEY_PRESS)
                self.assertIsNone(tap._expected)
                self.assertEqual(tap._events,[])
                if want=="batch_trace_tick_barrier_unobserved":
                    self.assertLessEqual(h.r.now-before,(m.TICK_BARRIER_MS+1)*NS_MS)

    def test_pre_dispatch_or_stale_floor_delivery_refuses_even_when_positive_to_first_marker(self):
        for fault,reason in (
            ("queued_before_send","batch_trace_tick_barrier_early_delivery"),
            ("too_old_for_second","batch_trace_tick_barrier_stale_delivery"),
            ("wrong_target","batch_trace_receiver"),
            ("expired_dispatch","batch_trace_tick_barrier_dispatch"),
            ("wrong_kind","batch_trace_tick_barrier_dispatch"),
        ):
            h=self._original()
            h.marker_ticks=iter((100,104))
            with self.subTest(fault=fault),h.open(original_five_scope=Mock()) as tap:
                h.r.advance(1)
                tap.arm(KEY_PRESS)
                with self.assertRaisesRegex(Unobserved,reason):
                    if fault=="expired_dispatch":
                        h.r.advance(46)
                        tap.prepare_dispatch(KEY_PRESS)
                    elif fault=="wrong_kind":
                        tap.prepare_dispatch(KEY_RELEASE)
                    elif fault=="queued_before_send":
                        h.queue.append(lambda:h.pointer(KEY_PRESS,tick=104))
                        tap.prepare_dispatch(KEY_PRESS)
                    else:
                        tap.prepare_dispatch(KEY_PRESS)
                        h.queue.append(lambda:h.pointer(KEY_PRESS,tick=103 if fault=="too_old_for_second" else 104,
                                                        xid=h.window.xid+1 if fault=="wrong_target" else h.window.xid))
                        tap.receive()
                self.assertEqual(tap._events,[])
                h.xt.XTestFakeButtonEvent.assert_not_called()


    def test_port_five_release_two_authenticated_markers_through_real_sender_entry(self):
        from itertools import chain, repeat
        from opening_a01_original_five_arm import _sender
        for fault,reason,count in (
            (None,None,2),
            ("same_first","batch_trace_order",2),
            ("before_floor","batch_trace_tick_barrier_stale_delivery",2),
            ("no_progress","batch_trace_tick_barrier_unobserved",1),
            ("early","batch_trace_tick_barrier_early_delivery",1),
            ("wrong_receiver","batch_trace_receiver",2),
            ("wrong_owner","batch_trace_foreign",2),
            ("expired","batch_trace_tick_barrier_dispatch",1),
            ("guard","test_release_guard",1),
            ("held_too_long","batch_trace_hold",2),
        ):
            with self.subTest(fault=fault):
                h=FakeServer()
                # W_{down}=100, W2_{down}=101. Then W_{up}=150 and
                # W2_{up}=152 with one repeated 150 sampled in between.
                release_w=230 if fault=="held_too_long" else 150
                h.marker_ticks=(chain((100,101),repeat(release_w)) if fault=="no_progress"
                                else iter((100,101,release_w,release_w,release_w+2)))
                h.x.XOpenDisplay.return_value=4
                h.xt.XTestQueryExtension.return_value=1

                def fake(_display,button,down,delay):
                    self.assertEqual((button,delay),(1,0))
                    tick=101 if down else {
                        "same_first":release_w,"before_floor":release_w+1,"held_too_long":232,
                    }.get(fault,release_w+2)
                    h.queue.append(lambda:h.pointer(KEY_PRESS if down else KEY_RELEASE,tick=tick,
                        xid=h.window.xid+1 if not down and fault=="wrong_receiver" else None,
                        client=0x800000 if not down and fault=="wrong_owner" else h.tap.owner))
                    return 1

                def release_guard():
                    if fault=="guard":
                        raise Unobserved("test_release_guard")

                h.xt.XTestFakeButtonEvent.side_effect=fake
                with h.open(port_five_barrier=True) as tap,_sender(tap,lambda:None) as send:
                    tap.arm(KEY_PRESS)
                    send(KEY_PRESS,lambda:None)
                    tap.receive()
                    self.assertEqual(len(tap._events),1)
                    h.r.advance(46)

                    def finish():
                        tap.arm(KEY_RELEASE)
                        self.assertEqual(tap._expected[2],release_w)
                        self.assertEqual(tap._dispatch_floor,release_w+2)
                        if fault=="early":
                            h.queue.append(lambda:h.pointer(KEY_RELEASE,tick=release_w+2))
                        elif fault=="expired":
                            h.r.advance(m.MAX_ACK_MS)
                        send(KEY_RELEASE,release_guard)
                        tap.receive()

                    if reason:
                        with self.assertRaisesRegex(Unobserved,reason):
                            finish()
                        self.assertEqual(len(tap._events),1)
                        self.assertEqual(tap._same_marker_tick,fault=="same_first")
                    else:
                        finish()
                        self.assertEqual(len(tap._events),2)
                    self.assertEqual(h.xt.XTestFakeButtonEvent.call_count,count)
                    self.assertIsNone(tap._original_five_scope)
                    h.scope.assert_called()

    def test_barrier_is_opt_in_for_exact_port_five_and_original_scope_unshared(self):
        for h,pairs,scope,opt_in in (
            (FakeServer(),1,None,True),(FakeServer(),4,None,True),
            (FakeServer(),5,Mock(),True),(self._original(),5,Mock(),True),
            (FakeServer(),5,None,1),
        ):
            with self.subTest(pairs=pairs,role=h.window.role,opt_in=opt_in),\
                 self.assertRaisesRegex(Unobserved,"batch_trace_fixture"),\
                 h.open(pairs,original_five_scope=scope,port_five_barrier=opt_in):
                self.fail("invalid role entered the recorder")
            h.conn.assert_not_called()
        for count in (1,5):
            h=FakeServer()
            with h.open(count) as tap:
                # Legacy direct recorder and single-edge still require just W.
                before=h.seq
                tap.arm(KEY_PRESS)
                tap.prepare_dispatch(KEY_PRESS)
                self.assertEqual(h.seq,before+1)
                self.assertIsNone(tap._dispatch_floor)
                self.assertFalse(tap._dispatch_open)

    def test_original_scope_route_uses_fresh_external_checks_without_control_markers(self):
        from opening_first_route import VirtualOpeningWindow
        h=FakeServer()
        w=object.__new__(VirtualOpeningWindow)
        w.__dict__.update(h.window.__dict__)
        w.role,w.depth,w.desktop_binding="original",16,(h.root,200)
        h.window=w
        h.r.lease=Lease("original",h.r.lease.scope,w,h.r.lease.recorder)
        scope=Mock()
        with h.open(original_five_scope=scope) as tap:
            h.r.advance(1)
            before=h.seq
            tap.prefix()
            self.assertEqual(h.seq,before+1)  # the only GetGeometry is the marker
            h.pair()
            self.assertGreater(scope.call_count,5)
            h.scope.assert_not_called()
            prior=len(tap._events)
            scope.side_effect=Unobserved("native_five_scope")
            seq=h.seq
            with self.assertRaisesRegex(Unobserved,"batch_trace_receiver"):
                tap.arm(KEY_PRESS)
            self.assertEqual(len(tap._events),prior)
            self.assertEqual(h.seq,seq)
        with FakeServer().open() as unrelated:
            self.assertIsNone(unrelated._original_five_scope)

    def test_same_context_certifies_all_five_edges_with_separate_generated_ledger(self):
        h=FakeServer()
        r=h.r
        with h.open() as tap:
            ledger=Ledger(r.plan,r.lease,verify_plan=lambda plan:plan==r.expected,
                verify_owner=lambda lease:lease is r.lease,verify_anchor=lambda a:a is r.anchor,
                verify_readback=lambda f:any(f is row for row in r.frames),verify_trace=tap.verifies,
                clock=lambda:r.now)
            first=r.frame(1162,0)
            initial=tap.prefix()
            ledger.open(r.anchor,first,initial)
            for i,edge in enumerate(r.plan["edges"]):
                r.advance(82)
                current=r.frame(edge["from_wait_pc"],i)
                token=ledger.authorize(current,tap.prefix())
                current=r.frame(edge["from_wait_pc"],i)
                ledger.preflight(token,current,tap.prefix())
                h.pair()
                a=r.frame(edge["next_wait_pc"],i+1)
                r.advance(80)
                b=r.frame(edge["next_wait_pc"],i+1)
                t=tap.prefix()
                ledger.settle(token,a,b,t)
                self.assertEqual(t.interval.begin,initial.interval.begin)
                self.assertFalse(tap.verifies(initial))
            seal=tap.seal()
            self.assertEqual(ledger.finish(seal),
                             {"checked_prefix_edges":5,"failure_ordinal":None,"stage":"MODEL_SEALED"})
            self.assertEqual([e.sequence for e in seal.deliveries],list(range(1,11)))
            self.assertTrue(all(e.lease is r.lease for e in seal.deliveries))
            h.xt.XRecordDisableContext.assert_called_once()
            h.conn.assert_called_once()
            with self.assertRaisesRegex(Unobserved,"batch_trace_read_only"):
                tap.send(KEY_PRESS)
            self.assertFalse(tap.verifies(replace(seal)))
        self.assertEqual(h.xt.XRecordFreeData.call_count,h.packets)
        self.assertFalse(tap.verifies(seal))
        h.xt.XTestFakeButtonEvent.assert_not_called()
        h.xt.XTestFakeKeyEvent.assert_not_called()

    def test_only_independent_same_stream_marker_allows_prefix(self):
        for fault,want in (("no_marker","batch_trace_marker_missing"),("wrong_seq","batch_trace_marker_sequence"),
                           ("preceding_seq","batch_trace_marker_preceding_sequence"),
                           ("wrong_drawable","batch_trace_marker_target"),
                           ("foreign_marker","batch_trace_marker_missing"),
                           ("pre_marker","batch_trace_unexpected")):
            with self.subTest(fault=fault):
                h=FakeServer(fault)
                with h.open(1) as tap,self.assertRaisesRegex(Unobserved,want):
                    tap.prefix()
                self.assertEqual(tap._events,[])
                self.assertFalse(tap.verifies(None))

    def test_late_duplicate_foreign_or_stale_delivery_never_mints_a_pair(self):
        for fault,want in (("none","batch_trace_late"),("foreign","batch_trace_foreign"),
                           ("wrong_window","batch_trace_receiver"),("duplicate","batch_trace_unexpected"),
                           ("repeat_tick","batch_trace_order"),("old_tick","batch_trace_order"),
                           ("synthetic","batch_trace_receiver"),("modifier","batch_trace_receiver"),
                           ("focus","batch_trace_foreign")):
            with self.subTest(fault=fault):
                h=FakeServer()
                with h.open(1) as tap:
                    tap.arm(KEY_PRESS)
                    if fault=="foreign":
                        h.queue.append(lambda:h.pointer(KEY_PRESS,client=0x800000))
                    elif fault=="wrong_window":
                        h.queue.append(lambda:h.pointer(KEY_PRESS,xid=0x100021))
                    elif fault=="duplicate":
                        h.queue.extend((lambda:h.pointer(KEY_PRESS),lambda:h.pointer(KEY_PRESS)))
                    elif fault=="repeat_tick":
                        h.queue.append(lambda:h.pointer(KEY_PRESS,tick=tap._expected[2]))
                    elif fault=="old_tick":
                        h.queue.append(lambda:h.pointer(KEY_PRESS,tick=(tap._expected[2]-1)&m.MASK32))
                    elif fault=="synthetic":
                        h.queue.append(lambda:h.pointer(KEY_PRESS,wire_kind=0x84))
                    elif fault=="modifier":
                        h.queue.append(lambda:h.pointer(KEY_PRESS,modifiers=1))
                    elif fault=="focus":
                        h.queue.append(lambda:h.pointer(KEY_PRESS,client=h.ctrl_base,wire_kind=m.FOCUS_OUT))
                    with self.assertRaisesRegex(Unobserved,want):
                        if fault=="duplicate":
                            tap.receive()
                            tap.arm(KEY_RELEASE)
                        else:
                            tap.receive()
                    with self.assertRaisesRegex(Unobserved,want):
                        tap.prefix()
                    self.assertLess(len(tap._events),2)

    def test_extra_at_end_missing_end_and_readiness_loss_stay_unverified(self):
        for fault,want in (("late_extra","batch_trace_unexpected"),("no_end","batch_trace_end"),
                           ("bad_end","batch_trace_packet"),("focus","batch_trace_not_ready"),
                           ("owner","batch_trace_receiver"),("partial","batch_trace_partial"),
                           ("restart","batch_trace_start")):
            with self.subTest(fault=fault):
                h=FakeServer(fault)
                with h.open(1) as tap:
                    h.r.advance(1)
                    initial=tap.prefix()
                    if fault not in ("partial","restart"):
                        h.pair()
                    if fault=="focus":
                        tap.check_clear.side_effect=Unobserved("private key/focus detail")
                    elif fault=="owner":
                        h.owner.return_value=False
                    with self.assertRaisesRegex(Unobserved,want):
                        if fault=="restart":
                            tap.start()
                        else:
                            tap.seal()
                    self.assertFalse(tap.verifies(initial))
                    self.assertEqual(h.xt.XRecordCreateContext.call_count,1)

    def test_modular_server_clock_and_receiver_rebind(self):
        h=FakeServer()
        h.r.now=(m.MASK32-3)*NS_MS
        with h.open(1) as tap:
            h.r.advance(2)
            tap.prefix()
            h.pair()  # The second delivery is after the 32-bit server tick wrap.
            self.assertTrue(tap.verifies(tap.seal()))
        h=FakeServer()
        with h.open(1) as tap:
            h.r.advance(1)
            initial=tap.prefix()
            h.window.expected_pid+=1
            with self.assertRaisesRegex(Unobserved,"batch_trace_receiver"):
                tap.arm(KEY_PRESS)
            self.assertFalse(tap.verifies(initial))
            self.assertEqual(tap._events,[])

    def test_unattested_fixture_has_no_window_query_or_xrecord_connection(self):
        h=FakeServer()
        for denied in ("fixture","receiver","cookie_role"):
            with self.subTest(denied=denied):
                h.fixture.return_value=denied!="fixture"
                h.owner.return_value=denied!="receiver"
                h.window.exact_focus=denied!="cookie_role"
                with self.assertRaisesRegex(Unobserved,"batch_trace_fixture"),h.open():
                    self.fail("unattested fixture opened a connection")
                h.conn.assert_not_called()
                h.scope.assert_not_called()
