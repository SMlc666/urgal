"""Typed private port batch transport. Never opens a pipe, launches or sends input."""
from dataclasses import dataclass
import re
import struct

from check_a01_godot_seed_process import write
from opening_a01_actor_tail import FRESH_MS, MAX_HOLD_MS
from opening_a01_ordinary_batch_ledger import Delivery, Trace
from opening_escape_stable import NS_MS, Unobserved, valid

COUNT = 5
CHALLENGE = rb"[0-9a-f]{32}"
N = rb"(?:0|[1-9][0-9]{0,9})"
ID = rb"-?[1-9][0-9]{0,18}"
MARK = re.compile(rb"BA01 (READY|ARMED|SETTLED|RETIRED) ("+CHALLENGE+rb") ("+CHALLENGE+
                  rb") ("+N+rb") ("+ID+rb") ("+ID+rb") ("+N+rb") ("+N+rb") ("+N+rb") ("+N+rb") ("+N+rb")")


def need(ok, stage):
    if not ok:
        raise Unobserved(stage)


@dataclass(frozen=True)
class Binding:
    challenge: bytes
    nonce: bytes
    pid: int
    window: int
    vm: int
    seed: int


def marker(raw, expected, binding=None):
    r = MARK.fullmatch(raw or b"")
    need(r is not None and r[1] == expected,"port_batch_marker")
    b = Binding(r[2],r[3],int(r[4]),int(r[5]),int(r[6]),int(r[7]))
    ordinal,src,target,seq = map(int,r.groups()[7:])
    need(b.pid>0 and b.seed>0 and b.challenge!=b.nonce and (binding is None or b==binding)
         and (expected!=b"READY" or (ordinal,src,target,seq)==(0,0,0,b.seed)),"port_batch_marker_identity")
    return b,(ordinal,src,target,seq)


def frame(kind, b, ordinal, src, target, seq):
    need(kind in (b"ARM",b"ACK",b"END") and type(b) is Binding and 1<=ordinal<=COUNT
         and 0<src<target and b.seed<=seq<9_999_999_999,"port_batch_frame")
    raw=b"BA01 %s %s %s %d %d %d %d %d %d %d %d\n"%(kind,b.challenge,b.nonce,b.pid,b.window,b.vm,
                                                    b.seed,ordinal,src,target,seq)
    need(88<=len(raw)<=192,"port_batch_frame")
    return struct.pack("<I",len(raw))+raw


class BatchWire:
    """One private ARM/ACK per authored edge; END and EOF once after the full tape.

    Transport's live verifier authenticates the already owned, unchanged
    pipe/app/role. This never treats its own emitted byte as input evidence.
    """
    def __init__(self, stream, binding, tap, verify_channel, clock):
        need(type(binding) is Binding and tap._max==COUNT and callable(verify_channel),"port_batch_channel")
        self.stream,self.b,self.tap,self.verify,self.clock=stream,binding,tap,verify_channel,clock
        self.seen=()
        self.begin=None
        self.phase="parked"
        self.current=None
        self.expected_gen=binding.seed
        self.retirement=None

    def _owned(self):
        need(not self.stream.closed and self.verify(self.stream,self.b,self.tap) is True,"port_batch_channel")

    def _trace(self, row, count, sealed=False):
        need(type(row) is Trace and row.lease is self.tap._epoch and row.continuous is True
             and row.sealed is sealed and valid(row.interval,60_000)
             and type(row.deliveries) is tuple and len(row.deliveries)==count
             and self.tap.verifies(row) and 0<=self.clock()-row.interval.end<=FRESH_MS*NS_MS
             and (self.begin is None or row.interval.begin==self.begin)
             and all(a is b for a,b in zip(self.seen,row.deliveries)),"port_batch_tape")

    def _write(self, kind, step, generation):
        self._owned()
        write(self.stream.fileno(),frame(kind,self.b,*step,generation))

    def arm(self, ordinal, src, target, seq, tape):
        need(self.phase=="parked" and ordinal==len(self.seen)//2+1 and ordinal<=COUNT
             and seq==self.expected_gen,"port_batch_order")
        self.phase="invalid"
        self._trace(tape,len(self.seen))
        self.current=ordinal,src,target
        if self.begin is None:
            self.begin=tape.interval.begin
        self._write(b"ARM",self.current,seq)
        self.phase="arm_sent"

    def armed(self, row):
        need(self.phase=="arm_sent","port_batch_order")
        self.phase="invalid"
        self._owned()
        _,stamp=marker(row,b"ARMED",self.b)
        need(stamp==(*self.current,self.expected_gen),"port_batch_arm_echo")
        self.phase="armed"

    def ack(self, tape, authorized):
        need(self.phase=="armed","port_batch_order")
        self.phase="invalid"
        self._trace(tape,len(self.seen)+2)
        down,up=tape.deliveries[-2:]
        need(type(down) is Delivery and type(up) is Delivery
             and down.lease is tape.lease and up.lease is tape.lease
             and (down.kind,up.kind)==("button1_down","button1_up")
             and 0<(self.seen[-1].sequence if self.seen else 0)+1<=down.sequence<up.sequence
             and valid(down.interval,FRESH_MS) and valid(up.interval,FRESH_MS)
             and authorized<=down.interval.begin<down.interval.end<=up.interval.begin<up.interval.end<=tape.interval.end
             and down.interval.begin-authorized<=FRESH_MS*NS_MS
             and up.interval.end-down.interval.begin<=MAX_HOLD_MS*NS_MS,"port_batch_pair")
        self._write(b"ACK",self.current,self.expected_gen)
        self.seen=tape.deliveries
        self.phase="acknowledged"

    def parked(self, row, observed_gen):
        need(self.phase=="acknowledged","port_batch_order")
        self.phase="invalid"
        self._owned()
        _,stamp=marker(row,b"SETTLED",self.b)
        need(stamp==(*self.current,observed_gen) and observed_gen>=self.expected_gen+2,
             "port_batch_settled_echo")
        self.expected_gen=observed_gen
        self.phase="parked"

    def end(self, tape, ledger):
        need(self.phase=="parked" and len(self.seen)==2*COUNT,"port_batch_order")
        self.phase="invalid"
        self._trace(tape,2*COUNT,True)
        need(ledger.finish(tape)=={"checked_prefix_edges":COUNT,"failure_ordinal":None,"stage":"MODEL_SEALED"},
             "port_batch_ledger")
        self._write(b"END",self.current,self.expected_gen)
        self.stream.close()
        self.retirement=(*self.current,self.expected_gen+1)
        self.phase="eof"

    def retired(self, row, file_gen):
        need(self.phase=="eof","port_batch_order")
        self.phase="invalid"
        _,stamp=marker(row,b"RETIRED",self.b)
        need(stamp==self.retirement and file_gen==stamp[-1],"port_batch_retirement")
        self.phase="retired"
