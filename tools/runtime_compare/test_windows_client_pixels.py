import ctypes
import os
from hashlib import sha256
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory
import time
import unittest

from native.windows_client_pixels import _api, observe_owned_client_pixels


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


@unittest.skipUnless(os.name == "nt" and os.environ.get("URGAL_WINDOWS_SIGLUS_FIXTURE"),
                     "ordinary Windows Siglus product fixture is not staged")
class NormalWindowsSiglus(unittest.TestCase):
    def test_normal_launcher_draws_generated_wait_rectangle(self):
        # The normal app, production DLL and source-generated silent data
        # are staged by the existing Windows Godot native contract.
        root = Path(os.environ["URGAL_WINDOWS_SIGLUS_WORKSPACE"]).resolve(strict=True)
        godot = Path(os.environ["URGAL_WINDOWS_SIGLUS_GODOT"]).resolve(strict=True)
        game = Path(os.environ["URGAL_WINDOWS_SIGLUS_FIXTURE"]).resolve(strict=True)
        self.assertEqual({p.name for p in game.iterdir()}, {"Scene.pck", "Gameexe.dat"})
        core = ctypes.CDLL(str(root / "native/bin/windows/urgal_siglus_core.dll"))
        self.assertTrue(hasattr(core, "urgal_core_get_api"))
        log = game.parent / "siglus-generated-launch.log"
        self.assertFalse(log.exists())
        user, gdi, dwm = _api()

        class GeneratedColorCue:
            hits = 0

            def GetPixel(self, dc, x, y):
                color = gdi.GetPixel(dc, x, y)
                # The existing fixture paints RGB(224,32,64), not the
                # launcher background. Allow display color conversion.
                r, g, b = color & 255, color >> 8 & 255, color >> 16 & 255
                self.hits += (r >= 160 and r - g >= 80 and r - b >= 80)
                return color

        cue = GeneratedColorCue()
        # Attach a passive viewport observer to the ordinary main scene via
        # Godot's temporary project override; never edit the product config.
        override = root / "override.cfg"
        installed, process = False, None
        previous, consecutive, qualified = None, 0, False
        try:
            with override.open("x", encoding="utf-8") as config:
                installed = True
                config.write('[autoload]\nUrgalNormalSiglusViewport="*res://tests/siglus/normal_launch_viewport_witness.gd"\n')
            process = subprocess.Popen(
                [str(godot), "--path", str(root), "--audio-driver", "Dummy",
                 "--resolution", "640x480", "--position", "30,30",
                 "--max-fps", "60", "--quit-after", "360", "--log-file", str(log),
                 "--", "--game-dir=" + str(game)],
                cwd=root, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                stdin=subprocess.DEVNULL,
            )
            deadline = time.monotonic() + 60
            while process.poll() is None and time.monotonic() < deadline:
                cue.hits = 0
                current = observe_owned_client_pixels(
                    process.pid, lambda: process.poll() is None, api=(user, cue, dwm))
                # Each exposed point is read twice (client and desktop).
                if current is not None and cue.hits >= 4:
                    consecutive = consecutive + 1 if current == previous else 1
                    previous = current
                    qualified |= consecutive >= 2
                else:
                    previous, consecutive = None, 0
                time.sleep(.5)
            self.assertIsNotNone(process.poll(), "normal generated launch timed out")
        finally:
            try:
                if process is not None:
                    if process.poll() is None:
                        process.kill()
                    process.wait(timeout=5)
            finally:
                if installed:
                    override.unlink()
        receipt = log.read_text(encoding="utf-8", errors="replace") if log.is_file() else ""
        self.assertEqual(process.returncode, 0, receipt[-4000:])
        self.assertIn("[Urgal] Running [siglus]", receipt)
        self.assertNotIn("SCRIPT ERROR:", receipt)
        self.assertEqual(receipt.splitlines().count(
            "SIGLUS_NORMAL_VIEWPORT=PASS MAIN=DEFAULT NATIVE=RUNNING FIXTURE=BOUND POST_DRAW=2"),
            1, receipt[-4000:])
        self.assertFalse(override.exists())
        self.assertFalse((game / "key.toml").exists(), "Unexpected new key configuration in generated fixture")
        optical = "VISIBLE" if qualified else "NOT_OBSERVED"
        print(f"WINDOWS_SIGLUS_NORMAL=PASS CORE_EXPORT=VERIFIED LAUNCHER=RUNNING VIEWPORT_RECT=VISIBLE OPTICAL_RECT={optical} ORIGINAL_DATA=NOT_RUN")

    @unittest.skipUnless(os.environ.get("URGAL_WINDOWS_SIGLUS_PRODUCT") == "true",
                         "ordinary production core is not staged")
    def test_product_port_on_generated_data(self):
        from run_siglus_inner_direct import run_port
        root = Path(os.environ["URGAL_WINDOWS_SIGLUS_WORKSPACE"]).resolve(strict=True)
        godot = Path(os.environ["URGAL_WINDOWS_SIGLUS_GODOT"]).resolve(strict=True)
        game = Path(os.environ["URGAL_WINDOWS_SIGLUS_FIXTURE"]).resolve(strict=True)
        self.assertEqual({p.name for p in game.iterdir()}, {"Scene.pck", "Gameexe.dat"})
        def fixture_hashes():
            # Generated unprotected files only. No real game or key input.
            return {p.name: sha256(p.read_bytes()).hexdigest() for p in game.iterdir()}
        before = fixture_hashes()
        with TemporaryDirectory(dir=game.parent) as scratch:
            session = Path(scratch).resolve(strict=True)
            running = run_port(godot, root, game, session / "valid-session", seconds=15)
            self.assertRegex(running, r"^process_created identity=verified window=visible state=running_at_cutoff exit_code=none dialog_reason=not_observed frame=(?:not_observed|visible_client_pixels) launch=running$")
        self.assertEqual(fixture_hashes(), before)
        self.assertFalse((root / "override.cfg").exists())
        print("WINDOWS_SIGLUS_PRODUCT_PORT=PASS NORMAL=RUNNING FIXTURE_UNCHANGED=PASS ORIGINAL_DATA=NOT_RUN")

    @unittest.skipUnless(os.environ.get("URGAL_WINDOWS_SIGLUS_STRICT") == "true",
                         "configured-only production core is not staged")
    def test_strict_port_on_generated_data(self):
        from run_siglus_inner_direct import run_port
        root = Path(os.environ["URGAL_WINDOWS_SIGLUS_WORKSPACE"]).resolve(strict=True)
        godot = Path(os.environ["URGAL_WINDOWS_SIGLUS_GODOT"]).resolve(strict=True)
        game = Path(os.environ["URGAL_WINDOWS_SIGLUS_FIXTURE"]).resolve(strict=True)
        self.assertEqual({p.name for p in game.iterdir()}, {"Scene.pck", "Gameexe.dat"})
        with TemporaryDirectory(dir=game.parent) as scratch:
            session = Path(scratch).resolve(strict=True)
            running = run_port(godot, root, game, session / "valid-session", seconds=15)
            self.assertRegex(running, r"^process_created identity=verified window=visible state=running_at_cutoff exit_code=none dialog_reason=not_observed frame=(?:not_observed|visible_client_pixels) launch=running$")
            malformed = session / "malformed"
            shutil.copytree(game, malformed)
            # Same invalid dummy length as the generated native ABI test.
            (malformed / "key.toml").write_text("key = [0]\n", encoding="utf-8")
            refused = run_port(godot, root, malformed, session / "invalid-session", seconds=15)
            self.assertRegex(refused, r"^process_created identity=verified window=visible state=running_at_cutoff exit_code=none dialog_reason=not_observed frame=not_observed launch=configuration_invalid$")
        self.assertFalse((game / "key.toml").exists())
        self.assertFalse((root / "override.cfg").exists())
        print("WINDOWS_SIGLUS_CONFIGURED_PORT=PASS NORMAL=RUNNING MALFORMED=REFUSED ORIGINAL_DATA=NOT_RUN")
