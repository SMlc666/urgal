"""Real Xvfb and generated receiver for the Esc delivery/panel checker."""
from contextlib import ExitStack
import ctypes as c
import os
from pathlib import Path
import subprocess
import sys
import time

OBS = Path(__file__).resolve().parent
sys.path.insert(0, str(OBS.parent/"sr_runtime_observer"))

import observe as obs
from opening_escape_stable import Acquired, Interval
from opening_escape_x11 import bind, observe
from opening_first_route import OwnedOpeningWindow

D, U, I = c.c_void_p, c.c_ulong, c.c_int


class KeyEvent(c.Structure):
    _fields_ = [("type", I), ("serial", U), ("send_event", I), ("display", D)] + [
        (name, U) for name in ("window", "root", "subwindow", "time")] + [
        (name, I) for name in ("x", "y", "root_x", "root_y")] + [
        ("state", c.c_uint), ("code", c.c_uint), ("same_screen", I)]


class Event(c.Union):
    _fields_ = [("raw", c.c_long * 24), ("key", KeyEvent)]


def child():
    x, _ = bind()
    calls = {
        "XCreateSimpleWindow": (U, [D, U, I, I, c.c_uint, c.c_uint, c.c_uint, U, U]),
        "XStoreName": (I, [D, U, c.c_char_p]),
        "XInternAtom": (U, [D, c.c_char_p, I]),
        "XChangeProperty": (I, [D, U, U, U, I, I, D, I]),
        "XSelectInput": (I, [D, U, c.c_long]),
        "XMapWindow": (I, [D, U]),
        "XCreateGC": (D, [D, U, U, D]),
        "XSetForeground": (I, [D, D, U]),
        "XFillRectangle": (I, [D, U, D, I, I, c.c_uint, c.c_uint]),
        "XPending": (I, [D]),
        "XNextEvent": (I, [D, c.POINTER(Event)]),
    }
    for name, (result, args) in calls.items():
        fun = getattr(x, name)
        fun.restype, fun.argtypes = result, args
    d = x.XOpenDisplay(None)
    if not d:
        raise ValueError("fixture_display")
    try:
        root = x.XDefaultRootWindow(d)
        win = x.XCreateSimpleWindow(d, root, 0, 0, 640, 480, 0, 0, 0xb4b4b4)
        pid = U(os.getpid())
        x.XStoreName(d, win, b"Urgal Escape synthetic control")
        x.XChangeProperty(d, win, x.XInternAtom(d, b"_NET_WM_PID", 0),
                          x.XInternAtom(d, b"CARDINAL", 0), 32, 0, c.byref(pid), 1)
        x.XSelectInput(d, win, 3)
        x.XMapWindow(d, win)
        gc = x.XCreateGC(d, win, 0, None)
        code = x.XKeysymToKeycode(d, 0xff1b)
        x.XSync(d, 0)
        os.write(1, b"FIXTURE_READY\n")

        def paint(stage):
            x.XSetForeground(d, gc, 0xb4b4b4 if stage == 0 else 0x787878)
            x.XFillRectangle(d, win, gc, 0, 0, 640, 480)
            if stage:
                x.XSetForeground(d, gc, 0xebebeb)
                x.XFillRectangle(d, win, gc, (30, 75, 136, 206)[stage-1], 106, 76, 15)
                if stage == 4:
                    x.XFillRectangle(d, win, gc, 306, 360, 98, 19)
            x.XSync(d, 0)

        stage = -1
        began = None
        released = False
        ignored = 0
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            while x.XPending(d):
                event = Event()
                x.XNextEvent(d, c.byref(event))
                key = event.key
                if key.type not in (2, 3):
                    # Key mapping/protocol notifications may precede the
                    # fixed gesture; they are not application key receipt.
                    ignored += 1
                    if ignored > 32:
                        raise ValueError("fixture_event_spam")
                    continue
                if key.window != win or key.code != code or key.send_event or key.state != 0:
                    raise ValueError("fixture_wrong_edge")
                if key.type == 2 and began is None:
                    began = time.monotonic()
                    os.write(1, b"RECEIVER_KEYDOWN\n")
                elif key.type == 3 and began is not None and not released:
                    released = True
                    os.write(1, b"RECEIVER_KEYUP\n")
                else:
                    raise ValueError("fixture_duplicate_edge")
            elapsed = 0 if began is None else time.monotonic()-began
            now = 0 if elapsed < .055 else min(4, int((elapsed-.055)/.095)+1)
            if stage != now:
                stage = now
                paint(stage)
            time.sleep(.006)
    finally:
        x.XCloseDisplay(d)


def run(root):
    obs.enable_subreaper()
    with obs.isolated_display(root, 24), ExitStack() as stack:
        receipt = root/"receiver"
        diagnosis = root/"receiver-diagnostic"
        fd = stack.enter_context(receipt.open("x+b"))
        err = stack.enter_context(diagnosis.open("x+b"))
        proc = subprocess.Popen([sys.executable, "-B", __file__, "child"],
                                stdin=subprocess.DEVNULL, stdout=fd, stderr=err,
                                start_new_session=True)
        stack.callback(obs.terminate, proc)
        until = time.monotonic() + 5
        xid = None
        while time.monotonic() < until and obs.leader_running(proc):
            obs.STOP.checkpoint()
            match = obs.command(["xdotool", "search", "--onlyvisible", "--pid", str(proc.pid)])
            if match.returncode == 0 and match.stdout.strip().isdecimal():
                xid = int(match.stdout.strip())
                break
            time.sleep(.02)
        if xid is None:
            raise ValueError("fixture_unbound")
        obs.command(["xdotool", "windowfocus", "--sync", str(xid)]).check_returncode()
        window = OwnedOpeningWindow(os.environ["DISPLAY"], xid, 24, "port", proc.pid, exact_focus=True)

        def approve():
            window.check()
            begin = time.monotonic_ns()
            image = window.grab().convert("L")
            end = time.monotonic_ns()
            if image.histogram()[180] != 640*480:
                raise ValueError("fixture_baseline_missing")
            return Acquired(Interval(begin, end), image)

        try:
            score = observe(window, approve, obs.STOP.checkpoint)
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
            # Report fixture-only receipt presence, never raw transport data.
            with receipt.open("rb") as witness:
                observed = set(witness.read(256).splitlines())
            print("SYNTHETIC_ESCAPE_RECEIVER ready=%d down=%d up=%d" % tuple(
                line in observed for line in (b"FIXTURE_READY", b"RECEIVER_KEYDOWN", b"RECEIVER_KEYUP")),
                  flush=True)
            err.seek(0)
            clue = err.read(160).decode("ascii", "replace").strip()
            for reason in ("fixture_wrong_edge", "fixture_duplicate_edge", "fixture_event_spam"):
                if clue == "SYNTHETIC_ESCAPE_X11=NOT_RUN reason=" + reason:
                    print("SYNTHETIC_ESCAPE_RECEIVER_STATUS=" + reason, flush=True)
            raise
        if (receipt.read_bytes().splitlines() != [b"FIXTURE_READY", b"RECEIVER_KEYDOWN", b"RECEIVER_KEYUP"]
                or score["distinct_motion"] < 3 or score["settled_samples"] < 4):
            raise ValueError("fixture_receipt_missing")
        print("SYNTHETIC_ESCAPE_X11=PASS APP_RECEIVER=PASS", flush=True)


if __name__ == "__main__":
    import signal
    signal.signal(signal.SIGTERM, obs.interrupted)
    try:
        if sys.argv[1:] == ["child"]:
            child()
        elif len(sys.argv) == 2:
            run(Path(sys.argv[1]))
        else:
            raise ValueError("arguments")
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as err:
        reason = str(err)
        print("SYNTHETIC_ESCAPE_X11=NOT_RUN reason=" + (reason if reason in {
            "fixture_display", "fixture_unbound", "fixture_baseline_missing", "fixture_receipt_missing",
            "fixture_wrong_edge", "fixture_duplicate_edge", "fixture_event_spam",
            "input_scope", "keymap_unverified", "record_unavailable", "record_unverified",
            "record_not_server_event", "record_bad_packet", "record_wrong_client", "record_wrong_key",
            "record_wrong_receiver", "record_key_modifier", "record_sequence_unverified",
            "record_down_not_delivered", "record_up_not_delivered",
            "input_send", "input_or_baseline", "capture_clock", "capture_length",
            "no_stable_panel", "motion_unobserved", "first_row_unobserved"} else "environment"), file=sys.stderr)
        sys.exit(2)
