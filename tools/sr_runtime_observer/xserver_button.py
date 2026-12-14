"""One private, read-only XQueryPointer helper for the native input diagnostic."""

import ctypes as c
import os
from pathlib import Path
import re
import select
import stat
import subprocess
import sys
import time


OFF_DOWN_OFF = "OFF_DOWN_OFF"
NOT_OBSERVED = "NOT_OBSERVED"
UNAVAILABLE = "UNAVAILABLE"
STATES = {OFF_DOWN_OFF, NOT_OBSERVED, UNAVAILABLE}
BUTTON1 = 1 << 8


def _scope(env, root, xid, point, parent=None):
    if (not re.fullmatch(r":[1-9][0-9]{0,4}", env.get("DISPLAY", ""))
            or not 0 < root <= 0xFFFFFFFF or not 0 < xid <= 0xFFFFFFFF
            or root == xid or not 0 <= point[0] < 640 or not 0 <= point[1] < 480
            or (parent is not None and (parent in (root, xid) or not 0 < parent <= 0xFFFFFFFF))):
        raise ValueError("unverified X query scope")
    authority = Path(env.get("XAUTHORITY", ""))
    if not authority.is_absolute():
        raise ValueError("unverified X authority")
    st = authority.lstat()
    if st.st_uid != os.getuid() or not stat.S_ISREG(st.st_mode) or st.st_mode & 0o077:
        raise ValueError("unverified X authority")
    return {"DISPLAY": env["DISPLAY"], "XAUTHORITY": str(authority), "LC_ALL": "C"}


def _decode(root, xid, point, same_screen, returned_root, child, x, y, mask):
    if not same_screen or returned_root != root or child != xid or (x, y) != point:
        return None
    return bool(mask & BUTTON1)


def _query_owned(query, root, xid, parent):
    state = query(root, parent or xid)
    if parent and state is not None and query(parent, xid) is not state:
        return None
    return state


def _child(args):
    root, xid, x, y, parent = map(int, args)
    parent = parent or None
    _scope(os.environ, root, xid, (x, y), parent)
    api = c.CDLL("libX11.so.6")
    dpy, window, coord = c.c_void_p, c.c_ulong, c.c_int
    api.XOpenDisplay.argtypes = [c.c_char_p]
    api.XOpenDisplay.restype = dpy
    api.XCloseDisplay.argtypes = [dpy]
    api.XDefaultRootWindow.argtypes = [dpy]
    api.XDefaultRootWindow.restype = window
    api.XQueryPointer.argtypes = [dpy, window] + [c.POINTER(window)]*2 + [c.POINTER(coord)]*4 + [
        c.POINTER(c.c_uint)]
    api.XQueryPointer.restype = c.c_int
    display = api.XOpenDisplay(None)
    if not display:
        return
    try:
        if api.XDefaultRootWindow(display) != root:
            return
        def query(target, expected_child):
            rr, child = window(), window()
            rx, ry, wx, wy = coord(), coord(), coord(), coord()
            mask = c.c_uint()
            same = api.XQueryPointer(display, target, c.byref(rr), c.byref(child), c.byref(rx),
                                     c.byref(ry), c.byref(wx), c.byref(wy), c.byref(mask))
            return _decode(root, expected_child, (x, y), same, rr.value, child.value, rx.value, ry.value,
                           mask.value)

        for _ in range(64):
            if os.read(0, 1) != b"q":
                return
            state = _query_owned(query, root, xid, parent)
            os.write(1, b"?" if state is None else b"1" if state else b"0")
    finally:
        api.XCloseDisplay(display)


class XButtonWitness:
    """A time-bounded witness, independent of Wine events and Win32 receipt."""

    def __init__(self, env, root, xid, point, *, parent=None):
        self._args = env, root, xid, point, parent
        self._proc = None
        self._dead = False
        self._states = [None, None, None]

    def __enter__(self):
        try:
            env, root, xid, point, parent = self._args
            env = _scope(env, root, xid, point, parent)
            self._proc = subprocess.Popen(
                [sys.executable, "-I", "-B", __file__, *(str(i) for i in (root, xid, *point, parent or 0))],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                env=env, bufsize=0, close_fds=True, start_new_session=True,
            )
            os.set_blocking(self._proc.stdin.fileno(), False)
            os.set_blocking(self._proc.stdout.fileno(), False)
        except (OSError, ValueError):
            self._dead = True
        return self

    def __exit__(self, *_):
        if self._proc is None:
            return
        for stream in (self._proc.stdin, self._proc.stdout):
            if stream is not None:
                try:
                    stream.close()
                except OSError:
                    pass
        for stop in (self._proc.terminate, self._proc.kill):
            try:
                stop()
                self._proc.wait(timeout=.15)
                break
            except (OSError, subprocess.TimeoutExpired):
                continue

    def _query(self, deadline):
        if self._dead or self._proc is None:
            return None
        try:
            if os.write(self._proc.stdin.fileno(), b"q") != 1:
                raise OSError("incomplete query")
            fd = self._proc.stdout.fileno()
            if not select.select([fd], [], [], max(0, deadline-time.monotonic()))[0]:
                raise OSError("query timeout")
            answer = os.read(fd, 2)
            if answer in (b"0", b"1"):
                return answer == b"1"
            if answer != b"?":
                raise OSError("unexpected query reply")
        except (OSError, ValueError):
            self._dead = True    # Never match a late reply with a later request.
        return None

    def _sample(self, wanted, deadline):
        value = None
        while not self._dead and self._proc is not None and time.monotonic() < deadline:
            answer = self._query(deadline)
            value = answer
            if answer == wanted:
                break
            time.sleep(max(0, min(.02, deadline-time.monotonic())))
        return value

    def before(self):
        self._states[0] = self._sample(False, time.monotonic() + .15)

    def hold(self, duration):
        deadline = time.monotonic() + duration
        self._states[1] = self._sample(True, deadline)
        time.sleep(max(0, deadline-time.monotonic()))

    def after(self):
        self._states[2] = self._sample(False, time.monotonic() + .15)

    def result(self):
        if self._dead or None in self._states:
            return UNAVAILABLE
        return OFF_DOWN_OFF if self._states == [False, True, False] else NOT_OBSERVED


if __name__ == "__main__":
    try:
        _child(sys.argv[1:])
    except (OSError, ValueError):
        sys.exit(2)
