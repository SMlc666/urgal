"""Bounded exact-output parser for a diagnostic-only, owned Wine 9 Start."""

from contextlib import contextmanager
import os
import re
import select
import subprocess
import threading


MAX_BYTES = 16 * 1024 * 1024
MAX_LINE = 8192
MAX_MAPS = 64
UNAVAILABLE = "native_start_wine_trace_unavailable"
MISSING = "native_start_wine_ingress_unverified"  # Historical reports.
HANDLER_UNOBSERVED = "native_start_wine_button_handler_unobserved"
FOREIGN_CARRIER = "native_start_wine_button_carrier_unbound"
OWNED_UNPAIRED = "native_start_wine_owned_button_unpaired"  # Historical reports.
OWNED_DOWN_ONLY = "native_start_wine_owned_down_only"
OWNED_UP_ONLY = "native_start_wine_owned_up_only"
OWNED_DOWN_UNBOUND_UP = "native_start_wine_owned_down_unbound_up"
OWNED_UP_UNBOUND_DOWN = "native_start_wine_owned_up_unbound_down"
OWNED_ORDER = "native_start_wine_owned_button_order_unverified"
ROOT_UNVERIFIED = "native_start_wine_root_unverified"
ROOT_POINT_MISMATCH = "native_start_wine_root_point_mismatch"
INGRESS_ONLY = "native_start_wine_ingress_only"
DISPATCHED = "native_start_wine_dispatch_observed"
TERMINALS = {UNAVAILABLE, MISSING, HANDLER_UNOBSERVED, FOREIGN_CARRIER,
             OWNED_UNPAIRED, OWNED_DOWN_ONLY, OWNED_UP_ONLY, OWNED_DOWN_UNBOUND_UP,
             OWNED_UP_UNBOUND_DOWN, OWNED_ORDER, ROOT_UNVERIFIED, ROOT_POINT_MISMATCH,
             INGRESS_ONLY, DISPATCHED}

# Wine 9.0 winex11.drv/window.c map_window owns the whole X window.
# winex11.drv/mouse.c reports a zero-based button on the cursor channel.
# win32u/spy.c emits "dispatched" on message before invoking the WndProc.
# The msg channel, queue peeks and "sent" are not dispatch evidence.
TID = rb"((?:[0-9a-fA-F]{4,8}:){1,2})"
HEX = rb"(?:0x)?([0-9a-fA-F]{1,8})"
MAP = re.compile(TID + rb"trace:x11drv:map_window win " + HEX + rb"/" + HEX)
CLIENT = re.compile(TID + rb"trace:x11drv:create_client_window " +
                    HEX + rb" xwin " + HEX + rb"/" + HEX)
BUTTON = re.compile(
    TID + rb"trace:cursor:X11DRV_Button(Press|Release) hwnd " + HEX + rb"/" + HEX
    + rb" button 0 pos (-?[0-9]{1,5}),(-?[0-9]{1,5})"
)
# The core button line reports event-local x/y. The synchronous helper that
# follows it reports original root coordinates before any desktop translation.
ROOT_COORDS = re.compile(
    TID + rb"trace:cursor:map_event_coords hwnd " + HEX + rb", window " + HEX
    + rb", event_root " + HEX + rb", x_root (-?[0-9]{1,5}), y_root (-?[0-9]{1,5})"
    + rb", input (?:0x)?[0-9a-fA-F]{1,16}"
)
CURSOR_EVENT = re.compile(TID + rb"trace:cursor:X11DRV_")
ROOT_ID = re.compile(rb"(?m)^xwininfo: Window id: (0x[0-9a-fA-F]{1,8})(?:[ \t]|$)")
DISPATCH = re.compile(
    TID + rb"trace:message:spy_enter_message +\(" + HEX
    + rb"\) .{0,256} \[(0201|0202)\] WM_LBUTTON(DOWN|UP)"
    + rb" dispatched  wp=[0-9a-fA-F]{8,16} lp=([0-9a-fA-F]{8,16})"
)


def owned_root_xid(env):
    """Require a single X root on the caller's already-owned display."""
    info = subprocess.check_output(["xwininfo", "-root"], env=env,
                                   stderr=subprocess.DEVNULL, timeout=2)
    matches = ROOT_ID.findall(info) if len(info) <= MAX_LINE else []
    if len(matches) != 1 or not int(matches[0], 16):
        raise ValueError("unverified native X root")
    return int(matches[0], 16)


class InputWitness:
    """Reduce one bounded child stream to fixed statuses; never retain log rows."""

    def __init__(self):
        self._maps = {}
        self._clients = {}
        self._tail = b""
        self._seen = 0
        self._invalid = False
        self._owner = None
        self._released = False
        self._carrier = self._ingress = self._dispatch = 0
        self._owned_edges = self._unbound_edges = 0
        self._duplicate_owned_edge = False
        self.root_focus_fallback = False
        self._pending_edge = None
        self._root_point_mismatch = False

    def invalidate(self):
        self._invalid = True
        self._tail = b""

    def arm(self, xid, point, *, root_xid=None, root_focus=False):
        # Call just before the sole guarded button down, after verified hover.
        self.root_focus_fallback |= root_focus is True
        if (self._owner is not None or not self._maps.get(xid) or
                (root_xid is not None and not 0 < root_xid <= 0xFFFFFFFF)):
            self.invalidate()
            return
        self._owner = self._maps[xid], xid, point, root_xid

    def releasing(self):
        # The release marker is set before the actual guarded button up.
        if self._owner is None or self._released:
            self.invalidate()
        self._released = True

    def feed(self, chunk):
        if self._invalid:
            return                   # Transport still drains/discards.
        self._seen += len(chunk)
        if self._seen > MAX_BYTES:
            self.invalidate()
            return
        rows = (self._tail + chunk).split(b"\n")
        self._tail = rows.pop()
        if len(self._tail) > MAX_LINE or any(len(row) > MAX_LINE for row in rows):
            self.invalidate()
            return
        for row in rows:
            if self._invalid:
                break
            self._line(row)

    def _edge(self, old, is_up):
        if is_up and not self._released:
            self.invalidate()
        return old + 1 if old == int(is_up) else -1

    def _line(self, row):
        if match := MAP.fullmatch(row):
            tag, hwnd, xid = match.groups()
            xid, owner = int(xid, 16), (tag, int(hwnd, 16))
            if not xid or not owner[1]:
                return
            if xid not in self._maps:
                if len(self._maps) == MAX_MAPS:
                    self.invalidate()
                else:
                    self._maps[xid] = owner
            elif self._maps[xid] != owner:
                self._maps[xid] = None             # Never recover ambiguous IDs.
                if self._owner is not None and self._owner[1] == xid:
                    self.invalidate()
            return
        if match := CLIENT.fullmatch(row):
            tag, hwnd, whole, child = match.groups()
            whole, child = int(whole, 16), int(child, 16)
            relation = (tag, int(hwnd, 16)), child
            if not whole or not child or not relation[0][1]:
                return
            if whole not in self._clients:
                if len(self._clients) == MAX_MAPS:
                    self.invalidate()
                else:
                    self._clients[whole] = relation
            elif self._clients[whole] != relation:
                self._clients[whole] = None
            return
        if self._owner is None:
            return
        owner, wanted_xid, point, root_xid = self._owner
        if (event := CURSOR_EVENT.match(row)) and event[1] == owner[0]:
            # A new cursor handler cannot lend coordinates to an older edge.
            self._pending_edge = None
        if match := BUTTON.fullmatch(row):
            tag, edge, hwnd, xid, _x_local, _y_local = match.groups()
            xid = int(xid, 16)
            is_up = edge == b"Release"
            edge_bit = 2 if is_up else 1
            if ((tag, int(hwnd, 16)) == owner and
                    (xid == wanted_xid or self._clients.get(wanted_xid) == (owner, xid))):
                self._duplicate_owned_edge |= bool(self._owned_edges & edge_bit)
                self._owned_edges |= edge_bit
                self._carrier = self._edge(self._carrier, is_up)
                if self._carrier > 0:
                    self._pending_edge = xid, is_up
            elif not is_up or self._released:
                # A strict left-button handler line in the armed interval
                # without the bound owner/thread/XID; not this click's proof.
                self._unbound_edges |= edge_bit
        elif (match := ROOT_COORDS.fullmatch(row)) and self._pending_edge is not None:
            tag, hwnd, xid, event_root, x, y = match.groups()
            pending_xid, is_up = self._pending_edge
            if tag == owner[0]:
                self._pending_edge = None
                if (int(hwnd, 16) == owner[1] and int(xid, 16) == pending_xid
                        and int(event_root, 16) == root_xid):
                    if (int(x), int(y)) == point:
                        self._ingress = self._edge(self._ingress, is_up)
                    else:
                        self._root_point_mismatch = True
        elif match := DISPATCH.fullmatch(row):
            tag, hwnd, code, edge, lp = match.groups()
            is_up = edge == b"UP"
            if ((tag, int(hwnd, 16)) == owner and int(lp, 16) == (point[0] | (point[1] << 16))
                    and (code, edge) in ((b"0201", b"DOWN"), (b"0202", b"UP"))
                    and self._ingress >= 1 + int(is_up)):
                self._dispatch = self._edge(self._dispatch, is_up)

    def result(self):
        if self._invalid or not self._released or self._owner is None or self._tail:
            return UNAVAILABLE
        if self._carrier != 2:
            # These are weaker observations, not alternate accepted pairs.
            if self._duplicate_owned_edge or self._owned_edges == 3:
                return OWNED_ORDER
            if self._owned_edges == 1:
                return OWNED_DOWN_UNBOUND_UP if self._unbound_edges & 2 else OWNED_DOWN_ONLY
            if self._owned_edges == 2:
                return OWNED_UP_UNBOUND_DOWN if self._unbound_edges & 1 else OWNED_UP_ONLY
            return FOREIGN_CARRIER if self._unbound_edges else HANDLER_UNOBSERVED
        if self._root_point_mismatch:
            return ROOT_POINT_MISMATCH
        if self._ingress != 2:
            return ROOT_UNVERIFIED
        return DISPATCHED if self._dispatch == 2 else INGRESS_ONLY


class LiveInputWitness:
    """Drain only the owned diagnostic child's stderr; never spool raw output."""

    def __init__(self):
        self._witness = InputWitness()
        self._lock = threading.Lock()

    def arm(self, xid, point, *, root_xid=None, root_focus=False):
        with self._lock:
            self._witness.arm(xid, point, root_xid=root_xid, root_focus=root_focus)

    @property
    def root_focus_fallback(self):
        with self._lock:
            return self._witness.root_focus_fallback

    def releasing(self):
        with self._lock:
            self._witness.releasing()

    def result(self):
        with self._lock:
            return self._witness.result()

    @contextmanager
    def reading(self, stream):
        stop = threading.Event()
        fd = stream.fileno()
        os.set_blocking(fd, False)

        def drain():
            try:
                while not stop.is_set():
                    if not select.select([fd], [], [], .05)[0]:
                        continue
                    try:
                        data = os.read(fd, 16384)
                    except BlockingIOError:
                        continue
                    if not data:
                        break
                    with self._lock:
                        self._witness.feed(data)
            except (OSError, ValueError):
                with self._lock:
                    self._witness.invalidate()

        thread = threading.Thread(target=drain, name="private-wine-input", daemon=True)
        thread.start()
        try:
            yield
        finally:
            stop.set()
            thread.join()
            stream.close()
