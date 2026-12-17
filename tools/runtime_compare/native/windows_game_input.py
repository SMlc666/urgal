"""Single normal pointer pair for the trusted, launch-owned Windows game."""
import ctypes as C
import time

LONG, DWORD, HANDLE = C.c_int32, C.c_uint32, C.c_void_p
_ENUM = getattr(C, "WINFUNCTYPE", C.CFUNCTYPE)(C.c_int, HANDLE, C.c_ssize_t)


class _Point(C.Structure):
    _fields_ = [("x", LONG), ("y", LONG)]


class _Rect(C.Structure):
    _fields_ = [(k, LONG) for k in ("left", "top", "right", "bottom")]


class _Mouse(C.Structure):
    _fields_ = [("dx", LONG), ("dy", LONG), ("data", DWORD), ("flags", DWORD),
                ("time", DWORD), ("extra", C.c_size_t)]


class _Input(C.Structure):
    _fields_ = [("type", DWORD), ("mouse", _Mouse)]


def _user():
    u = C.WinDLL("user32", use_last_error=True)
    apis = {
        "GetForegroundWindow": ([], HANDLE),
        "EnumWindows": ([_ENUM, C.c_ssize_t], C.c_int),
        "EnumChildWindows": ([HANDLE, _ENUM, C.c_ssize_t], C.c_int),
        "SendMessageTimeoutW": (
            [HANDLE, DWORD, C.c_size_t, C.c_ssize_t, DWORD, DWORD, C.POINTER(C.c_size_t)],
            C.c_ssize_t,
        ),
        "IsWindowVisible": ([HANDLE], C.c_int),
        "GetClassNameW": ([HANDLE, C.POINTER(C.c_wchar), C.c_int], C.c_int),
        "GetWindowTextW": ([HANDLE, C.POINTER(C.c_wchar), C.c_int], C.c_int),
        "GetWindowThreadProcessId": ([HANDLE, C.POINTER(DWORD)], DWORD),
        "GetClientRect": ([HANDLE, C.POINTER(_Rect)], C.c_int),
        "ClientToScreen": ([HANDLE, C.POINTER(_Point)], C.c_int),
        "WindowFromPoint": ([_Point], HANDLE),
        "SetCursorPos": ([LONG, LONG], C.c_int),
        "GetCursorPos": ([C.POINTER(_Point)], C.c_int),
        "SendInput": ([DWORD, C.POINTER(_Input), C.c_int], DWORD),
    }
    for name, (args, result) in apis.items():
        f = getattr(u, name)
        f.argtypes, f.restype = args, result
    return u


def _belongs(u, window, pid):
    owner = DWORD(0)
    return bool(window and u.GetWindowThreadProcessId(window, C.byref(owner))
                and owner.value == pid)


def _dialog_kind(u, window, pid):
    # Read only the visible, standard Static labels of the owned dialog.
    # Never emit strings, window titles, paths, or original surface content.
    heading = C.create_unicode_buffer(32)
    if not u.GetWindowTextW(window, heading, len(heading)) or heading.value.casefold() != "error":
        return "dialog"
    result = "dialog"
    samples = 0

    @_ENUM
    def visit(control, _):
        nonlocal result, samples
        if not _belongs(u, control, pid) or not u.IsWindowVisible(control):
            return 1
        kind = C.create_unicode_buffer(32)
        if not u.GetClassNameW(control, kind, len(kind)) or kind.value != "Static":
            return 1
        samples += 1
        text = C.create_unicode_buffer(192)
        count = C.c_size_t()
        if u.SendMessageTimeoutW(control, 0x000D, len(text), C.addressof(text), 0x2, 60, C.byref(count)):
            if "directsound" in text.value.casefold():
                result = "dialog_directsound"
                return 0
        return int(samples < 8)

    u.EnumChildWindows(window, visit, 0)
    return result


def observe_owned_window(pid, *, size, api=None):
    """Fixed state categories for our own child, without titles or pixels."""
    try:
        u = _user() if api is None else api
        foreground = u.GetForegroundWindow()
        candidates = set()

        @_ENUM
        def visit(window, _):
            if not _belongs(u, window, pid):
                return 1
            if not u.IsWindowVisible(window):
                candidates.add("hidden")
                return 1
            class_name = C.create_unicode_buffer(32)
            if u.GetClassNameW(window, class_name, len(class_name)) and class_name.value == "#32770":
                candidates.add(_dialog_kind(u, window, pid))
                return 1
            rect = _Rect()
            if not u.GetClientRect(window, C.byref(rect)):
                candidates.add("unknown")
                return 1
            expected = (rect.left, rect.top, rect.right, rect.bottom) == (0, 0, *size)
            focus = window == foreground
            candidates.add(("foreground" if focus else "background") + ("_expected" if expected else "_other"))
            return 1

        if not u.EnumWindows(visit, 0):
            return "unknown"
        return next((kind for kind in ("dialog_directsound", "dialog", "foreground_expected", "background_expected",
                                       "foreground_other", "background_other", "hidden", "unknown")
                     if kind in candidates), "absent")
    except (OSError, TypeError, ValueError):
        return "unknown"


def tap_owned_client(pid, *, size, point, api=None, sleep=time.sleep, before_press=None):
    """Send one pointer pair, only inside the expected foreground client size."""
    u = api if api is not None else _user()
    w, h = size
    x, y = point
    if not 0 < x < w - 1 or not 0 < y < h - 1:
        return "native_input_point_refused"
    window = u.GetForegroundWindow()
    if not _belongs(u, window, pid):
        return "native_input_foreground_refused"
    rect = _Rect()
    p = _Point(x, y)
    if (not u.GetClientRect(window, C.byref(rect))
            or (rect.left, rect.top, rect.right, rect.bottom) != (0, 0, w, h)
            or not u.ClientToScreen(window, C.byref(p))):
        return "native_input_geometry_refused"
    if not _belongs(u, u.WindowFromPoint(p), pid) or not u.SetCursorPos(p.x, p.y):
        return "native_input_target_refused"
    actual = _Point()
    if (not u.GetCursorPos(C.byref(actual)) or (actual.x, actual.y) != (p.x, p.y)
            or u.GetForegroundWindow() != window or not _belongs(u, u.WindowFromPoint(actual), pid)):
        return "native_input_target_refused"

    def send(flags):
        event = _Input(0, _Mouse(flags=flags))
        return u.SendInput(1, C.byref(event), C.sizeof(event)) == 1

    if before_press is not None and not before_press():
        return "native_input_unexpected_prior_event"
    if not send(0x0002):  # MOUSEEVENTF_LEFTDOWN
        return "native_input_down_refused"
    success = False
    try:
        sleep(.035)
    finally:
        success = send(0x0004)  # Always release a button pressed by this driver.
    return None if success and u.GetForegroundWindow() == window else "native_input_up_unverified"
