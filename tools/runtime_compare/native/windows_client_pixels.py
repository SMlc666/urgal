"""Passive, scalar optical evidence, not a render callback or game state."""
import ctypes as C

from native.windows_game_input import DWORD, HANDLE, _ENUM, _Point, _Rect, _belongs, _user

UNOBSERVED, VISIBLE_PIXELS = "not_observed", "visible_client_pixels"


def _api():
    u, g, d = _user(), C.WinDLL("gdi32"), C.WinDLL("dwmapi")
    for api, name, args, result in (
        (u, "GetAncestor", [HANDLE, DWORD], HANDLE),
        (u, "IsIconic", [HANDLE], C.c_int),
        (u, "GetDCEx", [HANDLE, HANDLE, DWORD], HANDLE),
        (u, "ReleaseDC", [HANDLE, HANDLE], C.c_int),
        (u, "SetThreadDpiAwarenessContext", [HANDLE], HANDLE),
        (g, "GetPixel", [HANDLE, C.c_int, C.c_int], DWORD),
        (d, "DwmGetWindowAttribute", [HANDLE, DWORD, C.c_void_p, DWORD], C.c_int32),
    ):
        method = getattr(api, name)
        method.argtypes, method.restype = args, result
    return u, g, d


def _geometry(u, d, window, pid):
    owner, cloaked, cls, rect = DWORD(), DWORD(), C.create_unicode_buffer(32), _Rect()
    thread = u.GetWindowThreadProcessId(window, C.byref(owner))
    if (not thread or owner.value != pid or u.GetAncestor(window, 2) != window
            or not u.IsWindowVisible(window) or u.IsIconic(window)
            or d.DwmGetWindowAttribute(window, 14, C.byref(cloaked), C.sizeof(cloaked)) != 0 or cloaked.value
            or not u.GetClassNameW(window, cls, len(cls)) or cls.value == "#32770"
            or not u.GetClientRect(window, C.byref(rect)) or rect.left or rect.top
            or not 64 <= rect.right <= 8192 or not 64 <= rect.bottom <= 8192):
        return None
    start, end = _Point(0, 0), _Point(rect.right, rect.bottom)
    if (not u.ClientToScreen(window, C.byref(start)) or not u.ClientToScreen(window, C.byref(end))
            or end.x - start.x != rect.right or end.y - start.y != rect.bottom):
        return None
    return window, thread, start.x, start.y, rect.right, rect.bottom


def _spread(colors):
    # A lone anomalous pixel (cursor / overlay edge) cannot qualify.
    for shift in (0, 8, 16):
        channel = sorted(color >> shift & 255 for color in colors)
        if channel[-2] - channel[1] >= 16:
            return True
    return False


def _sample(pid, live, api):
    u, g, d = api
    clients = []

    @_ENUM
    def visit(window, _):
        if len(clients) < 2 and _belongs(u, window, pid):
            binding = _geometry(u, d, window, pid)
            if binding is not None:
                clients.append(binding)
        return 1

    if not live() or not u.EnumWindows(visit, 0) or len(clients) != 1:
        return None
    binding = clients[0]
    window, _, left, top, width, height = binding
    points = tuple((x * width // 6, y * height // 6) for y in range(1, 6) for x in range(1, 6))

    def unobscured(x, y):
        hit = u.WindowFromPoint(_Point(left + x, top + y))
        return _belongs(u, hit, pid) and u.GetAncestor(hit, 2) == window

    if not all(unobscured(x, y) for x, y in points) or not live():
        return None
    dc = u.GetDCEx(window, None, 0x12)  # CACHE | CLIPSIBLINGS
    if not dc:
        return None
    screen, released = None, False
    try:
        screen = u.GetDCEx(None, None, 0x02)  # CACHE
        if not screen:
            return None
        colors = []
        for x, y in points:
            if not unobscured(x, y):
                return None
            color = g.GetPixel(dc, x, y)
            if not 0 <= color <= 0xFFFFFF or color != g.GetPixel(screen, left + x, top + y):
                return None
            colors.append(color)
    finally:
        screen_released = not screen or u.ReleaseDC(None, screen)
        released = u.ReleaseDC(window, dc) and screen_released
    if (not released or not _spread(colors) or not all(unobscured(x, y) for x, y in points)
            or _geometry(u, d, window, pid) != binding or not live()):
        return None
    return binding


def observe_owned_client_pixels(pid, live, *, api=None):
    """Return only a private binding token for a non-flat optical sample.

    The caller owns and revalidates the process creation/image identity.
    Require matching client/screen pixels only at exposed owned client
    points. No window title, screenshot, or forced paint. No presentation-time
    or semantic title claim is supported by this sample.
    """
    try:
        api = _api() if api is None else api
        u = api[0]
        old = u.SetThreadDpiAwarenessContext(C.c_void_p(-4))  # per-monitor v2
        if not old:
            return None
        try:
            return _sample(pid, live, api)
        finally:
            u.SetThreadDpiAwarenessContext(old)
    except (AttributeError, OSError, TypeError, ValueError):
        return None
