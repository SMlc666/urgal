"""Private read-only original-side batch rehearsal. No input, mode or launcher.

An independently attested trace still comes from outside this adapter. The
existing ledger owns all release deadlines, exact pair budgets and END.
"""
from contextlib import contextmanager
from dataclasses import replace
from struct import pack
from weakref import WeakSet

from hosted_story_actor_motion import ACTORS, BG, native_actor_batch_witness
from native_opening_calibration import AVG_SLOT, OwnedVmReader
from native_story_trigger import _read_proof
from opening_a01_actor_tail import ClosedActorAperture, FRESH_MS, SOURCE, Wait
from opening_a01_actor_tail_bridge import PassiveClose, _app_image, _bracket, _check_receipt, _same_window
from opening_a01_ordinary_batch_ledger import Ledger, Lease, Readback, Refused
from opening_escape_stable import valid
from opening_escape_x11 import record_scope
from opening_x11_diagnostic import Display, _bind


class _OriginalBatch:
    def __init__(self, closed, outline, lease, verify_plan, verify_process, verify_trace, clock):
        self._closed,self._lease,self._clock = closed,lease,clock
        self._process,self._view,self._active = verify_process,None,False
        self._fast_scope = None
        self._vm_lease,self._sequence = None,0
        self._readbacks = WeakSet()
        self._anchor = None
        self.ledger = Ledger(outline,lease,verify_plan=verify_plan,verify_owner=self._owned,
                             verify_anchor=lambda anchor: anchor is self._anchor,
                             verify_readback=lambda row: row in self._readbacks,
                             verify_trace=verify_trace,clock=clock)
        self._waits = self.ledger.admitted_waits()
        if not self._waits:
            raise Refused(self.ledger.summary()["stage"])
        if (self._waits[0] != SOURCE or type(closed) is not PassiveClose or type(lease) is not Lease
                or lease.role != "original" or lease.receiver is not closed.window or lease.scope is not closed.scope
                or type(closed.owner) is not OwnedVmReader or closed.projection is not None
                or type(closed.native_binding) is not tuple or len(closed.native_binding) != 5
                or not callable(verify_process) or not callable(verify_trace)):
            self.ledger._stop("native_batch_receiver")
        try:
            _check_receipt(closed,"original",clock)
        except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
            self.ledger._stop("native_batch_receipt")
        self._receiver = self._receiver_key(closed.window)
        seed = Wait(self._waits[0])
        # The previous passive aperture already attested this terminal and
        # its actor owner. Ledger.open still requires a newly read native
        # frame under the new independent delivered-input recorder.
        self._anchor = ClosedActorAperture("original",lease.scope,
            replace(closed.terminal,before=seed,after=seed),closed.done_ns)

    @property
    def anchor(self):
        return self._anchor

    @staticmethod
    def _receiver_key(window):
        return window.display,window.xid,window.expected_pid,window.desktop_binding

    def _verify(self):
        if self._receiver_key(self._closed.window) != self._receiver or self._process() is not None:
            self.ledger._stop("native_batch_receiver")
        if self._fast_scope is None:
            record_scope(self._closed.window)
        else:
            try:
                self._fast_scope.check()
            except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
                self.ledger._stop("native_batch_receiver")

    def trace_scope(self):
        """Fresh drawable-side query, never the recorder's control/data socket."""
        if not self._active or self._fast_scope is None:
            raise Refused("native_batch_receiver")
        self._verify()

    def _owned(self, scope):
        if not self._active or scope is not self._lease:
            return False
        self._verify()
        return True

    def _pending_intact(self, edge):
        # Read only enduring constraints already pinned by the passive and
        # settled native witnesses. Do not infer a GIF/timer/reveal mode or
        # allow a changed actor, modal, profile, or VM lease to become "busy".
        read = self._closed.owner._read
        avg,stage,sub,time,calendar = self._closed.native_binding
        old,target = edge

        def u32(value):
            return value.to_bytes(4,"little")

        def classify(sid,pc,next_pc,kind,halted,pending):
            if (sid != 1 or halted or pending or not old <= pc <= next_pc <= target
                    or pc % 2 or next_pc % 2 or kind not in (0,1)):
                return None
            if (read(AVG_SLOT,4) != u32(avg) or read(avg+0x6c,4) != u32(stage)
                    or read(avg+0x74,4) != u32(sub) or read(sub+0xcc,4) != u32(time)
                    or read(avg+0x88,8) != bytes(8) or read(0x5E13D4,1) != b"\0"
                    or read(0x5FD114,1) != b"\0" or read(0x5E093C,4) != calendar
                    or read(BG,4) != u32(1260) or read(ACTORS,12) != pack("<iii",-1,90,-1)):
                return None
            return "pending_ordinary_edge"

        proof = _read_proof(read,classify,with_identity=True)
        return proof == ("pending_ordinary_edge",self._vm_lease)

    def _typed(self, pending_edge=None):
        row = native_actor_batch_witness(self._closed.owner._read,self._waits)
        if row is None:
            if pending_edge is not None and not self._pending_intact(pending_edge):
                self.ledger._stop("native_batch_transition")
            return None  # Not a stable, independently pinned ordinary wait.
        stamp,allocation = row
        if stamp == "actor_tail_unexpected":
            self.ledger._stop("native_batch_cursor")
        pc,binding = stamp
        if binding != self._closed.native_binding or (self._vm_lease is not None and allocation != self._vm_lease):
            self.ledger._stop("native_batch_owner")
        if self._vm_lease is None:
            if pc != self._waits[0]:
                self.ledger._stop("native_batch_cursor")
            self._vm_lease = allocation
        return Wait(pc)

    def readback(self, *, pending_edge=None):
        """Read exact app RGB; pending reveal sampling never mints a row."""
        if pending_edge is not None and (type(pending_edge) is not tuple or len(pending_edge) != 2
                or any(type(pc) is not int for pc in pending_edge)
                or pending_edge not in tuple(zip(self._waits,self._waits[1:]))):
            self.ledger._stop("native_batch_capture")
        if not self._active or not self.ledger.admitted_waits():
            self.ledger._stop("native_batch_inactive")
        window = self._closed.window
        root,desktop = self._desktop_binding
        try:
            if window.desktop_binding != self._desktop_binding:
                self.ledger._stop("native_batch_receiver")
            frame = _bracket(self._closed,lambda: self._typed(pending_edge),self._verify,
                             lambda: _same_window(self._view,root,desktop,window),
                             lambda: _app_image(self._view,window), self._clock)
            if pending_edge is not None and not valid(frame.interval,FRESH_MS):
                self.ledger._stop("native_batch_readback_clock")
            if frame.before is None or frame.before != frame.after:
                if pending_edge is not None:
                    old,new = pending_edge
                    observed = (frame.before,frame.after)
                    if observed in ((None,None),(Wait(old),None),(None,Wait(new))):
                        return None  # No row and no ledger eligibility across a transition.
                self.ledger._stop("native_batch_unsettled")
            if not valid(frame.interval,FRESH_MS):
                self.ledger._stop("native_batch_readback_clock")
            self._sequence += 1
            row = Readback(self._lease,self._sequence,frame)
            self._readbacks.add(row)
            return row
        except Refused:
            raise
        except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
            self.ledger._stop("native_batch_capture")


@contextmanager
def native_batch_readbacks(closed, outline, lease, *, verify_plan, verify_process, verify_trace, clock,
                           original_five_fixture=None):
    """Bind readbacks to an already-owned role. This does not create a recorder.

    The caller must supply an independent continuous trace verifier and use
    ledger.open/authorize/preflight/settle/finish exactly. Nothing here sends,
    polls for readiness or delivery, or implicitly restarts a disposable role.
    """
    if original_five_fixture is not None and not callable(original_five_fixture):
        raise Refused("native_batch_receiver")
    batch = _OriginalBatch(closed,outline,lease,verify_plan,verify_process,verify_trace,clock)
    window = closed.window
    try:
        batch._verify()
        root,desktop = window.desktop_binding
        api = _bind()
        display = api.XOpenDisplay(window.display.encode("ascii"))
    except Refused:
        raise
    except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
        batch.ledger._stop("native_batch_receiver")
    if not display:
        batch.ledger._stop("native_batch_receiver")
    try:
        if not root or not desktop or api.XDefaultRootWindow(display) != root:
            batch.ledger._stop("native_batch_receiver")
        batch._desktop_binding = (root,desktop)
        batch._view = Display(api,display)
        if original_five_fixture is not None:
            from opening_a01_original_five_scope import OriginalFiveScope
            batch._fast_scope = OriginalFiveScope(batch._view,window,lease,original_five_fixture)
        batch._active = True
        yield batch
    finally:
        batch._active = False
        batch._view = batch._fast_scope = None
        api.XCloseDisplay(display)
