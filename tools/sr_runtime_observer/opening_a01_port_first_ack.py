"""Unwired host-side first-edge ACK bridge for the live parked port only.

No sender, opener, pointer/focus operation, child process or network. A
trusted future caller supplies the live app/pipe attestation, sealed
authored plan, existing preflight, and scoped app-drawable readbacks.
"""
from copy import deepcopy
from pathlib import Path
import re

from check_a01_godot_seed_process import private_bytes
from opening_a01_actor_tail import FRESH_MS, GAP_MS, MAX_HOLD_MS, POST_MS, SOURCE, STABLE_MS, _preserved, _visible
from opening_a01_batch_pointer_trace import PointerTrace
from opening_a01_env12 import Sample
from opening_a01_ordinary_batch_ledger import Delivery, Lease, Ledger, Readback, Trace, _outline
from opening_a01_room_ordinary import _body
from opening_escape_stable import NS_MS, Unobserved, valid
from opening_first_route import OwnedOpeningWindow

PACKET = re.compile(rb"([0-9a-f]{32}) ([1-9][0-9]{0,9}) (other|actor wait [1-9][0-9]{0,6}|actor batch wait [1-9][0-9]{0,6})")
MAX_GENERATION = 9_999_999_999
SOURCE_TOKEN = b"actor wait %d" % SOURCE


class FirstPortAck:
    """One role and one trace from an empty prefix to the exact real END.

    This instance is private and single-threaded. Verifiers are trust
    roots, never methods that send input or accept a published receipt.
    """

    def __init__(self, outline, tap, lease, channel, path, nonce, generation, *,
                 verify_plan, verify_owner, verify_readback, clock):
        self._phase = "parked"
        self._tap,self._lease,self._channel = tap,lease,channel
        self._path,self._nonce,self._generation = path,nonce,generation
        self._owner,self._frame,self._clock = verify_owner,verify_readback,clock
        self._start,self._begin,self._ack,self._data,self._prefix = None,None,None,None,None
        self._settlement,self._end,self._target_generation = None,None,None
        self._why = None
        self._validating = False
        try:
            saved = deepcopy(outline)
            edges = _outline(outline)
            if (edges is None or len(edges) != 5 or edges[0].source != SOURCE
                    or verify_plan(outline) is not True or outline != saved):
                self._refuse("port_first_plan")
            self._target = edges[0].target
            self._target_token = b"actor batch wait %d" % self._target
            if (type(lease) is not Lease or lease.role != "port"
                    or not isinstance(lease.receiver,OwnedOpeningWindow)
                    or type(tap) is not PointerTrace or tap._epoch is not lease or tap.window is not lease.receiver
                    or tap._max != 1 or not tap.window.exact_focus or tap.window.depth != 24
                    or tap.window.role != "port" or not tap.window.env.get("XAUTHORITY")
                    or lease.scope is None or lease.recorder is None or channel is None
                    or not isinstance(path,Path) or not path.is_absolute() or path.name != "letter-state"
                    or type(nonce) is not bytes or re.fullmatch(rb"[0-9a-f]{32}",nonce) is None
                    or type(generation) is not int or not 1 <= generation < MAX_GENERATION-2):
                self._refuse("port_first_scope")
            self._receiver = self._key()
            self._live()
        except Unobserved:
            raise
        except (OSError,ValueError,TypeError,RuntimeError,AttributeError):
            self._refuse("port_first_scope")

    @property
    def phase(self):
        return self._why or self._phase

    def _refuse(self, why):
        if self._why is None:
            self._why = why
        self._phase = "refused"
        raise Unobserved(self._why)

    def _require(self, phase):
        if self._why is not None or self._phase != phase or self._validating:
            self._refuse("port_first_order")

    def _key(self):
        w = self._lease.receiver
        return (id(w),w.display,w.xid,w.expected_pid,w.role,w.depth,w.exact_focus,w.env.get("XAUTHORITY"),
                self._tap._context_id,id(self._tap),id(self._channel))

    def _trusted(self, verifier, *args):
        if self._validating:
            self._refuse("port_first_order")
        self._validating = True
        try:
            return verifier(*args) is True and self._why is None
        except (OSError,ValueError,TypeError,RuntimeError,AttributeError):
            return False
        finally:
            self._validating = False

    def _live(self):
        try:
            intact = (self._key() == self._receiver and self._tap.context == self._tap._context_id
                      and not self._tap.error and not self._tap.pair.invalid
                      and self._trusted(self._owner,self._lease,self._channel,self._path,self._nonce,self._generation)
                      and self._key() == self._receiver)
        except (OSError,ValueError,TypeError,RuntimeError,AttributeError):
            intact = False
        if not intact:
            self._refuse("port_first_owner")

    def _packet(self):
        try:
            row = PACKET.fullmatch(private_bytes(self._path))
        except (OSError,ValueError,TypeError,RuntimeError):
            row = None
        if row is None or row[1] != self._nonce:
            self._refuse("port_first_packet")
        return int(row[2]),row[3]

    def _trace(self, row, sealed, count):
        if (type(row) is not Trace or row.lease is not self._lease or row.continuous is not True
                or row.sealed is not sealed or type(row.deliveries) is not tuple or len(row.deliveries) != count
                or not self._tap.verifies(row) or not valid(row.interval,POST_MS+2000)
                or not 0 <= self._clock()-row.interval.end <= FRESH_MS*NS_MS
                or (self._begin is not None and row.interval.begin != self._begin)):
            self._refuse("port_first_trace")

    def _sample(self, row, pc):
        if (type(row) is not Readback or row.lease is not self._lease or type(row.sequence) is not int
                or row.sequence < 1 or not self._trusted(self._frame,row)):
            self._refuse("port_first_readback")
        r = row.sample
        if (type(r) is not Sample or r.scope is not self._lease.scope or not valid(r.interval,FRESH_MS)
                or not Ledger._typed(r.before,pc) or not Ledger._typed(r.after,pc)):
            self._refuse("port_first_readback")
        return r

    def preflight(self, source, empty, authorization, verify_preflight):
        """Bind the already-checked first ledger approval, never send a click."""
        self._require("parked")
        self._live()
        self._trace(empty,False,0)
        r = self._sample(source,SOURCE)
        if (not empty.interval.begin <= r.interval.begin < r.interval.end <= empty.interval.end
                or not 0 <= self._clock()-r.interval.end <= FRESH_MS*NS_MS or not _visible(r)
                or self._packet() != (self._generation,SOURCE_TOKEN)):
            self._refuse("port_first_source")
        if authorization is None or not self._trusted(verify_preflight,authorization,source,empty):
            self._refuse("port_first_permission")
        self._live()
        self._trace(empty,False,0)
        if (not 0 <= self._clock()-r.interval.end <= FRESH_MS*NS_MS
                or self._packet() != (self._generation,SOURCE_TOKEN)):
            self._refuse("port_first_source")
        self._old_image,self._source_idx = r.image.copy(),source.sequence
        self._begin,self._start = empty.interval.begin,self._clock()
        self._phase = "awaiting_delivery"

    def acknowledge(self, prefix):
        """Mint the one provisional release ACK while this prefix is live."""
        self._require("awaiting_delivery")
        self._live()
        self._trace(prefix,False,2)
        down,up = prefix.deliveries
        for item,kind in ((down,"button1_down"),(up,"button1_up")):
            if (type(item) is not Delivery or item.lease is not self._lease or item.kind != kind
                    or type(item.sequence) is not int or item.sequence < 1 or not valid(item.interval,FRESH_MS)):
                self._refuse("port_first_delivery")
        if (down.sequence >= up.sequence or not self._start <= down.interval.begin
                <= down.interval.end <= up.interval.begin < up.interval.end <= prefix.interval.end
                or down.interval.begin-self._start > FRESH_MS*NS_MS
                or up.interval.end-down.interval.begin > MAX_HOLD_MS*NS_MS):
            self._refuse("port_first_delivery")
        if self._packet() != (self._generation,SOURCE_TOKEN):
            self._refuse("port_first_source")
        self._live()
        self._trace(prefix,False,2)
        self._prefix,self._data,self._ack = prefix,prefix.deliveries,object()
        self._phase = "provisional"
        return self._ack

    def consume_ack(self, receipt):
        """Use this exact host object once, immediately before app transport."""
        self._require("provisional")
        if receipt is not self._ack:
            self._refuse("port_first_ack_identity")
        self._live()
        self._trace(self._prefix,False,2)
        if self._packet() != (self._generation,SOURCE_TOKEN):
            self._refuse("port_first_source")
        self._trace(self._prefix,False,2)
        self._phase = "awaiting_pending"

    def observe_pending(self):
        """Read the writer's first authentic 'other'; never backfill a missed row."""
        self._require("awaiting_pending")
        self._live()
        row = self._packet()
        self._live()
        if not 0 <= self._clock()-self._data[-1].interval.end <= POST_MS*NS_MS:
            self._refuse("port_first_pending")
        if row == (self._generation,SOURCE_TOKEN):
            return False
        if row != (self._generation+1,b"other"):
            self._refuse("port_first_pending")
        self._phase = "awaiting_target"
        return True

    def settle(self, first, last, sealed):
        """Separate, still-current END + actual typed/optical target acceptance."""
        self._require("awaiting_target")
        self._live()
        self._trace(sealed,True,2)
        if any(a is not b for a,b in zip(sealed.deliveries,self._data)):
            self._refuse("port_first_delivery")
        a,b = self._sample(first,self._target),self._sample(last,self._target)
        release = self._data[-1].interval.end
        if (not self._source_idx < first.sequence < last.sequence or a.interval.begin < release
                or not STABLE_MS*NS_MS <= b.interval.begin-a.interval.end <= GAP_MS*NS_MS
                or b.interval.end > min(sealed.interval.end,release+POST_MS*NS_MS)):
            self._refuse("port_first_target_clock")
        old = _body(self._old_image)
        if (not all(_visible(item,old) and _preserved(self._old_image,item.image) for item in (a,b))
                or _body(a.image) != _body(b.image)):
            self._refuse("port_first_target_optics")
        generation,token = self._packet()
        if token != self._target_token or generation < self._generation+2 or generation >= MAX_GENERATION:
            self._refuse("port_first_target_packet")
        self._live()
        self._trace(sealed,True,2)
        self._target_generation,self._end,self._settlement = generation,sealed,object()
        self._phase = "awaiting_revocation"
        return self._settlement

    def retired(self, receipt):
        """Host-private retirement proof, before process teardown/public status."""
        self._require("awaiting_revocation")
        if receipt is not self._settlement:
            self._refuse("port_first_retire")
        self._live()
        self._trace(self._end,True,2)
        if self._packet() != (self._target_generation+1,b"other"):
            self._refuse("port_first_retire")
        self._live()
        self._phase = "retired"
