"""Internal clocks for a bounded X11 request/visible-change association."""

from collections import Counter
import ctypes as c
from dataclasses import dataclass

from wine_present_trace import MASK, MAX_BRACKET_MS, MAX_TRANSITION_MS, delta, valid_span


MAX_CALIBRATION_MS = 2500
MAX_QUERY_MS = 8
MAX_SERVER_RESOLUTION_MS = 4  # Xorg SERVERTIME advertises 4 ms.
MAX_TICK_SLOP_MS = MAX_SERVER_RESOLUTION_MS + 1
MAX_UNCERTAINTY_MS = MAX_QUERY_MS + 2 * MAX_TICK_SLOP_MS
MAX_REQUESTS = 1024
TRANSITIONS = frozenset({"black_onset", "colored_recovery"})


@dataclass(frozen=True)
class Anchor:
    first: int
    server: int
    last: int
    resolution: int = 1


@dataclass(frozen=True)
class Request:
    server: int
    # Only full target PutImage can count positively. Confirmed partial/CopyArea
    # requests are retained as possible competitors, not silently ignored.
    full_shm: bool


def signed_delta(a, b):
    return ((a - b + (1 << 31)) & MASK) - (1 << 31)


def is_tick(value):
    return type(value) is int and 0 <= value <= MASK


def fit(before, after):
    """Intersect the two conservative round-trip host-minus-server envelopes."""
    if not all(isinstance(a, Anchor) and is_tick(a.server)
               and valid_span(a.first, a.last, MAX_QUERY_MS) and type(a.resolution) is int
               and 1 <= a.resolution <= MAX_SERVER_RESOLUTION_MS for a in (before, after)):
        return None
    if not (before.resolution == after.resolution
            and 0 < delta(after.server, before.server) <= MAX_CALIBRATION_MS
            and valid_span(before.last, after.first, MAX_CALIBRATION_MS)
            and valid_span(before.first, after.last, MAX_CALIBRATION_MS)):
        return None
    slop = before.resolution + 1  # Include one tick of Wine-side quantization.
    offsets = tuple((signed_delta(a.first, a.server) - slop,
                     signed_delta(a.last, a.server) + slop) for a in (before, after))
    lo, hi = max(a for a, _ in offsets), min(b for _, b in offsets)
    return (lo, hi) if 0 <= hi - lo <= MAX_UNCERTAINTY_MS else None


def associate(before, after, samples, requests):
    fitted = fit(before, after)
    if fitted is None or len(requests) > MAX_REQUESTS:
        return {"status": "clock_unavailable"}
    host_origin, server_origin = before.first, before.server
    span, server_span = delta(after.last, host_origin), delta(after.server, server_origin)
    observations, intervals = [], []
    for sample in samples:
        if (type(sample.is_black) is not bool or not valid_span(sample.first, sample.last, MAX_BRACKET_MS)
                or not delta(before.last, host_origin) <= delta(sample.first, host_origin)
                <= delta(sample.last, host_origin) <= delta(after.first, host_origin)):
            return {"status": "clock_unavailable"}
        record = delta(sample.first, host_origin), delta(sample.last, host_origin), sample.is_black
        if observations and not 0 <= record[0] - observations[-1][1] <= MAX_TRANSITION_MS:
            return {"status": "clock_unavailable"}
        observations.append(record)
    for request in requests:
        if (not isinstance(request, Request) or not is_tick(request.server) or type(request.full_shm) is not bool):
            return {"status": "clock_unavailable"}
        # Requests just outside the calibrated interval must not be quietly
        # discarded if their plausible times can still touch the sample gap.
        center = signed_delta(request.server, server_origin)
        if not -MAX_QUERY_MS - MAX_TICK_SLOP_MS <= center <= server_span + MAX_QUERY_MS + MAX_TICK_SLOP_MS:
            continue
        lo = signed_delta((request.server + fitted[0]) & MASK, host_origin)
        hi = lo + fitted[1] - fitted[0]
        if hi < 0 or lo > span:
            continue
        intervals.append((lo, hi, request.full_shm, 0 <= center <= server_span))
    unique, ambiguous = Counter(), Counter()
    for first, second in zip(observations, observations[1:]):
        if first[2] == second[2]:
            continue
        label = "black_onset" if second[2] else "colored_recovery"
        a, b = first[1], second[0]
        # Endpoints are intentionally inclusive for disqualification and
        # strictly interior for positive qualification.
        touching = [e for e in intervals if a <= e[1] and e[0] <= b]
        if len(touching) == 1:
            lo, hi, full, calibrated = touching[0]
            if full and calibrated and a < lo <= hi < b:
                unique[label] += 1
                continue
        if any(e[2] for e in touching):
            ambiguous[label] += 1
    return {"status": "calibrated", "unique": dict(unique), "ambiguous": dict(ambiguous)}


class XSyncValue(c.Structure):
    _fields_ = [("hi", c.c_int), ("lo", c.c_uint)]


class SystemCounter(c.Structure):
    _fields_ = [("counter", c.c_ulong), ("name", c.c_char_p), ("resolution", XSyncValue)]


class ServerClock:
    """Read only the display's existing unique XSync SERVERTIME counter."""

    def __init__(self, display):
        self.display = display
        self.api = api = c.CDLL("libXext.so.6")
        pointer, integer = c.c_void_p, c.c_int
        for name, ret, args in (
            ("XSyncInitialize", integer, [pointer, c.POINTER(integer), c.POINTER(integer)]),
            ("XSyncListSystemCounters", c.POINTER(SystemCounter), [pointer, c.POINTER(integer)]),
            ("XSyncFreeSystemCounterList", None, [c.POINTER(SystemCounter)]),
            ("XSyncQueryCounter", integer, [pointer, c.c_ulong, c.POINTER(XSyncValue)]),
        ):
            function = getattr(api, name)
            function.restype, function.argtypes = ret, args
        major, minor, count = integer(), integer(), integer()
        if not api.XSyncInitialize(display, c.byref(major), c.byref(minor)) or major.value < 3:
            raise ValueError("server_clock_unavailable")
        counters = api.XSyncListSystemCounters(display, c.byref(count))
        try:
            if not counters or not 0 < count.value <= 32:
                raise ValueError("server_clock_unavailable")
            clocks = [counters[i] for i in range(count.value) if counters[i].name == b"SERVERTIME"]
            if (len(clocks) != 1 or not clocks[0].counter or clocks[0].resolution.hi
                    or not 1 <= clocks[0].resolution.lo <= MAX_SERVER_RESOLUTION_MS):
                raise ValueError("server_clock_unavailable")
            self.counter = clocks[0].counter
            self.resolution = clocks[0].resolution.lo
        finally:
            if counters:
                api.XSyncFreeSystemCounterList(counters)

    def anchor(self, tick):
        old, response = tick(), XSyncValue()
        ok = self.api.XSyncQueryCounter(self.display, self.counter, c.byref(response))
        new = tick()
        if not ok or not valid_span(old, new, MAX_QUERY_MS):
            return None
        return Anchor(old, response.lo, new, self.resolution)
