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
from opening_escape_stable import Acquired, Interval, Unobserved
from opening_escape_x11 import bind, observe, record_scope
from opening_letter_route import Bracket, State, TARGET, measure
from opening_letter_x11 import ALBUM_ENTRY, ALBUM_EXIT, BUTTON1_MASK, actuate
from opening_first_route import OwnedOpeningWindow

D, U, I = c.c_void_p, c.c_ulong, c.c_int


class KeyEvent(c.Structure):
    _fields_ = [("type", I), ("serial", U), ("send_event", I), ("display", D)] + [
        (name, U) for name in ("window", "root", "subwindow", "time")] + [
        (name, I) for name in ("x", "y", "root_x", "root_y")] + [
        ("state", c.c_uint), ("code", c.c_uint), ("same_screen", I)]


class Event(c.Union):
    _fields_ = [("raw", c.c_long * 24), ("key", KeyEvent)]


def child(mouse=False, target=TARGET):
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
        x.XSelectInput(d, win, 12 if mouse else 3)
        x.XMapWindow(d, win)
        gc = x.XCreateGC(d, win, 0, None)
        code = 1 if mouse else x.XKeysymToKeycode(d, 0xff1b)
        x.XSync(d, 0)
        os.write(1, b"FIXTURE_READY\n")

        def paint(stage):
            if mouse:
                x.XSetForeground(d, gc, 0x444444)
                x.XFillRectangle(d, win, gc, 0, 0, 640, 480)
                x.XSetForeground(d, gc, 0xf5f5f5)
                if stage == 0:
                    x.XFillRectangle(d, win, gc, 524, 76, 12, 8)
                if stage >= 2:
                    x.XFillRectangle(d, win, gc, 62, 123, 5, 5)
                x.XSync(d, 0)
                return
            x.XSetForeground(d, gc, 0xb4b4b4 if stage == 0 else 0x787878)
            x.XFillRectangle(d, win, gc, 0, 0, 640, 480)
            if stage:
                x.XSetForeground(d, gc, 0xebebeb)
                x.XFillRectangle(d, win, gc, (30, 75, 136, 206)[stage-1], 106, 76, 15)
                if stage == 4:
                    x.XFillRectangle(d, win, gc, 306, 360, 98, 19)
            x.XSync(d, 0)

        stage = 0 if mouse else -1
        if mouse:
            paint(0)
        began = None
        released = False
        ignored = 0
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            while x.XPending(d):
                event = Event()
                x.XNextEvent(d, c.byref(event))
                key = event.key
                first = 4 if mouse else 2
                if key.type not in (first, first+1):
                    # Key mapping/protocol notifications may precede the
                    # fixed gesture; they are not application key receipt.
                    ignored += 1
                    if ignored > 32:
                        raise ValueError("fixture_event_spam")
                    continue
                expected_state = BUTTON1_MASK if mouse and key.type == first+1 else 0
                if (key.window != win or key.code != code or key.send_event or key.state != expected_state
                        or (mouse and (key.x, key.y) != target)):
                    raise ValueError("fixture_wrong_edge")
                if key.type == first and began is None:
                    began = time.monotonic()
                    os.write(1, b"RECEIVER_KEYDOWN\n")
                elif key.type == first+1 and began is not None and not released:
                    released = True
                    os.write(1, b"RECEIVER_KEYUP\n")
                else:
                    raise ValueError("fixture_duplicate_edge")
            elapsed = 0 if began is None else time.monotonic()-began
            if mouse:
                now = 0 if began is None else 1 if elapsed < .155 else 2
            else:
                # Deliberately hold the second moving row before resuming.
                now = sum(elapsed >= edge for edge in (.055, .110, .400, .455))
            if stage != now:
                stage = now
                paint(stage)
            time.sleep(.006)
    finally:
        x.XCloseDisplay(d)


def prove_cleanup(window, approve, sample, held):
    """On the generated display only, drop focus after the held image."""
    x11, _ = bind()
    focus = x11.XSetInputFocus
    focus.restype, focus.argtypes = I, [D, U, I, U]
    control = x11.XOpenDisplay(window.display.encode("ascii"))
    if not control:
        raise ValueError("fixture_display")
    count = 0
    try:
        def lose_focus():
            nonlocal count
            held()
            count += 1
            focus(control, 1, 0, 0)  # PointerRoot, no replacement target.
            x11.XSync(control, 0)

        try:
            actuate(window, approve, obs.STOP.checkpoint, sample,
                    target=ALBUM_EXIT, verify_held=lose_focus)
        except Unobserved as exc:
            if str(exc) != "input_scope" or count != 1:
                raise
        else:
            raise ValueError("fixture_lost_focus_scored")

        # The recovery up may reach the generated receiver via the server's
        # implicit button grab. It must clear state but cannot score a pair.
        root = x11.XDefaultRootWindow(control)
        actual, child = U(), U()
        mask = c.c_uint()
        if (not x11.XQueryPointer(control, root, c.byref(actual), c.byref(child),
                                   *(c.byref(I()) for _ in range(4)), c.byref(mask))
                or actual.value != root or mask.value):
            raise ValueError("fixture_cleanup_button_stuck")
    finally:
        x11.XCloseDisplay(control)


def run(root, mouse=False, target=TARGET, *, focus_loss=False):
    obs.enable_subreaper()
    with obs.isolated_display(root, 24), ExitStack() as stack:
        receipt = root/"receiver"
        diagnosis = root/"receiver-diagnostic"
        fd = stack.enter_context(receipt.open("x+b"))
        err = stack.enter_context(diagnosis.open("x+b"))
        arg = ("album-entry" if target == ALBUM_ENTRY else
               "album-exit" if target == ALBUM_EXIT else "mouse" if mouse else None)
        proc = subprocess.Popen([sys.executable, "-B", __file__, "child", *([arg] if arg else [])],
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
            print("SYNTHETIC_ESCAPE_BIND=" + obs.fixture_binding_failure(proc, fd.fileno()), flush=True)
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
            if mouse:
                record_scope(window)
                window.command("mousemove", *map(str, target))
                record_scope(window)

                def sample():
                    begin = time.monotonic_ns()
                    image = window.grab().convert("L")
                    end = time.monotonic_ns()
                    if image.getpixel((524, 76)) >= 220:
                        state = State(230, "wait", (520, 72))
                    else:
                        state = State(250, "reveal", glyphs=int(image.getpixel((62,123)) >= 220))
                    return Bracket(Acquired(Interval(begin,end), image), state, state)

                def held():
                    # The receiver has processed down and painted away the
                    # wait icon while Button1 is still physically down.
                    if sample().before.pc != 250:
                        raise ValueError("fixture_held_button_missing")

                if focus_loss:
                    prove_cleanup(window, sample, sample, held)
                    # Wait beyond the child polling period to prove no
                    # additional down/up gesture was queued.
                    time.sleep(.12)
                    events = receipt.read_bytes().splitlines()
                    if events not in ([b"FIXTURE_READY", b"RECEIVER_KEYDOWN"],
                                      [b"FIXTURE_READY", b"RECEIVER_KEYDOWN", b"RECEIVER_KEYUP"]):
                        raise ValueError("fixture_duplicate_edge")
                    if b"fixture_duplicate_edge" in diagnosis.read_bytes():
                        raise ValueError("fixture_duplicate_edge")
                    print("SYNTHETIC_ALBUM_EXIT_FOCUS_LOSS=REJECTED CLEANUP=VERIFIED", flush=True)
                    return

                before, (down, up), captures = actuate(window, sample, obs.STOP.checkpoint, sample,
                    target=target, verify_held=held if target == ALBUM_EXIT else None)
                deadline = time.monotonic() + .24
                while time.monotonic() < deadline:
                    captures.append(sample())
                    time.sleep(.012)
                score = measure(before, down, up, captures, port=True)
                record_scope(window)
            else:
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
                or (mouse and score["status"] != "OBSERVED")
                or (not mouse and (score["distinct_motion"] < 3 or score["settled_samples"] < 4
                                   # Do not turn a busy runner into a false animation failure.
                                   or score["cadence"]["status"] not in
                                   ("LONG_REPEAT_OBSERVED", "COVERAGE_SPARSE")))):
            raise ValueError("fixture_receipt_missing")
        tag = ("SYNTHETIC_ALBUM_ENTRY_BUTTON" if target == ALBUM_ENTRY else
               "SYNTHETIC_ALBUM_EXIT_BUTTON" if target == ALBUM_EXIT else
               "SYNTHETIC_LETTER_BUTTON" if mouse else "SYNTHETIC_ESCAPE_X11")
        print(tag + "=PASS APP_RECEIVER=PASS", flush=True)
        if not mouse:
            print("SYNTHETIC_ESCAPE_CADENCE=" + score["cadence"]["status"], flush=True)


if __name__ == "__main__":
    import signal
    signal.signal(signal.SIGTERM, obs.interrupted)
    try:
        if sys.argv[1:] == ["child"]:
            child()
        elif sys.argv[1:] == ["child", "mouse"]:
            child(mouse=True)
        elif len(sys.argv) == 3 and sys.argv[2] in ("album-entry", "album-exit", "album-exit-focus-loss"):
            target = ALBUM_ENTRY if sys.argv[2] == "album-entry" else ALBUM_EXIT
            if sys.argv[1] == "child":
                child(mouse=True,target=target)
            else:
                run(Path(sys.argv[1]),mouse=True,target=target,
                    focus_loss=sys.argv[2]=="album-exit-focus-loss")
        elif len(sys.argv) == 3 and sys.argv[2] == "mouse":
            run(Path(sys.argv[1]), mouse=True)
        elif len(sys.argv) == 2:
            run(Path(sys.argv[1]))
        else:
            raise ValueError("arguments")
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as err:
        reason = str(err)
        print(("SYNTHETIC_LETTER_BUTTON" if sys.argv[-1] == "mouse" else "SYNTHETIC_ESCAPE_X11")
              + "=NOT_RUN reason=" + (reason if reason in {
            "fixture_display", "fixture_unbound", "fixture_baseline_missing", "fixture_receipt_missing",
            "fixture_wrong_edge", "fixture_duplicate_edge", "fixture_event_spam",
            "fixture_held_button_missing", "fixture_lost_focus_scored", "fixture_cleanup_button_stuck",
            "input_scope", "keymap_unverified", "record_unavailable", "record_unverified",
            "record_not_server_event", "record_bad_packet", "record_wrong_client", "record_wrong_key",
            "record_wrong_receiver", "record_key_modifier", "record_sequence_unverified",
            "record_down_not_delivered", "record_up_not_delivered",
            "input_send", "input_or_baseline", "capture_clock", "capture_length",
            "no_stable_panel", "motion_unobserved", "first_row_unobserved",
            "record_wrong_button", "record_button_modifier", "button_state_unverified",
            "input_clock", "background_changed", "reveal_unbracketed", "first_ink_unobserved",
            "target_wait_unverified", "target_cell_not_blank", "first_cell_unverified"} else "environment"), file=sys.stderr)
        sys.exit(2)
