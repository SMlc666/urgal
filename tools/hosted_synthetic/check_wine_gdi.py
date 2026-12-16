"""Synthetic Win32 BitBlt receipts + independent owned X11 pixels (not swapchain proof)."""
from contextlib import ExitStack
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
from wine_present_trace import LiveTrace, MASK, Sample, Trace
from wine_gdi_relay import FixtureRelay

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
        raise StageError(reason)  # Only fixed private diagnostics.


class StageError(RuntimeError):
    """Fixed receipt labels only; never format process or pixel data."""


def receipt(record, phase):
    record.assert_owned()
    data = os.pread(record.fd, 257, 0)
    require(len(data) <= 256 and 0 <= phase <= 3, "receipt_bounds")
    rows = data.split(b"\n")[:-1]  # A partial line authorizes nothing.
    if not rows:
        return None, False, False, False
    for marker in (b"control_read_failed", b"control_phase_rejected",
                   b"api_dc_unbound", b"api_flush_or_release_failed"):
        if marker in rows:
            raise StageError(marker.decode("ascii"))
    head = re.fullmatch(rb"ready:(" + LINE + rb"):(" + LINE + rb")", rows[0])
    require(head is not None, "ready_receipt_invalid")
    handles = tuple(int(x, 16) for x in head.groups())
    require(all(handles) and len(set(handles)) == 2, "ready_hwnds_invalid")
    if len(rows) == 1:
        return handles, False, False, False
    require(rows[1] == b"armed" and len(rows) <= 2 + 2 * phase, "phase_receipt_invalid")
    accepted = finished = False
    for i in range(phase):
        key, result = 2 + 2 * i, 3 + 2 * i
        if len(rows) <= key:
            break
        require(rows[key] == b"accepted:" + str(i + 1).encode("ascii"), "command_phase_receipt_invalid")
        accepted = i + 1 == phase
        if len(rows) <= result:
            break
        hit = re.fullmatch(rb"phase:([1-3]):(" + LINE + rb"):([01])", rows[result])
        require(hit is not None and int(hit[1]) == i + 1, "api_receipt_invalid")
        require(int(hit[2], 16) == handles[DEST[i]], "api_destination_mismatch")
        require(int(hit[3]) == RESULT[i], "api_bool_mismatch")
        finished = accepted
    return handles, True, accepted, finished


def enqueue(control, phase):
    # Pread/pwrite have independent offsets across the parent and fixture.
    # Validate the owned object and the precise prefix before every append;
    # the fixture opens the file once with GENERIC_READ and no delete sharing.
    control.assert_owned()
    require(1 <= phase <= 3, "command_phase_out_of_range")
    before = b"123"[:phase - 1]
    require(os.pread(control.fd, 4, 0) == before, "command_prefix_mismatch")
    require(os.pwrite(control.fd, b"123"[phase - 1:phase], phase - 1) == 1,
            "command_write_failed")
    control.assert_owned()
    require(os.pread(control.fd, 4, 0) == b"123"[:phase], "command_write_unverified")


def pixel_pending(observed, expected, prior, phase):
    if observed is None:
        return "pixels_not_observed"
    if observed == prior:
        return "pixels_unchanged"
    if phase in (1, 2):
        i = DEST[phase - 1]
        roi = observed[i]
        if (observed[1 - i] == expected[1 - i] and roi[3:] == expected[i][3:]
                and len(set(roi[:3])) == 1 and roi[0] not in (0, expected[i][0])):
            # The ROI/other-window pattern fits, but not the required RGB565.
            # Conversion is only a possibility, never a successful receipt.
            return "pixels_roi_color_unexpected"
    return "pixels_pattern_mismatch"


class WindowTrace(LiveTrace):
    def __init__(self, *, relay=False):
        super().__init__(core=True)
        if relay:
            self._trace = FixtureRelay()

    def begin_relay(self, ids, handles, phase):
        with self._lock:
            require(verified_maps(self._trace, ids, handles), "relay_window_binding_lost")
            owner = next(pid for pid, _, xid in self._trace.maps if xid == ids[0])
            slot = DEST[phase - 1]
            self._trace.begin(owner, handles[slot], ids[slot], bool(RESULT[phase - 1]))

    def relay_status(self):
        with self._lock:
            return self._trace.status()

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
        require(not errors and visible == actual, "pixels_root_client_mismatch")
        return actual
    finally:
        api.XCloseDisplay(display)
        api.XSetErrorHandler(previous)


def wait_until(process, predicate, pending):
    end = time.monotonic() + 4
    while time.monotonic() < end and observe.leader_running(process):
        observe.STOP.checkpoint()
        if result := predicate():
            return result
        time.sleep(.035)
    raise StageError(pending() if callable(pending) else pending)


def relay_config(run, env):
    # isolated_display has just created/validated this per-invocation prefix.
    if Path(env["WINEPREFIX"]).resolve() != run / "wine16":
        return False
    try:
        result = subprocess.run(
            ["/usr/bin/wine", "reg", "add", r"HKCU\Software\Wine\Debug",
             "/v", "RelayInclude", "/t", "REG_SZ", "/d", "gdi32.BitBlt", "/f"],
            env=dict(env, WINEDEBUG="-all"), stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=8)
        return result.returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def relay_outcome(trace, process):
    # The standard independent pixel witness has already completed.
    end = time.monotonic() + .6
    while True:
        status = trace.relay_status()
        if (status != "NOT_RUN_RECEIPT_MISSING" or time.monotonic() >= end or
                not observe.leader_running(process)):
            return status
        observe.STOP.checkpoint()
        time.sleep(.02)


def collect(run, path, *, relay=False, copyarea=False):
    with (observe.isolated_display(run, 16), observe.input_trace(run, "gdi") as record,
          observe.input_trace(run, "gdi-control") as control):
        env = record.environment()
        env["URGAL_SYNTH_GDI_CONTROL_WIN"] = control.environment()["URGAL_SYNTH_TRACE_WIN"]
        env["WINEDEBUG"] = "-all,+timestamp,+pid,+x11drv"
        if copyarea:
            from xrecord_copyarea import record_connection, verify_package
            from xrecord_wine_transport import FixtureTransport
            require(verify_package(env), "copyarea_package_unverified")
        relay_ready = relay and relay_config(run, env)
        if relay_ready:
            env["WINEDEBUG"] += ",wine-gdi.exe:+relay,wine-gdi.exe:+win"
        trace = WindowTrace(relay=relay_ready)
        relay_statuses = []
        process = subprocess.Popen(["/usr/bin/wine", path], env=env, start_new_session=True,
                                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                   stderr=subprocess.PIPE)
        with trace.reading(process.stderr), ExitStack() as copy_scope:
            try:
                names = tuple(observe.window(process, title) for title in TITLES)
                ids = tuple(map(int, names))
                owners = tuple(observe.receiver(process, name, require_focus=False) for name in names)
                require(owners[0] == owners[1] and tuple(map(geometry, names)) == BOUNDS,
                        "owned geometry")
                hwnds = wait_until(process, lambda: receipt(record, 0)[0], "ready_receipt_timeout")
                wait_until(process, lambda: trace.bound(ids, hwnds), "hwnd_xid_binding_timeout")
                labels = ("baseline", "intended", "other", "failed_no_copy")
                expected_pixels = EXPECTED if not copyarea else (EXPECTED[0], EXPECTED[1],
                                                               (RED, RED), (RED, RED))
                tap = None
                expected_routes = {}
                timed_transition = []
                tick = lambda: (time.monotonic_ns() // 1_000_000) & MASK
                if copyarea:
                    from native_input_trace import owned_root_xid
                    from xserver_button import _scope as display_scope
                    display = os.environ["DISPLAY"]
                    # The X RECORD resource base has already been verified against
                    # both Win32 HWND/XID pairs and the private Wine process.
                    display_scope(os.environ, owned_root_xid(env), ids[0], (0, 0))
                    a, b = ids
                    tap = copy_scope.enter_context(record_connection(display, lambda *h:
                        FixtureTransport(*h, {a: (160, 120), b: (160, 120)},
                                     exact=(a, b, 60, 40, 60, 40, 32, 32), expected_pid=owners[0])))
                    tap.begin_clock(tick)
                for phase, (expected, label) in enumerate(zip(expected_pixels, labels)):
                    print(f"SYNTH_GDI_PHASE={label}", flush=True)
                    require(tuple(observe.receiver(process, n, require_focus=False) for n in names) ==
                            owners and tuple(map(geometry, names)) == BOUNDS and trace.bound(ids, hwnds),
                            "receiver_changed")
                    if phase:
                        if phase == 1:
                            wait_until(process, lambda: receipt(record, 0)[1], "control_timer_arm_timeout")
                        # Intentionally isolated generated control. The real
                        # game does not insert either delay or timing probe.
                        lo = tick()
                        require(x_image_probe(os.environ["DISPLAY"], BOUNDS, ids) == expected_pixels[phase - 1],
                                "pre_command_pixels_mismatch")
                        if tap is not None and phase == 2:
                            timed_transition.append(Sample(lo, tick(), True))
                            time.sleep(.012)
                        require(tuple(observe.receiver(process, n, require_focus=False) for n in names) ==
                                owners and trace.bound(ids, hwnds), "pre_command_binding_changed")
                        if relay_ready:
                            trace.begin_relay(ids, hwnds, phase)
                        enqueue(control, phase)
                        print(f"SYNTH_GDI_COMMAND={label}:SUBMITTED", flush=True)

                        def api_returned():
                            handles, armed, _, done = receipt(record, phase)
                            require(handles == hwnds and armed, "fixture_identity_changed")
                            return done

                        def api_pending():
                            return "api_receipt_timeout" if receipt(record, phase)[2] else "command_not_received"

                        # Same four-second window for command accepted plus API receipt.
                        wait_until(process, api_returned, api_pending)
                    image = None

                    def pixels_match():
                        nonlocal image
                        image = x_image_probe(os.environ["DISPLAY"], BOUNDS, ids)
                        return image == expected

                    prior = expected_pixels[phase - 1] if phase else None
                    wait_until(process, pixels_match, lambda: pixel_pending(image, expected, prior, phase))
                    # The second observation is a positive stable output control.
                    if tap is not None and phase == 2:
                        time.sleep(.012)
                    lo = tick()
                    require(x_image_probe(os.environ["DISPLAY"], BOUNDS, ids) == expected
                            and trace.bound(ids, hwnds), "pixels_or_binding_unstable")
                    if tap is not None and phase == 2:
                        timed_transition.append(Sample(lo, tick(), False))
                    print(f"SYNTH_GDI_API={label}:VERIFIED", flush=True)
                    if tap is not None and phase:
                        end = time.monotonic() + .3
                        while time.monotonic() < end and not tap.error:
                            tap.pump(.01)
                        observed_routes = dict(sorted(tap.routes.items()))
                        valid = (not observed_routes if phase == 1 else
                                 len(observed_routes) == 1 and next(iter(observed_routes.values())) == 1
                                 if phase == 2 else observed_routes == expected_routes)
                        if tap.error or not valid:
                            state = "invalid" if tap.error else "unmatched"
                            print(f"SYNTH_COPYAREA_ROUTE={label}:{state} "
                                  f"clients={len(tap.owners)} requests={tap.total} "
                                  f"qualified={sum(tap.routes.values())}", flush=True)
                            raise StageError("fixture_transport_unverified")
                        if phase == 2:
                            expected_routes = observed_routes
                            # Only a server drawable copy can prove A→B in its request.
                            # Upload categories carry no source drawable identity.
                            category = next(iter(expected_routes))
                            print(f"SYNTH_TRANSPORT={label}:{category}:VERIFIED", flush=True)
                        else:
                            print(f"SYNTH_TRANSPORT={label}:no_qualified_destination_request:VERIFIED",
                                  flush=True)
                    if relay and phase:
                        status = relay_outcome(trace, process) if relay_ready else "NOT_RUN_CONFIG"
                        relay_statuses.append(status)
                        print(f"SYNTH_GDI_RELAY={label}:{status}", flush=True)
                if tap is not None:
                    tap.finish_clock(tick)
                    copy_scope.close()
                    require(not tap.error and tap.state == "closed" and dict(tap.routes) == expected_routes,
                            "fixture_transport_end_unverified")
                    alignment = tap.alignment(timed_transition)
                    require(alignment == {"status": "calibrated", "unique": {"colored_recovery": 1},
                                          "ambiguous": {}}, "fixture_shm_clock_alignment_unverified")
                    print("SYNTH_TRANSPORT_CLOCK=single_shm_request_between_two_window_samples:VERIFIED",
                          flush=True)
                    # This qualifies only the original request's optional
                    # event flag, not a server completion or visible scanout.
                    require(dict(tap.roi_shm_flags) == {False: 1},
                            "fixture_shm_completion_request_flag_unverified")
                    print("SYNTH_MIT_SHM_COMPLETION_EVENT_REQUEST=not_requested:VERIFIED", flush=True)
                if relay:
                    require(relay_statuses == ["VERIFIED"] * 3, "optional_relay_unverified")
            finally:
                observe.terminate(process)


def self_test():
    import tempfile
    with tempfile.TemporaryDirectory() as root, observe.input_trace(Path(root), "gdi-unit") as r:
        head = b"ready:00010001:00010002\n"
        valid = (head + b"armed\naccepted:1\nphase:1:00010001:1\naccepted:2\nphase:2:00010002:1\n"
                 b"accepted:3\nphase:3:00010001:0\n")
        cases = (
            (head, 0, ((65537, 65538), False, False, False)),
            (head + b"armed\n", 1, ((65537, 65538), True, False, False)),
            (head + b"armed\naccepted:1\n", 1, ((65537, 65538), True, True, False)),
            (valid[:-4], 3, ((65537, 65538), True, True, False)),
            (valid, 3, ((65537, 65538), True, True, True)),
        )
        for data, phase, outcome in cases:
            os.ftruncate(r.fd, 0)
            os.pwrite(r.fd, data, 0)
            require(receipt(r, phase) == outcome, "receipt_control")
        failures = (
            (valid.replace(b"phase:2:00010002", b"phase:2:00010001"), "api_destination_mismatch"),
            (valid.replace(b"phase:3:00010001:0", b"phase:3:00010001:1"), "api_bool_mismatch"),
            (head + b"armed\naccepted:1\napi_dc_unbound\n", "api_dc_unbound"),
            (head + b"armed\ncontrol_phase_rejected\n", "control_phase_rejected"),
            (valid.replace(b"accepted:2", b"accepted:3"), "command_phase_receipt_invalid"),
        )
        for data, code in failures:
            os.ftruncate(r.fd, 0)
            os.pwrite(r.fd, data, 0)
            try:
                receipt(r, 3)
            except RuntimeError as error:
                require(str(error) == code, "receipt_reason_control")
            else:
                raise RuntimeError("invalid receipt accepted")
    with tempfile.TemporaryDirectory() as root, observe.input_trace(Path(root), "gdi-control-unit") as q:
        enqueue(q, 1)
        for bad, reason in ((1, "command_prefix_mismatch"), (3, "command_prefix_mismatch"),
                            (4, "command_phase_out_of_range")):
            try:
                enqueue(q, bad)
            except StageError as error:
                require(str(error) == reason, "command_reason_control")
                require(os.pread(q.fd, 4, 0) == b"1", "invalid_command_modified_file")
            else:
                raise RuntimeError("invalid command was accepted")
        enqueue(q, 2)
        enqueue(q, 3)
        require(os.pread(q.fd, 4, 0) == b"123", "monotone_command_control")
    require(pixel_pending(EXPECTED[0], EXPECTED[1], EXPECTED[0], 1) == "pixels_unchanged",
            "unchanged_pixel_control")
    require(pixel_pending((GREEN, EMPTY), EXPECTED[1], EXPECTED[0], 1) == "pixels_roi_color_unexpected",
            "unexpected_color_control")
    require(pixel_pending((EMPTY, RED), EXPECTED[1], EXPECTED[0], 1) == "pixels_pattern_mismatch",
            "wrong_window_pixel_control")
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
            argv = sys.argv[1:]
            relay = argv[:1] == ["--relay"]
            copyarea = argv[:1] == ["--copyarea"]
            if relay or copyarea:
                argv = argv[1:]
            require(len(argv) == 1, "gdi_arguments")
            run = Path(argv[0]).resolve(strict=True)
            path = (run / "wine-gdi.exe").resolve(strict=True)
            require(path.parent == run and path.is_file(), "fixture executable scope")
            gdi = run / "gdi"
            gdi.mkdir(mode=0o700)
            observe.enable_subreaper()
            collect(gdi, path, relay=relay, copyarea=copyarea)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        print("SYNTH_GDI_API=BLOCKED " +
              (str(error) if type(error) is StageError else type(error).__name__), file=sys.stderr)
        sys.exit(1)
