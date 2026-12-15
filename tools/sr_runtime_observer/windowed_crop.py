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
MAX_DIAGNOSTIC_DIMENSION = 2048
MAX_MISMATCH_POLLS = 8
STARTUP_REASONS = frozenset({
    "desktop_config_failed", "process_exited", "visible_candidate_missing",
    "geometry_trace_missing", "geometry_trace_invalid", "crop_geometry_mismatch",
    "receiver_ambiguous", "receiver_owner_unverified", "receiver_focus_unverified",
    "startup_io",
})


CROP_UNRETAINED_REASONS = frozenset({
    "mismatch_not_bracketed", "trace_unavailable", "trace_changed", "trace_ambiguous",
    "candidate_lost", "owner_unverified", "live_size_unverified", "live_size_changed", "shape_out_of_bounds",
    "probe_io",
})


class Invalid(ValueError):
    pass


class WideStartupError(Invalid):
    """Only fixed, publishable reason codes cross the worker boundary."""

    def __init__(self, reason, *, crop_shape=None, crop_unretained=None):
        if reason not in STARTUP_REASONS:
            raise ValueError("invalid startup observation")
        if reason == "crop_geometry_mismatch":
            if crop_shape is None:
                crop_unretained = crop_unretained or "mismatch_not_bracketed"
                if crop_unretained not in CROP_UNRETAINED_REASONS:
                    raise ValueError("invalid crop reason")
            elif crop_unretained is not None or not valid_crop_shape(crop_shape):
                raise ValueError("invalid startup shape")
        elif crop_shape is not None or crop_unretained is not None:
            raise ValueError("unexpected startup crop observation")
        super().__init__(reason)
        self.reason = reason
        self.crop_shape = crop_shape
        self.crop_unretained = crop_unretained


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
            old_win, old_client, win, client = (
                Box(*map(int, m.groups()[i:i+4])) for i in (1, 5, 9, 13))
            xid = matches[0]
            self.pending[xid] = (old_win, old_client, win, client)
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
        _, _, win, client = captured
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


    def crop_mismatch_snapshot(self, ids):
        """Private exact trace snapshot for one candidate; never serialized."""
        with self._lock:
            trace = self._trace
            layouts = [(xid, layout) for xid in ids if (layout := trace.summarize(xid, ())) is not None]
            if len(layouts) > 1:
                return None, "trace_ambiguous"
            if not layouts:
                return None, "trace_unavailable"
            xid, active = layouts[0]
            if check_crop(active.outer, active.client):
                return None, "trace_changed"
            return (xid, trace.layouts[xid], trace.pending.get(xid)), None


def _visible_xids(obs, process):
    result = obs.command(["xdotool", "search", "--onlyvisible", "--pid", str(process.pid)])
    # xdotool reports no search match as exit 1 with empty stdout/stderr.
    if result.returncode and (result.returncode != 1 or result.stdout or result.stderr):
        raise WideStartupError("startup_io")
    ids = {int(x) for x in result.stdout.split() if re.fullmatch(r"[1-9][0-9]{0,9}", x)}
    if len(ids) > MAX_BINDINGS:
        raise WideStartupError("receiver_ambiguous")
    return ids


def _live_outer_size(obs, xid):
    result = obs.command(["xdotool", "getwindowgeometry", "--shell", str(xid)])
    if result.returncode or result.stderr or len(result.stdout) > 1024:
        return None
    window = re.findall(r"^WINDOW=([1-9][0-9]{0,9})$", result.stdout, re.M)
    width = re.findall(r"^WIDTH=([1-9][0-9]{0,3})$", result.stdout, re.M)
    height = re.findall(r"^HEIGHT=([1-9][0-9]{0,3})$", result.stdout, re.M)
    if window != [str(xid)] or len(width) != 1 or len(height) != 1:
        return None
    size = [int(width[0]), int(height[0])]
    return size if valid_dimensions(size) else None


def bounded_shape(outer, client):
    return {
        "outer": list(outer.size), "client": list(client.size),
        "outer_on_desktop": SCREEN.encloses(outer),
        "client_inside_outer": outer.encloses(client),
    }


def valid_dimensions(v, *, allow_empty=False):
    return (type(v) is list and len(v) == 2
            and all(type(n) is int and (0 if allow_empty else 1) <= n <= MAX_DIAGNOSTIC_DIMENSION
                    for n in v))


def valid_crop_shape(shape):
    if type(shape) is not dict or set(shape) != {"live_outer", "created", "resize_before", "resize_after"}:
        return False
    if not valid_dimensions(shape["live_outer"]):
        return False
    before, after = shape["resize_before"], shape["resize_after"]
    if (before is None) != (after is None):
        return False

    def rectangle_set(item):
        return (type(item) is dict and set(item) == {
                    "outer", "client", "outer_on_desktop", "client_inside_outer"}
                and valid_dimensions(item["outer"], allow_empty=True)
                and valid_dimensions(item["client"], allow_empty=True)
                and type(item["outer_on_desktop"]) is bool
                and type(item["client_inside_outer"]) is bool
                and (not item["outer_on_desktop"] or all(0 < a <= b for a, b in zip(item["outer"], DISPLAY)))
                and (not item["client_inside_outer"] or
                     all(0 < a <= b for a, b in zip(item["client"], item["outer"]))))

    if not rectangle_set(shape["created"]) or (
            after is not None and not all(rectangle_set(a) for a in (before, after))):
        return False
    active = after if after is not None else shape["created"]
    return not (tuple(active["client"]) == CLIENT and active["outer_on_desktop"]
                and active["client_inside_outer"])


class RejectedCropHistory:
    """Latch the first bounded receipt across consecutive normal discovery polls.

    This is evidence about an earlier rejected window, not an identification
    of the game form. No adjustments, focus, image reads or extra searches.
    """

    def __init__(self):
        self.shape = self.previous = None
        self.unretained = "mismatch_not_bracketed"
        self.remaining = MAX_MISMATCH_POLLS

    def _reject(self, reason):
        self.previous = None
        self.unretained = reason

    def observe(self, obs, process, geometry, ids, reason):
        if self.shape is not None:
            return
        if reason != "crop_geometry_mismatch":
            if self.previous is not None:
                self._reject("candidate_lost")
            return
        if not self.remaining:
            return
        evidence, failure = geometry.crop_mismatch_snapshot(ids)
        if evidence is None:
            self._reject(failure)
            return
        self.remaining -= 1
        xid, created, resize = evidence

        def owns():
            try:
                return obs.receiver(process, str(xid), require_focus=False) == process.pid
            except RuntimeError:
                return False

        visible = frozenset(ids)
        followup = self.previous is not None and self.previous[:2] == (visible, evidence)
        try:
            # For a matching continuation, reauthenticate *after* the
            # second size read. Thus the retained pair is bracketed by
            # exact ownership at both ends, not only before both reads.
            if not followup and not owns():
                self._reject("owner_unverified")
                return
            live = _live_outer_size(obs, xid)
            if followup and not owns():
                self._reject("owner_unverified")
                return
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
            # A hung optional X command must not repeatedly consume the
            # exact receiver's discovery window.
            self.remaining = 0
            self._reject("probe_io")
            return
        if live is None:
            self._reject("live_size_unverified")
            return
        if geometry.crop_mismatch_snapshot(ids)[0] != evidence:
            self._reject("trace_changed")
            return
        data = {
            "live_outer": live, "created": bounded_shape(created.outer, created.client),
            "resize_before": bounded_shape(*resize[:2]) if resize else None,
            "resize_after": bounded_shape(*resize[2:]) if resize else None,
        }
        if not valid_crop_shape(data):
            self._reject("shape_out_of_bounds")
            return
        sample = visible, evidence, tuple(live)
        if self.previous == sample:
            self.shape = data
            self.previous = None
        else:
            previous = self.previous
            self.previous = sample
            if previous is None:
                self.unretained = "mismatch_not_bracketed"
            elif previous[0] != sample[0]:
                self.unretained = "candidate_lost"
            elif previous[1] != sample[1]:
                self.unretained = "trace_changed"
            else:
                self.unretained = "live_size_changed"


STARTUP_OBSERVATIONS = ("visible_candidate_missing", "geometry_trace_missing",
                        "geometry_trace_invalid", "crop_geometry_mismatch")


def discover(obs, process, geometry):
    """Bind a sole viewable trace-qualified X container to the Wine leader."""
    deadline = time.monotonic() + 22
    furthest = 0
    rejected_crop = RejectedCropHistory()
    while time.monotonic() < deadline:
        obs.STOP.checkpoint()
        if not obs.leader_running(process):
            raise WideStartupError("process_exited")
        ids = _visible_xids(obs, process)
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
        rejected_crop.observe(obs, process, geometry, ids, reason)
        time.sleep(.10)
    # A disappearing or resized window must not erase the strongest rejected
    # evidence observed during that launch. The code is not a root-cause claim.
    if not obs.leader_running(process):
        raise WideStartupError("process_exited")
    reason = STARTUP_OBSERVATIONS[furthest]
    if reason == "crop_geometry_mismatch":
        raise WideStartupError(reason, crop_shape=rejected_crop.shape,
                               crop_unretained=None if rejected_crop.shape is not None else rejected_crop.unretained)
    raise WideStartupError(reason)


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
