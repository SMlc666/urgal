"""Bounded exact-output parser for a diagnostic-only, owned Wine 9 Start."""

from contextlib import contextmanager
import os
import re
import select
import threading


MAX_BYTES = 16 * 1024 * 1024
MAX_LINE = 8192
MAX_MAPS = 64
UNAVAILABLE = "native_start_wine_trace_unavailable"
MISSING = "native_start_wine_ingress_unverified"
INGRESS_ONLY = "native_start_wine_ingress_only"
DISPATCHED = "native_start_wine_dispatch_observed"
TERMINALS = {UNAVAILABLE, MISSING, INGRESS_ONLY, DISPATCHED}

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
DISPATCH = re.compile(
    TID + rb"trace:message:spy_enter_message +\(" + HEX
    + rb"\) .{0,256} \[(0201|0202)\] WM_LBUTTON(DOWN|UP)"
    + rb" dispatched  wp=[0-9a-fA-F]{8,16} lp=([0-9a-fA-F]{8,16})"
)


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
        self._ingress = self._dispatch = 0

    def invalidate(self):
        self._invalid = True
        self._tail = b""

    def arm(self, xid, point):
        # Call just before the sole guarded button down, after verified hover.
        if self._owner is not None or not self._maps.get(xid):
            self.invalidate()
            return
        self._owner = self._maps[xid], xid, point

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
        owner, wanted_xid, point = self._owner
        if match := BUTTON.fullmatch(row):
            tag, edge, hwnd, xid, x, y = match.groups()
            xid = int(xid, 16)
            if ((tag, int(hwnd, 16)) == owner and
                    (xid == wanted_xid or self._clients.get(wanted_xid) == (owner, xid)) and
                    (int(x), int(y)) == point):
                self._ingress = self._edge(self._ingress, edge == b"Release")
        elif match := DISPATCH.fullmatch(row):
            tag, hwnd, code, edge, lp = match.groups()
            if ((tag, int(hwnd, 16)) == owner and int(lp, 16) == (point[0] | (point[1] << 16))
                    and (code, edge) in ((b"0201", b"DOWN"), (b"0202", b"UP"))):
                self._dispatch = self._edge(self._dispatch, edge == b"UP")

    def result(self):
        if self._invalid or not self._released or self._owner is None or self._tail:
            return UNAVAILABLE
        if self._ingress != 2:
            return MISSING
        return DISPATCHED if self._dispatch == 2 else INGRESS_ONLY


class LiveInputWitness:
    """Drain only the owned diagnostic child's stderr; never spool raw output."""

    def __init__(self):
        self._witness = InputWitness()
        self._lock = threading.Lock()

    def arm(self, xid, point):
        with self._lock:
            self._witness.arm(xid, point)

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
