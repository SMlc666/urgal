#!/usr/bin/env python3
"""Run only disposable, authenticated asset-free Xvfb transport controls."""
from contextlib import ExitStack
import ctypes as c
import os
from pathlib import Path
import re
import secrets
import select
import signal
import stat
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "sr_runtime_observer"))
from opening_a01_batch_pointer_trace import continuous_pointer_trace
from opening_a01_ordinary_batch_ledger import Lease
from opening_escape_stable import Unobserved
from opening_escape_x11 import D, I, XL, bind
from opening_first_route import OwnedOpeningWindow
from opening_letter_route import TARGET
from xrecord_escape import KEY_PRESS, KEY_RELEASE, KeyReceipt
from generated_key_callback_join import AppEdge, joined, key_trace


XVFB = Path("/usr/bin/Xvfb")
THIS = Path(__file__).resolve()
DISPLAY_ENV = ("DISPLAY", "XAUTHORITY", "WAYLAND_DISPLAY", "XAUTHLOCALHOSTNAME")
ASSET_ENV = ("URGAL_SR_DIR", "KOGADO_SR_DIR", "YOSUGA_GAME_DIR", "WINEPREFIX")
EDGES = (4, 5)
PHASE = ["entry"]


def require(ok, label):
    if not ok:
        raise ValueError(label)


def readline(fd, seconds, cap=32):
    deadline = time.monotonic() + seconds
    row = b""
    while len(row) < cap and select.select([fd], [], [], max(0, deadline-time.monotonic()))[0]:
        part = os.read(fd, 1)
        if part == b"\n":
            return row
        if not part:
            break
        row += part
    raise ValueError("fixture_receipt_missing")


def owned_child(proc, image):
    return proc.poll() is None and Path(f"/proc/{proc.pid}/exe").resolve(strict=True) == image


def fingerprint(path):
    inode = path.stat(follow_symlinks=False)
    return inode.st_dev, inode.st_ino, inode.st_uid, inode.st_mode


def stop(proc):
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=2)


def setup_receiver(x, display, keyboard=False):
    def call(name, result, *args):
        fun = getattr(x, name)
        fun.restype, fun.argtypes = result, list(args)
        return fun

    root = x.XDefaultRootWindow(display)
    win = call("XCreateSimpleWindow", XL, D, XL, I, I, c.c_uint, c.c_uint, c.c_uint, XL, XL)(
        display, root, 0, 0, 640, 480, 0, 0, 0x663311)
    atom = call("XInternAtom", XL, D, c.c_char_p, I)(display, b"_NET_WM_PID", 0)
    pid = XL(os.getpid())
    call("XChangeProperty", I, D, XL, XL, XL, I, I, D, I)(display, win, atom, 6, 32, 0, c.byref(pid), 1)
    call("XSelectInput", I, D, XL, c.c_long)(display, win, 3 if keyboard else 12)
    call("XMapWindow", I, D, XL)(display, win)
    call("XSetInputFocus", I, D, XL, I, XL)(display, win, 2, 0)
    call("XWarpPointer", I, D, XL, XL, I, I, c.c_uint, c.c_uint, I, I)(
        display, 0, win, 0, 0, 0, 0, *TARGET)
    x.XSync(display, 0)
    return win, root, call("XNextEvent", I, D, D)


class Button(c.Structure):
    _fields_ = [("type", I), ("serial", XL), ("send_event", I), ("display", D)] + [
        (name, XL) for name in ("window", "root", "subwindow", "time")] + [
        (name, I) for name in ("x", "y", "root_x", "root_y")] + [
        ("state", c.c_uint), ("button", c.c_uint), ("same_screen", I)]


def callback_rows(event, invocation, score):
    # Enter one generated synchronous callback with this exact consumed XNextEvent
    # object. Score/row witnesses are model values, not a game's judgment.
    live = sys._getframe()
    rows = [{"score": score}, {"score": 9}]
    selected, neighbor = rows
    before = neighbor["score"]

    def sample(row):
        require(sys._getframe(1) is live and row is selected and event.type == KEY_PRESS,
                "fixture_callback_frame")
        return invocation, rows.index(row), row["score"]

    pick, slot, prior = sample(selected)
    selected["score"] += 35
    commit, final_slot, after = sample(selected)
    require(slot == final_slot and selected is not neighbor, "fixture_callback_row")
    return invocation, pick, commit, slot, before, neighbor["score"], prior, after


class Mapping(c.Structure):
    _fields_ = [("type", I), ("serial", XL), ("send_event", I), ("display", D),
                ("window", XL), ("request", I), ("first_keycode", I), ("count", I)]


def read_fixture_key(next_event, d, buffer, kind, refresh):
    # A fresh XTEST keyboard can notify its mapping before the first delivery.
    # It is not an edge. Keep the allowance bounded to the first key only.
    for prior in range(3):
        next_event(d, c.byref(buffer))
        e = Button.from_buffer(buffer)
        if e.type != 34:  # Core MappingNotify belongs to XMappingEvent.
            return e
        m = Mapping.from_buffer(buffer)
        require(kind == KEY_PRESS and prior < 2 and not m.send_event and m.display == d
                and m.request in (0, 1), "fixture_key_child_mapping_notify")
        require(refresh(m), "fixture_key_child_keymap_changed")
    raise ValueError("fixture_key_child_mapping_notify")


def key_child(x, xt, d, win, root, next_event):
    event = (c.c_long * 24)()
    code = x.XKeysymToKeycode(d, ord("l"))
    other = x.XKeysymToKeycode(d, ord("k"))
    require(8 <= code <= 255 and 8 <= other <= 255 and code != other, "fixture_keymap")
    base = win & xt.XRecordIdBaseMask(d)
    require(base, "fixture_key_client_base")
    x.XRefreshKeyboardMapping.restype = I
    x.XRefreshKeyboardMapping.argtypes = [c.POINTER(Mapping)]

    def refresh(mapping):
        x.XRefreshKeyboardMapping(c.byref(mapping))
        return (x.XKeysymToKeycode(d, ord("l")), x.XKeysymToKeycode(d, ord("k"))) == (code, other)

    score = 0
    for kind in (KEY_PRESS, KEY_RELEASE):
        e = read_fixture_key(next_event, d, event, kind, refresh)
        require(e.type == kind, "fixture_key_child_edge_kind")
        require(e.window == win and e.root == root and not e.subwindow,
                "fixture_key_child_receiver")
        require(not e.send_event and e.same_screen == 1, "fixture_key_child_flags")
        require(e.state == 0, "fixture_key_child_modifiers")
        require(score == (0 if kind == KEY_PRESS else 35), "fixture_key_child_score")
        if e.button != code:
            # The generated owner can consume an unrelated key, but never score it.
            signal.pause()
            return
        row = callback_rows(e, 1, score) if kind == KEY_PRESS else (0, 0, 0, -1, 9, 9, score, score)
        score = row[-1]
        wire = (base, e.window, e.root, e.button, kind, e.time, *row)
        os.write(1, (" ".join(map(str, wire)) + "\n").encode("ascii"))


def child(display, rejected, keyboard=False):
    x, xt = bind()
    d = x.XOpenDisplay(display.encode("ascii"))
    if rejected:
        if d:
            x.XCloseDisplay(d)
        require(not d, "empty_cookie_admitted")
        return
    require(d, "fixture_open")
    try:
        win, root, next_event = setup_receiver(x, d, keyboard)
        os.write(1, f"{win}\n".encode("ascii"))
        if keyboard:
            key_child(x, xt, d, win, root, next_event)
            signal.pause()
            return
        event = (c.c_long * 24)()
        for i in range(10):
            next_event(d, c.byref(event))
            e = Button.from_buffer(event)
            require(e.type == EDGES[i%2] and not e.send_event
                    and e.window == win and e.root == root and not e.subwindow
                    and (e.x, e.y) == (e.root_x, e.root_y) == TARGET
                    and e.button == 1 and e.same_screen == 1 and e.state == (256 if i%2 else 0),
                    "fixture_wrong_event")
            os.write(1, f"ACK {i+1} {e.type}\n".encode("ascii"))
        # Keep receiver PID, focus and exact window alive through the seal.
        signal.pause()
    finally:
        x.XCloseDisplay(d)


def drive(display, verify, receiver, trace, negative):
    """The only fixture driver. Never runs before dedicated ownership proof."""
    require(verify(), "fixture_lease_lost")
    x, xt = bind()
    fake = xt.XTestFakeButtonEvent
    fake.restype, fake.argtypes = I, [D, c.c_uint, I, XL]
    d = x.XOpenDisplay(display.encode("ascii"))
    require(d, "fixture_driver_open")
    try:
        require(xt.XTestQueryExtension(d, *(c.byref(I()) for _ in range(4))), "fixture_no_xtest")
        for i in range(2 if negative else 10):
            require(verify(), "fixture_lease_lost")
            if not negative:
                trace.arm((KEY_PRESS, KEY_RELEASE)[i%2])
                # Disambiguate two server ticks, not a product/display delay.
                time.sleep(.004)
            require(fake(d, 1, int(i%2 == 0), 0), "fixture_send")
            x.XSync(d, 0)  # Receiver/tap still independently prove delivery.
            if not negative:
                trace.receive()
            require(readline(receiver.stdout.fileno(), 2) == f"ACK {i+1} {EDGES[i%2]}".encode("ascii"),
                    "fixture_receipt_wrong")
            if not negative and i%2:
                prefix = trace.prefix()
                require(trace.verifies(prefix) and not prefix.sealed and len(prefix.deliveries) == i+1,
                        "fixture_prefix")
    finally:
        x.XCloseDisplay(d)


def app_edge(fd):
    wire = readline(fd, 2, 128)
    require(re.fullmatch(rb"[0-9]{1,10}(?: -?[0-9]{1,10}){13}", wire), "fixture_key_wire")
    base, win, root, code, kind, tick, *values = map(int, wire.split())
    return AppEdge(KeyReceipt(base, win, root, code, kind, tick), *values)


def drive_key(display, verify, receiver, trace, negative):
    require(verify(), "fixture_key_lease")
    x, xt = bind()
    d = x.XOpenDisplay(display.encode("ascii"))
    require(d, "fixture_driver_open")
    try:
        require(xt.XTestQueryExtension(d, *(c.byref(I()) for _ in range(4))), "fixture_no_xtest")
        code = x.XKeysymToKeycode(d, ord("k" if negative else "l"))
        require(8 <= code <= 255 and (code == trace.code) is not negative, "fixture_keymap")
        rows = []
        for kind in (KEY_PRESS, KEY_RELEASE):
            require(verify(), "fixture_key_lease")
            trace.expect(kind)
            trace.authorize_fixture_send()
            require(verify() and xt.XTestFakeKeyEvent(d, code, kind == KEY_PRESS, 0), "fixture_send")
            x.XSync(d, 0)
            if negative:
                try:
                    trace.take()
                except Unobserved as exc:
                    require(str(exc) == "fixture_key_delivery", "fixture_key_wrong_negative")
                    return
                raise ValueError("fixture_key_negative_admitted")
            trace.take()
            rows.append(app_edge(receiver.stdout.fileno()))
        sealed = trace.finish()
        require(joined(True, sealed, tuple(rows)), "fixture_key_join")
    finally:
        x.XCloseDisplay(d)


def run(directory, negative, keyboard=False):
    number = str(1800 + secrets.randbelow(8000))
    lock, socket = Path(f"/tmp/.X{number}-lock"), Path(f"/tmp/.X11-unix/X{number}")
    require(not os.path.lexists(lock) and not os.path.lexists(socket), "fixture_display_occupied")
    display = f":{number}"
    cookie, empty = directory / "cookie", directory / "empty"
    for file in (cookie, empty):
        file.touch(mode=0o600, exist_ok=False)
    PHASE[0] = "cookie"
    subprocess.run(["/usr/bin/xauth", "-q", "-f", str(cookie), "source", "-"],
                   input=f"add {display} MIT-MAGIC-COOKIE-1 {secrets.token_hex(16)}\n",
                   text=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                   timeout=3, check=True)
    env = dict(os.environ, DISPLAY=display, XAUTHORITY=str(cookie))
    old = {k: os.environ.get(k) for k in (DISPLAY_ENV[0], DISPLAY_ENV[1])}
    xbin, py = XVFB.resolve(strict=True), Path(sys.executable).resolve(strict=True)
    with ExitStack() as stack:
        PHASE[0] = "display_start"
        # -displayfd suppresses Xorg's lock file. Its normal readiness
        # notification does not; still prove PID, lock, socket and cookie.
        ready = False

        def notified(_signal, _frame):
            nonlocal ready
            ready = True

        previous = signal.signal(signal.SIGUSR1, notified)
        try:
            server = subprocess.Popen(
                ["/bin/sh", "-c", 'trap "" USR1; exec "$@"', "xvfb-fixture",
                 str(xbin), display, "-nolisten", "tcp", "-noreset", "-auth", str(cookie),
                 "-screen", "0", "640x480x24"],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            stack.callback(stop, server)
            deadline = time.monotonic() + 8
            while not ready and server.poll() is None and time.monotonic() < deadline:
                time.sleep(.02)
            require(ready and server.poll() is None, "fixture_display_ready")
        finally:
            signal.signal(signal.SIGUSR1, previous)
        PHASE[0] = "display_files"
        require(all(os.path.lexists(path) for path in (cookie, socket, lock)),
                "fixture_missing_display_file")
        server_cookie, server_socket, server_lock = map(fingerprint, (cookie, socket, lock))
        require(stat.S_ISREG(server_cookie[3]) and server_cookie[2] == os.getuid()
                and stat.S_IMODE(server_cookie[3]) == 0o600
                and stat.S_ISSOCK(server_socket[3]) and server_socket[2] == os.getuid()
                and stat.S_ISREG(server_lock[3]) and server_lock[2] == os.getuid(), "fixture_file_owner")

        def server_owns():
            return (owned_child(server, xbin) and fingerprint(lock) == server_lock
                    and fingerprint(socket) == server_socket and fingerprint(cookie) == server_cookie
                    and lock.read_bytes().strip() == str(server.pid).encode("ascii"))

        require(server_owns(), "fixture_server_owner")
        env["POINTER_FIXTURE_SERVER_PID"] = str(server.pid)
        PHASE[0] = "empty_cookie_control"
        subprocess.run([sys.executable, "-B", str(THIS), "--empty-test", display],
                       env=dict(env, XAUTHORITY=str(empty)), stdin=subprocess.DEVNULL,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=3, check=True)
        require(server_owns(), "fixture_server_owner")
        PHASE[0] = "receiver_start"
        app = subprocess.Popen([sys.executable, "-B", str(THIS), "--key-receiver" if keyboard else "--receiver", display],
                               env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, bufsize=0)
        stack.callback(app.stdout.close)
        stack.callback(stop, app)
        xid = readline(app.stdout.fileno(), 3)
        require(re.fullmatch(rb"[1-9][0-9]{0,9}", xid) and server_owns() and owned_child(app, py),
                "fixture_receiver_owner")
        os.environ.update(DISPLAY=display, XAUTHORITY=str(cookie))
        for key, value in old.items():
            if value is None:
                stack.callback(os.environ.pop, key, None)
            else:
                stack.callback(os.environ.__setitem__, key, value)
        PHASE[0] = "receiver_bind"
        window = OwnedOpeningWindow(display, int(xid), 24, "port", app.pid, exact_focus=True)
        lease = Lease("port", object(), window, object())

        def fixture(row):
            return row is lease and server_owns()

        def receiver(row):
            return row is lease and owned_child(app, py) and window.expected_pid == app.pid

        PHASE[0] = "record_start"
        if keyboard:
            def verify():
                return fixture(lease) and receiver(lease)
            with key_trace(window, lease, verify) as trace:
                drive_key(display, verify, app, trace, negative)
            require(server.poll() is None and app.poll() is None, "fixture_child_died_before_close")
            return
        with continuous_pointer_trace(window, lease, pairs=5,
                                      verify_fixture=fixture, verify_receiver=receiver) as tap:
            PHASE[0] = "initial_marker"
            before = tap.prefix()
            require(tap.verifies(before) and not before.deliveries, "fixture_start_marker")
            if not negative:
                print("GENERATED_XRECORD_START_AND_MARKER=PASS", flush=True)
            PHASE[0] = "unarmed_deliveries" if negative else "armed_deliveries"
            drive(display, lambda: fixture(lease) and receiver(lease), app, tap, negative)
            PHASE[0] = "unarmed_refusal" if negative else "record_end"
            if negative:
                try:
                    tap.prefix()
                except Unobserved as exc:
                    require(str(exc) == "batch_trace_unexpected" and not tap.verifies(before),
                            "fixture_extra_not_rejected_at_delivery")
                else:
                    raise ValueError("fixture_extra_accepted")
            else:
                after = tap.seal()
                require(tap.verifies(after) and after.sealed and len(after.deliveries) == 10,
                        "fixture_end")
        require(server.poll() is None and app.poll() is None, "fixture_child_died_before_close")


def terminate(_signum, _frame):
    raise SystemExit(2)


def main():
    # Internal children can only be pointed at the exact environment written
    # by the parent; this entry point never falls back to an ambient display.
    if len(sys.argv) == 3 and sys.argv[1] in ("--receiver", "--empty-test", "--key-receiver"):
        PHASE[0] = "child_preflight"
        display = sys.argv[2]
        require(re.fullmatch(r":[1-9][0-9]{3}", display) and display == os.environ.get("DISPLAY")
                and Path(os.environ.get("XAUTHORITY", "")).is_absolute(), "fixture_child_arguments")
        serverpid = os.environ.get("POINTER_FIXTURE_SERVER_PID", "")
        auth = Path(os.environ["XAUTHORITY"])
        parent = os.getppid()
        require(re.fullmatch(r"[1-9][0-9]{0,9}", serverpid)
                and auth.parent.name.startswith("urgal-xrecord-proof-")
                and auth.name == ("empty" if sys.argv[1] == "--empty-test" else "cookie")
                and auth.parent.stat(follow_symlinks=False).st_uid == os.getuid()
                and stat.S_IMODE(auth.parent.stat(follow_symlinks=False).st_mode) == 0o700
                and Path(f"/proc/{serverpid}/exe").resolve(strict=True) == XVFB.resolve(strict=True)
                and (b"PPid:\t" + str(parent).encode("ascii")) in
                    Path(f"/proc/{serverpid}/status").read_bytes().splitlines()
                and Path(f"/tmp/.X{display[1:]}-lock").read_bytes().strip() == serverpid.encode("ascii"),
                "fixture_child_server")
        PHASE[0] = "child_connect"
        child(display, sys.argv[1] == "--empty-test", sys.argv[1] == "--key-receiver")
        return
    keyboard = sys.argv[1:] == ["--key-callback"]
    require((len(sys.argv) == 1 or keyboard) and not any(os.environ.get(k) for k in DISPLAY_ENV + ASSET_ENV),
            "fixture_ambient_environment")
    print("ORIGINAL_GAME_AND_PROTECTED_ROUTE=NOT_RUN", flush=True)
    signal.signal(signal.SIGTERM, terminate)
    for negative in (False, True):
        with tempfile.TemporaryDirectory(prefix="urgal-xrecord-proof-") as root:
            run(Path(root).resolve(), negative, keyboard)
        if keyboard:
            print("GENERATED_XRECORD_WRONG_KEY_REJECT=PASS" if negative else
                  "GENERATED_XRECORD_KEY_CALLBACK_AND_END=PASS", flush=True)
            continue
        print("GENERATED_XRECORD_UNARMED_REJECT=PASS" if negative else
              "GENERATED_XRECORD_FIVE_BUTTON1_PAIRS_AND_END=PASS", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, ValueError, TypeError, c.ArgumentError, subprocess.SubprocessError) as exc:
        label = str(exc)
        scope = {"input_scope", "wrong_focus", "wrong_window_owner", "not_test_xvfb",
                 "not_test_geometry", "window_moved", "wrong_fullscreen_target", "bad_target"}
        if label not in scope and not re.fullmatch(r"(?:fixture|batch_trace|record)_[0-9a-z_]{1,54}", label):
            label = "fixture_transport_or_setup"
        kind = ("subprocess" if isinstance(exc, subprocess.SubprocessError) else
                "os" if isinstance(exc, OSError) else
                "abi" if isinstance(exc, (TypeError, c.ArgumentError)) else "invalid")
        print(f"GENERATED_XRECORD=UNQUALIFIED stage={PHASE[0]} kind={kind} reason={label}",
              file=sys.stderr, flush=True)
        raise SystemExit(1) from None
