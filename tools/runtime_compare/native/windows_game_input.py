"""Single normal pointer pair for the trusted, launch-owned Windows game."""
import ctypes as C
import ntpath
import time

LONG, DWORD, HANDLE = C.c_int32, C.c_uint32, C.c_void_p
_ENUM = getattr(C, "WINFUNCTYPE", C.CFUNCTYPE)(C.c_int, HANDLE, C.c_ssize_t)
_ABSOLUTE_UNCOALESCED_MOVE = 0x8000 | 0x4000 | 0x2000 | 0x0001  # ABSOLUTE, VIRTUALDESK, MOVE_NOCOALESCE, MOVE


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
        "IsWindowVisible": ([HANDLE], C.c_int),
        "GetClassNameW": ([HANDLE, C.POINTER(C.c_wchar), C.c_int], C.c_int),
        "GetWindowThreadProcessId": ([HANDLE, C.POINTER(DWORD)], DWORD),
        "GetClientRect": ([HANDLE, C.POINTER(_Rect)], C.c_int),
        "ClientToScreen": ([HANDLE, C.POINTER(_Point)], C.c_int),
        "WindowFromPoint": ([_Point], HANDLE),
        "SetCursorPos": ([LONG, LONG], C.c_int),
        "GetCursorPos": ([C.POINTER(_Point)], C.c_int),
        "GetSystemMetrics": ([C.c_int], C.c_int),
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
                candidates.add("dialog")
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
        return next((kind for kind in ("dialog", "foreground_expected", "background_expected",
                                       "foreground_other", "background_other", "hidden", "unknown")
                     if kind in candidates), "absent")
    except (OSError, TypeError, ValueError):
        return "unknown"


def foreground_owned_client(pid, *, api=None):
    """Return only the current foreground handle owned by this child."""
    u = api if api is not None else _user()
    window = u.GetForegroundWindow()
    return window if _belongs(u, window, pid) else None


def _absolute_coordinate(pixel, origin, extent):
    """Find a normalized coordinate that lands in this virtual-desktop pixel."""
    offset = pixel - origin
    if not 0 <= offset < extent <= 65536:
        return None
    value = (offset * 65536 + extent - 1) // extent
    return value if value < 65536 and (value * extent) // 65536 == offset else None


def tap_owned_client(pid, *, size, point, api=None, sleep=time.sleep, before_press=None, recheck=False,
                     expected_window=None, uncoalesced_move=False):
    """Send one pointer pair, only inside the expected foreground client size."""
    u = api if api is not None else _user()
    w, h = size
    x, y = point
    if not 0 < x < w - 1 or not 0 < y < h - 1:
        return "native_input_point_refused"
    window = u.GetForegroundWindow()
    if not _belongs(u, window, pid) or (expected_window is not None and window != expected_window):
        return "native_input_foreground_refused"
    rect = _Rect()
    p = _Point(x, y)
    if (not u.GetClientRect(window, C.byref(rect))
            or (rect.left, rect.top, rect.right, rect.bottom) != (0, 0, w, h)
            or not u.ClientToScreen(window, C.byref(p))):
        return "native_input_geometry_refused"
    hit_window = u.WindowFromPoint(p)
    if not _belongs(u, hit_window, pid):
        return "native_input_target_refused"
    actual = _Point()

    def send(flags, dx=0, dy=0):
        event = _Input(0, _Mouse(dx=dx, dy=dy, flags=flags))
        return u.SendInput(1, C.byref(event), C.sizeof(event)) == 1

    if uncoalesced_move:
        if expected_window is None or not recheck or before_press is None:
            return "native_input_move_refused"
        # SM_X/Y/CX/CYVIRTUALSCREEN, including negative monitor origins.
        desktop = tuple(u.GetSystemMetrics(metric) for metric in (76, 77, 78, 79))
        vx, vy, vw, vh = desktop
        dx, dy = _absolute_coordinate(p.x, vx, vw), _absolute_coordinate(p.y, vy, vh)
        if dx is None or dy is None or not u.GetCursorPos(C.byref(actual)):
            return "native_input_move_refused"
        if (actual.x, actual.y) == (p.x, p.y):
            # Only stage when already stationary. x-1 is in the client and
            # adjacent to the typed interior point; require the same hit window.
            stage = _Point(x - 1, y)
            if (u.GetForegroundWindow() != window or not u.ClientToScreen(window, C.byref(stage))
                    or (stage.x, stage.y) == (p.x, p.y) or u.WindowFromPoint(stage) != hit_window
                    or not u.SetCursorPos(stage.x, stage.y) or not u.GetCursorPos(C.byref(actual))
                    or (actual.x, actual.y) != (stage.x, stage.y)):
                return "native_input_move_refused"
        mapped = _Point(x, y)
        if (u.GetForegroundWindow() != window or not _belongs(u, window, pid)
                or not u.GetClientRect(window, C.byref(rect))
                or (rect.left, rect.top, rect.right, rect.bottom) != (0, 0, w, h)
                or not u.ClientToScreen(window, C.byref(mapped))
                or (mapped.x, mapped.y) != (p.x, p.y)
                or u.WindowFromPoint(mapped) != hit_window or not _belongs(u, hit_window, pid)
                or tuple(u.GetSystemMetrics(metric) for metric in (76, 77, 78, 79)) != desktop
                or not send(_ABSOLUTE_UNCOALESCED_MOVE, dx, dy)):
            return "native_input_move_refused"
    elif not u.SetCursorPos(p.x, p.y):
        return "native_input_target_refused"

    if (not u.GetCursorPos(C.byref(actual)) or (actual.x, actual.y) != (p.x, p.y)
            or u.GetForegroundWindow() != window or not _belongs(u, u.WindowFromPoint(actual), pid)
            or (uncoalesced_move and u.WindowFromPoint(actual) != hit_window)):
        return "native_input_target_refused"

    if before_press is not None and not before_press():
        return "native_input_unexpected_prior_event"
    if recheck:
        # A native semantic hover guard may wait; do not send through a moved
        # client/point or lost focus even if that guard just returned true.
        rect2 = _Rect()
        same_point = _Point(x, y)
        if (u.GetForegroundWindow() != window or not _belongs(u, window, pid)
                or not u.GetClientRect(window, C.byref(rect2))
                or (rect2.left, rect2.top, rect2.right, rect2.bottom) != (0, 0, w, h)
                or not u.ClientToScreen(window, C.byref(same_point))
                or (same_point.x, same_point.y) != (p.x, p.y)
                or not u.GetCursorPos(C.byref(actual)) or (actual.x, actual.y) != (p.x, p.y)
                or not _belongs(u, u.WindowFromPoint(actual), pid)
                or (uncoalesced_move and u.WindowFromPoint(actual) != hit_window)):
            return "native_input_target_refused"
    if not send(0x0002):  # MOUSEEVENTF_LEFTDOWN
        return "native_input_down_refused"
    success = False
    try:
        sleep(.035)
    finally:
        success = send(0x0004)  # Always release a button pressed by this driver.
    return None if success and u.GetForegroundWindow() == window else "native_input_up_unverified"


class _GuiThreadInfo(C.Structure):
    _fields_ = [("size", DWORD), ("flags", DWORD),
                *[(name, HANDLE) for name in ("active", "focus", "capture", "menu", "move_size", "caret")],
                ("caret_rect", _Rect)]


# Read-only access to a known suspended child, never discovery or escalation.
_PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
_SYNCHRONIZE, _WAIT_TIMEOUT = 0x00100000, 258


class _FileTime(C.Structure):
    _fields_ = [("low", DWORD), ("high", DWORD)]


def _passive_apis():
    k = C.WinDLL("kernel32", use_last_error=True)
    u = _user()
    file_time = C.POINTER(_FileTime)
    text = C.POINTER(C.c_wchar)
    for dll, definitions in (
        (k, {
            "OpenProcess": ([DWORD, C.c_int, DWORD], HANDLE),
            "CloseHandle": ([HANDLE], C.c_int),
            "QueryFullProcessImageNameW": ([HANDLE, DWORD, text, C.POINTER(DWORD)], C.c_int),
            "GetProcessId": ([HANDLE], DWORD),
            "GetProcessTimes": ([HANDLE, file_time, file_time, file_time, file_time], C.c_int),
            "WaitForSingleObject": ([HANDLE, DWORD], DWORD),
        }),
        (u, {
            "GetAncestor": ([HANDLE, DWORD], HANDLE),
            "GetGUIThreadInfo": ([DWORD, C.POINTER(_GuiThreadInfo)], C.c_int),
            "GetWindowTextW": ([HANDLE, text, C.c_int], C.c_int),
            "IsIconic": ([HANDLE], C.c_int),
        }),
    ):
        for name, (args, result) in definitions.items():
            function = getattr(dll, name)
            function.argtypes, function.restype = args, result
    return k, u


class _PassiveLaunch:
    """Private held identity for this route's already-verified launch.

    The caller supplies only the suspended PID it just spawned from its
    verified fixture. This checks the OS's actual image path, not the file
    hash again. No process/window identity, caption, or raw handle is logged.
    """

    @classmethod
    def open(cls, pid, verified_exe, *, apis=None):
        image = str(verified_exe)
        drive, _ = ntpath.splitdrive(image)
        if (type(pid) is not int or not 0 < pid < 2**32 or len(drive) != 2 or drive[1] != ":"
                or not ntpath.isabs(image) or ntpath.normpath(image) != image
                or ntpath.basename(image).casefold() != "sr.exe"):
            return None
        kernel, user = _passive_apis() if apis is None else apis
        handle = kernel.OpenProcess(_PROCESS_QUERY_LIMITED_INFORMATION | _SYNCHRONIZE, False, pid)
        if not handle:
            return None
        lease = cls()
        lease._kernel, lease._user, lease._handle = kernel, user, handle
        lease._pid, lease._image = pid, image
        lease._title, lease._creation = None, 0
        try:
            lease._creation = lease._process_creation()
            if lease._creation:
                return lease
        finally:
            if not lease._creation:
                lease.close()
        return None

    def _process_creation(self):
        k, h = self._kernel, self._handle
        if not h or k.GetProcessId(h) != self._pid or k.WaitForSingleObject(h, 0) != _WAIT_TIMEOUT:
            return None
        born, exit_stamp, kernel, user = (_FileTime() for _ in range(4))
        # QueryFullProcessImageNameW with flags=0 returns the Win32 spelling.
        image = C.create_unicode_buffer(32768)
        size = DWORD(len(image))
        if (not k.GetProcessTimes(h, C.byref(born), C.byref(exit_stamp), C.byref(kernel), C.byref(user))
                or not k.QueryFullProcessImageNameW(h, 0, image, C.byref(size))
                or not 0 < size.value < len(image) or image.value != self._image
                or k.WaitForSingleObject(h, 0) != _WAIT_TIMEOUT):
            return None
        return (born.high << 32) | born.low

    def _focused_title(self, window):
        u = self._user
        if not window or self._process_creation() != self._creation or u.GetForegroundWindow() != window:
            return None
        pid, rect = DWORD(), _Rect()
        thread = u.GetWindowThreadProcessId(window, C.byref(pid))
        info = _GuiThreadInfo(size=C.sizeof(_GuiThreadInfo))
        title = C.create_unicode_buffer(256)
        if (not thread or pid.value != self._pid or u.GetAncestor(window, 2) != window  # GA_ROOT
                or not u.IsWindowVisible(window) or u.IsIconic(window)
                or not u.GetGUIThreadInfo(thread, C.byref(info))
                or info.active != window or info.focus != window or info.flags
                or info.capture or info.menu or info.move_size
                or not u.GetClientRect(window, C.byref(rect))
                or (rect.left, rect.top, rect.right, rect.bottom) != (0, 0, 640, 480)
                or not 0 < u.GetWindowTextW(window, title, len(title)) < len(title) - 1
                or not title.value or u.GetForegroundWindow() != window
                or u.GetWindowThreadProcessId(window, C.byref(pid)) != thread or pid.value != self._pid
                or self._kernel.WaitForSingleObject(self._handle, 0) != _WAIT_TIMEOUT):
            return None
        return window, thread, title.value

    def bind_title(self, window):
        # Only call with the existing route's checked foreground Title HWND.
        if self._title is not None:
            return False
        self._title = self._focused_title(window)
        return self._title is not None

    def revalidate(self):
        return self._title is not None and self._focused_title(self._title[0]) == self._title

    def fixed_sr01_crops(self, library):
        """One in-process, scalar-only WGC probe; no additional input."""
        if not self.revalidate():
            return False
        # Borrow the exact title binding on this thread throughout open/read/close.
        window, thread, title = self._title
        native = C.CDLL(str(library), winmode=0x900)
        begin, read, close = (native.UrgalWgcOpenPinnedSr01, native.UrgalWgcReadPinnedSr01,
                              native.UrgalWgcClose)
        ticks = C.POINTER(C.c_int64)
        begin.argtypes, begin.restype = [HANDLE, C.c_uint64, HANDLE, DWORD, C.c_wchar_p], HANDLE
        read.argtypes, read.restype = [HANDLE, ticks, ticks], C.c_int
        close.argtypes, close.restype = [HANDLE], None
        k = self._kernel
        for clock in (k.QueryPerformanceCounter, k.QueryPerformanceFrequency):
            clock.argtypes, clock.restype = [ticks], C.c_int

        def counter(clock):
            value = C.c_int64()
            return value.value if clock(C.byref(value)) else 0

        before, rate = counter(k.QueryPerformanceCounter), counter(k.QueryPerformanceFrequency)
        if min(before, rate) <= 0:
            return False
        deadline = time.monotonic() + 1.6
        capture = begin(self._handle, self._creation, window, thread, title)
        if not capture:
            return False
        try:
            def sample():
                source, finished = C.c_int64(), C.c_int64()
                verdict = read(capture, C.byref(source), C.byref(finished))
                return verdict, source.value, finished.value
            return _two_fixed_crops(sample, before, rate, deadline) and self.revalidate()
        finally:
            close(capture)

    def close(self):
        handle, self._handle = self._handle, None
        self._title = None
        if handle:
            self._kernel.CloseHandle(handle)


def _two_fixed_crops(read, before, rate, deadline, *, now=time.monotonic, wait=time.sleep):
    # Source is WGC compositor QPC in 100 ns units, not the call time.
    units = lambda ticks: ticks * 10_000_000 // rate
    last, good = units(before), 0
    while now() < deadline:
        result, source, finished = read()
        if result == 0:
            wait(.008)
            continue
        if result not in (1, 3, 5, 7) or source - last < 2 or units(finished) - source < 2:
            return False
        last = source
        if result == 7:
            good += 1
            if good == 2:
                return now() < deadline
    return False


class _Key(C.Structure):
    _fields_ = [("vk", C.c_uint16), ("scan", C.c_uint16), ("flags", DWORD),
                ("time", DWORD), ("extra", C.c_size_t)]


class _InputPayload(C.Union):
    _fields_ = [("mouse", _Mouse), ("key", _Key)]


class _KeyboardInput(C.Structure):
    _fields_ = [("type", DWORD), ("payload", _InputPayload)]


def press_owned_selector_space(pid, *, expected_window, before_press, size=(640, 480), api=None):
    """One normal Space pair on the owned focused chart selector; never retry a down."""
    u = api if api is not None else _user()
    if api is None:
        u.GetGUIThreadInfo.argtypes = [DWORD, C.POINTER(_GuiThreadInfo)]
        u.GetGUIThreadInfo.restype = C.c_int
        u.GetAsyncKeyState.argtypes = [C.c_int]
        u.GetAsyncKeyState.restype = C.c_int16

    def ready():
        pid_out, rect = DWORD(), _Rect()
        if not expected_window or u.GetForegroundWindow() != expected_window:
            return None
        thread = u.GetWindowThreadProcessId(expected_window, C.byref(pid_out))
        info = _GuiThreadInfo(size=C.sizeof(_GuiThreadInfo))
        if (not thread or pid_out.value != pid or not u.IsWindowVisible(expected_window)
                or not u.GetGUIThreadInfo(thread, C.byref(info))
                or info.active != expected_window or info.focus != expected_window or info.flags
                or info.capture or info.menu or info.move_size
                or not u.GetClientRect(expected_window, C.byref(rect))
                or (rect.left, rect.top, rect.right, rect.bottom) != (0, 0, *size)
                or any(u.GetAsyncKeyState(vk) & 0x8000 for vk in (0x20, 0x10, 0x11, 0x12, 0x5b, 0x5c))):
            return None
        return thread

    thread = ready()
    if thread is None:
        return "selector_key_focus_refused"
    provenance = before_press()
    if (type(provenance) is not tuple or len(provenance) != 2
            or any(type(v) is not int or not 0 < v < 2**32 for v in provenance)
            or provenance[0] != expected_window):
        return "selector_key_native_refused"
    if provenance[1] == thread:
        return "selector_key_worker_is_gui"
    if ready() != thread or u.GetForegroundWindow() != expected_window:
        return "selector_key_focus_refused"
    down, up = (_KeyboardInput(1, _InputPayload(key=_Key(vk=0x20, flags=flags))) for flags in (0, 2))
    pair = (_KeyboardInput * 2)(down, up)
    length = C.sizeof(_KeyboardInput)
    if length != C.sizeof(_Input):
        return "selector_key_layout_refused"
    count = u.SendInput(2, C.cast(pair, C.POINTER(_Input)), length)
    if count == 1:  # Cleanup of our down only; no second down and never a pass.
        u.SendInput(1, C.cast(C.byref(up), C.POINTER(_Input)), length)
    if count != 2 or u.GetForegroundWindow() != expected_window:
        return "selector_key_pair_unverified"
    return None
