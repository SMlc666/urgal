"""Asset-free GLX pre-swap/window control. Run only on a disposable Xvfb."""
import ctypes as C
import sys
import time


class VisualInfo(C.Structure):
    _fields_ = [
        ("visual", C.c_void_p), ("visualid", C.c_ulong), ("screen", C.c_int),
        ("depth", C.c_int), ("class_", C.c_int), ("red", C.c_ulong),
        ("green", C.c_ulong), ("blue", C.c_ulong), ("colormap_size", C.c_int),
        ("bits_per_rgb", C.c_int),
    ]


SIZE = 16
# GL origins are lower-left, X11 origins upper-left. Full asymmetric patterns
# detect a stale generation, upside-down read, or accidental single-pixel check.
PATTERNS = (
    (0x000000,) * 4,
    (0xFF0000, 0x00FF00, 0x0000FF, 0xFFFFFF),
    (0xFFFF00, 0x00FFFF, 0xFF00FF, 0x0000FF),
)
FRAMES = tuple(
    tuple(colors[2 * (row >= SIZE // 2) + (col >= SIZE // 2)]
          for row in range(SIZE) for col in range(SIZE))
    for colors in PATTERNS
)


def require(condition, label):
    if not condition:
        raise RuntimeError(label)


class Fixture:
    def __init__(self):
        p, u, i = C.c_void_p, C.c_ulong, C.c_int
        x, g = C.CDLL("libX11.so.6"), C.CDLL("libGL.so.1")

        def bind(lib, name, ret, *args):
            f = getattr(lib, name)
            f.restype, f.argtypes = ret, args
            setattr(self, name, f)

        bind(x, "XOpenDisplay", p, C.c_char_p)
        bind(x, "XCloseDisplay", i, p)
        bind(x, "XDefaultRootWindow", u, p)
        bind(x, "XDefaultScreen", i, p)
        bind(x, "XDefaultVisual", p, p, i)
        bind(x, "XVisualIDFromVisual", u, p)
        bind(x, "XGetVisualInfo", C.POINTER(VisualInfo), p, C.c_long,
             C.POINTER(VisualInfo), C.POINTER(i))
        bind(x, "XFree", i, p)
        bind(x, "XCreateSimpleWindow", u, p, u, i, i, C.c_uint, C.c_uint,
             C.c_uint, u, u)
        bind(x, "XMapWindow", i, p, u)
        bind(x, "XSync", i, p, i)
        bind(x, "XGetImage", p, p, u, i, i, C.c_uint, C.c_uint, u, i)
        bind(x, "XGetPixel", u, p, i, i)
        bind(x, "XDestroyImage", i, p)

        bind(g, "glXGetConfig", i, p, C.POINTER(VisualInfo), i, C.POINTER(i))
        bind(g, "glXCreateContext", p, p, C.POINTER(VisualInfo), p, i)
        bind(g, "glXMakeCurrent", i, p, u, p)
        bind(g, "glXDestroyContext", None, p, p)
        bind(g, "glXGetCurrentDrawable", u)
        bind(g, "glXGetCurrentReadDrawable", u)
        bind(g, "glXGetCurrentContext", p)
        bind(g, "glXSwapBuffers", None, p, u)
        bind(g, "glXWaitGL", None)
        bind(g, "glGetError", C.c_uint)
        bind(g, "glDisable", None, C.c_uint)
        bind(g, "glEnable", None, C.c_uint)
        bind(g, "glDrawBuffer", None, C.c_uint)
        bind(g, "glReadBuffer", None, C.c_uint)
        bind(g, "glClear", None, C.c_uint)
        bind(g, "glClearColor", None, *([C.c_float] * 4))
        bind(g, "glScissor", None, i, i, i, i)
        bind(g, "glReadPixels", None, i, i, i, i, C.c_uint, C.c_uint, p)

        self.writer = self.XOpenDisplay(None)
        self.reader = self.XOpenDisplay(None)
        require(self.writer and self.reader and self.writer != self.reader,
                "two X11 connections required")
        screen = self.XDefaultScreen(self.writer)
        visualid = self.XVisualIDFromVisual(self.XDefaultVisual(self.writer, screen))
        count, lookup, double = i(), VisualInfo(visualid=visualid), i()
        v = self.XGetVisualInfo(self.writer, 1, C.byref(lookup), C.byref(count))
        require(v and count.value == 1, "default visual not unique")
        try:
            vis = v.contents
            require((vis.depth, vis.red, vis.green, vis.blue) == (24, 0xff0000, 0xff00, 0xff),
                    "expected known X11 RGB888 visual")
            # GLX_DOUBLEBUFFER
            require(self.glXGetConfig(self.writer, v, 5, C.byref(double)) == 0 and
                    double.value == 1, "GLX double-buffer visual unavailable")
            self.context = self.glXCreateContext(self.writer, v, None, 1)
            require(self.context, "GLX context unavailable")
        finally:
            self.XFree(v)
        root = self.XDefaultRootWindow(self.writer)
        self.windows = tuple(self.XCreateSimpleWindow(
            self.writer, root, x0, 0, SIZE, SIZE, 0, 0, 0) for x0 in (0, 2 * SIZE))
        require(all(self.windows) and self.windows[0] != self.windows[1], "distinct windows required")
        for window in self.windows:
            self.XMapWindow(self.writer, window)
        self.XSync(self.writer, 0)

    def close(self):
        self.glXMakeCurrent(self.writer, 0, None)
        self.glXDestroyContext(self.writer, self.context)
        self.XCloseDisplay(self.reader)
        self.XCloseDisplay(self.writer)

    def prepare(self, window, generation):
        require(self.glXMakeCurrent(self.writer, window, self.context), "make current")
        self.glDisable(0x0BD0)  # GL_DITHER
        self.glDrawBuffer(0x0405)  # GL_BACK, default framebuffer in this owned context
        self.glEnable(0x0C11)  # GL_SCISSOR_TEST
        for quadrant, color in enumerate(PATTERNS[generation]):
            self.glScissor((quadrant % 2) * SIZE // 2, (1 - quadrant // 2) * SIZE // 2,
                           SIZE // 2, SIZE // 2)
            rgb = tuple(((color >> shift) & 255) / 255 for shift in (16, 8, 0))
            self.glClearColor(*rgb, 1)
            self.glClear(0x4000)  # GL_COLOR_BUFFER_BIT
        require(self.glGetError() == 0, "draw error")

    def source(self, window):
        require(self.glXGetCurrentContext() == self.context and
                self.glXGetCurrentDrawable() == window and
                self.glXGetCurrentReadDrawable() == window, "source drawable mismatch")
        rgb = (C.c_ubyte * (SIZE * SIZE * 3))()
        self.glReadBuffer(0x0405)
        self.glReadPixels(0, 0, SIZE, SIZE, 0x1907, 0x1401, rgb)  # RGB, unsigned byte
        require(self.glGetError() == 0, "read-back error")
        return tuple((rgb[j] << 16) | (rgb[j + 1] << 8) | rgb[j + 2]
                     for row in range(SIZE - 1, -1, -1)
                     for j in range(row * SIZE * 3, (row + 1) * SIZE * 3, 3))

    def submit(self, window):
        require(self.glXGetCurrentDrawable() == window, "submit drawable mismatch")
        self.glXSwapBuffers(self.writer, window)
        self.glXWaitGL()
        self.XSync(self.writer, 0)
        require(self.glGetError() == 0, "GLX submission error")

    def visible(self, window):
        image = self.XGetImage(self.reader, window, 0, 0, SIZE, SIZE,
                               0xFFFFFF, 2)  # ZPixmap
        require(image, "no independent X11 read")
        try:
            return tuple(self.XGetPixel(image, x, y) & 0xFFFFFF
                         for y in range(SIZE) for x in range(SIZE))
        finally:
            self.XDestroyImage(image)

    def check_display(self, a, b, stable=False):
        start, accepted = time.monotonic(), None
        while time.monotonic() < start + 2:
            current = tuple(self.visible(w) for w in self.windows)
            now = time.monotonic()
            if current == (FRAMES[a], FRAMES[b]):
                if not stable:
                    return
                if accepted is None:
                    accepted = now
                if now - accepted >= 0.15:
                    return
            else:
                require(not stable, "non-submitted generation became visible")
            time.sleep(0.01)
        raise RuntimeError("X11 frame deadline")


def exercise(f):
    a, b = f.windows
    f.check_display(0, 0)
    f.prepare(a, 1)
    require(f.source(a) == FRAMES[1], "healthy source differs")
    f.submit(a)
    f.check_display(1, 0)
    print("GLX_CONTROL=healthy_source_intended_window")

    f.prepare(a, 0)
    require(f.source(a) == FRAMES[0], "black source differs from exact black raster")
    f.submit(a)
    f.check_display(0, 0)
    print("GLX_CONTROL=black_source_intended_window")

    f.prepare(a, 2)
    require(f.source(a) == FRAMES[2], "withheld-source generation differs")
    f.check_display(0, 0, stable=True)
    print("GLX_CONTROL=healthy_source_no_submission")

    f.prepare(b, 1)
    try:
        f.source(a)
    except RuntimeError as error:
        require(str(error) == "source drawable mismatch", "incorrect rejection")
    else:
        raise RuntimeError("accepted wrong source drawable")
    require(f.source(b) == FRAMES[1], "other-window source differs")
    f.submit(b)
    f.check_display(0, 1)
    print("GLX_CONTROL=healthy_source_other_window")

    # Reuse the original window with a visibly different, exact second generation.
    f.prepare(a, 2)
    require(f.source(a) == FRAMES[2], "second intended generation differs")
    f.submit(a)
    f.check_display(2, 1)
    print("GLX_CONTROL=second_generation_intended_window")


if __name__ == "__main__":
    require(sys.argv[1:] == ["--generated-only"], "use the asset-free Xvfb wrapper")
    fixture = Fixture()
    try:
        exercise(fixture)
    finally:
        fixture.close()
