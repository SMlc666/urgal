"""Normal pointer and key pairs for the trusted, launch-owned Windows game."""
import ctypes as C
from dataclasses import dataclass
from threading import Lock
import time
import unicodedata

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
        "GetAsyncKeyState": ([C.c_int], C.c_int16),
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
            expected = size is not None and (rect.left, rect.top, rect.right, rect.bottom) == (0, 0, *size)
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



# Dialog text never becomes an exported field. These are literal, general
# UI-message categories, not a diagnosis inferred from the window class.
DIALOG_REASONS = frozenset((
    "not_observed", "text_unavailable", "multiple_dialogs", "unclassified",
    "authorization", "launcher_or_installation", "installation_media",
    "runtime_dependency", "data_file_missing", "file_missing", "file_read_error",
    "graphics", "audio", "configuration", "environment",
))


def _dialog_reason(texts):
    text = unicodedata.normalize("NFKC", " ".join(texts)).casefold()
    if not text.strip():
        return "text_unavailable"

    def mentions(*words):
        return any(word in text for word in words)

    missing = mentions("not found", "cannot find", "could not find", "missing",
                       "見つから", "見つかりません", "存在しません", "ありません",
                       "找不到", "未找到", "不存在", "缺少", "缺失")
    failure = missing or mentions("cannot", "failed", "error", "unable", "できません",
                                  "失敗", "エラー", "无法", "不能", "失败", "错误")
    # Explicit authorization terms only; a generic error, reg.dat or access
    # denial is not proof of licensing or protection.
    if mentions("license", "licence", "activation", "activate", "authorization", "authentication",
                "serial number", "product key", "registration code", "ライセンス", "認証",
                "シリアル番号", "プロダクトキー", "登録コード", "授权", "授權", "激活",
                "序列号", "序號", "注册码", "註冊碼"):
        return "authorization"
    if mentions("disk space", "ディスク容量", "空き容量", "磁盘空间", "磁碟空間"):
        return "environment"
    if mentions("cd-rom", "dvd-rom", "game disc", "game disk", "insert disc", "insert disk",
                "ゲームディスク", "インストールディスク", "ディスクを挿入", "ディスクを入れ", "光盘", "光碟"):
        return "installation_media"
    if mentions("start.exe", "startmenu.exe", "launcher", "ランチャー", "インストール",
                "installation", "install the", "installed correctly", "安装", "安裝"):
        return "launcher_or_installation"
    if failure and mentions(".dll", "directx", "visual c++", "runtime library", "ランタイム",
                            "运行库", "執行階段"):
        return "runtime_dependency"
    if missing and mentions("scene.pck", "gameexe.dat", "game data", "ゲームデータ", "游戏数据", "遊戲資料"):
        return "data_file_missing"
    if failure and mentions("direct3d", "directdraw", "graphics", "グラフィック", "描画", "图形", "顯示卡"):
        return "graphics"
    if failure and mentions("directsound", "audio", "sound device", "サウンド", "音声", "音频", "音訊"):
        return "audio"
    if mentions("registry", "reg.dat", "レジストリ", "注册表", "登錄檔", "configuration",
                "設定ファイル", "配置文件", "設定檔"):
        return "configuration"
    if mentions("access denied", "permission denied", "privilege", "unsupported os", "operating system",
                "アクセスが拒否", "権限", "動作環境", "权限", "拒绝访问", "操作系统", "執行環境"):
        return "environment"
    if mentions("file", "directory", "folder", "ファイル", "ディレクトリ", "フォルダ",
                "文件", "檔案", "目录", "資料夾"):
        if missing:
            return "file_missing"
        if failure or mentions("読み込め", "開けません", "无法读取", "无法打开", "讀取失敗"):
            return "file_read_error"
    return "unclassified"


def observe_owned_dialog_reason(pid, *, api=None):
    """Classify one visible same-process standard dialog, never return its text."""
    try:
        u = _user() if api is None else api
        if api is None:
            for name, args, result in (
                ("EnumChildWindows", [HANDLE, _ENUM, C.c_ssize_t], C.c_int),
                ("GetAncestor", [HANDLE, DWORD], HANDLE),
                ("GetWindowTextW", [HANDLE, C.POINTER(C.c_wchar), C.c_int], C.c_int),
                ("GetWindowLongW", [HANDLE, C.c_int], LONG),
                ("SendMessageTimeoutW", [HANDLE, DWORD, C.c_size_t, C.c_ssize_t, DWORD,
                                         DWORD, C.POINTER(C.c_size_t)], C.c_ssize_t),
            ):
                method = getattr(u, name)
                method.argtypes, method.restype = args, result

        def owned_class(window, cls):
            name = C.create_unicode_buffer(32)
            return (_belongs(u, window, pid) and u.IsWindowVisible(window)
                    and u.GetClassNameW(window, name, len(name)) and name.value.casefold() == cls)

        dialogs = []

        @_ENUM
        def top(window, _):
            if len(dialogs) < 2 and owned_class(window, "#32770"):
                dialogs.append(window)
            return 1

        if not u.EnumWindows(top, 0) or not dialogs:
            return "text_unavailable"
        if len(dialogs) != 1:
            return "multiple_dialogs"
        dialog = dialogs[0]
        if not owned_class(dialog, "#32770"):
            return "text_unavailable"
        texts = []
        buffer = C.create_unicode_buffer(1024)
        n = u.GetWindowTextW(dialog, buffer, len(buffer))
        if 0 < n < len(buffer) - 1 and owned_class(dialog, "#32770"):
            texts.append(buffer.value)

        def same_static(window):
            # Static text types only; never query an Edit/password/Button or
            # icon/bitmap/owner-draw control (WM_GETTEXT can return a handle).
            return (owned_class(dialog, "#32770") and owned_class(window, "static")
                    and u.GetAncestor(window, 2) == dialog
                    and (u.GetWindowLongW(window, -16) & 0x1f) in (0, 1, 2, 11, 12))

        reads, unavailable = 0, False

        @_ENUM
        def label(window, _):
            nonlocal reads, unavailable
            if not same_static(window):
                return 1
            if reads >= 8:
                unavailable = True
                return 0
            reads += 1
            value, copied = C.create_unicode_buffer(1024), C.c_size_t()
            # WM_GETTEXT for a standard Static; SMTO_BLOCK | ABORTIFHUNG |
            # ERRORONEXIT. Fixed bounds, no click/focus/key/control mutation.
            ok = u.SendMessageTimeoutW(window, 0x000d, len(value), C.addressof(value),
                                       0x23, 80, C.byref(copied))
            if not ok or copied.value >= len(value) - 1 or not same_static(window):
                unavailable = True
            elif copied.value:
                texts.append(value.value)
            return 1

        u.EnumChildWindows(dialog, label, 0)
        if not owned_class(dialog, "#32770"):
            return "text_unavailable"
        reason = _dialog_reason(texts)
        return "text_unavailable" if reason == "unclassified" and unavailable else reason
    except (OSError, TypeError, ValueError):
        return "text_unavailable"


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


@dataclass
class PointerAttempt:
    """Optional fixed host observations; none is native input delivery."""
    boundary: str = "unobserved"
    move: str = "not_attempted"
    staging: str = "not_attempted"
    down: str = "not_attempted"
    up: str = "not_attempted"


def tap_owned_client(pid, *, size, point, api=None, sleep=time.sleep, before_press=None, recheck=False,
                     expected_window=None, uncoalesced_move=False, before_release=None, attempt=None,
                     drag_point=None, after_drag=None):
    """Send one owned pointer pair; optional one held move with a native phase gate."""
    def refused(reason, boundary):
        if attempt is not None:
            attempt.boundary = boundary
        return reason

    if before_release is not None and (expected_window is None or not recheck or before_press is None):
        return refused("native_input_release_unverified", "release_scope")
    if ((drag_point is None) != (after_drag is None)
            or drag_point is not None and (not uncoalesced_move or before_release is None or not callable(after_drag)
                                          or type(drag_point) not in (tuple,list) or len(drag_point)!=2
                                          or any(type(n) is not int for n in drag_point))):
        return refused("native_input_release_unverified", "release_scope")
    u = api if api is not None else _user()
    w, h = size
    x, y = point
    if (not 0 < x < w - 1 or not 0 < y < h - 1 or drag_point is not None
            and (tuple(drag_point)==(x,y) or not 0<drag_point[0]<w-1 or not 0<drag_point[1]<h-1)):
        return refused("native_input_point_refused", "point_bounds")
    window = u.GetForegroundWindow()
    if not _belongs(u, window, pid) or (expected_window is not None and window != expected_window):
        return refused("native_input_foreground_refused", "foreground_window")
    rect = _Rect()
    p = _Point(x, y)
    if (not u.GetClientRect(window, C.byref(rect))
            or (rect.left, rect.top, rect.right, rect.bottom) != (0, 0, w, h)
            or not u.ClientToScreen(window, C.byref(p))):
        return refused("native_input_geometry_refused", "client_geometry")
    hit_window = u.WindowFromPoint(p)
    if not _belongs(u, hit_window, pid):
        return refused("native_input_target_refused", "initial_hit_window")
    actual = _Point()

    def send(flags, dx=0, dy=0):
        event = _Input(0, _Mouse(dx=dx, dy=dy, flags=flags))
        return u.SendInput(1, C.byref(event), C.sizeof(event)) == 1

    if uncoalesced_move:
        if expected_window is None or not recheck or before_press is None:
            return refused("native_input_move_refused", "move_scope")
        # SM_X/Y/CX/CYVIRTUALSCREEN, including negative monitor origins.
        desktop = tuple(u.GetSystemMetrics(metric) for metric in (76, 77, 78, 79))
        vx, vy, vw, vh = desktop
        dx, dy = _absolute_coordinate(p.x, vx, vw), _absolute_coordinate(p.y, vy, vh)
        if dx is None or dy is None:
            return refused("native_input_move_refused", "desktop_mapping")
        if not u.GetCursorPos(C.byref(actual)):
            return refused("native_input_move_refused", "initial_cursor_read")
        if (actual.x, actual.y) == (p.x, p.y):
            # Only stage when already stationary. x-1 is in the client and
            # adjacent to the typed interior point; require the same hit window.
            stage = _Point(x - 1, y)
            if (u.GetForegroundWindow() != window or not u.ClientToScreen(window, C.byref(stage))
                    or (stage.x, stage.y) == (p.x, p.y) or u.WindowFromPoint(stage) != hit_window):
                return refused("native_input_move_refused", "staging_target")
            if attempt is not None:
                attempt.staging = "attempted"
            if (not u.SetCursorPos(stage.x, stage.y) or not u.GetCursorPos(C.byref(actual))
                    or (actual.x, actual.y) != (stage.x, stage.y)):
                return refused("native_input_move_refused", "staging_unconfirmed")
            if attempt is not None:
                attempt.staging = "position_seen"
        mapped = _Point(x, y)
        if (u.GetForegroundWindow() != window or not _belongs(u, window, pid)
                or not u.GetClientRect(window, C.byref(rect))
                or (rect.left, rect.top, rect.right, rect.bottom) != (0, 0, w, h)
                or not u.ClientToScreen(window, C.byref(mapped))
                or (mapped.x, mapped.y) != (p.x, p.y)
                or u.WindowFromPoint(mapped) != hit_window or not _belongs(u, hit_window, pid)
                or tuple(u.GetSystemMetrics(metric) for metric in (76, 77, 78, 79)) != desktop):
            return refused("native_input_move_refused", "pre_move_recheck")
        if not send(_ABSOLUTE_UNCOALESCED_MOVE, dx, dy):
            if attempt is not None:
                attempt.move = "submission_refused"
            return refused("native_input_move_refused", "move_submission")
        if attempt is not None:
            attempt.move = "queued"
        # SendInput confirms insertion into the input stream, not that
        # GetCursorPos has observed the queued move. Never reissue it.
        # Wait only while the pointer is still at its previous position
        # and the same process still owns the foreground window.
        previous = (actual.x, actual.y)
        for observation in range(5):
            if (u.GetForegroundWindow() != window or not _belongs(u, window, pid)
                    or not u.GetCursorPos(C.byref(actual))):
                return refused("native_input_target_refused", "arrival_scope_or_read")
            position = actual.x, actual.y
            if position == (p.x, p.y):
                break
            if position != previous:
                return refused("native_input_target_refused", "arrival_intervened")
            if observation == 4:
                return refused("native_input_target_refused", "arrival_not_seen")
            sleep(.005)
        if attempt is not None:
            attempt.move = "position_seen"
    elif not u.SetCursorPos(p.x, p.y):
        return refused("native_input_target_refused", "position_set")

    if (not u.GetCursorPos(C.byref(actual)) or (actual.x, actual.y) != (p.x, p.y)
            or u.GetForegroundWindow() != window or not _belongs(u, u.WindowFromPoint(actual), pid)
            or (uncoalesced_move and u.WindowFromPoint(actual) != hit_window)):
        return refused("native_input_target_refused", "post_move_recheck")

    if before_press is not None:
        if attempt is not None:
            attempt.boundary = "native_hover_gate"
        if not before_press():
            return refused("native_input_unexpected_prior_event", "native_hover_gate")

    def same_receiver(logical=(x,y), screen=p):
        rect2 = _Rect()
        same_point = _Point(*logical)
        return not (u.GetForegroundWindow() != window or not _belongs(u, window, pid)
                    or not u.GetClientRect(window, C.byref(rect2))
                    or (rect2.left, rect2.top, rect2.right, rect2.bottom) != (0, 0, w, h)
                    or not u.ClientToScreen(window, C.byref(same_point))
                    or (same_point.x, same_point.y) != (screen.x, screen.y)
                    or not u.GetCursorPos(C.byref(actual)) or (actual.x, actual.y) != (screen.x, screen.y)
                    or not _belongs(u, u.WindowFromPoint(actual), pid)
                    or (uncoalesced_move and u.WindowFromPoint(actual) != hit_window))

    def move_held():
        # Same exact client, geometry, hit-window and known desktop mapping;
        # one queued absolute move, no retries or alternate endpoint.
        end = _Point(*drag_point)
        if (not same_receiver() or not u.ClientToScreen(window,C.byref(end))
                or u.WindowFromPoint(end)!=hit_window or not _belongs(u,hit_window,pid)
                or tuple(u.GetSystemMetrics(metric) for metric in (76,77,78,79))!=desktop):
            return None
        dx,dy=_absolute_coordinate(end.x,vx,vw),_absolute_coordinate(end.y,vy,vh)
        if dx is None or dy is None or not send(_ABSOLUTE_UNCOALESCED_MOVE,dx,dy):
            return None
        for observation in range(5):
            if (u.GetForegroundWindow()!=window or not _belongs(u,window,pid)
                    or not u.GetCursorPos(C.byref(actual))):
                return None
            position=(actual.x,actual.y)
            if position==(end.x,end.y):
                return end if same_receiver(drag_point,end) else None
            if position!=(p.x,p.y) or observation==4:
                return None
            sleep(.005)
        return None

    # The native hover/same-owner check can wait. Recheck after it, not
    # just before. For the opt-in held observer also require no existing buttons.
    if recheck and not same_receiver():
        return refused("native_input_target_refused", "pre_down_recheck")
    if before_release is not None and any(u.GetAsyncKeyState(vk) & 0x8000 for vk in (1, 2, 4)):
        return refused("native_input_down_refused", "existing_button")
    if attempt is not None:
        attempt.down = "attempted"
        attempt.boundary = "down_submission"
    if not send(0x0002):  # MOUSEEVENTF_LEFTDOWN
        if attempt is not None:
            attempt.down = "submission_refused"
        return refused("native_input_down_refused", "down_submission")
    if attempt is not None:
        attempt.down = "queued"
    release_qualified = False
    try:
        if before_release is None:
            sleep(.035)
            release_qualified = True
        else:
            if attempt is not None:
                attempt.boundary = "native_capture_gate"
            if before_release() is True:
                if attempt is not None:
                    attempt.boundary = "post_capture_recheck"
                if drag_point is None:
                    release_qualified = same_receiver()
                else:
                    end = move_held()
                    if end is not None and after_drag() is True:
                        release_qualified = same_receiver(drag_point,end)
    finally:
        if attempt is not None:
            if release_qualified:
                attempt.boundary = "release_submission_or_focus"
            attempt.up = "attempted"
        success = send(0x0004)  # Cleanup even on a refused held witness; never retry.
        if attempt is not None:
            attempt.up = "queued" if success else "submission_refused"
    if not release_qualified:
        return "native_input_release_unverified"
    if not success or u.GetForegroundWindow() != window:
        return refused("native_input_up_unverified", "release_submission_or_focus")
    if attempt is not None:
        attempt.boundary = "completed"
    return None


class _GuiThreadInfo(C.Structure):
    _fields_ = [("size", DWORD), ("flags", DWORD),
                *[(name, HANDLE) for name in ("active", "focus", "capture", "menu", "move_size", "caret")],
                ("caret_rect", _Rect)]


class _Key(C.Structure):
    _fields_ = [("vk", C.c_uint16), ("scan", C.c_uint16), ("flags", DWORD),
                ("time", DWORD), ("extra", C.c_size_t)]


class _InputPayload(C.Union):
    _fields_ = [("mouse", _Mouse), ("key", _Key)]


class _KeyboardInput(C.Structure):
    _fields_ = [("type", DWORD), ("payload", _InputPayload)]


@dataclass(frozen=True)
class FirstLWindow:
    """Producer's current clean SR01 first-row poll, not an input receipt.

    The caller must join the owned chart/worker and real DirectInput poll.
    The sample timestamp is native QPC converted to microseconds.
    """

    window: int
    worker: int
    sampled_us: int
    previous: int
    current: int
    tick: int


@dataclass(frozen=True)
class FirstLDispatch:
    """Host submission bounds, not proof that the game got an event."""

    start_us: int
    end_us: int
    lower_tick: int


@dataclass(frozen=True)
class FirstLObservedDispatch:
    """Owned OS request bounds, explicitly not a native timestamp fence."""

    start_us: int
    end_us: int
    coarse_before: int | None = None
    coarse_after: int | None = None


FIRST_L_SUBMISSIONS = ("returned_zero", "returned_partial", "returned_full")


@dataclass
class FirstLSubmission:
    """Optional local record of the first SendInput return, not game delivery."""

    state: str = "unobserved"


def owned_first_l_once(pid, *, expected_window, before_press, qpc_us, event_tick=None,
                       size=(640, 480), api=None, submission=None, observational=False, coarse_clock=None):
    """Bound attempt at the fixed first chart L, with no retry or retarget.

    The callback returns a qualified FirstLWindow or refuses. The clock
    must share its producer's QPC epoch; it is not a schedule or a bound
    on future polling. FirstLDispatch means Windows accepted the pair;
    the caller must separately certify the buffered edge/target-row score.
    Observational mode uses QPC only; it cannot produce that causal
    receipt, even if a native event really scored.
    """
    if (not callable(qpc_us) or type(observational) is not bool
            or (event_tick is not None if observational else not callable(event_tick))
            or (coarse_clock is not None and (not observational or not callable(coarse_clock)))):
        raise TypeError("first_l_clock_unavailable")
    if submission is not None and (type(submission) is not FirstLSubmission or submission.state != "unobserved"):
        raise TypeError("first_l_submission_unavailable")
    if observational and api is None and coarse_clock is None:
        try:
            coarse_clock = _first_l_coarse_clock()
        except FirstLClockUnavailable:
            pass  # Preserve WinMM-only observation, not the coarse advisory.
    api = api if api is not None else _keyboard_user(first_l=True)
    spent, lock = False, Lock()

    def attempt():
        nonlocal spent
        with lock:
            if spent:
                return "first_l_attempt_used"
            spent = True
        return _owned_keyboard_pair(pid, expected_window, before_press, size, api,
                                    qpc_us, event_tick, submission, observational, coarse_clock)

    return attempt


def press_owned_selector_space(pid, *, expected_window, before_press, size=(640, 480), api=None):
    """One normal Space pair on the owned focused chart selector; never retry a down."""
    return _owned_keyboard_pair(pid, expected_window, before_press, size, api)


def press_owned_siglus_enter(pid, *, expected_window, before_press, size, tags, api=None):
    """One ordinary Enter pair for a current native-owned Siglus wait.

    Distinct local dwExtraInfo values bind the real WndProc messages to
    these exact host insertions. They are never input credentials or logs.
    The native gate must attest the same GUI thread, not a worker thread.
    """
    if (type(tags) is not tuple or len(tags) != 2 or tags[0] == tags[1]
            or any(type(v) is not int or not 0 < v < 2**32 for v in tags)):
        return "siglus_enter_tag_refused"
    return _owned_keyboard_pair(pid, expected_window, before_press, size, api, enter_tags=tags)


def _keyboard_user(*, first_l):
    u = _user()
    u.GetGUIThreadInfo.argtypes = [DWORD, C.POINTER(_GuiThreadInfo)]
    u.GetGUIThreadInfo.restype = C.c_int
    u.GetAsyncKeyState.argtypes = [C.c_int]
    u.GetAsyncKeyState.restype = C.c_int16
    if first_l:
        u.GetKeyboardLayout.argtypes = [DWORD]
        u.GetKeyboardLayout.restype = HANDLE
        u.MapVirtualKeyExW.argtypes = [C.c_uint, C.c_uint, HANDLE]
        u.MapVirtualKeyExW.restype = C.c_uint
    return u


def _owned_keyboard_pair(pid, expected_window, before_press, size, api,
                         qpc_us=None, event_tick=None, submission=None, observational=False, coarse_clock=None,
                         *, enter_tags=None):
    first_l = qpc_us is not None
    siglus_enter = enter_tags is not None
    prefix, held_key = (("first_l", 0x4c) if first_l else
                        ("siglus_enter", 0x0d) if siglus_enter else ("selector_key", 0x20))
    u = api if api is not None else _keyboard_user(first_l=first_l)

    def ready(*, check_keys=True):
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
                or (check_keys and any(u.GetAsyncKeyState(vk) & 0x8000
                                       for vk in (held_key, 0x10, 0x11, 0x12, 0x5b, 0x5c)))):
            return None
        if first_l:
            layout = u.GetKeyboardLayout(thread)
            if not layout or u.MapVirtualKeyExW(0x26, 3, layout) != held_key:
                return None  # Do not change layout to make the held-key guard work.
        return thread

    thread = ready()
    if thread is None:
        return prefix + "_focus_refused"
    evidence = before_press()
    if first_l:
        # Pinned chart first L. Require a nonempty interval wholly inside
        # the early half of GREAT. A coarse crossing is not current proof.
        if (type(evidence) is not FirstLWindow
                or type(evidence.sampled_us) is not int or not 0 <= evidence.sampled_us < 2**53
                or type(evidence.tick) is not int or not 0 <= evidence.tick < 2**32
                or type(evidence.previous) is not int or type(evidence.current) is not int
                or not 869395 - 1764 <= evidence.previous < evidence.current <= 869395):
            return prefix + "_native_refused"
        provenance = evidence.window, evidence.worker
    else:
        provenance = evidence
    if (type(provenance) is not tuple or len(provenance) != 2
            or any(type(v) is not int or not 0 < v < 2**32 for v in provenance)
            or provenance[0] != expected_window):
        return prefix + "_native_refused"
    if siglus_enter:
        if provenance[1] != thread:
            return prefix + "_native_refused"
    elif provenance[1] == thread:
        return prefix + "_worker_is_gui"
    if ready() != thread or u.GetForegroundWindow() != expected_window:
        return prefix + "_focus_refused"
    # Physical L scan key (not text or an application-specific message),
    # versus the unchanged normal selector Space virtual-key pair.
    vk, scan, down_flag = (0, 0x26, 0x0008) if first_l else (held_key, 0, 0)
    tags = enter_tags if siglus_enter else (0, 0)
    down, up = (_KeyboardInput(1, _InputPayload(key=_Key(vk=vk, scan=scan,
                      flags=down_flag | flags, extra=tag)))
                for flags, tag in zip((0, 2), tags))
    pair = (_KeyboardInput * 2)(down, up)
    length = C.sizeof(_KeyboardInput)
    if length != C.sizeof(_Input):
        return prefix + "_layout_refused"
    def sample_coarse():
        if coarse_clock is not None:
            try:
                n = coarse_clock()
                return n if type(n) is int and 0 <= n < 2**32 else None
            except (OSError, ValueError, TypeError, OverflowError):
                pass
        return None

    coarse_before = None
    if first_l:
        if observational:
            sampled_before = qpc_us()
            if u.GetForegroundWindow() != expected_window:
                return prefix + "_focus_refused"
            coarse_before = sample_coarse()
        else:
            tick = event_tick()
        now = qpc_us()
        if type(now) is not int or not 0 <= now - evidence.sampled_us <= 8000:
            return prefix + "_opportunity_stale"
        if observational:
            if type(sampled_before) is not int or not evidence.sampled_us <= sampled_before <= now:
                return prefix + "_clock_refused"
        else:
            if type(tick) is not int or not 0 <= tick < 2**32:
                return prefix + "_clock_refused"
            delay = (tick - evidence.tick) & 0xffffffff
            if not 0 < delay <= 10 or abs(delay * 1000 - (now - evidence.sampled_us)) > 2500:
                return prefix + "_clock_refused"
            if u.GetForegroundWindow() != expected_window:
                return prefix + "_focus_refused"
    count = u.SendInput(2, C.cast(pair, C.POINTER(_Input)), length)
    if submission is not None and type(count) is int and 0 <= count <= 2:
        # An OS return counts insertions by this call only. Preserve it
        # even if the existing release or subsequent focus check fails.
        submission.state = FIRST_L_SUBMISSIONS[count]
    if observational and type(count) is not int:
        return prefix + "_pair_unverified"
    if observational and count == 2:
        end = qpc_us()
        coarse_after = sample_coarse()
        if type(end) is not int or not 0 <= end - now <= 8000 or ready(check_keys=False) != thread:
            return prefix + "_pair_unverified"
        return FirstLObservedDispatch(now, end, coarse_before, coarse_after)
    if count == 1:  # Cleanup of our down only; no second down and never a pass.
        u.SendInput(1, C.cast(C.byref(up), C.POINTER(_Input)), length)
    if (count != 2 or u.GetForegroundWindow() != expected_window
            or siglus_enter and ready(check_keys=False) != thread):
        return prefix + "_pair_unverified"
    if first_l:
        end = qpc_us()
        if type(end) is not int or not 0 <= end - now <= 8000 or ready(check_keys=False) != thread:
            return prefix + "_pair_unverified"
        return FirstLDispatch(now, end, tick)
    return None


class FirstLClockUnavailable(OSError):
    """Only a fixed loader label is returned to the paired worker."""


def _first_l_precise_clock():
    # The API-set export is available even when the kernel32 facade
    # lacks this symbol. Restrict any DLL dependency lookup to System32.
    try:
        api = C.WinDLL("api-ms-win-core-realtime-l1-1-1.dll", winmode=0x800)
        precise = api.QueryInterruptTimePrecise
        precise.argtypes, precise.restype = [C.POINTER(C.c_uint64)], None
    except (OSError, AttributeError):
        raise FirstLClockUnavailable("first_l_realtime_api_unavailable") from None
    return precise


def _first_l_legacy_clock():
    try:
        legacy = C.WinDLL("winmm.dll", winmode=0x800).timeGetTime
        legacy.argtypes, legacy.restype = [], DWORD
    except (OSError, AttributeError):
        raise FirstLClockUnavailable("first_l_winmm_api_unavailable") from None
    return legacy


def _first_l_coarse_clock():
    # Supplemental same-family sample only, never the strict event fence.
    try:
        coarse = C.WinDLL("kernel32.dll", winmode=0x800).GetTickCount
        coarse.argtypes, coarse.restype = [], DWORD
    except (OSError, AttributeError):
        raise FirstLClockUnavailable("first_l_coarse_api_unavailable") from None
    return coarse


def first_l_event_clock():
    precise, legacy = _first_l_precise_clock(), _first_l_legacy_clock()

    def qualified_tick():
        slot = C.c_uint64()
        precise(C.byref(slot))
        before = slot.value
        coarse = legacy()
        precise(C.byref(slot))
        return _checked_first_l_tick(before, coarse, slot.value)

    return qualified_tick


def _checked_first_l_tick(before, coarse, after):
    # Match the documented DirectInput clock family against precise
    # interrupt uptime at this request; never credit that same bucket.
    lo, hi = (before // 10000) & 0xffffffff, (after // 10000) & 0xffffffff
    if not 0 <= after - before <= 10000 or coarse not in (lo, hi):
        return None
    return hi
