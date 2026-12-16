"""One contained Button1 delivery pair on an already authenticated display."""

import ctypes as c
import subprocess
import sys
import time

from opening_escape_stable import MAX_ONE_SAMPLE_MS, NS_MS, Unobserved, valid
from opening_escape_x11 import I, XL, Recorder, record_authority, record_scope, recorder
from opening_letter_route import TARGET
from xrecord_escape import FROM_SERVER, KEY_PRESS, KEY_RELEASE, PACKET, EdgePair, KeyReceipt


BUTTON_PRESS, BUTTON_RELEASE = 4, 5
BUTTON1_MASK = 1 << 8
ALBUM_ENTRY, ALBUM_EXIT = (80, 122), (499, 441)
ALBUM_FRAME_MS = 55
DATA_LOAD = (80, 72)
FREE_PLAY = (93, 198)
FREE_PLAY_START = (321, 445)
ACTUATION_TARGETS = frozenset((TARGET, ALBUM_ENTRY, ALBUM_EXIT, DATA_LOAD, FREE_PLAY))


def _target_allowed(target, free_play_continuation):
    # The existing selector-only allowlist (and all other modes) is unchanged.
    return (target == FREE_PLAY_START if free_play_continuation is True
            else free_play_continuation is False and target in ACTUATION_TARGETS)


def decode_button(*, category, client_base, swapped, words, raw, owner, window, root, target=TARGET,
                  free_play_continuation=False):
    if not _target_allowed(target, free_play_continuation):
        return None, "record_wrong_receiver"
    if category != FROM_SERVER:
        return None, "record_not_server_event"
    if client_base != owner or not owner:
        return None, "record_wrong_client"
    if type(swapped) is not bool or words != 8 or len(raw) != 32:
        return None, "record_bad_packet"
    (kind, code, _seq, tick, actual_root, actual_window, child,
     rx, ry, x, y, state, same_screen, _pad) = PACKET[(sys.byteorder == "big") ^ swapped].unpack(raw)
    if kind not in (BUTTON_PRESS, BUTTON_RELEASE) or code != 1:
        return None, "record_wrong_button"
    if (actual_root != root or actual_window != window or child != 0 or same_screen != 1
            or (rx, ry) != target or (x, y) != target):
        return None, "record_wrong_receiver"
    if state != (0 if kind == BUTTON_PRESS else BUTTON1_MASK):
        return None, "record_button_modifier"
    # Exact allowed mouse packets share the bounded pair's press/release
    # state machine through these private normalized tags.
    return KeyReceipt(owner, window, root, 1,
                      KEY_PRESS if kind == BUTTON_PRESS else KEY_RELEASE, tick), None


class Mouse(Recorder):
    delivered_types = BUTTON_PRESS, BUTTON_RELEASE

    def __init__(self, x11, xtst, ctrl, data, window, *, target=TARGET, free_play_continuation=False):
        super().__init__(x11, xtst, ctrl, data, window)
        self.code = 1
        self.target = target
        self.free_play_continuation = free_play_continuation
        call = xtst.XTestFakeButtonEvent
        call.restype, call.argtypes = I, [c.c_void_p, c.c_uint, I, XL]

    def valid_code(self):
        return self.code == 1

    def decode(self, item):
        return decode_button(category=item.category, client_base=item.id_base,
                             swapped=bool(item.client_swapped), words=item.data_len,
                             raw=c.string_at(item.data, 32), owner=self.owner,
                             window=self.window.xid, root=self.root, target=self.target,
                             free_play_continuation=self.free_play_continuation)

    def _pointer(self, where, child, mask):
        rr, observed = XL(), XL()
        rx, ry, x, y, state = I(), I(), I(), I(), c.c_uint()
        if not self.x11.XQueryPointer(self.ctrl, where, c.byref(rr), c.byref(observed),
                                     c.byref(rx), c.byref(ry), c.byref(x), c.byref(y), c.byref(state)):
            return False
        return (rr.value == self.root and observed.value == child and state.value == mask
                and (rx.value, ry.value) == (x.value, y.value) == self.target)

    def check_button(self, held):
        mask = BUTTON1_MASK if held else 0
        # Child hierarchy is already checked by record_scope. Recheck the
        # exact receiving window and the actual pointer at each edge.
        if self.error or not self._pointer(self.window.xid, 0, mask):
            raise Unobserved("button_state_unverified")

    def check_held_focus(self):
        actual, revert = XL(), I()
        if (not self.x11.XGetInputFocus(self.ctrl, c.byref(actual), c.byref(revert))
                or actual.value != self.window.xid or self.error):
            raise Unobserved("input_scope")
        self.check_button(True)

    def _send_unchecked(self, kind):
        if not self.xtst.XTestFakeButtonEvent(self.ctrl, 1, kind == KEY_PRESS, 0):
            raise Unobserved("input_send")
        self.x11.XSync(self.ctrl, 0)
        if self.error:
            raise Unobserved("input_send")


def actuate(window, approve, checkpoint, sample=None, *, target=TARGET, verify_held=None,
            sample_after=None, free_play_continuation=False, preflight=None):
    """Single guarded full pair; optional visible captures around the edges."""
    if (not _target_allowed(target, free_play_continuation) or (verify_held is not None and target != ALBUM_EXIT)
            or (sample_after is not None and (target != ALBUM_EXIT or sample is None
                    or verify_held is None or (window.role,window.depth) != ("port",24)))
            or (preflight is not None and (target != ALBUM_EXIT or sample is None
                    or verify_held is None or (window.role,window.depth) != ("original",16)))):
        raise Unobserved("input_scope")
    frames = []
    with recorder(window, factory=lambda *a: Mouse(
            *a, target=target, free_play_continuation=free_play_continuation)) as mouse:
        record_scope(window)
        mouse.pump(time.monotonic_ns())

        def check_target():
            if preflight is not None:
                # Drain already-delivered unexpected button events without
                # waiting. The extra hover dwell does not widen input scope.
                mouse.pump(0)
            mouse.check_clear(focus=True)
            mouse.check_button(False)

        check_target()
        if preflight is not None:
            preflight(check_target)
        before = approve()
        # Frame-level checks precede this by at most one sample period.
        check_target()
        if preflight is not None:
            frame = getattr(before, "interval", None)
            if (not valid(frame, ALBUM_FRAME_MS)
                    or not 0 <= time.monotonic_ns()-frame.end <= ALBUM_FRAME_MS*NS_MS):
                raise Unobserved("exit_prehover_fresh_unverified")
        if target in (FREE_PLAY, FREE_PLAY_START):
            frame = getattr(before, "interval", None)
            if (not valid(frame, MAX_ONE_SAMPLE_MS)
                    or not 0 <= time.monotonic_ns() - frame.end <= MAX_ONE_SAMPLE_MS * NS_MS):
                raise Unobserved("input_scope")
        cleanup = True
        try:
            start = mouse.send(KEY_PRESS)
            mouse.check_button(True)
            deadline = start + 60 * NS_MS
            # One acquisition before release only when it still leaves a
            # bounded release window. The capture clock is checked later.
            if sample is not None and time.monotonic_ns() < start + 38 * NS_MS:
                frames.append(sample())
            if verify_held is not None:
                probe = start + 40 * NS_MS
                while time.monotonic_ns() < probe:
                    mouse.pump(probe)
                mouse.check_button(True)
                verify_held()
                mouse.check_button(True)
            checkpoint()
            while time.monotonic_ns() < deadline:
                mouse.pump(deadline)
            if verify_held is not None:
                # Re-authenticate the Album hold just before the *eligible*
                # release. A lost owner/focus still needs cleanup on this
                # private server, but that cleanup must not arm an X receipt.
                try:
                    record_scope(window)
                except (OSError, ValueError, subprocess.SubprocessError) as exc:
                    raise Unobserved("input_scope") from exc
                mouse.check_held_focus()
            mouse.send(KEY_RELEASE)
            cleanup = False
            mouse.check_button(False)
            mouse.check_clear(focus=True)
            if sample is None:
                record_scope(window)
            else:
                # Retain the immediate post-up image before slower external
                # ownership checks. The caller rechecks scope before credit.
                frames.append((sample if sample_after is None else sample_after)())
            mouse.pump(time.monotonic_ns())
        finally:
            if cleanup:
                mouse._send_unchecked(KEY_RELEASE)
        pair = mouse.pair.result()
        if pair is None or mouse.error:
            raise Unobserved("record_unverified")
    if mouse.error:
        raise Unobserved("record_unverified")
    if preflight is not None and not 0 <= pair[0].begin - before.interval.end <= ALBUM_FRAME_MS * NS_MS:
        raise Unobserved("exit_prehover_fresh_unverified")
    return before, pair, frames


# Only the separate PC444 diagnostic uses this schedule; ordinary actions
# retain the 60 ms schedule and 130 ms edge budget.
LONG_HOLD_MS = 220
LONG_HOLD_CAP_MS = 290
LONG_SAMPLE_PERIOD_MS = 24
LONG_LATE_MIN_GAP_MS = 12
LONG_TAIL_MS = 20
TIMING_STAGE = "story_clear_timing_unverified"
TIMING_REASONS = frozenset((
    "release_preparation_limit", "post_release_order", "sample_width",
    "sample_order", "sample_gap", "sample_future", "sample_deadline",
    "receipt_edge_relation", "receipt_bounds",
))


def valid_timing_reason(reason):
    return type(reason) is str and reason in TIMING_REASONS


class StoryClearTimingRefusal(Unobserved):
    def __init__(self, reason):
        if not valid_timing_reason(reason):
            raise ValueError("invalid timing reason")
        super().__init__(TIMING_STAGE)
        self.reason = reason


class _LongHoldPair(EdgePair):
    min_hold_ms = 200
    max_hold_ms = LONG_HOLD_CAP_MS


class _PortReleaseScope:
    """Read the same exact port-window predicates on the input connection."""

    def __init__(self, mouse):
        from opening_x11_diagnostic import Attributes, Display
        self.mouse = mouse
        self.view = Display(mouse.x11,mouse.ctrl)
        p, d = c.POINTER, c.c_void_p
        # Use the recorder's authenticated connection and active error latch.
        for name, result, args in (
            ("XInternAtom", XL, [d, c.c_char_p, I]),
            ("XGetWindowAttributes", I, [d, XL, p(Attributes)]),
            ("XTranslateCoordinates", I, [d, XL, XL, I, I, p(I), p(I), p(XL)]),
            ("XQueryTree", I, [d, XL, p(XL), p(XL), p(p(XL)), p(c.c_uint)]),
            ("XGetWindowProperty", I, [d, XL, XL, c.c_long, c.c_long, I, XL,
                                       p(XL), p(I), p(XL), p(XL), p(d)]),
        ):
            function = getattr(mouse.x11,name)
            function.restype, function.argtypes = result,args
        self.pid_atom = mouse.x11.XInternAtom(mouse.ctrl,b"_NET_WM_PID",1)
        if not self.pid_atom or not mouse.root or mouse.error:
            raise Unobserved("input_scope")

    def check(self):
        mouse = self.mouse
        window, api, display = mouse.window, mouse.x11, mouse.ctrl
        record_authority(window)
        xid = window.xid
        focus, revert = XL(), I()
        if (mouse.error or not api.XGetInputFocus(display,c.byref(focus),c.byref(revert))
                or focus.value != xid or xid == mouse.root):
            raise Unobserved("input_scope")
        attr = self.view.attrs(xid)
        if ((attr.root,attr.width,attr.height,attr.depth,attr.window_class,attr.map_state)
                != (mouse.root,640,480,24,1,2)):
            raise Unobserved("input_scope")
        # xdotool uses parent-relative x/y for a direct root child; with a
        # zero-width border its root translation is the same. Preserve its
        # exact coordinate semantics even for a bordered window.
        if attr.border_width and self.view.tree(xid)[1] == mouse.root:
            origin = attr.x, attr.y
        else:
            origin = self.view.origin(xid,mouse.root)
        if origin != (0,0) or mouse.error:
            raise Unobserved("input_scope")
        data = c.c_void_p()
        kind, fmt, count, left = XL(), I(), XL(), XL()
        try:
            result = api.XGetWindowProperty(display,xid,self.pid_atom,0,1,0,6,c.byref(kind),
                                            c.byref(fmt),c.byref(count),c.byref(left),c.byref(data))
            # Xlib represents format-32 data as longs, including on LP64.
            if (result or mouse.error or (kind.value,fmt.value,count.value,left.value) != (6,32,1,0)
                    or not data or c.cast(data,c.POINTER(XL))[0] != window.expected_pid):
                raise Unobserved("input_scope")
        finally:
            if data:
                api.XFree(data)


def actuate_story_clear_hold(window, approve, checkpoint, sample):
    """One verified long delivered Button1 pair; cleanup never earns evidence."""
    from opening_first_route import OwnedOpeningWindow
    frames = []
    clock = time.monotonic_ns
    with recorder(window, factory=Mouse) as mouse:
        mouse.pair = _LongHoldPair()
        record_scope(window)
        port_scope = None
        if type(window) is OwnedOpeningWindow and (window.role,window.depth) == ("port",24):
            try:
                port_scope = _PortReleaseScope(mouse)
            except (OSError, ValueError, AttributeError) as exc:
                raise Unobserved("input_scope") from exc
        mouse.pump(clock())
        mouse.check_clear(focus=True)
        mouse.check_button(False)
        before = approve()
        mouse.check_clear(focus=True)
        mouse.check_button(False)
        cleanup = True
        try:
            start = mouse.send(KEY_PRESS)
            release_at = start + LONG_HOLD_MS * NS_MS
            sample_until = release_at - LONG_TAIL_MS * NS_MS
            while clock() < sample_until and len(frames) < 10:
                checkpoint()
                mouse.pump(clock())
                due = clock() + LONG_SAMPLE_PERIOD_MS * NS_MS
                mouse.check_held_focus()
                frames.append(sample())
                # Start-to-start pacing alone can let a slow acquisition
                # consume the entire required edge-to-edge spacing. The
                # oracle still checks the actual measured brackets.
                due = max(due, clock() + (LONG_LATE_MIN_GAP_MS + 1) * NS_MS)
                mouse.check_held_focus()
                while clock() < min(due, sample_until):
                    mouse.pump(min(due, sample_until))
            while clock() < release_at:
                mouse.pump(release_at)
            checkpoint()
            try:
                if port_scope is None:
                    record_scope(window)
                else:
                    port_scope.check()
            except (OSError, ValueError, subprocess.SubprocessError) as exc:
                raise Unobserved("input_scope") from exc
            mouse.check_held_focus()
            if clock() > start + (LONG_HOLD_CAP_MS - 30) * NS_MS:
                raise StoryClearTimingRefusal("release_preparation_limit")
            mouse.send(KEY_RELEASE)
            cleanup = False
            mouse.check_button(False)
            mouse.check_clear(focus=True)
            after = sample()
            mouse.pump(clock())
        finally:
            if cleanup:
                mouse._send_unchecked(KEY_RELEASE)
        pair = mouse.pair.result()
        if pair is None or mouse.error:
            raise Unobserved("record_unverified")
    if mouse.error or mouse.pair.invalid:
        raise Unobserved("record_unverified")
    return before, pair, frames, after
