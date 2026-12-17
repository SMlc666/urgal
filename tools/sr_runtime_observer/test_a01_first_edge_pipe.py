"""Real anonymous pipes, generated typed XRecord provenance, no server."""
from dataclasses import replace
import os
import struct
import unittest

import check_a01_first_edge_pipe as w
from opening_escape_stable import Unobserved
from test_opening_a01_port_first_ack import Fixture


def read_frame(rfd):
    header=os.read(rfd,4)
    if len(header)!=4:
        raise AssertionError("missing frame")
    size,=struct.unpack("<I",header)
    return header+os.read(rfd,size)


class PipeTest(unittest.TestCase):
    def setUp(self):
        self.binding=w.Binding(b"a"*32,b"b"*32,19,4001,-5001,41)

    def marker(self, phase, seq):
        a=self.binding
        return b"A01WIRE %s %s %s %d %d %d %d %d"%(phase,a.challenge,a.nonce,a.pid,a.window,a.vm,a.source,seq)

    def test_strict_godot_wire_round_trip_and_marker_rejects_replay_context(self):
        a=self.binding
        ready=self.marker(b"READY",41)
        self.assertEqual(w.marker(ready,b"READY",challenge=a.challenge,nonce=a.nonce,pid=a.pid),(a,41))
        row=self.marker(b"TARGET",43)
        self.assertEqual(w.marker(row,b"TARGET",challenge=a.challenge,nonce=a.nonce,pid=a.pid,expected=a),(a,43))
        for bad in (row+b" ",row.replace(b"-5001",b"-5002"),row.replace(b"19 ",b"20 ",1),
                    row.replace(b"TARGET",b"READY"),row[:-2]+b"42",row.replace(a.challenge,b"c"*32)):
            with self.assertRaises(ValueError):
                w.marker(bad,b"TARGET",challenge=a.challenge,nonce=a.nonce,pid=a.pid,expected=a)
        packet=w.frame(b"ACK",a,41)
        self.assertEqual(struct.unpack("<I",packet[:4]),(len(packet)-4,))
        self.assertEqual(packet[4:],b"A01ACK "+a.challenge+b" "+a.nonce+b" 19 4001 -5001 41 41\n")

    def test_two_frames_only_from_typed_prefix_and_same_end_identity(self):
        f=Fixture()
        rfd,wfd=os.pipe()
        try:
            with f.ready() as (controller,tap),os.fdopen(wfd,"wb",buffering=0) as stream:
                verifier=lambda a,c,s:a is self.binding and c is controller and s is stream
                pipe=w.LiveChannel(stream,self.binding,controller,verifier)
                proof=f.deliver(controller,tap)
                pipe.ack(proof)
                self.assertEqual(read_frame(rfd),w.frame(b"ACK",self.binding,41))
                f.write(42,b"other")
                self.assertTrue(controller.observe_pending())
                f.target_row()
                first,last=f.target_frames()
                end=tap.seal()
                finish=pipe.end(first,last,end,self.marker(b"TARGET",43))
                self.assertEqual(read_frame(rfd),w.frame(b"END",self.binding,43))
                self.assertEqual(os.read(rfd,1),b"")
                f.write(44,b"other")
                controller.retired(finish)
                self.assertEqual(controller.phase,"retired")
                with self.assertRaisesRegex(ValueError,"wire_live_order"):
                    pipe.ack(proof)
        finally:
            os.close(rfd)

    def test_reconstructed_ack_and_copied_end_never_write_their_frame(self):
        for fault in ("ack","end"):
            with self.subTest(fault=fault):
                f=Fixture()
                rfd,wfd=os.pipe()
                try:
                    with f.ready() as (controller,tap),os.fdopen(wfd,"wb",buffering=0) as stream:
                        pipe=w.LiveChannel(stream,self.binding,controller,lambda *args:True)
                        proof=f.deliver(controller,tap)
                        if fault=="ack":
                            with self.assertRaisesRegex(Unobserved,"port_first_ack_identity"):
                                pipe.ack(object())
                        else:
                            pipe.ack(proof)
                            self.assertEqual(read_frame(rfd),w.frame(b"ACK",self.binding,41))
                            f.write(42,b"other")
                            self.assertTrue(controller.observe_pending())
                            f.target_row()
                            first,last=f.target_frames()
                            with self.assertRaisesRegex(Unobserved,"port_first_trace"):
                                pipe.end(first,last,replace(tap.seal()),self.marker(b"TARGET",43))
                        self.assertEqual(pipe.phase,"failed")
                    self.assertEqual(os.read(rfd,1),b"")
                finally:
                    os.close(rfd)


if __name__=="__main__":
    unittest.main()
