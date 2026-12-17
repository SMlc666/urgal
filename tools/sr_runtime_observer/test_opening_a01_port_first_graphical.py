"""Port-first driver with real host pipe and typed callback replay only."""
from contextlib import contextmanager
import os
import unittest
from unittest.mock import patch

import check_a01_first_edge_pipe as wire
from opening_a01_port_first_ack import FirstPortAck
import opening_a01_port_first_graphical as driver
from opening_escape_stable import NS_MS, Unobserved
from test_a01_first_edge_pipe import read_frame
from test_opening_a01_port_first_ack import Fixture
from xrecord_escape import KEY_PRESS, KEY_RELEASE


class Run:
    def __init__(self,fault=None):
        self.fault=fault
        self.f=Fixture("late_extra" if fault=="extra" else None)
        self.h,self.r=self.f.h,self.f.r
        self.bound=wire.Binding(b"a"*32,self.f.nonce,19,666,-333,41)
        self.sends=[]
        self.ack_at=None
        self.end_sent=False

    def ready(self,kind=b"LIVE_READY"):
        return b"A01WIRE "+kind+b" "+self.bound.challenge+b" "+self.bound.nonce+b" 19 666 -333 41 41"

    def target(self):
        if self.ack_at is not None and self.r.now>=self.ack_at+25*NS_MS:
            self.f.target_row()
            vm=b" -334 " if self.fault=="wrong_marker" else b" -333 "
            return b"A01WIRE TARGET "+self.bound.challenge+b" "+self.bound.nonce+b" 19 666"+vm+b"41 43"
        return None

    def verify(self):
        if not self.f.live:
            raise Unobserved("port_live_owner")

    def send(self,kind,check):
        if kind==KEY_PRESS and self.fault=="before_down":
            self.f.live=False
            self.verify()
        check()
        self.sends.append(kind)
        self.h.queue.append(lambda:self.h.pointer(kind))

    def image(self):
        self.r.advance(2)
        return self.r.pages[int(b"actor batch wait" in self.f.current)].copy()

    @contextmanager
    def run(self):
        lease=self.r.lease
        with self.h.open(1) as tap, patch("opening_a01_port_first_ack.private_bytes",side_effect=self.f.read):
            rows=driver.Rows(lease,self.f.nonce,41,self.f.target,lambda:self.f.read(self.f.path),self.verify,
                             lambda:None,self.image,lambda:self.r.now)
            ctrl=FirstPortAck(self.r.plan,tap,lease,self.f.channel,self.f.path,self.f.nonce,41,
                  verify_plan=lambda p:p is self.r.plan,verify_owner=lambda *_:self.f.live,
                  verify_readback=rows.verifies,clock=lambda:self.r.now)
            rfd,wfd=os.pipe()
            try:
                with os.fdopen(wfd,"wb",buffering=0) as out:
                    actual=wire.LiveChannel(out,self.bound,ctrl,lambda *_:self.f.live)
                    def ack(token):
                        actual.ack(token)
                        assert read_frame(rfd)==wire.frame(b"ACK",self.bound,41)
                        self.ack_at=self.r.now
                        if self.fault=="pending_gap":
                            self.f.target_row()
                        else:
                            self.f.write(42,b"other")
                    def end(first,last,seal,marker):
                        finish=actual.end(first,last,seal,marker)
                        assert read_frame(rfd)==wire.frame(b"END",self.bound,43)
                        assert os.read(rfd,1)==b""
                        self.end_sent=True
                        self.f.write(44,b"other")
                        return finish
                    bridge=type("AppControl",(),{"ack":staticmethod(ack),"end":staticmethod(end)})()
                    yield lambda:driver._drive(rows,ctrl,bridge,tap,self.send,self.verify,self.target,
                        lambda:b"A01WIRE DONE",clock=lambda:self.r.now,sleep=lambda n:self.r.advance(int(n*1000)))
                assert os.read(rfd,1)==b""
            finally:
                os.close(rfd)


class PortGraphicalDriverTest(unittest.TestCase):
    def test_preinput_ready_is_not_the_headless_or_retired_seed_marker(self):
        case=Run()
        args=(case.bound.challenge,case.bound.nonce,case.bound.pid)
        self.assertEqual(driver.live_ready(case.ready(),*args),case.bound)
        for bad in (case.ready(b"READY"),case.ready(b"TARGET"),b"GODOT_SEED2_DONE",case.ready()+b" trailing"):
            with self.assertRaises(ValueError):
                driver.live_ready(bad,*args)

    def test_one_pair_typed_real_callback_then_ack_end_eof_and_retirement(self):
        case=Run()
        with case.run() as observe:
            self.assertEqual(observe(),{"status":"OBSERVED","stage":"port_first_retired"})
        self.assertEqual(case.sends,[KEY_PRESS,KEY_RELEASE])
        self.assertTrue(case.end_sent)

    def test_scope_loss_extra_event_or_missed_pending_never_retry_or_send_end(self):
        for fault,why,buttons in (
                ("before_down","port_live_owner",[]),("extra","batch_trace_unexpected",[KEY_PRESS,KEY_RELEASE]),
                ("pending_gap","port_first_pending",[KEY_PRESS,KEY_RELEASE]),
                ("wrong_marker","wire_marker_generation",[KEY_PRESS,KEY_RELEASE])):
            with self.subTest(fault=fault):
                case=Run(fault)
                with case.run() as observe, self.assertRaisesRegex(ValueError,why):
                    observe()
                self.assertEqual(case.sends,buttons)
                self.assertFalse(case.end_sent)


if __name__=="__main__":
    unittest.main()
