"""A larger Wine desktop is a diagnostic, never a scoring display."""
from contextlib import contextmanager
from ctypes import POINTER, byref, c_int, c_ulong, c_void_p, cast
from dataclasses import dataclass
import re
import subprocess
import time

from opening_x11_diagnostic import Display, ERROR_HANDLER, _bind
from sr_accept import _grab565
from wine_present_trace import HEADER, LiveTrace, Trace


DEBUG = "-all,+timestamp,+pid,+x11drv,+win"
DISPLAY = (800, 600)
CLIENT = (640, 480)
TITLE = b"UrgalOpeningWide - Wine desktop"
WINHEX = rb"(?:0x)?([0-9a-fA-F]{1,8})"
INT = rb"(-?[0-9]{1,5})"
BOX = rb"\(" + INT + b"," + INT + rb"\)-\(" + INT + b"," + INT + rb"\)"
CREATE = re.compile(rb"win " + WINHEX + rb"/" + WINHEX + rb" window " + BOX +
                    rb" whole " + BOX + rb" client " + BOX)
RESIZE = re.compile(rb"hwnd " + WINHEX + rb" old win " + BOX + rb" old client " + BOX +
                    rb" new win " + BOX + rb" new client " + BOX)
CHILD = re.compile(WINHEX + rb" xwin " + WINHEX + rb"/" + WINHEX)
MAX_BINDINGS = 32
STARTUP_REASONS = frozenset({
    "desktop_config_failed", "process_exited", "visible_candidate_missing",
    "geometry_trace_missing", "geometry_trace_invalid", "crop_geometry_mismatch",
    "receiver_ambiguous", "receiver_owner_unverified", "receiver_focus_unverified",
    "startup_io",
})


class Invalid(ValueError):
    pass


class WideStartupError(Invalid):
    """Only fixed, publishable reason codes cross the worker boundary."""

    def __init__(self, reason):
        if reason not in STARTUP_REASONS:
            raise ValueError("invalid startup reason")
        super().__init__(reason)
        self.reason = reason


@dataclass(frozen=True)
class Box:
    x: int
    y: int
    right: int
    bottom: int

    @property
    def size(self):
        return self.right - self.x, self.bottom - self.y

    def encloses(self, other):
        return (self.x <= other.x < other.right <= self.right
                and self.y <= other.y < other.bottom <= self.bottom)


SCREEN = Box(0, 0, *DISPLAY)


@dataclass(frozen=True)
class Layout:
    hwnd: int              # Private; never sent in a report.
    outer: Box
    client: Box
    outer_to_win: tuple
    child: int | None = None


class GeometryTrace(Trace):
    def __init__(self):
        super().__init__()
        self.layouts = {}
        self.rejected = set()
        self.owners = {}
        self.pending = {}

    def invalidate(self, _reason=None):
        # Public diagnostics report only that this geometry trace is invalid.
        self.incomplete = True
        self.tail = b""

    def _line(self, line):
        header = HEADER.fullmatch(line.rstrip(b"\r"))
        if not header:
            return
        _, _, raw_pid, kind, channel, function, body = header.groups()
        if kind != b"trace":
            return
        pid = int(raw_pid, 16)
        if channel == b"x11drv" and function == b"X11DRV_create_win_data" and (m := CREATE.fullmatch(body)):
            hwnd, xid = (int(part, 16) for part in m.groups()[:2])
            win, outer, client = (Box(*map(int, m.groups()[i:i+4])) for i in (2, 6, 10))
            if not xid or not hwnd:
                return
            reused = {other for other, owner in self.owners.items() if owner == (pid, hwnd)}
            if xid in self.layouts or reused:
                # No handle rebinding within a diagnostic launch.
                self.rejected.update(reused | {xid})
            if len(self.layouts) >= MAX_BINDINGS and xid not in self.layouts:
                self.invalidate()
                return
            delta = tuple(a - b for a, b in zip(
                (outer.x, outer.y, outer.right, outer.bottom), (win.x, win.y, win.right, win.bottom)))
            self.layouts[xid] = Layout(hwnd, outer, client, delta)
            self.owners[xid] = (pid, hwnd)
        elif channel == b"win" and function == b"calc_ncsize" and (m := RESIZE.fullmatch(body)):
            hwnd = int(m[1], 16)
            matches = [xid for xid, owner in self.owners.items() if owner == (pid, hwnd)]
            if len(matches) != 1:
                return
            win, client = (Box(*map(int, m.groups()[i:i+4])) for i in (9, 13))
            xid = matches[0]
            self.pending[xid] = (win, client)
        elif channel == b"x11drv" and function == b"create_client_window" and (m := CHILD.fullmatch(body)):
            hwnd, xid, child = (int(part, 16) for part in m.groups())
            prior = self.layouts.get(xid)
            if prior is not None and self.owners[xid] == (pid, hwnd):
                if prior.child is not None and prior.child != child:
                    self.rejected.add(xid)
                self.layouts[xid] = Layout(hwnd, prior.outer, prior.client, prior.outer_to_win, child or None)

    def summarize(self, xid, _samples):
        if self.incomplete or xid in self.rejected:
            return None
        prior = self.layouts.get(xid)
        if prior is None:
            return None
        captured = self.pending.get(xid)
        if captured is None:
            return prior
        win, client = captured
        # X11 whole/visible bounds can differ from Win32 window bounds.
        # Only use the latest NCCALCSIZE on the no-inset path; Xlib must
        # confirm exactly these absolute outer bounds at the actual read.
        if any(prior.outer_to_win):
            return None
        return Layout(prior.hwnd, win, client, prior.outer_to_win, prior.child)


class LiveGeometry(LiveTrace):
    def __init__(self):
        super().__init__()
        self._trace = GeometryTrace()

    def layout(self, xid):
        return self.summarize(xid, ())


    def startup_snapshot(self, ids):
        """Classify a single locked observation without exposing raw trace data."""
        with self._lock:
            trace = self._trace
            if trace.incomplete:
                return (), "geometry_trace_invalid"
            eligible = []
            has_invalid = has_mismatch = False
            for xid in ids:
                layout = trace.summarize(xid, ())
                if layout is None:
                    has_invalid |= xid in trace.layouts or xid in trace.rejected
                elif check_crop(layout.outer, layout.client):
                    eligible.append(xid)
                else:
                    has_mismatch = True
            if has_mismatch:
                reason = "crop_geometry_mismatch"
            elif has_invalid:
                reason = "geometry_trace_invalid"
            else:
                reason = "geometry_trace_missing" if ids else "visible_candidate_missing"
            return tuple(eligible), reason


STARTUP_OBSERVATIONS = ("visible_candidate_missing", "geometry_trace_missing",
                        "geometry_trace_invalid", "crop_geometry_mismatch")


def discover(obs, process, geometry):
    """Bind a sole viewable trace-qualified X container to the Wine leader."""
    deadline = time.monotonic() + 22
    furthest = 0
    while time.monotonic() < deadline:
        obs.STOP.checkpoint()
        if not obs.leader_running(process):
            raise WideStartupError("process_exited")
        result = obs.command(["xdotool", "search", "--onlyvisible", "--pid", str(process.pid)])
        # xdotool reports no search match as exit 1 with empty stdout/stderr.
        if result.returncode and (result.returncode != 1 or result.stdout or result.stderr):
            raise WideStartupError("startup_io")
        ids = {int(x) for x in result.stdout.split() if re.fullmatch(r"[1-9][0-9]{0,9}", x)}
        if len(ids) > MAX_BINDINGS:
            raise WideStartupError("receiver_ambiguous")
        eligible, reason = geometry.startup_snapshot(ids)
        furthest = max(furthest, STARTUP_OBSERVATIONS.index(reason))
        if len(eligible) > 1:
            raise WideStartupError("receiver_ambiguous")
        if len(eligible) == 1:
            xid = str(eligible[0])
            try:
                if obs.receiver(process, xid, require_focus=False) != process.pid:
                    raise WideStartupError("receiver_owner_unverified")
            except RuntimeError:
                raise WideStartupError("receiver_owner_unverified") from None
            try:
                obs.command(["xdotool", "windowfocus", "--sync", xid]).check_returncode()
            except subprocess.CalledProcessError:
                raise WideStartupError("receiver_focus_unverified") from None
            try:
                pid = obs.receiver(process, xid)
            except RuntimeError:
                # The real receiver repeats the owner check before reading
                # exact focus, so do not attribute failures to focus alone.
                try:
                    owner = obs.receiver(process, xid, require_focus=False)
                except RuntimeError:
                    owner = None
                reason = ("receiver_focus_unverified" if owner == process.pid
                          else "receiver_owner_unverified")
                raise WideStartupError(reason) from None
            if pid != process.pid:
                raise WideStartupError("receiver_owner_unverified")
            return xid
        time.sleep(.10)
    # A disappearing or resized window must not erase the strongest rejected
    # evidence observed during that launch. The code is not a root-cause claim.
    if not obs.leader_running(process):
        raise WideStartupError("process_exited")
    raise WideStartupError(STARTUP_OBSERVATIONS[furthest])


def check_crop(outer, client):
    return SCREEN.encloses(outer) and outer.encloses(client) and client.size == CLIENT


def _intersects(a, b):
    return a.x < b.right and b.x < a.right and a.y < b.bottom and b.y < a.bottom


def verify_layout(conn, root, desktop, outer, layout):
    """Return exact drawable and relative crop. Reject any plausible cover."""
    chain = (root, desktop, outer) + ((layout.child,) if layout.child else ())
    if not all(chain) or len(set(chain)) != len(chain) or not check_crop(layout.outer, layout.client):
        raise Invalid("lineage")
    expected = (SCREEN, SCREEN, layout.outer) + ((layout.client,) if layout.child else ())
    upper, prev = (), 0
    for i, (xid, bounds) in enumerate(zip(chain, expected)):
        seen_root, parent, kids = conn.tree(xid)
        a = conn.attrs(xid)
        if ((seen_root, parent, a.root, a.map_state, a.window_class, a.depth, a.border_width,
             a.width, a.height, conn.origin(xid, root)) !=
                (root, prev, root, 2, 1, 16, 0, *bounds.size, (bounds.x, bounds.y))):
            raise Invalid("geometry")
        if i + 1 < len(chain):
            child = chain[i + 1]
            if kids.count(child) != 1:
                raise Invalid("lineage")
            upper += kids[kids.index(child)+1:]
        else:
            upper += kids
        prev = xid
    for xid in upper:
        a = conn.attrs(xid)
        if (a.root != root or a.map_state not in (0, 1, 2) or a.window_class not in (1, 2)
                or a.border_width < 0 or min(a.width, a.height) <= 0):
            raise Invalid("stack")
        if a.map_state == 2 and a.window_class == 1:
            x, y = conn.origin(xid, root)
            b = a.border_width
            if _intersects(Box(x-b, y-b, x+a.width+b, y+a.height+b), layout.client):
                raise Invalid("cover")
    if layout.child:
        return layout.child, 0, 0
    return outer, layout.client.x-layout.outer.x, layout.client.y-layout.outer.y


class View:
    role, depth = "original", 16

    def __init__(self, reader, geometry, pid, xid, root, desktop, layout, command, check_owner):
        self.reader, self.geometry = reader, geometry
        self.expected_pid, self.xid = pid, xid
        self.root, self.desktop, self.layout = root, desktop, layout
        self._command, self._check_owner = command, check_owner
        self._release_pending = False

    def check(self):
        if self._check_owner() != self.expected_pid or self.geometry.layout(self.xid) != self.layout:
            raise Invalid("sealed receiver")
        return False

    def grab(self):
        if self.geometry.layout(self.xid) != self.layout:
            raise Invalid("sealed geometry")
        return self.reader(self.root, self.desktop, self.xid, self.layout, None)

    def command(self, *args):
        if args[0] == "mousemove" and args[1:] in (("639", "479"), ("80", "48")):
            self.check()
            x, y = tuple(map(int, args[1:]))
            where = self.reader(self.root, self.desktop, self.xid, self.layout, (x, y))
            return self._command("mousemove", *map(str, where))
        if args == ("mousedown", "1") and not self._release_pending:
            self.check()
            self.reader(self.root, self.desktop, self.xid, self.layout, (80, 48))
            # A failed command may still have reached the owned X server.
            self._release_pending = True
            return self._command(*args)
        if args == ("mouseup", "1"):
            if self._release_pending:
                self._release_pending = False
                return self._command(*args)
            return ""
        raise Invalid("out-of-scope input")


def atomic_reader(api, display, error):
    """Validate source and sample the same 640×480 crop in a single bracket."""
    api.XGetInputFocus.argtypes = [c_void_p, POINTER(c_ulong), POINTER(c_int)]
    api.XGetInputFocus.restype = c_int
    conn = Display(api, display)

    def read(root, desktop, outer, layout, local):
        error.clear()
        api.XGrabServer(display)
        try:
            focus, revert = c_ulong(), c_int()
            if not api.XGetInputFocus(display, byref(focus), byref(revert)) or focus.value != outer:
                raise Invalid("exact focus")
            target, dx, dy = verify_layout(conn, root, desktop, outer, layout)
            if local is None:
                crop = layout.client
                before = _grab565(api, display, root, crop.x, crop.y, *CLIENT)
                client = _grab565(api, display, target, dx, dy, *CLIENT)
                after = _grab565(api, display, root, crop.x, crop.y, *CLIENT)
                if before.tobytes() != client.tobytes() or before.tobytes() != after.tobytes():
                    raise Invalid("drawable disagreement")
                value = before
            else:
                x, y = local
                if not 0 <= x < CLIENT[0] or not 0 <= y < CLIENT[1]:
                    raise Invalid("point")
                value = layout.client.x + x, layout.client.y + y
            api.XSync(display, False)
        finally:
            api.XUngrabServer(display)
            api.XSync(display, False)
        if error:
            raise Invalid("X error")
        return value
    return read


@contextmanager
def owned_view(obs, process, xid, geometry, env):
    from native_input_trace import owned_root_xid
    import wine_virtual_desktop as vd

    display_name = env.get("DISPLAY", "")
    if not re.fullmatch(r":[1-9][0-9]{0,4}", display_name):
        raise Invalid("private display")
    copy_env = dict(env, LC_ALL="C")

    def command(*args):
        return subprocess.check_output(["xdotool", *args], env=copy_env, timeout=2,
                                       stdin=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    if command("getdisplaygeometry").strip() != b"800 600":
        raise Invalid("root size")
    root = owned_root_xid(copy_env)
    xid = int(xid)
    seen_root, desktop = vd._relation(xid, copy_env)
    if (seen_root != root or desktop in (0, xid, root) or
            vd._relation(desktop, copy_env) != (root, root)
            or command("getwindowname", str(desktop)).rstrip(b"\n") != TITLE):
        raise Invalid("desktop")
    layout = geometry.layout(xid)
    if layout is None or not check_crop(layout.outer, layout.client):
        raise Invalid("client")
    api = _bind()
    display = api.XOpenDisplay(display_name.encode("ascii"))
    if not display:
        raise Invalid("X display")
    err = []

    @ERROR_HANDLER
    def on_error(_d, _event):
        if not err:
            err.append(True)
        return 0

    handler = api.XSetErrorHandler(cast(on_error, c_void_p))
    try:
        if api.XDefaultRootWindow(display) != root:
            raise Invalid("X root")
        view = View(atomic_reader(api, display, err), geometry, process.pid, xid, root,
                    desktop, layout, command, lambda: obs.receiver(process, str(xid)))
        view.check()
        view.reader(view.root, view.desktop, view.xid, view.layout, (0, 0))
        yield view
        view.check()
    finally:
        try:
            api.XCloseDisplay(display)
        finally:
            api.XSetErrorHandler(handler)
