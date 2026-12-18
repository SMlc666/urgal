"""One normal Escape pair on our existing focused Yosuga test window."""
import ctypes as C
from time import sleep

from native.windows_game_input import _Input, _Mouse, _Rect, _belongs, _user


class _Key(C.Structure):
    _fields_ = [("vk", C.c_uint16), ("scan", C.c_uint16), ("flags", C.c_uint32),
                ("time", C.c_uint32), ("extra", C.c_size_t)]


class _Payload(C.Union):
    _fields_ = [("mouse", _Mouse), ("key", _Key)]


class _KeyInput(C.Structure):
    _fields_ = [("type", C.c_uint32), ("payload", _Payload)]


def tap_owned_escape(pid, *, window, before_press, api=None, wait=sleep):
    """Fixed Title Config cancel, never select or focus another window."""
    u = _user() if api is None else api

    def owned():
        rect = _Rect()
        return (window is not None and u.GetForegroundWindow() == window
                and _belongs(u, window, pid) and u.IsWindowVisible(window)
                and u.GetClientRect(window, C.byref(rect))
                and (rect.left, rect.top, rect.right, rect.bottom) == (0, 0, 800, 600))

    def send(up):
        keyboard = _KeyInput(1, _Payload(key=_Key(vk=0x1b, flags=2 if up else 0)))
        return u.SendInput(1, C.cast(C.byref(keyboard), C.POINTER(_Input)), C.sizeof(keyboard)) == 1

    if not owned():
        return "native_input_foreground_refused"
    if not before_press():
        return "native_input_unexpected_prior_event"
    if not owned():
        return "native_input_foreground_refused"
    if not send(False):
        return "native_input_down_refused"
    try:
        wait(.035)
    finally:
        released = send(True)
    return None if released and owned() else "native_input_up_unverified"
