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


def _tap_owned_key(pid, *, window, before_press, vk, api=None, wait=sleep, check_unheld=False):
    """Send one ordinary bounded key pair, never select/focus another window."""
    u = _user() if api is None else api

    def owned():
        rect = _Rect()
        return (window is not None and u.GetForegroundWindow() == window
                and _belongs(u, window, pid) and u.IsWindowVisible(window)
                and u.GetClientRect(window, C.byref(rect))
                and (rect.left, rect.top, rect.right, rect.bottom) == (0, 0, 800, 600))

    def send(up):
        keyboard = _KeyInput(1, _Payload(key=_Key(vk=vk, flags=2 if up else 0)))
        return u.SendInput(1, C.cast(C.byref(keyboard), C.POINTER(_Input)), C.sizeof(keyboard)) == 1

    def unheld():
        return not check_unheld or not any(u.GetAsyncKeyState(candidate) & 0x8000
                                          for candidate in (vk, 0x10, 0x11, 0x12, 0x5b, 0x5c))

    if not owned():
        return "native_input_foreground_refused"
    if not unheld():
        return "native_input_key_held_refused"
    if not before_press():
        return "native_input_unexpected_prior_event"
    if not owned():
        return "native_input_foreground_refused"
    if not unheld():
        return "native_input_key_held_refused"
    if not send(False):
        return "native_input_down_refused"
    try:
        wait(.035)
    finally:
        released = send(True)
    return None if released and owned() else "native_input_up_unverified"

def tap_owned_escape(pid, *, window, before_press, api=None, wait=sleep, check_unheld=False):
    """The historical normal Escape pair has identical behavior."""
    return _tap_owned_key(pid, window=window, before_press=before_press, vk=0x1b,
                          api=api, wait=wait, check_unheld=check_unheld)


def tap_owned_story_key(pid, *, window, key, before_press, api=None, wait=sleep):
    """Only the current verified physical Enter/Space lease can use this."""
    if type(key) is not str or key not in ("enter", "space"):
        return "native_input_key_refused"
    return _tap_owned_key(pid, window=window, before_press=before_press,
                          vk={"enter": 0x0d, "space": 0x20}[key],
                          api=api, wait=wait, check_unheld=True)


def navigation_virtual_key(key):
    """Canonical local-only token for a verified ordinary numeric key."""
    if type(key) is not str:
        return None
    legacy = {"enter": 0x0d, "escape": 0x1b, "space": 0x20}
    if key in legacy:
        return legacy[key]
    if len(key) != 5 or not key.startswith("vk_"):
        return None
    try:
        vk = int(key[3:], 16)
    except ValueError:
        return None
    if key != f"vk_{vk:02x}" or vk in legacy.values():
        return None
    if (vk in (8, 9, 45, 46) or 0x21 <= vk <= 0x28
            or 0x30 <= vk <= 0x39 or 0x41 <= vk <= 0x5a or 0x70 <= vk <= 0x7b):
        return vk
    return None


def tap_owned_navigation_key(pid, *, window, key, before_press, api=None, wait=sleep):
    """Send only the exact native-discovered unmodified ordinary key."""
    vk = navigation_virtual_key(key)
    if vk is None:
        return "native_input_key_refused"
    return _tap_owned_key(pid, window=window, before_press=before_press,
                          vk=vk, api=api, wait=wait, check_unheld=True)
