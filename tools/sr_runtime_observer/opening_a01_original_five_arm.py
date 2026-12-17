"""Staged original-side natural A01 batch, only on an already-owned role."""
from contextlib import contextmanager
import ctypes as c
import time

from opening_a01_actor_tail import MAX_HOLD_MS, POST_MS, STABLE_MS, _preserved, _visible
from opening_a01_actor_tail_bridge import PassiveClose
from opening_a01_batch_pointer_trace import continuous_pointer_trace
from opening_a01_original_five_diagnostic import INTERNAL
from opening_a01_native_batch_readbacks import native_batch_readbacks
from opening_a01_ordinary_batch_ledger import Lease, Refused, _outline
from opening_a01_room_ordinary import _body
from opening_escape_stable import NS_MS, Unobserved
from opening_escape_x11 import I, XL
from xrecord_escape import KEY_PRESS, KEY_RELEASE

WAITS = (1162, 1184, 1206, 1228, 1240, 1262)
HOLD_MS = 60
POLL_MS = 12
_FAILURES = frozenset((
    "native_five_cursor", "native_five_plan", "native_five_sender", "native_five_target_lost",
    "native_five_target_clock", "native_five_target_unobserved", "native_five_hold_stale",
    "batch_trace_late", "batch_trace_end", "batch_trace_foreign", "batch_trace_receiver",
    "batch_trace_unexpected", "batch_trace_not_live", "batch_trace_not_ready",
))


@contextmanager
def _sender(tap, verify_process):
    """Separate authenticated actuator, with no access to the receipt ledger."""
    x11, xtst = tap.x11,tap.xtst
    display = x11.XOpenDisplay(tap.window.display.encode("ascii"))
    if not display:
        raise Unobserved("native_five_sender")
    try:
        major,minor,event,error = (I() for _ in range(4))
        if (x11.XDefaultRootWindow(display) != tap.root or display in (tap.ctrl,tap.data)
                or not xtst.XTestQueryExtension(display,c.byref(event),c.byref(error),
                                               c.byref(major),c.byref(minor))):
            raise Unobserved("native_five_sender")
        fake = xtst.XTestFakeButtonEvent
        fake.restype,fake.argtypes = I,[c.c_void_p,c.c_uint,I,XL]

        def send(kind, check_send_clock):
            if kind not in (KEY_PRESS,KEY_RELEASE) or verify_process() is not None:
                raise Unobserved("native_five_sender")
            tap.prepare_dispatch(kind)
            check_send_clock()
            if not fake(display,1,kind == KEY_PRESS,0):
                raise Unobserved("native_five_sender")
            x11.XSync(display,0)
            if tap.error:
                raise Unobserved("native_five_sender")

        yield send
    finally:
        x11.XCloseDisplay(display)


def _target(batch, tap, source, wanted, deadline, checkpoint, *, clock, sleep):
    # A None row is a bounded pending reveal only. A different coherent
    # cursor, broken ownership or a lost first target fails immediately.
    before, first = source.sample.image,None
    departure = False
    while clock() < deadline:
        checkpoint()
        tap.pump(clock())
        row = batch.readback(pending_edge=(source.sample.before.pc,wanted))
        if row is None:
            departure = True
            if first is not None:
                raise Unobserved("native_five_target_lost")
        else:
            sample= row.sample
            pc=sample.before.pc
            if sample.interval.end > deadline:
                raise Unobserved("native_five_target_clock")
            if pc == source.sample.before.pc:
                if departure or first is not None or not _visible(sample) or not _preserved(before,sample.image) or _body(sample.image) != _body(before):
                    raise Unobserved("native_five_cursor")
            elif pc != wanted:
                raise Unobserved("native_five_cursor")
            else:
                departure=True
                eligible = _visible(sample,_body(before)) and _preserved(before,sample.image)
                if not eligible and first is not None:
                    raise Unobserved("native_five_target_lost")
                if eligible and first is None:
                    first=row
                elif eligible:
                    if _body(first.sample.image) != _body(sample.image):
                        raise Unobserved("native_five_target_lost")
                    if sample.interval.begin-first.sample.interval.end >= STABLE_MS*NS_MS:
                        return first,row
        sleep(POLL_MS/1000)
    raise Unobserved("native_five_target_unobserved")


def _drive(batch, tap, send, checkpoint, *, clock, sleep):
    """No send follows refusal; the caller must tear down the disposable role."""
    position = ["active_anchor",None]
    try:
        try:
            return _drive_route(batch,tap,send,checkpoint,position,clock=clock,sleep=sleep)
        except Refused:
            raise
        except Unobserved as exc:
            reason = str(exc)
            if reason == "batch_trace_order" and getattr(tap,"_same_marker_tick",False) is True:
                reason = "batch_trace_same_marker_tick"
            if reason not in _FAILURES and reason not in INTERNAL:
                reason = "native_five_interrupted"
            batch.ledger._stop(reason)
        except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
            batch.ledger._stop("native_five_interrupted")
    except Refused as exc:
        # Read only on refusal, after the attempt is already stopped.
        exc.original_five_phase,exc.original_five_edge = position
        raise


def _drive_route(batch, tap, send, checkpoint, position, *, clock, sleep):
    ledger = batch.ledger
    if ledger.admitted_waits() != WAITS:
        raise Unobserved("native_five_plan")
    initial = batch.readback()
    ledger.open(batch.anchor,initial,tap.prefix())
    stable_at = initial.sample.interval.end + STABLE_MS*NS_MS
    while clock() < stable_at:
        checkpoint()
        tap.pump(min(stable_at,clock()+POLL_MS*NS_MS))
    for ordinal,wanted in enumerate(WAITS[1:],1):
        position[:] = "source_approval",ordinal
        checkpoint()
        source = batch.readback()
        token = ledger.authorize(source,tap.prefix())
        fresh = batch.readback()
        ledger.preflight(token,fresh,tap.prefix())
        position[0] = "down_receipt"
        tap.arm(KEY_PRESS)
        held_from = clock()
        send(KEY_PRESS,lambda: ledger.confirm_fresh_send(token))
        tap.receive()
        release_at = held_from+HOLD_MS*NS_MS
        while clock() < release_at:
            checkpoint()
            tap.pump(min(release_at,clock()+POLL_MS*NS_MS))
        checkpoint()
        position[0] = "up_receipt"
        tap.arm(KEY_RELEASE)

        def verify_release_clock():
            if not 0 <= clock()-held_from <= MAX_HOLD_MS*NS_MS:
                raise Unobserved("native_five_hold_stale")

        send(KEY_RELEASE,verify_release_clock)
        tap.receive()
        receipt=tap.prefix()
        deadline = receipt.deliveries[-1].interval.end + POST_MS*NS_MS
        position[0] = "target_readback"
        first,last = _target(batch,tap,fresh,wanted,deadline,checkpoint,clock=clock,sleep=sleep)
        position[0] = "target_settle"
        ledger.settle(token,first,last,tap.prefix())
    # Exact same-stream END after final PC1262. No terminal button arm path.
    position[:] = "trace_end",None
    return ledger.finish(tap.seal())


def observe_original_five(closed, outline, checkpoint, *, verify_plan, verify_process,
                          verify_fixture, verify_receiver, clock=time.monotonic_ns, sleep=time.sleep):
    """Owned native arm only. No launcher, fetch, protected mode or publisher.

    Prepare the pinned authored outline before closing the passive aperture.
    Its verifier, disposable fixture and receiver/process verifiers are
    separate trusted caller bindings. A failed arm requires disposal, not
    retrying the receipt or issuing an unverified cleanup release.
    """
    if type(closed) is not PassiveClose:
        raise Unobserved("native_five_scope")
    plan = _outline(outline)
    if plan is None or (plan[0].source,*(edge.target for edge in plan)) != WAITS:
        raise Unobserved("native_five_plan")
    lease = Lease("original",closed.scope,closed.window,object())
    active = None
    with native_batch_readbacks(closed,outline,lease,verify_plan=verify_plan,
          verify_process=verify_process,verify_trace=lambda row: active is not None and active.verifies(row),
          clock=clock,original_five_fixture=verify_fixture) as batch:
        def verify_live(epoch):
            return (epoch is lease and clock()-closed.done_ns >= 0 and verify_process() is None
                    and verify_receiver(epoch) is True)
        with continuous_pointer_trace(closed.window,lease,pairs=len(WAITS)-1,
                verify_fixture=verify_fixture,verify_receiver=verify_live,original_five_scope=batch.trace_scope) as tap:
            active = tap
            with _sender(tap,verify_process) as send:
                return _drive(batch,tap,send,checkpoint,clock=clock,sleep=sleep)
