import unittest

from native.windows_client_pixels import observe_owned_client_pixels


class Client:
    def __init__(self):
        self.windows = (8, 90)
        self.pid = 33
        self.cloaked = False
        self.iconic = False
        self.dialog = False
        self.flat = False
        self.covered = False
        self.change, self.mismatch = None, False
        self.race_at_read = 0
        self.x = 44
        self.reads = []
        self.dc = []
        self.awareness = []

    def SetThreadDpiAwarenessContext(self, value):
        self.awareness.append(value)
        return 123

    def EnumWindows(self, callback, data):
        return all(callback(hwnd, data) for hwnd in self.windows)

    def GetWindowThreadProcessId(self, window, owner):
        owner._obj.value = self.pid if window in (8, 9, 10) else 88
        return 234

    def GetAncestor(self, window, flag):
        assert flag == 2
        return 8 if window == 9 else window

    def IsWindowVisible(self, _window):
        return True

    def IsIconic(self, _window):
        return self.iconic

    def DwmGetWindowAttribute(self, _window, flag, value, size):
        assert flag == 14 and size == 4
        value._obj.value = int(self.cloaked)
        return 0

    def GetClassNameW(self, _window, name, _size):
        name.value = "#32770" if self.dialog else "GeneratedCanvas"
        return len(name.value)

    def GetClientRect(self, _window, rect):
        rect._obj.right, rect._obj.bottom = 420, 240
        return 1

    def ClientToScreen(self, _window, point):
        point._obj.x += self.x
        point._obj.y += 34
        return 1

    def WindowFromPoint(self, point):
        return 90 if self.covered and point.x == 114 else 9

    def GetDCEx(self, window, region, flags):
        assert (window, region, flags) in ((8, None, 0x12), (None, None, 0x02))
        self.dc.append(("open", window))
        return 200 if window else 201

    def GetPixel(self, dc, x, y):
        if dc == 201:
            if self.mismatch:
                return 7
            x -= self.x
        else:
            assert dc == 200
            self.reads.append((x, y))
            if self.change and len(self.reads) == self.race_at_read:
                setattr(self, *self.change)
        return 0x404040 if self.flat or x < 210 else 0x8090A0

    def ReleaseDC(self, window, dc):
        assert (window, dc) in ((8, 200), (None, 201))
        self.dc.append(("close", window))
        return 1

    def sample(self, live=lambda: True):
        return observe_owned_client_pixels(33, live, api=(self, self, self))


class OwnedClientPixels(unittest.TestCase):
    closed = [("open", 8), ("open", None), ("close", None), ("close", 8)]

    def test_unfixed_geometry_two_regions_one_bounded_read(self):
        f = Client()
        self.assertEqual(f.sample(), (8, 234, 44, 34, 420, 240))
        self.assertEqual(len(f.reads), 25)
        self.assertEqual(len(set(f.reads)), 25)
        self.assertTrue(all(0 < x < 420 and 0 < y < 240 for x, y in f.reads))
        self.assertEqual(f.dc, self.closed)
        self.assertEqual(f.awareness[-1], 123)

    def test_flat_or_single_pixel_contrast_cannot_qualify(self):
        f = Client()
        f.flat = True
        self.assertIsNone(f.sample())
        f.GetPixel = lambda dc, x, y: 0xFFFFFF if (x, y) == ((210, 120) if dc == 200 else (254, 154)) else 0
        self.assertIsNone(f.sample())
        self.assertEqual(f.dc, self.closed * 2)

    def test_dialog_occluded_multiple_or_stale_source_never_reads(self):
        for attr, value in (("covered", True), ("windows", (8, 10)), ("dialog", True),
                            ("cloaked", True), ("iconic", True), ("pid", 100)):
            with self.subTest(attr=attr):
                f = Client()
                setattr(f, attr, value)
                self.assertIsNone(f.sample())
                self.assertEqual(f.dc, [])
        f = Client()
        self.assertIsNone(f.sample(lambda: False))
        self.assertEqual(f.dc, [])

    def test_partial_clip_or_replaced_geometry_owner_and_lease_fail_closed(self):
        for change in (("x", 45), ("pid", 44), ("covered", True), ("iconic", True)):
            f = Client()
            f.race_at_read, f.change = 8, change
            with self.subTest(change=change):
                self.assertIsNone(f.sample())
                self.assertEqual(f.dc, self.closed)
        f = Client()
        alive = iter((True, True, False))
        self.assertIsNone(f.sample(lambda: next(alive)))
        f = Client()
        f.GetPixel = lambda *_: 0xFFFFFFFF
        self.assertIsNone(f.sample())

    def test_owned_client_does_not_claim_stale_or_overlaid_screen_pixels(self):
        f = Client()
        f.mismatch = True
        self.assertIsNone(f.sample())
        self.assertEqual(f.reads, [(70, 40)])
        self.assertEqual(f.dc, self.closed)
