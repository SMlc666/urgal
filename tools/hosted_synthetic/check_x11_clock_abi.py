"""Compare the compiled Xlib ABI and independently read private SERVERTIME."""
import ctypes as c
from pathlib import Path
import subprocess
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "sr_runtime_observer"))
from x11_request_clock import ServerClock, SystemCounter, XSyncValue, fit
from wine_present_trace import MASK


def layout(counter=SystemCounter):
    return (
        c.sizeof(XSyncValue), c.alignment(XSyncValue),
        XSyncValue.hi.offset, XSyncValue.lo.offset,
        c.sizeof(counter), c.alignment(counter),
        counter.name.offset, counter.counter.offset, counter.resolution.offset,
    )


def check_layout(c_binary):
    compiled = tuple(map(int, subprocess.check_output(
        [c_binary, "--layout"], stdin=subprocess.DEVNULL, timeout=2).split()))
    if layout() != compiled:
        raise SystemExit("SYNTH_XSYNC_LAYOUT=ABI_MISMATCH")

    class Reversed(c.Structure):
        # Regression control for the published crash: same size and alignment,
        # but interpreting a small XID as a string pointer is invalid.
        _fields_ = [("counter", c.c_ulong), ("name", c.c_char_p), ("resolution", XSyncValue)]

    if layout(Reversed) == compiled:
        raise SystemExit("SYNTH_XSYNC_LAYOUT=NEGATIVE_CONTROL_FAILED")
    print("SYNTH_XSYNC_LAYOUT=VERIFIED_REVERSED_FIELDS_REJECTED", flush=True)


def live(c_binary):
    subprocess.run([c_binary, "--smoke"], stdin=subprocess.DEVNULL, check=True, timeout=3)
    xlib = c.CDLL("libX11.so.6")
    xlib.XOpenDisplay.argtypes, xlib.XOpenDisplay.restype = [c.c_char_p], c.c_void_p
    xlib.XCloseDisplay.argtypes, xlib.XCloseDisplay.restype = [c.c_void_p], c.c_int
    display = xlib.XOpenDisplay(None)
    if not display:
        raise SystemExit("SYNTH_XSYNC_CTYPES_COUNTER=NO_DISPLAY")
    try:
        clock = ServerClock(display)

        def tick():
            return time.monotonic_ns() // 1_000_000 & MASK

        first = clock.anchor(tick)
        time.sleep(.016)
        second = clock.anchor(tick)
        if fit(first, second) is None:
            raise SystemExit("SYNTH_XSYNC_CTYPES_COUNTER=CLOCK_UNQUALIFIED")
        print("SYNTH_XSYNC_CTYPES_COUNTER=VERIFIED", flush=True)
    finally:
        xlib.XCloseDisplay(display)


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("--layout", "--smoke"):
        raise SystemExit("Usage: check_x11_clock_abi.py {--layout|--smoke} <compiled ABI check>")
    binary = str(Path(sys.argv[2]).resolve(strict=True))
    check_layout(binary)
    if sys.argv[1] == "--smoke":
        live(binary)
