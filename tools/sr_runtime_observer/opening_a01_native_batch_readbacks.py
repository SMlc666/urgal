"""Private read-only original-side batch rehearsal. No input, mode or launcher.

An independently attested trace still comes from outside this adapter. The
existing ledger owns all release deadlines, exact pair budgets and END.
"""
from contextlib import contextmanager
from dataclasses import replace
from weakref import WeakSet

from hosted_story_actor_motion import native_actor_batch_witness
from native_opening_calibration import OwnedVmReader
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
        record_scope(self._closed.window)

    def _owned(self, scope):
        if not self._active or scope is not self._lease:
            return False
        self._verify()
        return True

    def _typed(self):
        row = native_actor_batch_witness(self._closed.owner._read,self._waits)
        if row is None:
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

    def readback(self):
        """Take one owned RGB565 frame, never a root/fallback screenshot."""
        if not self._active or not self.ledger.admitted_waits():
            self.ledger._stop("native_batch_inactive")
        window = self._closed.window
        root,desktop = self._desktop_binding
        try:
            if window.desktop_binding != self._desktop_binding:
                self.ledger._stop("native_batch_receiver")
            frame = _bracket(self._closed,self._typed,self._verify,
                             lambda: _same_window(self._view,root,desktop,window),
                             lambda: _app_image(self._view,window), self._clock)
            if frame.before is None or frame.before != frame.after:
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
def native_batch_readbacks(closed, outline, lease, *, verify_plan, verify_process, verify_trace, clock):
    """Bind readbacks to an already-owned role. This does not create a recorder.

    The caller must supply an independent continuous trace verifier and use
    ledger.open/authorize/preflight/settle/finish exactly. Nothing here sends,
    polls for readiness or delivery, or implicitly restarts a disposable role.
    """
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
        batch._active = True
        yield batch
    finally:
        batch._active = False
        batch._view = None
        api.XCloseDisplay(display)
