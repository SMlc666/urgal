"""Diagnostics for one already-bound virtual original. Never used for scoring."""
from ctypes import (
    CDLL, CFUNCTYPE, POINTER, Structure, byref, c_char_p, c_int, c_ulong,
    c_uint, c_void_p, cast,
)
from contextlib import contextmanager
from enum import Enum
from subprocess import SubprocessError

from sr_accept import _bind_image_api, _grab565


class Result(Enum):
    UNKNOWN = "unknown"
    ROOT_CHANGED = "root_changed"
    NOT_FLAT = "not_flat"
    COVER_POSSIBLE = "cover_possible"
    BOTH_FLAT_UNCOVERED = "both_flat_uncovered"
    ROOT_FLAT_APP_NONFLAT = "root_flat_app_nonflat"


class Unverified(ValueError):
    pass


class Attributes(Structure):
    # XWindowAttributes (Xlib.h), including trailing fields because Xlib writes
    # the whole struct. Only checked fixed-width fields are used here.
    _fields_ = [(key, c_int) for key in ("x", "y", "width", "height", "border_width", "depth")] + [
        ("visual", c_void_p), ("root", c_ulong), ("window_class", c_int),
        ("bit_gravity", c_int), ("win_gravity", c_int), ("backing_store", c_int),
        ("backing_planes", c_ulong), ("backing_pixel", c_ulong), ("save_under", c_int),
        ("colormap", c_ulong), ("map_installed", c_int), ("map_state", c_int),
        ("all_event_masks", c_ulong), ("your_event_mask", c_ulong),
        ("do_not_propagate_mask", c_ulong), ("override_redirect", c_int), ("screen", c_void_p),
    ]


ERROR_HANDLER = CFUNCTYPE(c_int, c_void_p, c_void_p)
SIZE = (640, 480)
BLACK = bytes(SIZE[0] * SIZE[1] * 3)
MAX_CHILDREN = 32


def _bind():
    api = CDLL("libX11.so.6")
    _bind_image_api(api)
    calls = {
        "XSetErrorHandler": (c_void_p, [c_void_p]),
        "XGrabServer": (c_int, [c_void_p]),
        "XUngrabServer": (c_int, [c_void_p]),
        "XSync": (c_int, [c_void_p, c_int]),
        "XGetWindowAttributes": (c_int, [c_void_p, c_ulong, POINTER(Attributes)]),
        "XQueryTree": (c_int, [c_void_p, c_ulong, POINTER(c_ulong), POINTER(c_ulong),
                               POINTER(POINTER(c_ulong)), POINTER(c_uint)]),
        "XFree": (c_int, [c_void_p]),
        "XTranslateCoordinates": (c_int, [c_void_p, c_ulong, c_ulong, c_int, c_int,
                                           POINTER(c_int), POINTER(c_int), POINTER(c_ulong)]),
    }
    for name, (restype, argtypes) in calls.items():
        function = getattr(api, name)
        function.restype, function.argtypes = restype, argtypes
    return api


class Display:
    def __init__(self, api, display):
        self.api, self.display = api, display

    def tree(self, xid):
        root, parent, count = c_ulong(), c_ulong(), c_uint()
        children = POINTER(c_ulong)()
        try:
            if (not self.api.XQueryTree(self.display, xid, byref(root), byref(parent),
                                        byref(children), byref(count)) or
                    not 0 <= count.value <= MAX_CHILDREN or (count.value and not children)):
                raise Unverified("tree")
            return root.value, parent.value, tuple(children[i] for i in range(count.value))
        finally:
            if children:
                self.api.XFree(children)

    def attrs(self, xid):
        attrs = Attributes()
        if not self.api.XGetWindowAttributes(self.display, xid, byref(attrs)):
            raise Unverified("attrs")
        return attrs

    def origin(self, xid, root):
        x, y, child = c_int(), c_int(), c_ulong()
        if not self.api.XTranslateCoordinates(self.display, xid, root, 0, 0,
                                              byref(x), byref(y), byref(child)):
            raise Unverified("origin")
        return x.value, y.value

    def grab(self, xid):
        return _grab565(self.api, self.display, xid, 0, 0, *SIZE).tobytes()


def checked_hierarchy(connection, root, desktop, app, *, depth=16):
    """Return possible occlusion, not proof that the rectangle painted black."""
    if depth not in (16,24):
        raise Unverified("client depth")
    chain = (root, desktop, app) if desktop is not None else (root, app)
    if not all(chain) or len(set(chain)) != len(chain):
        raise Unverified("binding")
    stack = ()
    parent = 0
    for i, xid in enumerate(chain):
        seen_root, seen_parent, children = connection.tree(xid)
        if seen_root != root or seen_parent != parent:
            raise Unverified("ancestry")
        if i + 1 < len(chain):
            child = chain[i + 1]
            if children.count(child) != 1:
                raise Unverified("ancestry")
            stack += children[children.index(child) + 1:]
        else:
            stack += children
        parent = xid
    for xid in chain:
        attrs = connection.attrs(xid)
        if ((attrs.root, attrs.width, attrs.height, attrs.map_state, attrs.window_class,
             attrs.depth, attrs.border_width) != (root, *SIZE, 2, 1, depth, 0)
                or connection.origin(xid, root) != (0, 0)):
            raise Unverified("client")
    # XQueryTree lists children bottom to top. An inferior of app can also
    # contribute visible pixels; we do not assume which client draws it.
    for xid in stack:
        attrs = connection.attrs(xid)
        if attrs.root != root or attrs.map_state not in (0, 1, 2) or attrs.window_class not in (1, 2):
            raise Unverified("candidate")
        if attrs.map_state == 2 and attrs.window_class == 1:
            x, y = connection.origin(xid, root)
            b = attrs.border_width
            w, h = attrs.width, attrs.height
            if b < 0 or w <= 0 or h <= 0:
                raise Unverified("candidate bounds")
            if x - b < SIZE[0] and x + w + b > 0 and y - b < SIZE[1] and y + h + b > 0:
                return True
    return False


def _sample(connection, root, desktop, app, expected_black):
    try:
        before = connection.grab(root)
        possible_cover = checked_hierarchy(connection, root, desktop, app)
        # Obscured XGetImage(app) may contain undefined pixels. Do not read or
        # classify it when the hierarchy can contribute a covering rectangle.
        child = None if possible_cover or before != BLACK else connection.grab(app)
        after = connection.grab(root)
        if before != after or (expected_black is not None and before != expected_black):
            return Result.ROOT_CHANGED
        if before != BLACK:
            return Result.NOT_FLAT
        if possible_cover:
            return Result.COVER_POSSIBLE
        return Result.ROOT_FLAT_APP_NONFLAT if child != BLACK else Result.BOTH_FLAT_UNCOVERED
    except (OSError, ValueError, SubprocessError):
        return Result.UNKNOWN


def probe(window, *, expected_black=None):
    """One diagnostic-only sample, for a separate, single-threaded worker.

    Callers bound the number of samples, and must never use a probe result
    to replace, discard or classify a scoring frame. XGrabServer can
    perturb presentation; do not call while timed evidence is recorded.
    """
    # Lazy import: the scoring/legacy observer never imports this module.
    from opening_first_route import OwnedOpeningWindow, VirtualOpeningWindow
    if (not isinstance(window, OwnedOpeningWindow)
            or (window.role, window.depth) != ("original", 16)):
        return Result.UNKNOWN
    if expected_black is not None and expected_black != BLACK:
        return Result.UNKNOWN
    try:
        if isinstance(window, VirtualOpeningWindow):
            window.verify_input_boundary()
            bound_root, desktop = window.desktop_binding
        else:
            window.check()
            bound_root = desktop = None
        api = _bind()
        display = api.XOpenDisplay(window.display.encode("ascii"))
        if not display:
            return Result.UNKNOWN
        bad = False

        @ERROR_HANDLER
        def on_error(_display, _event):
            nonlocal bad
            bad = True
            return 0

        saved = api.XSetErrorHandler(cast(on_error, c_void_p))
        try:
            root = api.XDefaultRootWindow(display)
            if bound_root is not None and bound_root != root:
                return Result.UNKNOWN
            api.XGrabServer(display)
            try:
                observed = _sample(Display(api, display), root, desktop, window.xid, expected_black)
                api.XSync(display, False)
            finally:
                api.XUngrabServer(display)
                api.XSync(display, False)
        finally:
            try:
                api.XCloseDisplay(display)
            finally:
                api.XSetErrorHandler(saved)
        return Result.UNKNOWN if bad else observed
    except (OSError, ValueError, SubprocessError):
        return Result.UNKNOWN


def _trace_bracket(connection, root, desktop, app, tick):
    """A colored control, like black, needs identical unobscured root/app bytes."""
    if checked_hierarchy(connection, root, desktop, app):
        return None
    first = tick()
    root_before = connection.grab(root)
    child = connection.grab(app)
    root_after = connection.grab(root)
    last = tick()
    if root_before != child or root_before != root_after:
        return None
    return first, last, root_before


@contextmanager
def trace_sampler(window):
    """A single diagnostic X connection; one short server lock per bracket."""
    from opening_first_route import VirtualOpeningWindow

    if (not isinstance(window, VirtualOpeningWindow)
            or (window.role, window.depth) != ("original", 16)):
        raise Unverified("trace window")
    window.verify_input_boundary()
    root, desktop = window.desktop_binding
    api = _bind()
    api.XGetInputFocus.argtypes = [c_void_p, POINTER(c_ulong), POINTER(c_int)]
    api.XGetInputFocus.restype = c_int
    display = api.XOpenDisplay(window.display.encode("ascii"))
    if not display:
        raise Unverified("trace display")
    bad = False

    @ERROR_HANDLER
    def on_error(_display, _event):
        nonlocal bad
        bad = True
        return 0

    saved = api.XSetErrorHandler(cast(on_error, c_void_p))
    try:
        if api.XDefaultRootWindow(display) != root:
            raise Unverified("trace root")
        connection = Display(api, display)

        def sample(tick):
            nonlocal bad
            bad = False
            observed = None
            api.XGrabServer(display)
            try:
                focus, revert = c_ulong(), c_int()
                if (api.XGetInputFocus(display, byref(focus), byref(revert))
                        and focus.value == window.xid):
                    observed = _trace_bracket(connection, root, desktop, window.xid, tick)
                api.XSync(display, False)
            except (OSError, ValueError, SubprocessError):
                observed = None
            finally:
                api.XUngrabServer(display)
                api.XSync(display, False)
            return None if bad else observed

        yield sample
        window.verify_input_boundary()
    finally:
        try:
            api.XCloseDisplay(display)
        finally:
            api.XSetErrorHandler(saved)
