"""Passive, ownership-scoped X11 CopyArea *request* witness."""
from collections import Counter
from contextlib import contextmanager
import ctypes as c
import hashlib
from pathlib import Path
import select
import struct
import subprocess
import sys
import time

from opening_escape_stable import Unobserved
from opening_escape_x11 import (
    CALLBACK, ExtRange, I, P, RECORD_END, RECORD_START, Range, Range8, Range16, XL,
    record_connection, record_scope,
)
from xres_copy_clients import owned_clients
import xrecord_shm as shm
from x11_request_clock import Request, ServerClock, associate, is_tick


VERSION = b"9.0~repack-4build3"
WINEX11 = Path("/usr/lib/i386-linux-gnu/wine/i386-unix/winex11.so")
WINEX11_SHA256 = "a82d317ae74e0e8c31defdec9fac10738eeb9d18e0c683de0dfebe98cdc549bc"
COPY_AREA = 62
FROM_CLIENT = 1
FROM_CLIENT_TIME = 2  # XRecordFromClientTime
REQUESTS_MAX = 1024
KINDS = {"owned_full_copy_request", "owned_partial_copy_request", "other_source_copy_request"}
PACKET = {False: struct.Struct("<BBHIIIhhhhHH"), True: struct.Struct(">BBHIIIhhhhHH")}


def verify_package(env):
    """Noble distribution revision and exact winex11.so used at the probe boundary."""
    try:
        result = subprocess.run(["/usr/bin/dpkg-query", "-W", "-f=${Version}:${db:Status-Abbrev}\n",
                                 "libwine:i386", "wine32:i386"],
                                env=env, check=True, timeout=4, stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        if result.stdout != (VERSION + b":ii \n") * 2:
            return False
        if WINEX11.is_symlink() or WINEX11.stat().st_size != 543900:
            return False
        return hashlib.sha256(WINEX11.read_bytes()).hexdigest() == WINEX11_SHA256
    except (OSError, subprocess.SubprocessError):
        return False


def decode(*, client_base, expected_base, mask, swapped, raw, dimensions, exact=None, owner_bases=None):
    """Validate wire size in the caller before copying private bytes."""
    bases = (expected_base,) if owner_bases is None else owner_bases
    if not client_base or client_base not in bases or type(swapped) is not bool or len(raw) != 28:
        raise ValueError("copyarea_packet")
    wire = PACKET[(sys.byteorder == "big") ^ swapped]
    op, _pad, n, src, dst, gc, sx, sy, dx, dy, width, height = wire.unpack(raw)
    # The protocol's second byte is unused, and legal clients need not zero it.
    if op != COPY_AREA or n != 7 or not src or not dst or not gc:
        raise ValueError("copyarea_packet")
    if exact is not None and (src, dst, sx, sy, dx, dy, width, height) != exact:
        return None, None
    if dst not in dimensions or not width or not height:
        return None, None
    dw, dh = dimensions[dst]
    if dx >= dw or dy >= dh or dx + width <= 0 or dy + height <= 0:
        return None, None
    if src & mask not in bases or gc & mask != client_base:
        return dst, "other_source_copy_request"
    if (dx, dy, width, height) == (0, 0, dw, dh):
        return dst, "owned_full_copy_request"
    return dst, "owned_partial_copy_request"


class CopyRecorder:
    def __init__(self, x11, xtst, ctrl, data, dimensions, *, exact=None, expected_pid=None):
        self.x11, self.xtst, self.ctrl, self.data = x11, xtst, ctrl, data
        self.dimensions = dimensions
        self.exact = exact
        self.expected_pid = expected_pid
        self.owners = ()
        self.error = False
        self.state = "off"
        self.context = 0
        self.total = 0
        self.counts = Counter()
        self.mask = self.xtst.XRecordIdBaseMask(self.ctrl)
        owners = {xid & self.mask for xid in dimensions}
        self.owner = owners.pop() if len(owners) == 1 else 0
        self.callback_handle = CALLBACK(self.callback)

    def callback(self, _, ptr):
        try:
            if not ptr:
                self.error = True
                return
            item = ptr.contents
            if item.category == RECORD_START and self.state == "starting":
                self.state = "ready"
                return
            if item.category == RECORD_END and self.state == "closing":
                self.state = "closed"
                return
            if self.state not in ("ready", "closing") or self.error or self.total >= REQUESTS_MAX:
                self.error = True
                return
            self.total += 1
            if (item.category != FROM_CLIENT or not item.data or item.client_swapped not in (0, 1)
                    or item.id_base not in self.owners):
                self.error = True
                return
            self._request(item)
        except (ValueError, TypeError, OSError):
            self.error = True
        finally:
            if ptr:
                self.xtst.XRecordFreeData(ptr)

    def _request(self, item):
        if item.data_len != 7:
            raise ValueError("copyarea_packet")
        dest, kind = decode(client_base=item.id_base, expected_base=self.owner, mask=self.mask,
                            swapped=bool(item.client_swapped), raw=c.string_at(item.data, 28),
                            dimensions=self.dimensions, exact=self.exact, owner_bases=self.owners)
        if kind:
            self.counts[dest, kind] += 1

    def _request_ranges(self):
        return ((COPY_AREA, None),)

    def _datum_flags(self):
        return 0

    def start(self):
        root = self.x11.XDefaultRootWindow(self.ctrl)
        if (not root or not self.owner or self.x11.XDefaultRootWindow(self.data) != root
                or not self.xtst.XRecordQueryVersion(self.ctrl, c.byref(I()), c.byref(I()))):
            raise Unobserved("copyarea_unavailable")
        self.owners = self._owners_now()
        ranges = []
        try:
            for opcode, minor in self._request_ranges():
                allowed = self.xtst.XRecordAllocRange()
                if not allowed:
                    raise Unobserved("copyarea_unavailable")
                ranges.append(allowed)
                if minor is None:
                    allowed.contents.requests = Range8(opcode, opcode)
                else:
                    allowed.contents.ext_requests = ExtRange(Range8(opcode, opcode), Range16(minor, minor))
            self.context = self.xtst.XRecordCreateContext(
                self.ctrl, self._datum_flags(), (XL * len(self.owners))(*self.owners), len(self.owners),
                (P(Range) * len(ranges))(*ranges), len(ranges))
            self.x11.XSync(self.ctrl, 0)
        finally:
            for allowed in ranges:
                self.x11.XFree(allowed)
        if not self.context or self.error:
            raise Unobserved("copyarea_unavailable")
        self.state = "starting"
        if (not self.xtst.XRecordEnableContextAsync(self.data, self.context, self.callback_handle, None)
                or self.state != "ready" or self.error):
            raise Unobserved("copyarea_unavailable")

    def _owners_now(self):
        if self.expected_pid is None:
            return (self.owner,)  # Direct synthetic parser controls only.
        return owned_clients(self.x11, self.ctrl, self.expected_pid,
                             windows=self.dimensions, mask=self.mask)

    def pump(self, timeout=0):
        fd = self.x11.XConnectionNumber(self.data)
        if fd < 0:
            self.error = True
        elif select.select([fd], [], [], timeout)[0]:
            self.xtst.XRecordProcessReplies(self.data)

    def close(self):
        if not self.context:
            return
        self.state = "closing"
        self.xtst.XRecordDisableContext(self.ctrl, self.context)
        self.x11.XSync(self.ctrl, 0)
        # Bound the end-marker drain. No partial counts are published.
        deadline = time.monotonic() + .2
        while self.state != "closed" and not self.error:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                self.error = True
                break
            self.pump(remaining)
        if not self.error:
            try:
                if self._owners_now() != self.owners:
                    self.error = True
            except (OSError, Unobserved):
                self.error = True
        self.xtst.XRecordFreeContext(self.ctrl, self.context)
        self.x11.XSync(self.ctrl, 0)
        self.context = 0

    def result(self):
        if self.error or self.state != "closed":
            return {"status": "unavailable"}
        counts = {k: sum(self.counts[xid, k] for xid in self.dimensions) for k in sorted(KINDS)}
        counts = {k: n for k, n in counts.items() if n}
        if not counts:
            return {"status": "exact_target_not_observed"}
        return {"status": "exact_target_requests_observed", "counts": counts}


class NativeRequests(CopyRecorder):
    """One protected same-PID stream: Core CopyArea and fixed MIT-SHM only."""

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.shm_opcode = None
        self.shm_counts = Counter()
        self.shm_completion_requests = 0
        self.requests = []
        self.clock = None
        self.before = self.after = None

    def _datum_flags(self):
        return FROM_CLIENT_TIME

    def begin_clock(self, tick):
        self.clock = ServerClock(self.ctrl)
        self.before = self.clock.anchor(tick)

    def finish_clock(self, tick):
        if self.clock is not None and self.before is not None:
            self.after = self.clock.anchor(tick)

    def _stamp(self, item, full):
        if not is_tick(item.server_time):
            raise ValueError("invalid_record_server_time")
        self.requests.append(Request(item.server_time, full))

    def alignment(self, samples):
        if self.error or self.state != "closed":
            return {"status": "clock_unavailable"}
        return associate(self.before, self.after, samples, self.requests)

    def _request_ranges(self):
        self.shm_opcode = shm.extension_opcode(self.x11, self.ctrl, b"MIT-SHM")
        copyarea = super()._request_ranges()
        if self.shm_opcode is None:
            return copyarea
        return (*copyarea, (self.shm_opcode, shm.SHM_PUT_IMAGE))

    def _request(self, item):
        if item.data_len == 7:
            before = self.counts.total()
            super()._request(item)
            if self.counts.total() != before:
                self._stamp(item, False)
            return
        if item.data_len != shm.WORDS:
            raise ValueError("native_transfer_budget")
        upload = shm.decode(c.string_at(item.data, shm.WORDS * 4), words=item.data_len,
                            opcode=self.shm_opcode, swapped=bool(item.client_swapped),
                            client=item.id_base, clients=self.owners, mask=self.mask, depth=16)
        category = shm.owned_extent(upload, self.dimensions)
        if category is not None:
            self.shm_counts[category] += 1
            self.shm_completion_requests += int(upload.completion_requested)
            self._stamp(item, category == "owned_full_upload_request")

    def shm_result(self):
        if self.error or self.state != "closed":
            return {"status": "unavailable"}
        if self.shm_opcode is None:
            return {"status": "extension_unavailable"}
        if not self.shm_counts:
            return {"status": "exact_target_not_observed"}
        return {"status": "exact_target_requests_observed",
                "counts": dict(sorted(self.shm_counts.items())),
                "completion_event_requests": self.shm_completion_requests}


@contextmanager
def watch(window):
    """Actual authored native route uses existing role/focus/ancestry guards."""
    record_scope(window)
    with record_connection(window.display, lambda *h: NativeRequests(*h, {window.xid: (640, 480)},
                                                  expected_pid=window.expected_pid)) as tap:
        yield tap
        record_scope(window)
