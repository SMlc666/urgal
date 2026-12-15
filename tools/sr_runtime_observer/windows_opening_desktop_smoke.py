"""Asset-free live smoke for the real driver's cross-process screen adapter."""
import ctypes as ct
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import time

from PIL import Image

from windows_opening_diagnostic import DiagnosticError, SIZE, SPLASH_SIZE, START, _Desktop, _GeometryError, _bind_receiver
from windows_opening_diagnostic import _D, _H, _I, _P, _Point, _Rect, _U, _ref, _size


def _pattern(stage):
    backgrounds = ((32, 105, 164), (176, 88, 35), (205, 0, 0))
    return (((0, 0, *SIZE), backgrounds[stage]),
            ((35, 75, 90, 110), (15, 236, 32)),
            ((460, 24, 604, 83), (155, 15, 87)))


def _image(stage):
    result = Image.new("RGB", SIZE)
    for box, color in _pattern(stage):
        result.paste(color, box)
    return result.tobytes()


def _fixture(*, splash=False, hidden_game=False, unknown_class=False, native_modal=False):
    """Native borderless synthetic window; no originals, credentials or files."""
    if os.name != "nt" or _size(_H) != 8:
        return 2
    word, text = ct.c_ssize_t, ct.c_wchar_p
    callback = ct.WINFUNCTYPE(word, _H, _D, _U, word)

    class WindowClass(ct.Structure):
        _fields_ = [("style", _D), ("proc", callback), ("cls_extra", _I), ("wnd_extra", _I),
                    *[(name, _H) for name in ("instance", "icon", "cursor", "background")],
                    ("menu_name", text), ("class_name", text)]

    class Paint(ct.Structure):
        _fields_ = [("dc", _H), ("erase", _I), ("rc", _Rect), ("restore", _I),
                    ("incremental", _I), ("reserved", ct.c_ubyte * 32)]

    class Message(ct.Structure):
        _fields_ = [("hwnd", _H), ("message", _D), ("wp", _U), ("lp", word), ("time", _D),
                    ("point", _Point), ("private", _D)]

    u, k, g = (ct.WinDLL(name, use_last_error=True) for name in ("user32", "kernel32", "gdi32"))

    def fn(lib, name, result, *args):
        f = getattr(lib, name)
        f.restype, f.argtypes = result, args
        return f

    dpi = fn(u, "SetThreadDpiAwarenessContext", _H, _H)
    metrics = fn(u, "GetSystemMetrics", _I, _I)
    module = fn(k, "GetModuleHandleW", _H, text)(None)
    register = fn(u, "RegisterClassW", ct.c_uint16, _P(WindowClass))
    create = fn(u, "CreateWindowExW", _H, _D, text, text, _D, _I, _I, _I, _I, _H, _H, _H, _H)
    begin = fn(u, "BeginPaint", _H, _H, _P(Paint))
    end = fn(u, "EndPaint", _I, _H, _P(Paint))
    fill = fn(u, "FillRect", _I, _H, _P(_Rect), _H)
    brush = fn(g, "CreateSolidBrush", _H, _D)
    delete = fn(g, "DeleteObject", _I, _H)
    default = fn(u, "DefWindowProcW", word, _H, _D, _U, word)
    show = fn(u, "ShowWindow", _I, _H, _I)
    update = fn(u, "UpdateWindow", _I, _H)
    invalidate = fn(u, "InvalidateRect", _I, _H, _H, _I)
    timer = fn(u, "SetTimer", _U, _H, _U, _D, _H)
    get = fn(u, "GetMessageW", _I, _P(Message), _H, _D, _D)
    translate = fn(u, "TranslateMessage", _I, _P(Message))
    dispatch = fn(u, "DispatchMessageW", word, _P(Message))
    destroy = fn(u, "DestroyWindow", _I, _H)
    quit_message = fn(u, "PostQuitMessage", None, _I)
    cursor = fn(u, "LoadCursorW", _H, _H, _H)(None, _H(32512))
    if not dpi(_H(-4)) or not module or not cursor:
        return 2
    w, h = SPLASH_SIZE if splash else SIZE
    width, height = metrics(0), metrics(1)
    if width < w or height < h:
        return 2
    stage, down = 0, False

    @callback
    def proc(hwnd, msg, wp, lp):
        nonlocal stage, down
        if msg == 0x000F:  # WM_PAINT
            ps = Paint()
            dc = begin(hwnd, _ref(ps))
            if dc:
                try:
                    for box, (r, g_color, b) in _pattern(stage):
                        ink = brush(r | g_color << 8 | b << 16)
                        if ink:
                            try:
                                fill(dc, _ref(_Rect(*box)), ink)
                            finally:
                                delete(ink)
                finally:
                    end(hwnd, _ref(ps))
            return 0
        if msg in (0x0201, 0x0202):  # WM_LBUTTONDOWN/UP; validate both local points.
            point = lp & 0xffff, (lp >> 16) & 0xffff
            if point != START or stage or (msg == 0x0201) == down:
                stage = 2
            elif msg == 0x0201:
                down = True
            else:
                stage = 1
            if stage:
                invalidate(hwnd, None, False)
            return 0
        if msg == 0x0113:  # WM_TIMER
            destroy(hwnd)
            return 0
        if msg == 0x0002:  # WM_DESTROY
            quit_message(0)
            return 0
        return default(hwnd, msg, wp, lp)

    def register_class(name):
        wc = WindowClass(proc=proc, instance=module, cursor=cursor, class_name=name)
        return register(_ref(wc))

    if hidden_game:
        game = "TGameForm"
        if not register_class(game) or not create(
                0, game, "Synthetic hidden game", 0x80000000, (width-SIZE[0])//2,
                (height-SIZE[1])//2, *SIZE, None, None, module, None):
            return 2
    name = ("TApplication" if native_modal else "TSplashForm" if splash and not unknown_class
            else "UrgalSyntheticOpeningSmoke")
    if not register_class(name):
        return 2
    hwnd = create(0, name, "Synthetic opening fixture", 0x80000000, (width-w)//2, (height-h)//2,
                  w, h, None, None, module, None)
    if not hwnd or not timer(hwnd, 1, 15000, None):
        return 2
    show(hwnd, 1)  # No forced focus or topmost/window-station changes.
    update(hwnd)
    if native_modal:
        message_box = fn(u, "MessageBoxW", _I, _H, text, text, _D)
        # The observer never sends input to this modal. The parent terminates
        # only the directly owned fixture when the read-only census passes.
        message_box(hwnd, "Synthetic fixture only", "Synthetic fixture", 0)
        return 0
    message = Message()
    while (result := get(_ref(message), None, 0, 0)) > 0:
        translate(_ref(message))
        dispatch(_ref(message))
    return 0 if result == 0 else 2


def _smoke():
    desktop = _Desktop()
    environment = {k: os.environ[k] for k in ("SystemRoot", "WINDIR") if k in os.environ}
    if "SystemRoot" not in environment:
        raise DiagnosticError("not_interactive")
    with desktop.scope():
        with subprocess.Popen([sys.executable, "-B", str(Path(__file__).resolve()), "--fixture"],
                              stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL, env=environment) as child:
            try:
                def require_live():
                    if child.poll() is not None:
                        raise DiagnosticError("receiver_unverified")

                def wait_exact(needle, deadline):
                    readings = 0
                    while time.monotonic() < deadline:
                        readings = readings+1 if receiver.grab().tobytes() == needle else 0
                        if readings == 2:
                            return
                        time.sleep(.035)
                    raise DiagnosticError("capture_unverified")

                receiver = _bind_receiver(desktop, child.pid, require_live)
                before, after = _image(0), _image(1)
                wait_exact(before, time.monotonic()+2)
                receiver.move(START)
                wait_exact(before, time.monotonic()+1)  # missing-input negative control
                receiver.click_start()
                wait_exact(after, time.monotonic()+2)
            finally:
                if child.poll() is None:
                    child.kill()
                child.wait(timeout=2)  # only the directly owned synthetic fixture


def _smoke_startup_role():
    desktop = _Desktop()
    environment = {k: os.environ[k] for k in ("SystemRoot", "WINDIR") if k in os.environ}
    if "SystemRoot" not in environment:
        raise DiagnosticError("not_interactive")
    with desktop.scope():
        for arg, expected in (
            ("--fixture-splash", "splash_foreground_game_not_observed"),
            ("--fixture-hidden-game", "splash_foreground_game_hidden_nonforeground"),
            ("--fixture-unknown-foreground", "independent_hidden_game"),
            ("--fixture-native-modal", "native_modal_topology"),
        ):
            with subprocess.Popen([sys.executable, "-B", str(Path(__file__).resolve()), arg],
                                  stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                  stderr=subprocess.DEVNULL, env=environment) as child:
                try:
                    deadline, previous = time.monotonic() + 4, None
                    previous_message = None
                    fixture_pin = hashlib.sha256("Synthetic fixture only".encode("utf-16-le")).digest()
                    fixture_fingerprints = {fixture_pin: "legacy_directx_probe_below_7"}
                    while time.monotonic() < deadline and child.poll() is None:
                        current, complete = None, False
                        if expected in ("independent_hidden_game", "native_modal_topology"):
                            current = desktop.owned_startup_census(child.pid)
                            if current is not None and current == previous:
                                report = current.report(previous, 0)
                                if expected == "independent_hidden_game":
                                    complete = (report["game"], report["splash"], report["foreground"]) == (
                                        "hidden", "not_observed", "other")
                                else:
                                    aux = report.get("foreground_auxiliary", {})
                                    topology = (aux.get("kind"), aux.get("owner"), aux.get("owner_enabled")) == (
                                        "native_dialog", "vcl_application", "disabled")
                                    if topology:
                                        observed = desktop.read_startup_message(child.pid, current, fixture_fingerprints)
                                        if observed is not None and observed == previous_message:
                                            wrong = {bytes(32): "legacy_directx_probe_below_7"}
                                            complete = desktop.read_startup_message(child.pid, current, wrong) is None
                                        previous_message = observed
                                    else:
                                        previous_message = None
                        else:
                            try:
                                desktop.current(child.pid)
                            except _GeometryError as err:
                                if err.observation.client_size == SPLASH_SIZE:
                                    current = desktop.startup_role(child.pid, err.observation)
                            except DiagnosticError:
                                pass
                            complete = current is not None and current == previous and current.role == expected
                        if complete and child.poll() is None:
                            break
                        if current is None or current != previous:
                            previous_message = None
                        previous = current
                        time.sleep(.10)
                    else:
                        raise DiagnosticError("receiver_unverified")
                finally:
                    if child.poll() is None:
                        child.kill()
                    child.wait(timeout=2)


def main():
    if sys.argv[1:] == ["--fixture"]:
        return _fixture()
    if sys.argv[1:] == ["--fixture-splash"]:
        return _fixture(splash=True)
    if sys.argv[1:] == ["--fixture-hidden-game"]:
        return _fixture(splash=True, hidden_game=True)
    if sys.argv[1:] == ["--fixture-unknown-foreground"]:
        return _fixture(splash=True, hidden_game=True, unknown_class=True)
    if sys.argv[1:] == ["--fixture-native-modal"]:
        return _fixture(splash=True, hidden_game=True, native_modal=True)
    if sys.argv[1:]:
        return 2
    try:
        _smoke()
        print("WINDOWS_STARTUP_ROLE_SMOKE=pending scope=synthetic_fixture ORIGINAL_PAIR=NOT_RUN")
        _smoke_startup_role()
        print("WINDOWS_STARTUP_ROLE_SMOKE=splash_and_hidden_game_verified scope=synthetic_fixture ORIGINAL_PAIR=NOT_RUN")
        print("WINDOWS_STARTUP_CENSUS_SMOKE=unknown_foreground_hidden_game_verified "
              "scope=synthetic_fixture ORIGINAL_PAIR=NOT_RUN")
        print("WINDOWS_STARTUP_AUXILIARY_SMOKE=native_dialog_owned_by_disabled_application "
              "scope=synthetic_fixture ORIGINAL_PAIR=NOT_RUN")
        print("WINDOWS_STARTUP_MESSAGE_SMOKE=synthetic_exact_read_and_mismatch_verified "
              "scope=synthetic_fixture ORIGINAL_PAIR=NOT_RUN")
        reason = "screen_and_input_verified"
    except DiagnosticError as err:
        reason = err.code
    except Exception:
        reason = "internal_error"
    print(f"WINDOWS_OPENING_ADAPTER_SMOKE={reason} scope=synthetic_fixture ORIGINAL_PAIR=NOT_RUN")
    return 0 if reason == "screen_and_input_verified" else 2


if __name__ == "__main__":
    raise SystemExit(main())
