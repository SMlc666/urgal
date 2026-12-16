"""Private caller bridge for one opt-in A01 1162→1184 test. No launcher."""
from contextlib import contextmanager
from ctypes import c_void_p, cast
from dataclasses import dataclass, field
import time

from PIL import Image

from hosted_port_room_route import OwnedScope, RoomProjection
from hosted_story_actor_motion import native_actor_tail_witness
from native_opening_calibration import OwnedVmReader
from opening_a01_actor_tail import ClosedActorAperture, SOURCE, TARGET, Wait, _preserved, _typed, _visible
from opening_a01_actor_tail_diagnostic import optical_detail, prefix
from opening_a01_actor_tail_x11 import observe_owned
from opening_a01_env12 import Sample
from opening_a01_room_ordinary import _body, _optics
from opening_escape_stable import Interval, NS_MS, Unobserved, valid
from opening_escape_x11 import record_scope
from opening_first_route import OwnedOpeningWindow, VirtualOpeningWindow
from opening_port_actor_passive import _pixels
from opening_x11_diagnostic import Display, ERROR_HANDLER, _bind, checked_hierarchy


@dataclass(frozen=True)
class PassiveClose:
    # Trusted producer only, after both RECORD_END and leaving the previous
    # recorder's context. Do not deserialize from the published effects row.
    window: OwnedOpeningWindow
    scope: object
    terminal: Sample
    done_ns: int
    owner: object
    projection: object = None
    native_binding: tuple = ()
    _used: bool = field(default=False,init=False,compare=False,repr=False)


def _optical_refusal(space, row):
    image = row.image
    kind = (_optics(image,None) if getattr(image,"size",None) == (640,480)
            and getattr(image,"mode",None) == "RGB" else None)
    return prefix(optical_detail(space,kind))


def _check_receipt(closed, role, clock):
    if type(closed) is not PassiveClose:
        raise prefix("receipt_shape")
    if closed._used:
        raise prefix("receipt_used")
    if (not isinstance(closed.window, OwnedOpeningWindow) or closed.window.role != role
            or not closed.window.exact_focus or (role, closed.window.depth) not in (("original",16), ("port",24))
            or (role == "original") != isinstance(closed.window, VirtualOpeningWindow)
            or closed.scope is None or type(closed.terminal) is not Sample or closed.terminal.scope is not closed.scope):
        raise prefix("receipt_owner")
    if (type(closed.terminal.before) is not int or type(closed.terminal.after) is not int
            or closed.terminal.before != SOURCE or closed.terminal.after != SOURCE):
        raise prefix("receipt_wait")
    if not valid(closed.terminal.interval,55):
        raise prefix("receipt_interval")
    if (type(closed.done_ns) is not int or closed.terminal.interval.end > closed.done_ns
            or not 0 <= clock()-closed.done_ns <= 150*NS_MS):
        raise prefix("receipt_age")
    if not _visible(closed.terminal):
        raise _optical_refusal("receipt",closed.terminal)
    object.__setattr__(closed,"_used",True)


@contextmanager
def _caught_x_errors(api, display):
    # Match existing observer's single-threaded Xlib scope. Never hold the
    # server or take a root screenshot: both can hide app-frame races.
    failed = False

    @ERROR_HANDLER
    def reject(_display, _error):
        nonlocal failed
        failed = True
        return 0

    old = api.XSetErrorHandler(cast(reject,c_void_p))
    try:
        yield
        api.XSync(display,0)
        if failed:
            raise Unobserved("tail_capture_x11")
    finally:
        api.XSetErrorHandler(old)


def _same_window(view, root, desktop, window):
    with _caught_x_errors(view.api,view.display):
        if checked_hierarchy(view,root,desktop,window.xid,depth=window.depth):
            raise Unobserved("tail_capture_cover")


def _app_image(view, window):
    with _caught_x_errors(view.api,view.display):
        if window.role == "original":
            return Image.frombytes("RGB",(640,480),view.grab(window.xid))
        return _pixels(view.api,view.display,window.xid)


def _bracket(closed, typed, verify, hierarchy, image, clock):
    begin = clock()
    verify()
    before = typed()
    hierarchy()
    frame = image() if before is not None else None
    hierarchy()
    after = typed()
    verify()
    # Still expose independently observed state on either side to the leaf,
    # but never carry pixels across a cursor/owner/phase change.
    return Sample(closed.scope,Interval(begin,clock()),before,after,frame if before == after else None)


def _continue(closed, bracket, verify_process_binding, checkpoint, clock):
    fresh = bracket()
    if not _typed(fresh,SOURCE):
        detail = ("source_wait_missing" if fresh.before is None and fresh.after is None else
                  "source_wait_torn" if fresh.before != fresh.after else "source_wait_other")
        raise prefix(detail)
    if not valid(fresh.interval,55):
        raise prefix("source_interval")
    if fresh.interval.begin < closed.done_ns or clock()-closed.done_ns > 150*NS_MS:
        raise prefix("source_age")
    if not _visible(fresh):
        raise _optical_refusal("source",fresh)
    if not _preserved(closed.terminal.image,fresh.image):
        raise prefix("source_support")
    if _body(closed.terminal.image) != _body(fresh.image):
        raise prefix("source_body")
    # The first role sample after closing the previous aperture is freshly
    # qualified. The old recorder cannot certify events in the narrow gap
    # before this new independent delivered-input context starts.
    seed = ClosedActorAperture(closed.window.role,closed.scope,fresh,clock())
    return observe_owned(closed.window,seed,bracket,lambda scope: scope is closed.scope and verify_process_binding(),
                         checkpoint)


def original(closed, checkpoint, verify_process, *, clock=time.monotonic_ns):
    _check_receipt(closed,"original",clock)
    if (not callable(verify_process) or type(closed.owner) is not OwnedVmReader
            or closed.projection is not None or type(closed.native_binding) is not tuple
            or len(closed.native_binding) != 5):
        raise Unobserved("tail_scope")
    window = closed.window

    def process_binding():
        # The existing route verifies the live process/XID association.
        # Snapshot state and window ownership remain checked independently.
        if verify_process() is not None:
            raise Unobserved("tail_scope")
        return True

    def verify():
        process_binding()
        record_scope(window)

    vm_lease = None

    def typed():
        nonlocal vm_lease
        row = native_actor_tail_witness(closed.owner._read)
        if row is None:
            return None
        stamp,lease = row
        if stamp == "actor_tail_unexpected":
            raise Unobserved("tail_skipped_or_regressed")
        pc,binding = stamp
        if (binding != closed.native_binding or (vm_lease is not None and lease != vm_lease)):
            raise Unobserved("tail_scope")
        if vm_lease is None:
            if pc != SOURCE:
                raise Unobserved("tail_source_wait")
            vm_lease = lease
        return Wait(pc)

    verify()
    root,desktop = window.desktop_binding
    api = _bind()
    display = api.XOpenDisplay(window.display.encode("ascii"))
    if not display:
        raise Unobserved("tail_scope")
    try:
        if not root or not desktop or api.XDefaultRootWindow(display) != root:
            raise Unobserved("tail_scope")
        view = Display(api,display)

        def bracket():
            return _bracket(closed,typed,verify,lambda: _same_window(view,root,desktop,window),
                            lambda: _app_image(view,window),clock)

        return _continue(closed,bracket,process_binding,checkpoint,clock)
    finally:
        api.XCloseDisplay(display)


def port(closed, checkpoint, verify_process, *, clock=time.monotonic_ns):
    _check_receipt(closed,"port",clock)
    window,owner,projection = closed.window,closed.owner,closed.projection
    if (not callable(verify_process) or type(owner) is not OwnedScope or owner.window is not window
            or type(projection) is not RoomProjection or projection.actor_tail is not True
            or projection.actor_motion is not True or projection.previous <= 0 or closed.native_binding != ()):
        raise Unobserved("tail_scope")

    def process_binding():
        if verify_process() is not None:
            raise Unobserved("tail_scope")

    def verify():
        process_binding()
        record_scope(window)
        owner.check()

    def xrecord_binding():
        process_binding()
        owner.check()
        return True

    def typed():
        rejected = []
        pc = projection.read("actor_tail",_audit=rejected.append)
        # Pending/reveal legitimately writes no typed ordinary wait. A
        # nonce/file/sequence/mutation error is not a pending reveal.
        if any(reason not in ("missing","stale") for reason in rejected):
            raise Unobserved("tail_projection")
        if pc is not None and (type(pc) is not int or pc not in (SOURCE,TARGET)):
            raise Unobserved("tail_projection")
        return None if pc is None else Wait(pc)

    def bracket():
        return _bracket(closed,typed,verify,lambda: _same_window(owner.view,owner.root,None,window),
                        lambda: _app_image(owner.view,window),clock)

    return _continue(closed,bracket,xrecord_binding,checkpoint,clock)
