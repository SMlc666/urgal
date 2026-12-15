"""Synthetic Win32 BitBlt receipts + independent owned X11 pixels (not swapchain proof)."""
import ctypes as ct
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import time

import observe

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "sr_runtime_observer"))
from wine_present_trace import LiveTrace, Trace

TITLES = ("Urgal Synthetic GDI A", "Urgal Synthetic GDI B")
BOUNDS = ((20, 30, 160, 120), (270, 30, 160, 120))
# Three points inside the copied region and two untouched controls.
POINTS = ((62, 42), (75, 55), (90, 70), (10, 10), (120, 92))
EMPTY = (0, 0, 0, 0, 0)
RED = (0xF800,) * 3 + (0, 0)
GREEN = (0x07E0,) * 3 + (0, 0)
EXPECTED = ((EMPTY, EMPTY), (RED, EMPTY), (RED, GREEN), (RED, GREEN))
DEST = (0, 1, 0)
RESULT = (1, 1, 0)
LINE = rb"[0-9a-f]{8}"


def require(ok, reason):
    if not ok:
        raise RuntimeError(reason)  # Only fixed private diagnostics.


def receipt(record, phase):
    record.assert_owned()
    data = os.pread(record.fd, 257, 0)
    require(len(data) <= 256 and 0 <= phase <= 3, "receipt bounds")
    rows = data.split(b"\n")[:-1]  # A partial line authorizes nothing.
    if len(rows) < phase + 1:
        return None
    require(len(rows) == phase + 1, "unexpected receipt phase")
    head = re.fullmatch(rb"ready:(" + LINE + rb"):(" + LINE + rb")", rows[0])
    require(head is not None, "ready receipt")
    handles = tuple(int(x, 16) for x in head.groups())
    require(all(handles) and len(set(handles)) == 2, "distinct HWNDs")
    for i in range(phase):
        hit = re.fullmatch(rb"phase:([1-3]):(" + LINE + rb"):([01])", rows[i + 1])
        require(hit is not None and (int(hit[1]), int(hit[2], 16), int(hit[3])) ==
                (i + 1, handles[DEST[i]], RESULT[i]), "wrong HWND or BitBlt result")
    return handles


class WindowTrace(LiveTrace):
    def bound(self, ids, handles):
        with self._lock:
            return verified_maps(self._trace, ids, handles)


def verified_maps(trace, ids, handles):
    if trace.incomplete or len(set(ids)) != 2 or len(set(handles)) != 2:
        return False
    groups = [{(pid, hwnd) for pid, hwnd, xid in trace.maps if xid == window} for window in ids]
    if any(len(group) != 1 for group in groups):
        return False
    pairs = tuple(next(iter(group)) for group in groups)
    return pairs[0][0] != 0 and pairs[0][0] == pairs[1][0] and tuple(p[1] for p in pairs) == handles


def geometry(xid):
    result = observe.command(["xdotool", "getwindowgeometry", "--shell", xid])
    result.check_returncode()
    info = dict(row.split("=", 1) for row in result.stdout.splitlines())
    return tuple(int(info[key]) for key in ("X", "Y", "WIDTH", "HEIGHT"))


def x_image_probe(display_name, origin, ids):
    """Independent XGetImage for two nonoverlapping XIDs and their root crops."""
    api = ct.CDLL("libX11.so.6")
    ptr, xid, num, pixel = ct.c_void_p, ct.c_ulong, ct.c_int, ct.c_ulong
    calls = {
        "XOpenDisplay": (ptr, [ct.c_char_p]),
        "XDefaultRootWindow": (xid, [ptr]),
        "XGetImage": (ptr, [ptr, xid, num, num, ct.c_uint, ct.c_uint, pixel, num]),
        "XGetPixel": (pixel, [ptr, num, num]),
        "XDestroyImage": (num, [ptr]), "XCloseDisplay": (num, [ptr]),
        "XGrabServer": (num, [ptr]), "XUngrabServer": (num, [ptr]), "XSync": (num, [ptr, num]),
        "XSetErrorHandler": (ptr, [ptr]),
    }
    for name, (ret, args) in calls.items():
        getattr(api, name).restype, getattr(api, name).argtypes = ret, args
    display = api.XOpenDisplay(display_name.encode("ascii"))
    require(display, "X display")
    errors = []

    @ct.CFUNCTYPE(ct.c_int, ptr, ptr)
    def handle_error(_display, _error):
        errors.append(True)
        return 0

    def sample(window, x, y):
        image = api.XGetImage(display, window, x, y, 160, 120, pixel(-1), 2)
        require(image, "XGetImage missing")
        try:
            return tuple(api.XGetPixel(image, col, row) for col, row in POINTS)
        finally:
            api.XDestroyImage(image)

    previous = api.XSetErrorHandler(ct.cast(handle_error, ptr))
    try:
        root = api.XDefaultRootWindow(display)
        api.XGrabServer(display)
        try:
            visible = tuple(sample(root, x, y) for x, y, _, _ in origin)
            actual = tuple(sample(window, 0, 0) for window in ids)
            api.XSync(display, 0)
        finally:
            api.XUngrabServer(display)
            api.XSync(display, 0)
        require(not errors and visible == actual, "X root/client mismatch")
        return actual
    finally:
        api.XCloseDisplay(display)
        api.XSetErrorHandler(previous)


def wait_until(process, predicate):
    end = time.monotonic() + 4
    while time.monotonic() < end and observe.leader_running(process):
        observe.STOP.checkpoint()
        if result := predicate():
            return result
        time.sleep(.035)
    raise RuntimeError("fixture checkpoint timed out")


def collect(run, path):
    with observe.isolated_display(run, 16), observe.input_trace(run, "gdi") as record:
        env = record.environment()
        env["WINEDEBUG"] = "-all,+timestamp,+pid,+x11drv"
        trace = WindowTrace(core=True)
        process = subprocess.Popen(["/usr/bin/wine", path], env=env, start_new_session=True,
                                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                   stderr=subprocess.PIPE)
        with trace.reading(process.stderr):
            try:
                names = tuple(observe.window(process, title) for title in TITLES)
                ids = tuple(map(int, names))
                owners = tuple(observe.receiver(process, name, require_focus=False) for name in names)
                require(owners[0] == owners[1] and tuple(map(geometry, names)) == BOUNDS,
                        "owned geometry")
                hwnds = wait_until(process, lambda: receipt(record, 0))
                wait_until(process, lambda: trace.bound(ids, hwnds))
                observe.command(["xdotool", "windowfocus", "--sync", names[0]]).check_returncode()
                labels = ("baseline", "intended", "other", "failed_no_copy")
                for phase, (expected, label) in enumerate(zip(EXPECTED, labels)):
                    require(tuple(observe.receiver(process, n, require_focus=False) for n in names) ==
                            owners and tuple(map(geometry, names)) == BOUNDS and trace.bound(ids, hwnds),
                            "receiver changed")
                    if phase:
                        require(observe.receiver(process, names[0]) == owners[0], "fixture F8 focus")
                        observe.command(["xdotool", "key", "F8"]).check_returncode()
                        require(wait_until(process, lambda: receipt(record, phase)) == hwnds,
                                "fixture HWND changed")
                    wait_until(process, lambda: x_image_probe(os.environ["DISPLAY"], BOUNDS, ids) == expected)
                    # The second observation is a positive stable output control.
                    require(x_image_probe(os.environ["DISPLAY"], BOUNDS, ids) == expected
                            and trace.bound(ids, hwnds), "unstable X pixels or identity")
                    print(f"SYNTH_GDI_API={label}:VERIFIED", flush=True)
            finally:
                observe.terminate(process)


def self_test():
    import tempfile
    with tempfile.TemporaryDirectory() as root, observe.input_trace(Path(root), "gdi-unit") as r:
        valid = b"ready:00010001:00010002\nphase:1:00010001:1\nphase:2:00010002:1\nphase:3:00010001:0\n"
        os.write(r.fd, valid[:-4])
        require(receipt(r, 3) is None, "partial positive")
        os.write(r.fd, valid[-4:])
        require(receipt(r, 3) == (65537, 65538), "valid receipt")
        for bad in (valid.replace(b"phase:2:00010002", b"phase:2:00010001"),
                    valid.replace(b"phase:3:00010001:0", b"phase:3:00010001:1")):
            os.ftruncate(r.fd, 0)
            os.pwrite(r.fd, bad, 0)
            try:
                receipt(r, 3)
            except RuntimeError:
                pass
            else:
                raise RuntimeError("invalid record was accepted")
    trace = Trace(armed=False)
    trace.feed(b"1.000:00ab:00cc:trace:x11drv:map_window win 00010001/80002.\n"
               b"1.001:00ab:00cc:trace:x11drv:map_window win 00010002/80003.\n")
    args = ((0x80002, 0x80003), (65537, 65538))
    require(verified_maps(trace, *args), "valid identity pair")
    trace.feed(b"1.002:00ac:00cc:trace:x11drv:map_window win 00010001/80002.\n")
    require(not verified_maps(trace, *args), "ambiguous XID accepted")
    print("SYNTH_GDI_PARSER=VERIFIED")


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, observe.interrupted)
    try:
        if sys.argv[1:] == ["--self-test"]:
            self_test()
        else:
            run = Path(sys.argv[1]).resolve(strict=True)
            path = (run / "wine-gdi.exe").resolve(strict=True)
            require(path.parent == run and path.is_file(), "fixture executable scope")
            gdi = run / "gdi"
            gdi.mkdir(mode=0o700)
            observe.enable_subreaper()
            collect(gdi, path)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        print("SYNTH_GDI_API=BLOCKED " +
              (str(error) if type(error) is RuntimeError else type(error).__name__), file=sys.stderr)
        sys.exit(1)
