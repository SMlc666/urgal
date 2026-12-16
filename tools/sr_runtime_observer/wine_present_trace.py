"""Bounded Wine 9 presentation trace for an already-owned diagnostic run."""
from collections import Counter
from contextlib import contextmanager
from dataclasses import dataclass
import os
import re
import select
import threading


DEBUG_CORE = "-all,+timestamp,+pid,+x11drv,+ddraw,+wgl,+frametime,err+winediag"
DEBUG = "-all,+timestamp,+pid,+x11drv,+ddraw,+d3d,+frametime,err+winediag"
# Full +d3d exhausted the startup byte budget in run 64. Retain the stock
# core channels and add only d3d warnings/errors, not the verbose trace.
DEBUG_WARNINGS = DEBUG_CORE + ",warn+d3d,err+d3d"
TRACE_FAILURES = frozenset({"trace_boot_byte_limit", "trace_byte_limit", "trace_line_limit", "trace_binding_limit",
                            "trace_event_limit", "trace_pipe_error"})
BOOT_BYTE_LIMIT, BYTE_LIMIT, LINE_LIMIT = 64 * 1024 * 1024, 16 * 1024 * 1024, 8192
EVENT_LIMIT, BIND_LIMIT, SAMPLE_LIMIT = 32768, 64, 64
MASK = (1 << 32) - 1
MAX_BRACKET_MS, MAX_TRANSITION_MS = 50, 200
HEADER = re.compile(rb" *([0-9]{1,7})\.([0-9]{3}):([0-9a-fA-F]{4,8}):[0-9a-fA-F]{4,8}:"
                    rb"(trace|warn|err):([a-z0-9_]{1,24}):([A-Za-z0-9_]{1,72}) (.*)")
PTR = rb"(?:(?:0x)?[0-9a-fA-F]{1,16}|\(nil\)|\(null\))"
HEX = rb"(?:0x)?([0-9a-fA-F]{1,8})"
POINTER = rb"(?:0x)?([0-9a-fA-F]{1,16})"
COORD = rb"(-?[0-9]{1,6})"
RECT = rb"\(" + COORD + b"," + COORD + rb"\)-\(" + COORD + b"," + COORD + rb"\)"
MAP = re.compile(rb"win " + HEX + rb"/" + HEX + rb"(?: .*|\.)?")
CLIENT = re.compile(HEX + rb" xwin " + HEX + rb"/" + HEX + rb"(?: .*|\.)?")
SURFACE_CREATE = re.compile(rb"created " + POINTER + b" for " + HEX + b" " + RECT +
                            b" bits " + POINTER + b"-" + POINTER + b" image " + POINTER)
SURFACE_FLUSH = re.compile(rb"flushing " + POINTER + b" ([0-9]{1,5})x([0-9]{1,5}) bounds " +
                           RECT + b" bits " + POINTER)
SURFACE_FREE = re.compile(rb"freeing " + POINTER + b" bits " + PTR)
COOP = re.compile(rb"iface " + PTR + rb", window " + HEX + rb", flags " + HEX + rb"\.")
FRONT = re.compile(rb"surface " + PTR + rb", rect .{1,64}, read " + HEX +
                   rb", swap_interval ([0-9]{1,3})\.")
FLIP = re.compile(rb"iface " + PTR + rb", src " + PTR + rb", flags " + HEX + rb"\.")
BLT = re.compile(rb"iface " + PTR + rb", dst_rect .{1,64}, src_surface " + PTR +
                 rb", src_rect .{1,64}, flags " + HEX + rb", fx " + PTR + rb"\.")
D3D_COLOR = rb"([+-]?[0-9]\.[0-9]{8}e[+-][0-9]{2,3})"
CLEAR = re.compile(rb"context " + PTR + rb", view " + PTR + rb", rect .{1,64}, flags " + HEX +
                   rb", color \{" + rb", ".join([D3D_COLOR] * 4) +
                   rb"\}, depth " + D3D_COLOR + rb", stencil [0-9]{1,10}\.")
BLTFAST = re.compile(rb"iface " + PTR + rb", dst_x [0-9]{1,10}, dst_y [0-9]{1,10}, src_surface " +
                     PTR + rb", src_rect .{1,64}, flags " + HEX + rb"\.")
UNLOCK = re.compile(rb"iface " + PTR + rb", data " + PTR + rb"\.")
RELEASE_DC = re.compile(rb"iface " + PTR + rb", dc " + PTR + rb"\.")
WGL_DC = re.compile(rb"\(" + HEX + rb"\)")
FRAME_DURATION = re.compile("Frame duration ([0-9]{1,10}) μs\\.".encode("utf-8"))
GDI_COPY = re.compile(rb"Copying surface " + PTR + rb" to screen\.")
GL_PRESENT_DC = re.compile(rb"Presenting DC " + POINTER + rb"\.")
GL_GDI_ENTRY = re.compile(rb"swapchain " + POINTER + rb", context " + POINTER
                          + rb", src_rect .{1,64}, dst_rect .{1,64}\.")
GL_GDI_SOURCE = re.compile(rb"Created source DC " + POINTER + rb", bitmap " + POINTER
                           + rb" for backbuffer " + POINTER + rb"\.")
GL_GDI_BAD_FORMAT = re.compile(rb"Cannot create a DC for format [0-9A-Za-z_ ()-]{1,80}\.")
GL_GDI_BAD_SOURCE = re.compile(rb"Failed to create DC, status " + HEX + rb"\.")


PRESENT = re.compile(rb"swapchain " + PTR + rb", src_rect .{1,64}, dst_rect .{1,64}, "
                     rb"dst_window_override " + PTR + rb", swap_interval [0-9]{1,3}, flags " + HEX + rb"\.")
FAMILIES = frozenset({
    "flip", "blt", "fill_request", "bltfast", "unlock", "release_dc",
    "front_write", "front_read", "clear_zero_rgb", "present_queue", "gdi_copy",
    "gl_present_tail", "gl_driver_request", "present_worker_return", "gdi_requested",
    "x11_surface_flush_attempt",
    "gl_present_context_ready", "gl_present_invalid_context",
    "gl_gdi_fallback_entry", "gl_gdi_fallback_source_dc",
    "gl_gdi_format_unsupported", "gl_gdi_source_create_failed",
    "gl_gdi_destination_dc_failed", "gl_gdi_blit_failed",
})
PRESENT_FAMILIES = FAMILIES - {"gdi_requested", "front_read"}
FRONT_INTERVALS = frozenset({"zero", "positive", "unknown"})


def front_interval(token):
    # Wine 9 surface.c emits %u. The write callers use 0 or the
    # interval decoded from Flip flags (0..4). Keep odd but otherwise
    # recognized rows in front_write, without classifying their interval.
    if token == b"0":
        return "zero"
    return "positive" if token in (b"1", b"2", b"3", b"4") else "unknown"


@dataclass(frozen=True)
class Sample:
    # Construct only from verified PC134/VM brackets and an independently
    # observed root/app bracket. Do not represent cover/unstable as colored.
    first: int
    last: int
    is_black: bool


def delta(new, old):
    return (new - old) & MASK


def valid_span(first, last, cap):
    return (type(first) is int and type(last) is int and
            0 <= first <= MASK and 0 <= last <= MASK and delta(last, first) <= cap)


class Trace:
    """Pure incremental parser; lifetimes hold private pointers, reports never do."""
    def __init__(self, *, armed=True):
        self.tail = b""
        self.armed = armed
        self.boot_bytes = self.bytes = 0
        self.incomplete = None
        self.maps = set()
        self.coop = set()
        self.surfaces = {}
        self.surface_unavailable = False
        self.surface_events = []
        self.surface_seen = set()
        self.events = []

    def feed(self, chunk):
        if self.incomplete:
            return   # Caller still drains transport.
        if self.armed:
            self.bytes += len(chunk)
            if self.bytes > BYTE_LIMIT:
                self.invalidate("trace_byte_limit")
                return
        else:
            self.boot_bytes += len(chunk)
            if self.boot_bytes > BOOT_BYTE_LIMIT:
                self.invalidate("trace_boot_byte_limit")
                return
        *rows, self.tail = (self.tail + chunk).split(b"\n")
        if len(self.tail) > LINE_LIMIT or any(len(row) > LINE_LIMIT for row in rows):
            self.invalidate("trace_line_limit")
            return
        for row in rows:
            if self.incomplete:
                break
            if self.armed or any(tag in row for tag in (
                    b":x11drv:map_window ", b":x11drv:create_client_window ",
                    b":x11drv:create_surface ", b":x11drv:x11drv_surface_destroy ",
                    b"_SetCooperativeLevel ")):
                self._line(row)

    def arm(self):
        # Startup uses a separate bounded drain and does not retain draw
        # events. Preserve the partial line so a split binding stays valid.
        self.armed = True

    def invalidate(self, reason):
        if reason not in TRACE_FAILURES:
            raise ValueError("unknown trace failure")
        self.incomplete = self.incomplete or reason
        self.tail = b""

    def _bind_row(self, table, entry):
        if len(table) >= BIND_LIMIT and entry not in table:
            self.invalidate("trace_binding_limit")
        else:
            table.add(entry)

    def _suppress_surfaces(self):
        self.surfaces.clear()
        self.surface_events.clear()
        self.surface_seen.clear()
        self.surface_unavailable = True

    def _line(self, line):
        m = HEADER.fullmatch(line.rstrip(b"\r"))
        if not m:
            return
        sec, millis, pid, kind, channel, func, body = m.groups()
        tick = int(sec) * 1000 + int(millis)
        if tick > MASK:
            return
        pid = int(pid, 16)
        event = interval = None
        if kind == b"trace" and channel == b"x11drv":
            if func == b"map_window" and (mapping := MAP.fullmatch(body)):
                hwnd, xid = (int(g, 16) for g in mapping.groups())
                self._bind_row(self.maps, (pid, hwnd, xid))
            elif func == b"create_client_window" and (mapping := CLIENT.fullmatch(body)):
                hwnd, xid, _ = (int(g, 16) for g in mapping.groups())
                self._bind_row(self.maps, (pid, hwnd, xid))
            elif (not self.surface_unavailable and func == b"create_surface"
                  and (creation := SURFACE_CREATE.fullmatch(body))):
                ptr, xid = (int(creation[i], 16) for i in (1, 2))
                left, top, right, bottom = (int(creation[i]) for i in (3, 4, 5, 6))
                bits, end, image = (int(creation[i], 16) for i in (7, 8, 9))
                if ptr:
                    key = pid, ptr
                    if key in self.surfaces:
                        self.surfaces[key] = None  # Ambiguous lifetime until a destroy.
                    elif len(self.surfaces) >= BIND_LIMIT:
                        # This optional breadcrumb must not invalidate the
                        # independently bounded DirectDraw/worker receipt.
                        self._suppress_surfaces()
                    else:
                        binding = ((xid, bits) if xid and bits and image and end > bits
                                   and (right-left, bottom-top) == (640, 480) else None)
                        self.surfaces[key] = binding
                        if binding is not None:
                            if (pid, xid) not in self.surface_seen and len(self.surface_seen) >= BIND_LIMIT:
                                self._suppress_surfaces()
                            else:
                                self.surface_seen.add((pid, xid))
            elif func == b"x11drv_surface_destroy" and (dead := SURFACE_FREE.fullmatch(body)):
                self.surfaces.pop((pid, int(dead[1], 16)), None)
            elif func == b"x11drv_surface_flush" and (flush := SURFACE_FLUSH.fullmatch(body)):
                bound = self.surfaces.get((pid, int(flush[1], 16)))
                width, height, left, top, right, bottom = [int(flush[i]) for i in range(2, 8)]
                if (bound is not None and int(flush[8], 16) == bound[1] and (width, height) == (640, 480)
                        and max(0, left) < min(width, right) and max(0, top) < min(height, bottom)):
                    event, interval = "x11_surface_flush_attempt", bound[0]
        if (kind == b"trace" and channel == b"ddraw" and
                re.fullmatch(rb"ddraw[1247]_SetCooperativeLevel", func) and (coop := COOP.fullmatch(body))):
            hwnd, flags = (int(g, 16) for g in coop.groups())
            self._bind_row(self.coop, (pid, hwnd, flags))
            return
        if kind == b"trace" and channel == b"ddraw":
            # Later wrappers can funnel into v1; never double count them.
            if func == b"ddraw_surface1_Flip" and FLIP.fullmatch(body):
                event = "flip"
            elif func == b"ddraw_surface1_Blt" and (blt := BLT.fullmatch(body)):
                event = "fill_request" if int(blt[1], 16) & 0x400 else "blt"
            elif func == b"ddraw_surface7_BltFast" and BLTFAST.fullmatch(body):
                event = "bltfast"
            elif func == b"ddraw_surface1_Unlock" and UNLOCK.fullmatch(body):
                event = "unlock"
            elif func == b"ddraw_surface7_ReleaseDC" and RELEASE_DC.fullmatch(body):
                event = "release_dc"
            elif func == b"ddraw_surface_update_frontbuffer" and (front := FRONT.fullmatch(body)):
                event = "front_read" if int(front[1], 16) else "front_write"
                if event == "front_write":
                    interval = front_interval(front[2])
        elif kind == b"trace" and channel == b"wgl":
            # Driver entry runs before drawable lookup. Do not promote this
            # request to evidence of a successful swap or the target HWND.
            if (func == b"glxdrv_wglSwapBuffers" and (dc := WGL_DC.fullmatch(body))
                    and int(dc[1], 16)):
                event = "gl_driver_request"
        elif kind == b"trace" and channel == b"frametime":
            # Wine 9 cs.c prints this only after the selected present op
            # returns. The line carries neither HWND nor display completion.
            if (func == b"wined3d_cs_exec_present" and (frame := FRAME_DURATION.fullmatch(body))
                    and int(frame[1]) <= MASK):
                event = "present_worker_return"
        elif kind == b"trace" and channel == b"d3d":
            if func == b"wined3d_swapchain_present" and PRESENT.fullmatch(body):
                event = "present_queue"
            elif func == b"swapchain_gdi_frontbuffer_updated" and GDI_COPY.fullmatch(body):
                event = "gdi_copy"
            elif func == b"swapchain_gl_present" and (match := GL_PRESENT_DC.fullmatch(body)):
                if int(match[1], 16):
                    event = "gl_present_context_ready"
            elif func == b"swapchain_blit_gdi" and (match := GL_GDI_ENTRY.fullmatch(body)):
                if all(int(field, 16) for field in match.groups()):
                    event = "gl_gdi_fallback_entry"
            elif func == b"swapchain_blit_gdi" and (match := GL_GDI_SOURCE.fullmatch(body)):
                if all(int(field, 16) for field in match.groups()):
                    event = "gl_gdi_fallback_source_dc"
            elif func == b"swapchain_gl_present" and body == b"SwapBuffers called, Starting new frame":
                # Same banner follows both the GDI fallback and WGL branches.
                event = "gl_present_tail"
            elif func == b"wined3d_device_context_clear_rendertarget_view" and (clear := CLEAR.fullmatch(body)):
                if int(clear[1], 16) & 1 and all(float(clear[i]) == 0 for i in (2, 3, 4)):
                    event = "clear_zero_rgb"
        elif (kind == b"warn" and channel == b"d3d" and func == b"swapchain_gl_present"
              and body == b"Invalid context, skipping present."):
            # Worker can return after this path without drawable work.
            event = "gl_present_invalid_context"
        elif channel == b"d3d" and func == b"swapchain_blit_gdi":
            if kind == b"warn" and GL_GDI_BAD_FORMAT.fullmatch(body):
                event = "gl_gdi_format_unsupported"
            elif kind == b"warn" and (bad := GL_GDI_BAD_SOURCE.fullmatch(body)) and int(bad[1], 16):
                event = "gl_gdi_source_create_failed"
            elif kind == b"err" and body == b"Failed to get destination DC.":
                event = "gl_gdi_destination_dc_failed"
            elif kind == b"err" and body == b"Failed to blit.":
                event = "gl_gdi_blit_failed"
        elif kind == b"err" and channel == b"winediag" and body == b"Disabling 3D support.":
            event = "gdi_requested"
        if event == "x11_surface_flush_attempt":
            if len(self.surface_events) >= EVENT_LIMIT // 4:
                self._suppress_surfaces()
            else:
                self.surface_events.append((pid, tick, interval))
        elif event:
            if len(self.events) == EVENT_LIMIT:
                self.invalidate("trace_event_limit")
            else:
                self.events.append((pid, tick, event, interval))

    def summarize(self, xid, samples):
        """Fixed report only; clock-gap counts are association, not attribution."""
        if self.incomplete:
            return {"status": self.incomplete}
        owners = {(pid, hwnd) for pid, hwnd, mapped in self.maps if mapped == xid and hwnd}
        if len(owners) != 1:
            return {"status": "owner_unverified"}
        pid, hwnd = next(iter(owners))
        coop = {flags for owner, window, flags in self.coop if (owner, window) == (pid, hwnd)}
        if not coop:
            return {"status": "cooperative_path_unverified"}
        if (len(samples) > SAMPLE_LIMIT or any(
                not isinstance(s, Sample) or type(s.is_black) is not bool or
                not valid_span(s.first, s.last, MAX_BRACKET_MS) for s in samples)
                or any(not valid_span(a.last, b.first, MAX_TRANSITION_MS)
                       for a, b in zip(samples, samples[1:]))):
            return {"status": "clock_unverified"}
        events = [(tick, event, interval) for owner, tick, event, interval in self.events if pid == owner]
        surface = [(tick, "x11_surface_flush_attempt", None) for owner, tick, drawable in self.surface_events
                   if not self.surface_unavailable and owner == pid and drawable == xid]
        surface_budget = self.surface_unavailable or len(events) + len(surface) > EVENT_LIMIT
        if not surface_budget:
            events.extend(surface)
        if not events:
            return {"status": "events_unobserved"}
        # No receipt until a bounded later event from this PID has drained.
        # This limits pipe lag, but does not guarantee completion of all threads.
        if samples and not any(0 < delta(tick, samples[-1].last) <= 1000 for tick, _, _ in events):
            return {"status": "trace_tail_unobserved"}
        families = Counter(event for _, event, _ in events)
        intervals = Counter(interval for _, event, interval in events if event == "front_write")
        interval_onsets, interval_recoveries = Counter(), Counter()
        renderer = "gdi_copy_observed" if "gdi_copy" in families else "execution_unobserved"
        onsets, recoveries = Counter(), Counter()
        transitions = Counter()
        for a, b in zip(samples, samples[1:]):
            if a.is_black == b.is_black:
                continue
            transitions["black_onset" if b.is_black else "colored_recovery"] += 1
            tally = onsets if b.is_black else recoveries
            # Strictly between both sample brackets; endpoints at shared
            # clock granularity are ambiguous, and are excluded.
            gap = delta(b.first, a.last)
            eligible = [(event, interval) for tick, event, interval in events
                        if 0 < delta(tick, a.last) < gap and event in PRESENT_FAMILIES]
            tally.update({event for event, _ in eligible})
            categories = {interval for event, interval in eligible if event == "front_write"}
            if categories:
                # One bucket per existing front_write transition association,
                # even when a gap contains multiple equal or conflicting requests.
                category = next(iter(categories)) if len(categories) == 1 else "unknown"
                (interval_onsets if b.is_black else interval_recoveries)[category] += 1
        report = {"status": "trace_observed", "renderer": renderer,
                "cooperative_fullscreen_requested": any(flags & 1 for flags in coop),
                "cooperative_exclusive_requested": any(flags & 0x10 for flags in coop),
                "cooperative_normal_requested": any(flags & 8 for flags in coop),
                "event_counts": dict(families),
                "transitions": dict(transitions), "black_onset_associations": dict(onsets),
                "colored_recovery_associations": dict(recoveries),
                "x11_surface": ("budget" if surface_budget else "owned_attempt" if surface
                                else "no_owned_attempt" if (pid, xid) in self.surface_seen else "target_unbound")}
        if intervals:
            report["front_write_intervals"] = {
                "events": dict(intervals), "black_onset": dict(interval_onsets),
                "colored_recovery": dict(interval_recoveries),
            }
        return report


class LiveTrace:
    def __init__(self, *, core=False, warnings=False):
        if core and warnings:
            raise ValueError("ambiguous trace profile")
        self.debug = DEBUG_WARNINGS if warnings else DEBUG_CORE if core else DEBUG
        self._trace = Trace(armed=False)
        self._lock = threading.Lock()

    def arm(self):
        with self._lock:
            self._trace.arm()

    def summarize(self, xid, samples):
        with self._lock:
            return self._trace.summarize(xid, samples)

    @contextmanager
    def reading(self, stream):
        """Only the dedicated original child's pipe. Never write stderr."""
        fd = stream.fileno()
        stop = threading.Event()
        os.set_blocking(fd, False)

        def drain():
            try:
                while not stop.is_set():
                    if not select.select([fd], [], [], .05)[0]:
                        continue
                    try:
                        chunk = os.read(fd, 16384)
                    except BlockingIOError:
                        continue
                    if not chunk:
                        break
                    with self._lock:
                        self._trace.feed(chunk)
            except (OSError, ValueError):
                with self._lock:
                    self._trace.invalidate("trace_pipe_error")

        reader = threading.Thread(target=drain, name="private-wine-present", daemon=True)
        reader.start()
        try:
            yield
        finally:
            stop.set()
            reader.join()
            stream.close()
