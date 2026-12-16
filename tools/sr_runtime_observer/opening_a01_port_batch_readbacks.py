"""Private, unwired port batch readback contract. No launcher, writer or input."""
from contextlib import contextmanager
from dataclasses import replace
import hashlib
import re
from weakref import WeakKeyDictionary

from hosted_port_room_route import OwnedScope, RoomProjection
from opening_a01_actor_tail import ClosedActorAperture, FRESH_MS, SOURCE, Wait
from opening_a01_actor_tail_bridge import PassiveClose, _app_image, _bracket, _check_receipt, _same_window
from opening_a01_ordinary_batch_ledger import Ledger, Lease, Readback, Refused
from opening_escape_stable import NS_MS, valid
from opening_escape_x11 import record_scope


# Distinct from the existing 1184-only tail token. The future writer must
# explicitly attest settled AVG ownership, not merely supply a matching PC.
_BATCH = re.compile(rb"actor batch wait ([1-9][0-9]{0,6})")
_SEED = f"actor wait {SOURCE}".encode("ascii")


def _image_key(image):
    if (getattr(image,"mode",None),getattr(image,"size",None)) != ("RGB",(640,480)):
        return None
    # Pillow's data can be mutated even though Sample itself is frozen.
    # Keep identity AND a private image seal until the ledger consumes it.
    return hashlib.sha256(image.tobytes()).digest()


class _PortBatch:
    def __init__(self,closed,outline,lease,verify_plan,verify_binding,verify_trace,clock):
        self._closed,self._lease,self._proof,self._clock = closed,lease,verify_binding,clock
        self._active,self._sequence,self._cursor = False,0,None
        self._readbacks = WeakKeyDictionary()
        self._anchor,self._anchor_image = None,None
        self.ledger = Ledger(outline,lease,verify_plan=verify_plan,verify_owner=self._owned,
                             verify_anchor=self._valid_anchor,verify_readback=self._valid_readback,
                             verify_trace=verify_trace,clock=clock)
        self._waits = self.ledger.admitted_waits()
        if not self._waits:
            raise Refused(self.ledger.summary()["stage"])
        if (self._waits[0] != SOURCE or type(closed) is not PassiveClose or type(lease) is not Lease
                or lease.role != "port" or lease.receiver is not closed.window or lease.scope is not closed.scope
                or type(closed.owner) is not OwnedScope or closed.owner.window is not closed.window
                or type(closed.projection) is not RoomProjection or closed.projection.actor_motion is not True
                or closed.projection.env12_enabled is not True or closed.projection.strict_file is not True
                or closed.projection.max_age_ns != 72*NS_MS or closed.native_binding != ()
                or type(closed.projection.previous) is not int or closed.projection.previous < 1
                or closed.projection.previous_raw != b"%s %d %s" % (
                    closed.projection.nonce,closed.projection.previous,_SEED)
                or not callable(verify_binding) or not callable(verify_trace)):
            self.ledger._stop("port_batch_receiver")
        try:
            _check_receipt(closed,"port",clock)
            self._key = self._receiver_key()
            self._projection_generation = (closed.projection.previous,closed.projection.previous_raw,
                                           closed.projection.previous_mtime)
            # One supplied already-owned role scope; never reopen a second
            # X connection or substitute a root/fallback screenshot.
            self._root,self._view = closed.owner.root,closed.owner.view
            if (not self._root or self._root == closed.window.xid or not closed.owner.display
                    or self._view.display != closed.owner.display or self._view.api is not closed.owner.api):
                self.ledger._stop("port_batch_receiver")
            frozen = closed.terminal.image.copy()
            self._anchor_image = _image_key(frozen)
            seed = Wait(SOURCE)
            self._anchor = ClosedActorAperture("port",lease.scope,
                replace(closed.terminal,before=seed,after=seed,image=frozen),closed.done_ns)
        except Refused:
            raise
        except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
            self.ledger._stop("port_batch_receipt")

    @property
    def anchor(self):
        return self._anchor

    def _receiver_key(self):
        window,owner,projection = self._closed.window,self._closed.owner,self._closed.projection
        return (window.display,window.xid,window.expected_pid,window.role,window.depth,window.exact_focus,
                window.env.get("XAUTHORITY"),owner.window is window,owner.root,owner.display,
                id(owner.api),id(owner.view),owner.pid_atom,id(owner.view.api),owner.view.display,
                id(projection),projection.path,projection.nonce,id(projection.wall),
                projection.actor_motion,projection.env12_enabled,projection.actor_tail,
                projection.strict_file,projection.max_age_ns)

    def _valid_anchor(self,anchor):
        return (anchor is self._anchor and self._anchor_image is not None
                and _image_key(anchor.terminal.image) == self._anchor_image)

    def _valid_readback(self,row):
        held = self._readbacks.get(row)
        return held is not None and held == _image_key(row.sample.image)

    def _verify(self):
        if (self._receiver_key() != self._key
                or self._proof(self._lease,self._closed.projection,self._waits) is not True
                or self._receiver_key() != self._key):
            self.ledger._stop("port_batch_receiver")
        record_scope(self._closed.window)
        self._closed.owner.check()
        if self._receiver_key() != self._key:
            self.ledger._stop("port_batch_receiver")

    def _owned(self,lease):
        if not self._active or lease is not self._lease:
            return False
        self._verify()
        return True

    def _typed(self):
        # Preserve the exact common nonce/file/monotonic sequence checks, but
        # do not widen RoomProjection.read('actor_tail') or change its writer.
        quality = []
        item = self._closed.projection._payload(audit=quality.append,distinguish_unlinked=True)
        if item is None:
            if quality and quality[0] in ("missing","stale","unlinked_inode"):
                return None
            self.ledger._stop("port_batch_projection")
        seq,payload = item
        projection = self._closed.projection
        previous,raw,mtime = self._projection_generation
        current = (seq,projection.previous_raw,projection.previous_mtime)
        if seq < previous or (seq == previous and current[1:] != (raw,mtime)):
            self.ledger._stop("port_batch_projection")
        self._projection_generation = current
        if payload == b"other":
            return None  # Pending reveal, transition or otherwise no proof.
        if payload == _SEED:
            index = 0
        else:
            token = _BATCH.fullmatch(payload)
            if not token or int(token[1]) not in self._waits[1:]:
                self.ledger._stop("port_batch_projection")
            index = self._waits.index(int(token[1]))
        if (self._cursor is None and index != 0) or (
            self._cursor is not None and not self._cursor <= index <= self._cursor+1
        ):
            self.ledger._stop("port_batch_cursor")
        self._cursor = index
        return Wait(self._waits[index])

    def readback(self):
        """One scoped software-observed RGB888 bracket at an expected wait."""
        if not self._active or not self.ledger.admitted_waits():
            self.ledger._stop("port_batch_inactive")
        try:
            window = self._closed.window
            frame = _bracket(self._closed,self._typed,self._verify,
                             lambda: _same_window(self._view,self._root,None,window),
                             lambda: _app_image(self._view,window),self._clock)
            if frame.before is None or frame.before != frame.after:
                self.ledger._stop("port_batch_unsettled")
            if not valid(frame.interval,FRESH_MS):
                self.ledger._stop("port_batch_readback_clock")
            seal = _image_key(frame.image)
            if seal is None:
                self.ledger._stop("port_batch_capture")
            self._sequence += 1
            row = Readback(self._lease,self._sequence,frame)
            self._readbacks[row] = seal
            return row
        except Refused:
            raise
        except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
            self.ledger._stop("port_batch_capture")


@contextmanager
def port_batch_readbacks(closed,outline,lease,*,verify_plan,verify_binding,verify_trace,clock):
    """Borrow parent-owned scope only after a distinct writer attestation.

    verify_binding(lease,projection,admitted_waits) must re-attest this
    exact live process/XID/scope and the exact plan-aware projection writer,
    not merely know the nonce or see a file. There is no such writer in the
    existing one-edge protected route.
    """
    batch = _PortBatch(closed,outline,lease,verify_plan,verify_binding,verify_trace,clock)
    try:
        batch._verify()
    except Refused:
        raise
    except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
        batch.ledger._stop("port_batch_receiver")
    try:
        batch._active = True
        yield batch
    finally:
        batch._active = False
        batch._readbacks.clear()
