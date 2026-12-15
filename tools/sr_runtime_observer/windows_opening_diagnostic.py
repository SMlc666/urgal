"""Native x64 Windows's pinned original first-wait, diagnostic only."""
import argparse
from contextlib import contextmanager
import ctypes as ct
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import time

from PIL import Image

import native_opening_calibration as cal
from opening_pair import START
import sr_accept
from windows_original_state import _DIALOG_BRANCHES, _DIALOG_UNITS, launch_owned_original, REASONS, StateError


SIZE = cal.SIZE
START_NEUTRAL = (320, 64)  # Outside all three pinned title classifier regions.
# Take the same maximum as the Wine present probe, but use a local host
# performance-counter span, not a mapping to an emulated or original tick.
ATTEMPTS = 48
STARTUP_SECONDS = 8
VERIFIED_SPLASH_EXTRA_SECONDS = 8
STARTUP_POLL_SECONDS = .10
MAX_ENUM_WINDOWS = 256
MAX_CENSUS_SAMPLES = 32
MAX_MODAL_READS = 6
MAX_MODAL_STATICS = 8
MODAL_READ_TIMEOUT_MS = 80
MAX_AUXILIARY_OWNERS = 4
CENSUS_INTERVAL_SECONDS = .25
SPLASH_SIZE = (320, 240)
BRACKET_NS = 50_000_000
ADJACENT_NS = 200_000_000
BLACK = bytes(SIZE[0] * SIZE[1] * 3)
DESKTOP_REASONS = frozenset({
    "not_interactive", "receiver_unverified", "receiver_session_mismatch",
    "receiver_geometry_mismatch", "receiver_occluded", "capture_unverified",
    "title_unverified", "start_hover_unverified", "start_precondition_unverified",
    "start_input_guard_rejected", "start_input_unverified", "wait_unobserved",
    "no_verified_samples", "internal_error",
})


class DiagnosticError(RuntimeError):
    def __init__(self, code, *, census=None):
        self.code = code if code in DESKTOP_REASONS else "internal_error"
        self.census = census
        super().__init__(self.code)


@dataclass(frozen=True, repr=False)
class _GeometryObservation:
    stage: str
    # Private equality key only: owner/process/thread plus all successfully
    # sampled rectangles and points. Never serialize this field.
    agreement: tuple
    client_size: tuple | None


@dataclass(frozen=True, repr=False)
class _StartupRole:
    role: str
    # Exact private owner/foreground/geometry/role identities for agreement only.
    agreement: tuple


class _GeometryError(DiagnosticError):
    def __init__(self, observation, startup=None, startup_elapsed_ms=None, *, census=None):
        self.observation = observation
        self.startup = startup
        self.startup_elapsed_ms = startup_elapsed_ms
        super().__init__("receiver_geometry_mismatch", census=census)


@dataclass(frozen=True, repr=False)
class _ForegroundAuxiliary:
    # Private identity and raw relationships used only for corroboration.
    agreement: tuple
    kind: str
    owner: str
    root_owner: str
    owner_enabled: str
    owner_last_active_popup: str
    game_enabled: str
    splash_enabled: str

    def report(self):
        return {"kind": self.kind, "owner": self.owner, "root_owner": self.root_owner,
                "owner_enabled": self.owner_enabled, "owner_last_active_popup": self.owner_last_active_popup,
                "game_enabled": self.game_enabled, "splash_enabled": self.splash_enabled}


@dataclass(frozen=True, repr=False)
class _OwnedCensus:
    # Private owner-relative identities in sorted order; never serialize.
    roots: tuple
    foreground: tuple
    auxiliary: _ForegroundAuxiliary | None = None

    def report(self, earlier, elapsed_ms):
        result = {"status": "verified", "elapsed_ms": elapsed_ms,
                  "foreground": self.foreground[0] if self.foreground == earlier.foreground
                  else "unverified"}
        for role in ("game", "splash", "other"):
            forms = [item for item in self.roots if item[2] == role]
            result[role] = ("not_observed" if not forms else "multiple" if len(forms) > 1
                            else "present" if role == "other" else forms[0][3])
        if (self.auxiliary is not None and self.auxiliary == earlier.auxiliary
                and self.foreground == earlier.foreground and self.foreground[0] == "other"):
            result["foreground_auxiliary"] = self.auxiliary.report()
        return result


@dataclass(frozen=True, repr=False)
class _ModalRead:
    branch: str
    # Never return/log the input text, digest, or runtime HWNDs.
    identity: tuple


def _verified_native_modal(census):
    aux = None if census is None else census.auxiliary
    if (aux is not None and census.foreground[0] == "other"
            and aux.kind == "native_dialog" and aux.owner == aux.root_owner == "vcl_application"
            and aux.owner_enabled == "disabled"
            and aux.owner_last_active_popup == "foreground_auxiliary"):
        return aux
    return None


class _CensusTracking:
    def __init__(self, message_fingerprints=None):
        self._previous = self._retained = None
        self._next = 0.0
        self._attempts = self._message_attempts = 0
        self._message_fingerprints = message_fingerprints
        self._message_pending = self._message_retained = None

    def observe(self, api, pid, require_live, now, began):
        stamp = now() - began
        if stamp < self._next or self._attempts >= MAX_CENSUS_SAMPLES:
            return
        self._next = stamp + CENSUS_INTERVAL_SECONDS
        self._attempts += 1
        require_live()
        current = api.owned_startup_census(pid)
        require_live()
        previous = self._previous
        self._previous = current
        if current is None or previous is None or current.roots != previous.roots:
            self._message_pending = self._message_retained = None
            return
        last_ms = self._elapsed(now, began)
        self._retained = current.report(previous, last_ms)
        aux = _verified_native_modal(current)
        if aux is None or current.foreground != previous.foreground or aux != previous.auxiliary:
            self._message_pending = self._message_retained = None
            return
        if (self._message_retained is None and self._message_fingerprints
                and self._message_attempts < MAX_MODAL_READS):
            self._message_attempts += 1
            require_live()
            sample = api.read_startup_message(pid, current, self._message_fingerprints)
            require_live()
            if sample is not None and sample == self._message_pending:
                self._message_retained = (sample.branch, self._elapsed(now, began))
            self._message_pending = sample
        if self._message_retained is not None:
            branch, observed_ms = self._message_retained
            self._retained["foreground_auxiliary"].update(
                message_branch=branch, message_elapsed_ms=observed_ms)

    @staticmethod
    def _elapsed(now, began):
        return min(round((now() - began) * 1000),
                   (STARTUP_SECONDS + VERIFIED_SPLASH_EXTRA_SECONDS) * 1000)

    def report(self):
        if self._retained is not None:
            return self._retained
        if self._attempts:
            return {"status": "unverified"}
        return None


@dataclass(frozen=True, repr=False)
class _Window:
    hwnd: int
    tid: int
    pid: int
    rect: tuple


@dataclass
class _Receipt:
    phase: str = "fixture"
    reason: str = "internal_error"
    attempts: int = 0
    black: int = 0
    healthy: int = 0
    rejected: int = 0
    cohort: int = 0
    black_onset: int = 0
    colored_recovery: int = 0

    def encode(self, geometry=None, startup=None, startup_elapsed_ms=None, census=None):
        report = {**vars(self), "status": "NOT_RUN"}
        if geometry is not None:
            report["geometry_stage"] = geometry.stage
            if geometry.client_size is not None:
                report["client_size"] = geometry.client_size
        if startup is not None:
            report["startup_role"] = startup.role
            report["startup_elapsed_ms"] = startup_elapsed_ms
        if census is not None:
            report["startup_census"] = census
        return json.dumps(report, sort_keys=True, separators=(",", ":"))


def _wait_title(window, classify, *, now, sleep):
    deadline = now() + 8
    seen = False
    for _ in range(80):
        if now() >= deadline:
            break
        frame = window.grab()
        if classify(frame)[0] == "neutral":
            if seen:
                return frame
            seen = True
        else:
            seen = False
        sleep(.1)
    raise DiagnosticError("title_unverified")


def _wait_hover(window, classify, *, now, sleep):
    deadline = now() + 4
    for _ in range(40):
        if now() >= deadline:
            break
        if classify(window.grab())[0] == "hover":
            return
        sleep(.1)
    raise DiagnosticError("start_hover_unverified")


def _sample_wait(vm):
    try:
        return vm()
    except StateError as err:
        if err.code != "native_win_wait_unstable":
            raise
        return None


def _await_first_wait(vm, *, now, sleep):
    deadline = now() + 24
    for _ in range(600):
        if now() >= deadline:
            break
        if _sample_wait(vm) is cal.WaitSample.EXACT_WAIT:
            return
        sleep(.04)
    raise DiagnosticError("wait_unobserved")


def _burst(receipt, window, vm, title, is_pause, *, now, stamp, sleep):
    deadline = now() + 2
    last = None
    current = 0
    while receipt.attempts < ATTEMPTS and now() < deadline:
        receipt.attempts += 1
        began = stamp()
        accepted = None
        try:
            frame = vm.bracket_exact_frame(window.grab)
            finished = stamp()
            if (frame is not None and frame.size == SIZE and frame.mode == "RGB"
                    and 0 < finished - began <= BRACKET_NS):
                if frame.tobytes() == BLACK:
                    accepted = True
                    receipt.black += 1
                elif is_pause(title, frame):
                    accepted = False
                    receipt.healthy += 1
        except StateError as err:
            if err.code not in ("native_win_wait_unstable", "native_win_capture_unavailable"):
                receipt.rejected += 1
                raise
        except Exception:
            receipt.rejected += 1
            raise
        if accepted is None:
            receipt.rejected += 1
            current, last = 0, None
        else:
            if last is None or not 0 < began - last[0] <= ADJACENT_NS:
                current = 1
            else:
                current += 1
                if accepted != last[1]:
                    if accepted:
                        receipt.black_onset += 1
                    else:
                        receipt.colored_recovery += 1
            last = finished, accepted
            receipt.cohort = max(receipt.cohort, current)
        sleep(.018)


def _observe(receipt, window, original, *, classify=sr_accept.classify, is_pause=cal.calibrated_pause,
             now=time.monotonic, stamp=time.perf_counter_ns, sleep=time.sleep):
    receipt.phase = "receiver_bound"
    window.move(START_NEUTRAL)
    title = _wait_title(window, classify, now=now, sleep=sleep)
    receipt.phase = "title_ready"
    vm = original.bind(window.role)
    window.move(START)
    _wait_hover(window, classify, now=now, sleep=sleep)
    if _sample_wait(vm) is not cal.WaitSample.ALIAS_NOT_OBSERVED:
        raise DiagnosticError("start_precondition_unverified")
    # Recheck the actual hovered title after reading the VM and immediately
    # before the guarded input. No keys/extra clicks if any gate fails.
    if classify(window.grab())[0] != "hover":
        raise DiagnosticError("start_hover_unverified")
    window.click_start()
    receipt.phase = "start_sent"
    _await_first_wait(vm, now=now, sleep=sleep)
    receipt.phase = "exact_wait"
    _burst(receipt, window, vm, title, is_pause, now=now, stamp=stamp, sleep=sleep)
    if not receipt.black + receipt.healthy:
        raise DiagnosticError("no_verified_samples")
    receipt.phase = "sampled"
    receipt.reason = "receipt"


def _inside(a, b):
    return b[0] <= a[0] < a[2] <= b[2] and b[1] <= a[1] < a[3] <= b[3]


def _intersect(a, b):
    return max(a[0], b[0]) < min(a[2], b[2]) and max(a[1], b[1]) < min(a[3], b[3])


_H, _I, _D, _U = ct.c_void_p, ct.c_int32, ct.c_uint32, ct.c_size_t
_P = ct.POINTER
_ref = ct.byref
_size = ct.sizeof


class _Point(ct.Structure):
    _fields_ = [("x", _I), ("y", _I)]


class _Rect(ct.Structure):
    _fields_ = [(k, _I) for k in ("left", "top", "right", "bottom")]

    def tuple(self):
        return self.left, self.top, self.right, self.bottom


class _GuiThread(ct.Structure):
    _fields_ = [("size", _D), ("flags", _D),
                *[(k, _H) for k in ("active", "focus", "capture", "menu", "move", "caret")],
                ("caret_rect", _Rect)]


class _Monitor(ct.Structure):
    _fields_ = [("size", _D), ("monitor", _Rect), ("work", _Rect), ("flags", _D)]


class _StationFlags(ct.Structure):
    _fields_ = [("inherit", _I), ("reserved", _I), ("flags", _D)]


class _BMHeader(ct.Structure):
    _fields_ = [("size", _D), ("width", _I), ("height", _I), ("planes", ct.c_uint16),
                ("bpp", ct.c_uint16), ("compression", _D), ("image_size", _D),
                ("ppm_x", _I), ("ppm_y", _I), ("clr_used", _D), ("clr_important", _D)]


class _BMInfo(ct.Structure):
    _fields_ = [("header", _BMHeader), ("unused_colors", _D)]


class _Mouse(ct.Structure):
    _fields_ = [("dx", _I), ("dy", _I), ("data", _D), ("flags", _D), ("time", _D), ("extra", _U)]


class _Input(ct.Structure):
    # MOUSEINPUT is the widest union arm (same proven ABI as the canary).
    _fields_ = [("type", _D), ("mouse", _Mouse)]


class _Desktop:
    def __init__(self):
        if os.name != "nt" or _size(_H) != 8 or _size(_Input) != 40 or _size(_GuiThread) != 72:
            raise DiagnosticError("not_interactive")

        def bind(libname, defs):
            lib = ct.WinDLL(libname, use_last_error=True)
            for name, out, *args in defs:
                f = getattr(lib, name)
                f.argtypes, f.restype = args, out
                setattr(self, name, f)

        bind("kernel32", [
            ("GetCurrentThreadId", _D), ("ProcessIdToSessionId", _I, _D, _P(_D)),
        ])
        self._enum_proc = ct.WINFUNCTYPE(_I, _H, ct.c_ssize_t)
        bind("user32", [
            ("EnumWindows", _I, self._enum_proc, ct.c_ssize_t),
            ("GetClassNameW", _I, _H, _H, _I),
            ("GetLastActivePopup", _H, _H), ("IsWindowEnabled", _I, _H),
            ("FindWindowExW", _H, _H, _H, ct.c_wchar_p, ct.c_wchar_p),
            ("GetWindowLongPtrW", ct.c_ssize_t, _H, _I),
            ("SendMessageTimeoutW", ct.c_ssize_t, _H, _D, _U, ct.c_ssize_t, _D, _D, _P(_U)),
            ("GetProcessWindowStation", _H), ("GetThreadDesktop", _H, _D),
            ("OpenInputDesktop", _H, _D, _I, _D), ("CloseDesktop", _I, _H),
            ("GetUserObjectInformationW", _I, _H, _I, _H, _D, _P(_D)),
            ("SetThreadDpiAwarenessContext", _H, _H),
            ("AreDpiAwarenessContextsEqual", _I, _H, _H),
            ("GetThreadDpiAwarenessContext", _H),
            ("GetForegroundWindow", _H), ("GetWindowThreadProcessId", _D, _H, _P(_D)),
            ("GetGUIThreadInfo", _I, _D, _P(_GuiThread)),
            ("IsWindowVisible", _I, _H), ("IsIconic", _I, _H),
            ("GetAncestor", _H, _H, _D), ("GetWindow", _H, _H, _D),
            ("GetClientRect", _I, _H, _P(_Rect)), ("GetWindowRect", _I, _H, _P(_Rect)),
            ("ClientToScreen", _I, _H, _P(_Point)),
            ("MonitorFromRect", _H, _P(_Rect), _D), ("GetMonitorInfoW", _I, _H, _P(_Monitor)),
            ("WindowFromPoint", _H, _Point), ("SetCursorPos", _I, _I, _I),
            ("GetCursorPos", _I, _P(_Point)), ("GetAsyncKeyState", ct.c_int16, _I),
            ("SendInput", _D, _D, _P(_Input), _I),
            ("GetDC", _H, _H), ("ReleaseDC", _I, _H, _H),
        ])
        bind("dwmapi", [("DwmGetWindowAttribute", _I, _H, _D, _H, _D)])
        bind("gdi32", [
            ("CreateCompatibleDC", _H, _H), ("DeleteDC", _I, _H),
            ("DeleteObject", _I, _H), ("SelectObject", _H, _H, _H), ("GdiFlush", _I),
            ("CreateDIBSection", _H, _H, _P(_BMInfo), _D, _P(_H), _H, _D),
            ("BitBlt", _I, _H, _I, _I, _I, _I, _H, _I, _I, _D),
        ])

    def _session(self, pid):
        session = _D()
        if not self.ProcessIdToSessionId(pid, _ref(session)):
            raise DiagnosticError("receiver_session_mismatch")
        return session.value

    def _name(self, desktop):
        name, needed = ct.create_unicode_buffer(256), _D()
        if (not desktop or not self.GetUserObjectInformationW(desktop, 2, name, _size(name), _ref(needed))
                or not name.value or not 0 < needed.value <= _size(name)):
            raise DiagnosticError("not_interactive")
        return name.value

    def _input_desktop(self, tid=None):
        flags, needed = _StationFlags(), _D()
        station = self.GetProcessWindowStation()
        if (not station or self._session(os.getpid()) == 0
                or not self.GetUserObjectInformationW(station, 1, _ref(flags), _size(flags), _ref(needed))
                or not flags.flags & 1):
            raise DiagnosticError("not_interactive")
        handle = self.OpenInputDesktop(0, False, 1)  # DESKTOP_READOBJECTS only
        if not handle:
            raise DiagnosticError("not_interactive")
        try:
            name = self._name(handle)
            if (name != self._name(self.GetThreadDesktop(self.GetCurrentThreadId()))
                    or (tid is not None and name != self._name(self.GetThreadDesktop(tid)))):
                raise DiagnosticError("not_interactive")
        finally:
            self.CloseDesktop(handle)

    @contextmanager
    def scope(self):
        dpi = _H(-4)  # DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2
        previous = self.SetThreadDpiAwarenessContext(dpi)
        if not previous:
            raise DiagnosticError("not_interactive")
        try:
            if not self.AreDpiAwarenessContextsEqual(self.GetThreadDpiAwarenessContext(), dpi):
                raise DiagnosticError("not_interactive")
            self._input_desktop()
            yield
        finally:
            self.SetThreadDpiAwarenessContext(previous)

    def _guard_z_order(self, hwnd, crop):
        higher = self.GetWindow(hwnd, 3)  # GW_HWNDPREV
        seen = {hwnd}
        while higher:
            if higher in seen or len(seen) >= 128:
                raise DiagnosticError("receiver_occluded")
            seen.add(higher)
            if self.IsWindowVisible(higher) and not self.IsIconic(higher):
                outer = _Rect()
                if not self.GetWindowRect(higher, _ref(outer)):
                    raise DiagnosticError("receiver_occluded")
                if _intersect(crop, outer.tuple()):
                    cloaked = _D()
                    if (self.DwmGetWindowAttribute(higher, 14, _ref(cloaked), _size(cloaked))
                            or not cloaked.value):
                        raise DiagnosticError("receiver_occluded")
            higher = self.GetWindow(higher, 3)

    def current(self, pid):
        hwnd = self.GetForegroundWindow()
        owner = _D()
        if not hwnd or not (tid := self.GetWindowThreadProcessId(hwnd, _ref(owner))) or owner.value != pid:
            raise DiagnosticError("receiver_unverified")
        if self._session(pid) != self._session(os.getpid()):
            raise DiagnosticError("receiver_session_mismatch")
        self._input_desktop(tid)
        gui = _GuiThread(size=_size(_GuiThread))
        if (not self.IsWindowVisible(hwnd) or self.IsIconic(hwnd) or self.GetAncestor(hwnd, 2) != hwnd
                or not self.GetGUIThreadInfo(tid, _ref(gui)) or gui.active != hwnd or gui.focus != hwnd
                or gui.capture not in (None, hwnd) or gui.flags & 0x1e):
            raise DiagnosticError("receiver_unverified")
        cloaked = _D()
        if self.DwmGetWindowAttribute(hwnd, 14, _ref(cloaked), _size(cloaked)) or cloaked.value:
            raise DiagnosticError("receiver_unverified")
        rect, outer, p0, p1 = _Rect(), _Rect(), _Point(), _Point(*SIZE)
        observed = [hwnd, tid, pid]
        client_size = None

        def geometry_failure(stage):
            # Rejected candidates need the same owned foreground identity at
            # both ends; never retain a size from a window that just changed.
            tail_owner = _D()
            if (self.GetForegroundWindow() != hwnd
                    or self.GetWindowThreadProcessId(hwnd, _ref(tail_owner)) != tid
                    or tail_owner.value != pid or self.GetForegroundWindow() != hwnd):
                raise DiagnosticError("receiver_unverified")
            raise _GeometryError(_GeometryObservation(stage, tuple(observed), client_size))

        if not self.GetClientRect(hwnd, _ref(rect)):
            geometry_failure("client_read_failed")
        observed.append(rect.tuple())
        width, height = rect.right - rect.left, rect.bottom - rect.top
        if 0 < width <= 16384 and 0 < height <= 16384:
            client_size = (width, height)
        if rect.tuple() != (0, 0, *SIZE):
            geometry_failure("client_rect_mismatch")
        if not self.ClientToScreen(hwnd, _ref(p0)):
            geometry_failure("client_origin_map_failed")
        observed.append((p0.x, p0.y))
        if not self.ClientToScreen(hwnd, _ref(p1)):
            geometry_failure("client_corner_map_failed")
        observed.append((p1.x, p1.y))
        if p1.x - p0.x != SIZE[0] or p1.y - p0.y != SIZE[1]:
            geometry_failure("physical_extent_mismatch")
        if not self.GetWindowRect(hwnd, _ref(outer)):
            geometry_failure("window_rect_read_failed")
        observed.append(outer.tuple())
        crop = (p0.x, p0.y, p1.x, p1.y)
        monitor = self.MonitorFromRect(_ref(_Rect(*crop)), 0)  # MONITOR_DEFAULTTONULL
        if not monitor:
            geometry_failure("monitor_missing")
        info = _Monitor(size=_size(_Monitor))
        if not self.GetMonitorInfoW(monitor, _ref(info)):
            geometry_failure("monitor_info_read_failed")
        observed.extend((monitor, info.monitor.tuple()))
        if not _inside(crop, outer.tuple()):
            geometry_failure("outside_window_rect")
        if not _inside(crop, info.monitor.tuple()):
            geometry_failure("outside_monitor_rect")
        self._guard_z_order(hwnd, crop)
        for x, y in ((0, 0), (0, 479), (639, 0), (639, 479), (320, 240), START):
            if self.WindowFromPoint(_Point(p0.x + x, p0.y + y)) != hwnd:
                raise DiagnosticError("receiver_occluded")
        if self.GetForegroundWindow() != hwnd:
            raise DiagnosticError("receiver_unverified")
        return _Window(hwnd, tid, pid, crop)

    def _class_name(self, hwnd):
        name = ct.create_unicode_buffer(96)
        count = self.GetClassNameW(hwnd, name, len(name))
        if not 0 < count < len(name) - 1 or count != len(name.value):
            return None
        return name.value

    def _startup_class(self, hwnd):
        name = self._class_name(hwnd)
        if name is None:
            return None
        # These exact class strings occur in the pinned executable's distinct
        # GameForm and SplashForm DFM headers. Never accept a dimension alone.
        if name == "TGameForm":
            return "game"
        if name == "TSplashForm":
            return "splash"
        if name == "#32770":
            return "native_dialog"
        if name == "TApplication":
            return "vcl_application"
        return "other"

    def _startup_owned_root(self, hwnd, pid, tid):
        owner = _D()
        return (self.GetWindowThreadProcessId(hwnd, _ref(owner)) == tid
                and owner.value == pid and self.GetAncestor(hwnd, 2) == hwnd)

    def startup_role(self, pid, geometry):
        """Read only a bounded owned-root census for an already rejected foreground crop."""
        hwnd, tid, measured_pid = geometry.agreement[:3]
        if measured_pid != pid:
            return None

        def foreground():
            return (self.GetForegroundWindow() == hwnd
                    and self._startup_owned_root(hwnd, pid, tid)
                    and self.IsWindowVisible(hwnd) and not self.IsIconic(hwnd)
                    and self.GetForegroundWindow() == hwnd)

        if not foreground() or (bucket := self._startup_class(hwnd)) is None:
            return None
        agree = (geometry, bucket)
        if bucket == "game":
            return _StartupRole("game_form_foreground", agree) if foreground() else None
        if bucket != "splash":
            return _StartupRole("other_class_foreground", agree) if foreground() else None
        if geometry.client_size != SPLASH_SIZE:
            return _StartupRole("splash_class_extent_unverified", agree) if foreground() else None

        roots = self._startup_root_scan(pid)
        if not foreground() or self._startup_class(hwnd) != "splash":
            return None
        if roots is None or (hwnd, tid, "splash", "visible") not in roots:
            return _StartupRole("splash_foreground_census_unverified", agree)
        games = tuple((window, thread, visibility) for window, thread, kind, visibility in roots
                      if kind == "game")
        if len(games) > 1:
            return _StartupRole("splash_foreground_game_ambiguous", agree + games)
        if games:
            return _StartupRole("splash_foreground_game_" + games[0][2] + "_nonforeground",
                                agree + games)
        return _StartupRole("splash_foreground_game_not_observed", agree)

    def _startup_root_scan(self, pid):
        enumerated = set()
        roots = []
        stopped = False

        @self._enum_proc
        def visit(candidate, _ignored):
            nonlocal stopped
            # Default fail-closed: a stopped/bounded/truncated callback may
            # not turn a partial owned-root list into evidence of absence.
            stopped = True
            try:
                if candidate in enumerated or len(enumerated) >= MAX_ENUM_WINDOWS:
                    return False
                enumerated.add(candidate)
                owner = _D()
                owner_tid = self.GetWindowThreadProcessId(candidate, _ref(owner))
                if not owner_tid:
                    return False
                if owner.value == pid:
                    root = self.GetAncestor(candidate, 2)
                    if not root:
                        return False
                    if root == candidate:
                        kind = self._startup_class(candidate)
                        if kind is None:
                            return False
                        if kind in ("native_dialog", "vcl_application"):
                            kind = "other"  # preserve the existing census role buckets
                        visibility = "not_measured"
                        if kind in ("game", "splash"):
                            visibility = "hidden"
                            if self.IsWindowVisible(candidate):
                                if self.IsIconic(candidate):
                                    visibility = "iconic"
                                else:
                                    cloaked = _D()
                                    if self.DwmGetWindowAttribute(candidate, 14, _ref(cloaked), _size(cloaked)):
                                        return False
                                    visibility = "cloaked" if cloaked.value else "visible"
                        if not self._startup_owned_root(candidate, pid, owner_tid):
                            return False
                        roots.append((candidate, owner_tid, kind, visibility))
                stopped = False
                return True
            except Exception:
                # No exception may cross the Win32 callback ABI.
                return False

        if not self.EnumWindows(visit, 0) or stopped:
            return None
        if any(not self._startup_owned_root(hwnd, pid, tid) for hwnd, tid, _, _ in roots):
            return None
        return tuple(sorted(roots))

    def _foreground_auxiliary(self, hwnd, pid, roots):
        """Read only structural modal evidence from an exact owned foreground root."""
        owned = {handle: (tid, kind) for handle, tid, kind, _ in roots}

        def valid(handle):
            return handle in owned and self._startup_owned_root(handle, pid, owned[handle][0])

        if not valid(hwnd) or self.GetForegroundWindow() != hwnd or not self.IsWindowVisible(hwnd):
            return None
        kind = self._startup_class(hwnd)
        if kind not in ("native_dialog", "vcl_application"):
            return None

        checked = [hwnd]

        def enabled(handle):
            if not valid(handle):
                return "unverified"
            checked.append(handle)
            return "enabled" if self.IsWindowEnabled(handle) else "disabled"

        def enabled_role(role):
            matches = [handle for handle, (_, bucket) in owned.items() if bucket == role]
            return ("not_observed" if not matches else "multiple" if len(matches) > 1
                    else enabled(matches[0]))

        chain = []
        head = hwnd
        chain_end = "unverified"
        for _ in range(MAX_AUXILIARY_OWNERS):
            owner = self.GetWindow(head, 4)  # GW_OWNER, never follow external windows
            if not owner:
                chain_end = "not_observed"
                break
            if owner == hwnd or any(owner == item[0] for item in chain):
                break
            if not valid(owner):
                chain_end = "outside_owned_census"
                break
            owner_kind = self._startup_class(owner)
            if owner_kind is None:
                break
            chain.append((owner, owner_kind))
            checked.append(owner)
            head = owner
        owner_label = chain[0][1] if chain else chain_end
        root_label = (chain[-1][1] if chain else "not_observed") if chain_end == "not_observed" else chain_end
        owner_enabled, popup_state, popup = "not_observed", "not_observed", None
        if chain:
            direct_owner = chain[0][0]
            owner_enabled = enabled(direct_owner)
            popup = self.GetLastActivePopup(direct_owner)
            if popup == hwnd:
                popup_state = "foreground_auxiliary"
            elif popup == direct_owner:
                popup_state = "owner_itself"
            elif popup:
                popup_state = "other_popup"  # do not inspect even a reported other popup
        game_enabled, splash_enabled = enabled_role("game"), enabled_role("splash")
        if (self.GetForegroundWindow() != hwnd or self._startup_class(hwnd) != kind
                or not self.IsWindowVisible(hwnd) or not all(valid(handle) for handle in checked)
                or any(self.GetWindow(source, 4) != owner or self._startup_class(owner) != owner_kind
                       for source, (owner, owner_kind) in zip([hwnd] + [item[0] for item in chain], chain))
                or (chain_end == "not_observed" and self.GetWindow(head, 4))
                or enabled_role("game") != game_enabled or enabled_role("splash") != splash_enabled):
            return None
        if chain and (self.GetLastActivePopup(chain[0][0]) != popup
                      or enabled(chain[0][0]) != owner_enabled):
            return None
        return _ForegroundAuxiliary(
            (hwnd, tuple(chain)), kind, owner_label, root_label,
            owner_enabled, popup_state, game_enabled, splash_enabled)

    def owned_startup_census(self, pid):
        """Observe authored Win32 class buckets independently of focus/geometry."""
        try:
            if self._session(pid) != self._session(os.getpid()):
                return None
            self._input_desktop(None)
            before = self.GetForegroundWindow()
            roots = self._startup_root_scan(pid)
            after = self.GetForegroundWindow()
            self._input_desktop(None)
            if roots is None:
                return None
        except DiagnosticError:
            return None
        focus = ("unverified",)
        if before != after:
            pass  # role inventory still valid; focus raced this census
        elif not before:
            focus = ("none",)
        else:
            match = next(((hwnd, tid, kind) for hwnd, tid, kind, _ in roots if hwnd == before), None)
            if match:
                focus = match[2], match[:2]  # own identity for cross-snapshot agreement only
            else:
                focus = ("not_observed_owned_root",)
        auxiliary = None
        if focus[0] == "other":
            auxiliary = self._foreground_auxiliary(before, pid, roots)
            if self.GetForegroundWindow() != before:
                focus, auxiliary = ("unverified",), None
        return _OwnedCensus(roots, focus, auxiliary)

    def _modal_text_child(self, hwnd, pid, tid):
        """Locate exactly one visible text (not icon/bitmap/owner-drawn) Static child."""
        candidates, eligible, after = set(), None, None
        for _ in range(MAX_MODAL_STATICS + 1):
            child = self.FindWindowExW(hwnd, after, "Static", None)
            if not child:
                return eligible
            if child in candidates or len(candidates) == MAX_MODAL_STATICS:
                return None
            candidates.add(child)
            after = child
            owner = _D()
            if (self.GetWindowThreadProcessId(child, _ref(owner)) != tid or owner.value != pid
                    or self.GetAncestor(child, 1) != hwnd or self._class_name(child) != "Static"):
                return None
            style = self.GetWindowLongPtrW(child, -16)  # GWL_STYLE
            if not style & 0x40000000:  # WS_CHILD
                return None
            # SS_TYPEMASK; SS_LEFT/CENTER/RIGHT, SS_SIMPLE, SS_LEFTNOWORDWRAP.
            # In particular SS_ICON can make WM_GETTEXT return a handle.
            if style & 0x1f in (0, 1, 2, 0x0b, 0x0c) and self.IsWindowVisible(child):
                if eligible is not None:
                    return None
                eligible = child
        return None

    def read_startup_message(self, pid, census, fingerprints):
        """One timed read-only query to a single revalidated owned text control."""
        expected = _verified_native_modal(census)
        if expected is None:
            return None
        hwnd = expected.agreement[0]
        tid = next((thread for handle, thread, _, _ in census.roots if handle == hwnd), None)
        if tid is None:
            return None

        def same_modal():
            try:
                self._input_desktop(tid)
                return (self._session(pid) == self._session(os.getpid())
                        and self._foreground_auxiliary(hwnd, pid, census.roots) == expected)
            except DiagnosticError:
                return False

        if not same_modal() or not (child := self._modal_text_child(hwnd, pid, tid)) or not same_modal():
            return None
        text, copied = (ct.c_uint16 * _DIALOG_UNITS)(), _U()
        try:
            # Exactly WM_GETTEXT. Do not send keyboard, mouse, button or close
            # messages. BLOCK | ABORTIFHUNG | ERRORONEXIT; never extend timeout.
            if not self.SendMessageTimeoutW(child, 0x000d, len(text), ct.addressof(text), 0x23,
                                            MODAL_READ_TIMEOUT_MS, _ref(copied)):
                return None
            count = copied.value
            if not 0 < count < len(text) - 1 or text[count] or 0 in text[:count]:
                return None
            if not same_modal() or self._modal_text_child(hwnd, pid, tid) != child or not same_modal():
                return None
            # No stripping, text display, lossy conversion, or normalization.
            branch = fingerprints.get(hashlib.sha256(ct.string_at(text, count*2)).digest())
            return _ModalRead(branch, (hwnd, tid, child)) if branch in _DIALOG_BRANCHES else None
        finally:
            ct.memset(text, 0, _size(text))

    def capture(self, rect):
        w, h = SIZE
        screen = self.GetDC(None)
        if not screen:
            raise DiagnosticError("capture_unverified")
        target = bitmap = original = None
        try:
            target = self.CreateCompatibleDC(screen)
            if not target:
                raise DiagnosticError("capture_unverified")
            ptr = _H()
            # Exact 32-bit top-down DIB; take only the recorded physical crop.
            header = _BMHeader(size=_size(_BMHeader), width=w, height=-h, planes=1, bpp=32)
            bitmap = self.CreateDIBSection(screen, _ref(_BMInfo(header=header)), 0, _ref(ptr), None, 0)
            if not bitmap or not ptr.value:
                raise DiagnosticError("capture_unverified")
            original = self.SelectObject(target, bitmap)
            if not original or original == _H(-1).value:
                original = None
                raise DiagnosticError("capture_unverified")
            if (not self.BitBlt(target, 0, 0, w, h, screen, rect[0], rect[1], 0x00CC0020)
                    or not self.GdiFlush()):
                raise DiagnosticError("capture_unverified")  # SRCCOPY, same as live canary
            return Image.frombytes("RGB", SIZE, ct.string_at(ptr, w*h*4), "raw", "BGRX")
        finally:
            if original:
                self.SelectObject(target, original)
            if bitmap:
                self.DeleteObject(bitmap)
            if target:
                self.DeleteDC(target)
            self.ReleaseDC(None, screen)


class _Receiver:
    def __init__(self, api, locked, require_live):
        self.api, self.locked, self.require_live = api, locked, require_live
        self.sent = False

    def assert_current(self):
        self.require_live()
        if self.api.current(self.locked.pid) != self.locked:
            raise DiagnosticError("receiver_unverified")
        self.require_live()

    def role(self, pid):
        if pid != self.locked.pid:
            return False
        self.assert_current()
        return True

    def grab(self):
        self.assert_current()
        frame = self.api.capture(self.locked.rect)
        self.assert_current()
        return frame

    def _point(self, local):
        return _Point(self.locked.rect[0] + local[0], self.locked.rect[1] + local[1])

    def _at_pointer(self, p):
        current = _Point()
        return (self.api.GetCursorPos(_ref(current)) and (current.x, current.y) == (p.x, p.y)
                and self.api.WindowFromPoint(p) == self.locked.hwnd)

    def move(self, local):
        if local not in (START, START_NEUTRAL):
            raise DiagnosticError("start_input_guard_rejected")
        self.assert_current()
        p = self._point(local)
        if self.api.WindowFromPoint(p) != self.locked.hwnd or not self.api.SetCursorPos(p.x, p.y):
            raise DiagnosticError("start_input_guard_rejected")
        self.assert_current()
        if not self._at_pointer(p):
            raise DiagnosticError("start_input_guard_rejected")

    def click_start(self):
        self.assert_current()
        p = self._point(START)
        if self.sent or not self._at_pointer(p) or self.api.GetAsyncKeyState(1) & 0x8000:
            raise DiagnosticError("start_input_guard_rejected")
        self.sent = True
        # One physical input pair as in the canary. The child's exact PC134
        # wait is a gated postcondition, not message-receipt instrumentation.
        pair = (_Input * 2)(_Input(0, _Mouse(0, 0, 0, 2, 0, 0)),
                            _Input(0, _Mouse(0, 0, 0, 4, 0, 0)))
        count = self.api.SendInput(2, pair, _size(_Input))
        if count != 2:
            if count == 1:
                self.assert_current()
                if self._at_pointer(p):
                    self.api.SendInput(1, ct.pointer(pair[1]), _size(_Input))
            raise DiagnosticError("start_input_unverified")


def _bind_receiver(api, pid, require_live, *, now=time.monotonic, sleep=time.sleep,
                   startup_probe=False, message_fingerprints=None):
    began = now()
    deadline = began + STARTUP_SECONDS
    max_polls = round((STARTUP_SECONDS + VERIFIED_SPLASH_EXTRA_SECONDS) / STARTUP_POLL_SECONDS)
    previous, strongest = None, "receiver_unverified"
    previous_geometry = retained_geometry = None
    previous_startup = retained_startup = None
    startup_ms = None
    census = _CensusTracking(message_fingerprints) if startup_probe else None
    in_grace = False
    grace_extra_sample = False
    for _ in range(max_polls):
        stamp = now()
        if stamp >= deadline:
            if (not in_grace and previous_startup is not None
                    and previous_startup == retained_startup
                    and previous_startup.role == "splash_foreground_game_not_observed"
                    and startup_ms is not None
                    and (stamp - began) * 1000 - startup_ms <= 250):
                # Only a recently double-verified authored splash with a
                # complete no-main census can extend observation. No input.
                require_live()
                in_grace = True
                deadline = began + STARTUP_SECONDS + VERIFIED_SPLASH_EXTRA_SECONDS
            else:
                break
        try:
            require_live()
            candidate = api.current(pid)
            require_live()
        except DiagnosticError as err:
            if err.code != "receiver_unverified":
                strongest = err.code
            previous = None
            startup = None
            if isinstance(err, _GeometryError):
                require_live()
                if previous_geometry == err.observation and retained_geometry is None:
                    retained_geometry = err.observation
                previous_geometry = err.observation
                if startup_probe:
                    startup = api.startup_role(pid, err.observation)
                    require_live()
                if startup is not None and startup == previous_startup:
                    retained_startup = startup
                    # Time since receiver polling began, not process uptime.
                    startup_ms = min(round((now() - began) * 1000),
                                     (STARTUP_SECONDS + VERIFIED_SPLASH_EXTRA_SECONDS) * 1000)
            else:
                previous_geometry = None
            previous_startup = startup
            if census is not None:
                census.observe(api, pid, require_live, now, began)
            # Only one extra sample to confirm a newly appeared game class
            # while the verified splash retains the foreground. Unknown,
            # changed, or unrelated rejected candidates terminate grace.
            if in_grace and (startup is None
                             or startup.role != "splash_foreground_game_not_observed"):
                if (grace_extra_sample or startup is None
                        or not startup.role.startswith("splash_foreground_game_")
                        or not startup.role.endswith("_nonforeground")):
                    break
                grace_extra_sample = True
        else:
            previous_geometry = previous_startup = None
            if previous == candidate:
                return _Receiver(api, candidate, require_live)
            previous = candidate
        sleep(STARTUP_POLL_SECONDS)
    if strongest == "receiver_geometry_mismatch" and retained_geometry is not None:
        if retained_startup is not None:
            # Publish the geometry associated with the retained role, never a
            # previously rejected window's unrelated dimensions.
            retained_geometry = retained_startup.agreement[0]
        raise _GeometryError(retained_geometry, retained_startup, startup_ms,
                             census=census.report() if census is not None else None)
    raise DiagnosticError(strongest, census=census.report() if census is not None else None)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game_dir", type=Path, help="authenticated original staging root")
    args = parser.parse_args(argv)
    receipt = _Receipt()
    geometry = startup = startup_ms = census = None
    try:
        desktop = _Desktop()
        with desktop.scope():
            receipt.phase = "desktop_ready"
            with launch_owned_original(args.game_dir, role="original") as original:
                receipt.phase = "original_launched"
                receiver = _bind_receiver(
                    desktop, original.pid, original.require_live, startup_probe=True,
                    message_fingerprints=original.dialog_fingerprints,
                )
                _observe(receipt, receiver, original)
    except DiagnosticError as err:
        receipt.reason = err.code
        if receipt.phase == "original_launched":
            census = err.census
            if isinstance(err, _GeometryError):
                geometry, startup, startup_ms = err.observation, err.startup, err.startup_elapsed_ms
    except StateError as err:
        receipt.reason = err.code if err.code in REASONS else "internal_error"
    except Exception:
        receipt.reason = "internal_error"
    print("WINDOWS_OPENING_DIAGNOSTIC=" + receipt.encode(geometry, startup, startup_ms, census) + " ORIGINAL_PAIR=NOT_RUN")
    # Nonzero means this diagnostic couldn't complete, not a parity failure.
    return 0 if receipt.reason == "receipt" else 2


if __name__ == "__main__":
    raise SystemExit(main())
