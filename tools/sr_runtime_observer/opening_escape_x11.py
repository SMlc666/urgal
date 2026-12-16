"""Single-use diagnostic input on an already approved private Xvfb."""
from contextlib import contextmanager
import ctypes as c
import os
from pathlib import Path
import re
import select
import stat
import time

from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved, geometry, measure, valid
from xrecord_escape import EdgePair, KEY_PRESS, KEY_RELEASE, checked_decode


XL = c.c_ulong
D = c.c_void_p
I = c.c_int
P = c.POINTER


class Range8(c.Structure):
    _fields_ = [("first", c.c_ubyte), ("last", c.c_ubyte)]


class Range16(c.Structure):
    _fields_ = [("first", c.c_ushort), ("last", c.c_ushort)]


class ExtRange(c.Structure):
    _fields_ = [("major", Range8), ("minor", Range16)]


class Range(c.Structure):
    _fields_ = [("requests", Range8), ("replies", Range8),
                ("ext_requests", ExtRange), ("ext_replies", ExtRange),
                ("delivered", Range8), ("device", Range8), ("errors", Range8),
                ("started", I), ("died", I)]


class Intercept(c.Structure):
    _fields_ = [("id_base", XL), ("server_time", XL), ("client_seq", XL), ("category", I),
                ("client_swapped", I), ("data", D), ("data_len", XL)]


CALLBACK = c.CFUNCTYPE(None, D, P(Intercept))
ERROR = c.CFUNCTYPE(I, D, D)
ESCAPE = 0xff1b
RECORD_START = 4
RECORD_END = 5


def bind():
    x11, xtst = c.CDLL("libX11.so.6"), c.CDLL("libXtst.so.6")
    for lib, calls in ((x11, {
        "XOpenDisplay": (D, [c.c_char_p]), "XCloseDisplay": (I, [D]),
        "XSync": (I, [D, I]), "XConnectionNumber": (I, [D]),
        "XSetErrorHandler": (D, [D]), "XFree": (I, [D]),
        "XDefaultRootWindow": (XL, [D]),
        "XGetInputFocus": (I, [D, P(XL), P(I)]),
        "XKeysymToKeycode": (c.c_ubyte, [D, XL]), "XQueryKeymap": (I, [D, D]),
        "XQueryPointer": (I, [D, XL, P(XL), P(XL), P(I), P(I), P(I), P(I), P(c.c_uint)]),
    }), (xtst, {
        "XRecordQueryVersion": (I, [D, P(I), P(I)]),
        "XRecordAllocRange": (P(Range), []),
        "XRecordIdBaseMask": (XL, [D]),
        "XRecordCreateContext": (XL, [D, I, P(XL), I, P(P(Range)), I]),
        "XRecordEnableContextAsync": (I, [D, XL, CALLBACK, D]),
        "XRecordProcessReplies": (None, [D]),
        "XRecordDisableContext": (I, [D, XL]),
        "XRecordFreeContext": (I, [D, XL]),
        "XRecordFreeData": (None, [P(Intercept)]),
        "XTestQueryExtension": (I, [D, P(I), P(I), P(I), P(I)]),
        "XTestFakeKeyEvent": (I, [D, c.c_uint, I, XL]),
    })):
        for name, (result, args) in calls.items():
            function = getattr(lib, name)
            function.restype, function.argtypes = result, args
    return x11, xtst


def record_authority(window):
    from opening_first_route import OwnedOpeningWindow
    if (not isinstance(window, OwnedOpeningWindow) or not window.exact_focus
            or not re.fullmatch(":[1-9][0-9]{0,4}", window.display)
            or type(window.xid) is not int or not 1 < window.xid <= 0x1fffffff
            or window.env.get("XAUTHORITY") != os.environ.get("XAUTHORITY")):
        raise Unobserved("input_scope")
    cookie = Path(window.env.get("XAUTHORITY", ""))
    node = cookie.stat(follow_symlinks=False)
    if (not cookie.is_absolute() or not stat.S_ISREG(node.st_mode)
            or node.st_uid != os.getuid() or node.st_mode & 0o077):
        raise Unobserved("input_scope")


def record_scope(window):
    from opening_first_route import VirtualOpeningWindow
    record_authority(window)
    if isinstance(window, VirtualOpeningWindow):
        window.verify_input_boundary()
    else:
        window.check()


class Recorder:
    delivered_types = (KEY_PRESS, KEY_RELEASE)

    def valid_code(self):
        return 8 <= self.code <= 255

    def decode(self, item):
        return checked_decode(category=item.category, client_base=item.id_base,
                              swapped=bool(item.client_swapped), words=item.data_len,
                              raw=c.string_at(item.data, 32), expected_base=self.owner,
                              expected_window=self.window.xid, expected_root=self.root,
                              expected_code=self.code)
    def __init__(self, x11, xtst, cdisplay, ddisplay, window):
        self.x11, self.xtst = x11, xtst
        self.ctrl, self.data, self.window = cdisplay, ddisplay, window
        self.pair = EdgePair()
        self.state = "off"
        self.error = False
        self.refusal = None
        self.context = 0
        self.root = self.x11.XDefaultRootWindow(self.ctrl)
        self.mask = self.xtst.XRecordIdBaseMask(self.ctrl)
        self.owner = window.xid & self.mask
        self.code = self.x11.XKeysymToKeycode(self.ctrl, ESCAPE)
        self._callback = CALLBACK(self.callback)

    def callback(self, _, pointer):
        try:
            if not pointer:
                self.refusal = "record_bad_packet"
                self.pair.invalid = True
                return
            item = pointer.contents
            if item.category == RECORD_START and self.state == "starting":
                self.state = "ready"
                return
            if item.category == RECORD_END and self.state == "closing":
                return
            if item.data_len != 8 or not item.data or item.client_swapped not in (0, 1):
                self.refusal = "record_bad_packet"
                self.pair.invalid = True
                return
            event, refusal = self.decode(item)
            self.pair.event(event, time.monotonic_ns())
            if self.pair.invalid and self.refusal is None:
                self.refusal = refusal or "record_sequence_unverified"
        except Exception:
            self.pair.invalid = True
            self.refusal = self.refusal or "record_bad_packet"
        finally:
            if pointer:
                self.xtst.XRecordFreeData(pointer)

    def start(self):
        if (not self.root or not self.owner or self.x11.XDefaultRootWindow(self.data) != self.root
                or not self.valid_code() or not self.xtst.XRecordQueryVersion(self.ctrl, c.byref(I()), c.byref(I()))
                or not self.xtst.XTestQueryExtension(self.ctrl, *(c.byref(I()) for _ in range(4)))):
            raise Unobserved("record_unavailable")
        allowed = self.xtst.XRecordAllocRange()
        if not allowed:
            raise Unobserved("record_unavailable")
        try:
            allowed.contents.delivered = Range8(*self.delivered_types)
            # Select only the verified window's client resource-ID base.
            self.context = self.xtst.XRecordCreateContext(self.ctrl, 0, c.byref(XL(self.owner)),
                                                           1, c.byref(allowed), 1)
            self.x11.XSync(self.ctrl, 0)
        finally:
            self.x11.XFree(allowed)
        if not self.context or self.error:
            raise Unobserved("record_unavailable")
        self.state = "starting"
        if (not self.xtst.XRecordEnableContextAsync(self.data, self.context, self._callback, None)
                or self.state != "ready" or self.error):
            raise Unobserved("record_unavailable")

    def close(self):
        self.state = "closing"
        if self.context:
            self.xtst.XRecordDisableContext(self.ctrl, self.context)
            self.xtst.XRecordFreeContext(self.ctrl, self.context)
            self.x11.XSync(self.ctrl, 0)
            self.context = 0

    def pump(self, deadline):
        if self.error or self.pair.invalid:
            raise Unobserved(self.refusal or "record_unverified")
        fd = self.x11.XConnectionNumber(self.data)
        if fd < 0:
            raise Unobserved("record_unverified")
        timeout = max(0, deadline - time.monotonic_ns()) / 1e9
        if select.select([fd], [], [], timeout)[0]:
            self.xtst.XRecordProcessReplies(self.data)
        if self.error or self.pair.invalid:
            raise Unobserved(self.refusal or "record_unverified")

    def check_clear(self, *, focus):
        keymap = (c.c_ubyte * 32)()
        if not self.x11.XQueryKeymap(self.ctrl, c.byref(keymap)) or any(keymap) or self.error:
            raise Unobserved("keymap_unverified")
        if focus:
            actual, revert = XL(), I()
            rx, child, mask = XL(), XL(), c.c_uint()
            if (not self.x11.XGetInputFocus(self.ctrl, c.byref(actual), c.byref(revert))
                    or actual.value != self.window.xid
                    or not self.x11.XQueryPointer(self.ctrl, self.root, c.byref(rx), c.byref(child),
                                                  *(c.byref(I()) for _ in range(4)), c.byref(mask))
                    or rx.value != self.root or mask.value or self.error):
                raise Unobserved("input_scope")

    def verify_down(self):
        keymap = (c.c_ubyte * 32)()
        if (not self.x11.XQueryKeymap(self.ctrl, c.byref(keymap)) or sum(x.bit_count() for x in keymap) != 1
                or not keymap[self.code // 8] & (1 << (self.code % 8)) or self.error):
            raise Unobserved("keymap_unverified")

    def send(self, kind):
        now = time.monotonic_ns()
        if not self.pair.arm(kind, now):
            raise Unobserved("record_unverified")
        self._send_unchecked(kind)
        while self.pair.expected is not None and time.monotonic_ns() < now + 45*NS_MS:
            self.pump(now + 45*NS_MS)
        if self.pair.expected is not None:
            raise Unobserved("record_down_not_delivered" if kind == KEY_PRESS else "record_up_not_delivered")
        return now

    def _send_unchecked(self, kind):
        if not self.xtst.XTestFakeKeyEvent(self.ctrl, self.code, kind == KEY_PRESS, 0):
            raise Unobserved("input_send")
        self.x11.XSync(self.ctrl, 0)
        if self.error:
            raise Unobserved("input_send")


@contextmanager
def recorder(window, *, factory=Recorder):
    record_scope(window)
    with record_connection(window.display, lambda *handles: factory(*handles, window)) as instance:
        yield instance


@contextmanager
def record_connection(display, factory):
    """Shared private-Xvfb transport; callers must verify scope and lifetime."""
    x11, xtst = bind()
    name = display.encode("ascii")
    with_handles = []
    instance = None
    previous = None
    installed = False
    try:
        for _ in range(2):
            handle = x11.XOpenDisplay(name)
            if not handle:
                raise Unobserved("record_unavailable")
            with_handles.append(handle)
        instance = factory(x11, xtst, *with_handles)

        @ERROR
        def handler(*_):
            instance.error = True
            return 0

        previous = x11.XSetErrorHandler(c.cast(handler, D))
        installed = True
        instance.start()
        yield instance
    finally:
        try:
            if instance is not None:
                instance.close()
        finally:
            for handle in reversed(with_handles):
                x11.XCloseDisplay(handle)
            if installed:
                x11.XSetErrorHandler(previous)


def observe(window, approve, checkpoint):
    """No external input and no evidence file; caller validates the settled wait."""
    def pixels():
        lo = time.monotonic_ns()
        image = window.grab().convert("L")
        return Acquired(Interval(lo, time.monotonic_ns()), image)
    acquisitions = []
    with recorder(window) as key:
        record_scope(window)
        key.pump(time.monotonic_ns())
        key.check_clear(focus=True)
        before = approve()  # Owned first-visual-wait and native VM bracket.
        if (not isinstance(before, Acquired) or not valid(before.interval, 55)
                or not geometry(before.image)
                or not 0 <= time.monotonic_ns() - before.interval.end <= 100*NS_MS):
            raise Unobserved("input_or_baseline")
        key.check_clear(focus=True)
        cleanup = True
        try:
            start = key.send(KEY_PRESS)
            key.verify_down()
            while time.monotonic_ns() - start < 1700*NS_MS:
                checkpoint()
                if cleanup and time.monotonic_ns() - start >= 60*NS_MS:
                    key.send(KEY_RELEASE)
                    cleanup = False
                    key.check_clear(focus=False)
                acquisitions.append(pixels())
                if len(acquisitions) >= 195:
                    raise Unobserved("capture_length")
                mark = time.monotonic_ns()
                key.pump(mark + 10*NS_MS)
            record_scope(window)
            key.pump(time.monotonic_ns())
        finally:
            if cleanup:
                # Release the one fixed key on the original private display
                # even after down failure, lost focus or ambiguous receipts.
                key._send_unchecked(KEY_RELEASE)
        pair = key.pair.result()
        if pair is None or key.error:
            raise Unobserved("record_unverified")
    if key.error:
        raise Unobserved("record_unverified")
    return measure(before, *pair, acquisitions)
