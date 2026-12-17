"""Typed XRecord callback replay + exact Godot letter-state bytes, no X server."""
from contextlib import contextmanager
from dataclasses import replace
from pathlib import Path
import unittest
from unittest.mock import patch

import opening_a01_port_first_ack as mod
from opening_escape_stable import Unobserved
from test_opening_a01_batch_pointer_trace import FakeServer


class Fixture:
    def __init__(self, fault=None):
        self.h = FakeServer(fault)
        self.r = self.h.r
        self.nonce = b"b"*32
        self.path = Path("/generated/private/letter-state")
        self.channel,self.proof = object(),object()
        self.current = b""
        self.live = True
        self.write(41,b"actor wait 1162")
        self.target = self.r.plan["edges"][0]["next_wait_pc"]

    def write(self, generation, token):
        # Exact private writer schema: no JSON, newline, report or fallback.
        self.current = b"%s %d %s" % (self.nonce,generation,token)

    def read(self, path):
        assert path is self.path
        return self.current

    @contextmanager
    def ready(self):
        with self.h.open(1) as tap, patch.object(mod,"private_bytes",side_effect=self.read):
            b = mod.FirstPortAck(self.r.plan,tap,self.r.lease,self.channel,self.path,self.nonce,41,
                verify_plan=lambda row: row is self.r.plan and row == self.r.expected,
                verify_owner=lambda lease, channel, path, nonce, gen:
                    self.live and lease is self.r.lease and channel is self.channel
                    and path is self.path and nonce == self.nonce and gen==41,
                verify_readback=lambda row:any(row is seen for seen in self.r.frames),
                clock=lambda:self.r.now)
            source = self.r.frame(1162,0)
            prefix = tap.prefix()
            b.preflight(source,prefix,self.proof,lambda proof,frame,row:
                        proof is self.proof and frame is source and row is prefix)
            yield b,tap

    def deliver(self,b,tap):
        self.h.pair()
        return b.acknowledge(tap.prefix())

    def pending(self,b,receipt):
        b.consume_ack(receipt)
        self.write(42,b"other")
        assert b.observe_pending()

    def target_frames(self, *, page=1):
        a = self.r.frame(self.target,page)
        self.r.advance(80)
        return a,self.r.frame(self.target,page)

    def target_row(self):
        self.write(43,b"actor batch wait %d" % self.target)


class PortFirstAckTest(unittest.TestCase):
    def test_typed_callback_prefix_ack_file_lifecycle_end_and_revocation(self):
        f = Fixture()
        with f.ready() as (b,tap):
            ack = f.deliver(b,tap)
            self.assertEqual(b.phase,"provisional")
            b.consume_ack(ack)
            self.assertFalse(b.observe_pending()) # Stable seed is not pending or delivery.
            f.write(42,b"other")
            self.assertTrue(b.observe_pending())
            f.target_row()
            a,z = f.target_frames()
            end = tap.seal()
            finish = b.settle(a,z,end)
            self.assertEqual(b.phase,"awaiting_revocation")
            f.write(44,b"other")
            b.retired(finish)
            self.assertEqual(b.phase,"retired")
            self.assertEqual(len(end.deliveries),2)
            f.h.xt.XTestFakeButtonEvent.assert_not_called()
            f.h.xt.XTestFakeKeyEvent.assert_not_called()

    def test_prefix_not_serializable_replayable_stale_or_duplicate(self):
        for fault in ("copy_prefix","stale","replaced_prefix","wrong_ack","duplicate"):
            with self.subTest(fault=fault):
                f = Fixture()
                with f.ready() as (b,tap):
                    f.h.pair()
                    prefix=tap.prefix()
                    if fault=="copy_prefix":
                        with self.assertRaisesRegex(Unobserved,"port_first_trace"):
                            b.acknowledge(replace(prefix))
                        continue
                    ack = b.acknowledge(prefix)
                    if fault=="stale":
                        f.r.advance(56)
                        with self.assertRaisesRegex(Unobserved,"port_first_trace"):
                            b.consume_ack(ack)
                    elif fault=="replaced_prefix":
                        tap.prefix() # Same deliveries, different current attestation.
                        with self.assertRaisesRegex(Unobserved,"port_first_trace"):
                            b.consume_ack(ack)
                    elif fault=="wrong_ack":
                        with self.assertRaisesRegex(Unobserved,"port_first_ack_identity"):
                            b.consume_ack(object())
                    else:
                        b.consume_ack(ack)
                        with self.assertRaisesRegex(Unobserved,"port_first_order"):
                            b.consume_ack(ack)

    def test_receiver_loss_pending_gap_and_changed_writer_bytes(self):
        for fault in ("owner","wrong_xid","early_target","wrong_nonce","noncanonical"):
            with self.subTest(fault=fault):
                f=Fixture()
                with f.ready() as (b,tap):
                    ack=f.deliver(b,tap)
                    b.consume_ack(ack)
                    expected="port_first_owner" if fault in ("owner","wrong_xid") else (
                             "port_first_pending" if fault=="early_target" else "port_first_packet")
                    if fault=="owner":
                        f.live=False
                    elif fault=="wrong_xid":
                        f.h.window.xid+=1
                    elif fault=="early_target":
                        f.target_row()
                    elif fault=="wrong_nonce":
                        f.current=b"a"*32+b" 42 other"
                    else:
                        f.current+=b"\n"
                    with self.assertRaisesRegex(Unobserved,expected):
                        b.observe_pending()

    def test_end_current_and_image_generation_retirement_independent(self):
        for fault in ("copied_end","reconstructed_deliveries","old_body","skipped_typed","wrong_packet","not_retired"):
            with self.subTest(fault=fault):
                f=Fixture()
                with f.ready() as (b,tap):
                    f.pending(b,f.deliver(b,tap))
                    f.target_row()
                    a,z = f.target_frames(page=0 if fault=="old_body" else 1)
                    if fault=="skipped_typed":
                        a=f.r.frame(f.target+22,1)
                        f.r.advance(80)
                        z=f.r.frame(f.target+22,1)
                    end=tap.seal()
                    if fault=="copied_end":
                        end=replace(end)
                    if fault=="reconstructed_deliveries":
                        end=replace(end,deliveries=tuple(replace(row) for row in end.deliveries))
                        tap._issued=end  # Negative control even if the current END appears approved.
                    if fault=="wrong_packet":
                        f.write(43,b"actor batch wait %d" % (f.target+22))
                    if fault=="not_retired":
                        status=b.settle(a,z,end)
                        with self.assertRaisesRegex(Unobserved,"port_first_retire"):
                            b.retired(status)
                        continue
                    want={"copied_end":"trace","reconstructed_deliveries":"delivery",
                          "old_body":"target_optics","skipped_typed":"readback",
                          "wrong_packet":"target_packet"}[fault]
                    with self.assertRaisesRegex(Unobserved,"port_first_"+want):
                        b.settle(a,z,end)

    def test_extra_delivery_at_end_cannot_turn_provisional_ack_into_result(self):
        f=Fixture("late_extra")
        with f.ready() as (b,tap):
            f.pending(b,f.deliver(b,tap))
            f.target_row()
            a,z=f.target_frames()
            with self.assertRaises(Unobserved):
                tap.seal()
            with self.assertRaisesRegex(Unobserved,"port_first_owner"):
                b.settle(a,z,None)
            self.assertNotEqual(b.phase,"retired")


if __name__=="__main__":
    unittest.main()
