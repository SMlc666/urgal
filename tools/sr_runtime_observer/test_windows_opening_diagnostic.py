from contextlib import redirect_stdout
import ctypes as ct
from io import StringIO
import json
import unittest
from unittest.mock import patch

from PIL import Image

import native_opening_calibration as cal
import windows_opening_diagnostic as mod


class _Clock:
    def __init__(self):
        self.ns = 0

    def now(self):
        return self.ns / 1e9

    def sleep(self, value):
        self.ns += int(value * 1e9)

    def stamp(self):
        self.ns += 100_000
        return self.ns


NEUTRAL = Image.new("RGB", mod.SIZE, "white")
HOVER = Image.new("RGB", mod.SIZE, "blue")
HEALTHY = Image.new("RGB", mod.SIZE, "brown")
BLACK = Image.new("RGB", mod.SIZE)
OTHER = Image.new("RGB", mod.SIZE, "green")
BAD_SIZE = Image.new("RGB", (640, 479))


class _Fixture:
    def __init__(self, clock, frames=(BLACK, HEALTHY)):
        self.clock, self.frames = clock, iter(frames)
        self.clicked = 0
        self.moves = []
        self.precondition = cal.WaitSample.ALIAS_NOT_OBSERVED
        self.after = cal.WaitSample.EXACT_WAIT
        self.fake_title = False
        self.fake_hover = False
        self.after_capture = None
        self.bound = False
        self.capture_delay = 0

    def role(self, pid):
        return pid == 123

    def move(self, point):
        self.moves.append(point)

    def grab(self):
        if self.clicked:
            self.clock.sleep(self.capture_delay)
            return next(self.frames, OTHER)
        if self.moves[-1] == mod.START_NEUTRAL:
            return OTHER if self.fake_title else NEUTRAL
        return OTHER if self.fake_hover else HOVER

    def click_start(self):
        self.clicked += 1

    def bind(self, check):
        assert check(123)
        self.bound = True
        return self

    def __call__(self):
        return self.after if self.clicked else self.precondition

    def bracket_exact_frame(self, capture):
        if self() is not cal.WaitSample.EXACT_WAIT:
            return None
        frame = capture()
        if self.after_capture is not None:
            self.after = self.after_capture
        return frame if self() is cal.WaitSample.EXACT_WAIT else None


def _classify(im):
    return ("neutral" if im is NEUTRAL else "hover" if im is HOVER else "unknown"), None


class FlowTests(unittest.TestCase):
    def setUp(self):
        self.clock, self.receipt = _Clock(), mod._Receipt()

    def run_flow(self, fixture):
        mod._observe(self.receipt, fixture, fixture, classify=_classify,
                     is_pause=lambda t, f: t is NEUTRAL and f is HEALTHY,
                     now=self.clock.now, stamp=self.clock.stamp, sleep=self.clock.sleep)

    def test_one_input_and_diagnostic_counts_without_gap_bridge(self):
        fixture = _Fixture(self.clock, [BLACK, HEALTHY, BLACK, OTHER, HEALTHY, BAD_SIZE, BLACK])
        self.run_flow(fixture)
        self.assertEqual(fixture.moves, [mod.START_NEUTRAL, mod.START])
        self.assertEqual(fixture.clicked, 1)
        self.assertEqual(vars(self.receipt), dict(
            phase="sampled", reason="receipt", attempts=48, black=3, healthy=2,
            rejected=43, cohort=3, black_onset=1, colored_recovery=1))
        self.assertEqual(json.loads(self.receipt.encode())["status"], "NOT_RUN")

    def test_stale_nonblack_is_not_healthy_and_lost_wait_black_not_counted(self):
        fixture = _Fixture(self.clock, [BLACK])
        fixture.after_capture = cal.WaitSample.LATER_PC
        with self.assertRaisesRegex(mod.DiagnosticError, "no_verified_samples"):
            self.run_flow(fixture)
        self.assertEqual((self.receipt.black, self.receipt.healthy, self.receipt.rejected), (0, 0, 48))

    def test_slow_native_bracket_black_not_counted(self):
        fixture = _Fixture(self.clock, [BLACK, HEALTHY] * 30)
        fixture.capture_delay = .051
        with self.assertRaisesRegex(mod.DiagnosticError, "no_verified_samples"):
            self.run_flow(fixture)
        self.assertEqual(self.receipt.attempts, self.receipt.rejected)
        self.assertLess(self.receipt.attempts, 48)

    def test_wrong_size_and_stale_nonblack_remain_rejected(self):
        fixture = _Fixture(self.clock, [OTHER, BAD_SIZE] * 30)
        with self.assertRaisesRegex(mod.DiagnosticError, "no_verified_samples"):
            self.run_flow(fixture)
        self.assertEqual((self.receipt.black, self.receipt.healthy, self.receipt.rejected), (0, 0, 48))

    def test_never_click_without_authentic_title_hover_and_fresh_vm(self):
        for knob, value, code in (
            ("fake_title", True, "title_unverified"),
            ("fake_hover", True, "start_hover_unverified"),
            ("precondition", cal.WaitSample.EXACT_WAIT, "start_precondition_unverified"),
        ):
            with self.subTest(knob=knob):
                fixture = _Fixture(self.clock)
                setattr(fixture, knob, value)
                with self.assertRaisesRegex(mod.DiagnosticError, code):
                    self.run_flow(fixture)
                self.assertEqual(fixture.clicked, 0)

    def test_no_resend_when_later_script_state_observed_after_click(self):
        fixture = _Fixture(self.clock)
        fixture.after = cal.WaitSample.LATER_PC
        with self.assertRaisesRegex(mod.DiagnosticError, "wait_unobserved"):
            self.run_flow(fixture)
        self.assertEqual(fixture.clicked, 1)
        self.assertEqual(self.receipt.attempts, 0)

    def test_main_suppresses_unexpected_errors(self):
        logs = StringIO()
        with patch.object(mod, "_Desktop", side_effect=RuntimeError("private path")), redirect_stdout(logs):
            self.assertEqual(mod.main(["private path"]), 2)
        line = logs.getvalue().strip()
        self.assertEqual(line.split()[1], "ORIGINAL_PAIR=NOT_RUN")
        self.assertEqual(json.loads(line.split()[0].partition("=")[2])["reason"], "internal_error")
        self.assertNotIn("private path", line)


class _Screen:
    def __init__(self):
        self.expected = mod._Window(51, 31, 123, (-50, 21, 590, 501))
        self.current_window = self.expected
        self.cursor = (0, 0)
        self.captures = 0
        self.inputs = []
        self.input_count = 2
        self.click_held = False
        self.capture_change = False

    def current(self, pid):
        assert pid == self.expected.pid
        return self.current_window

    def capture(self, bounds):
        assert bounds == self.expected.rect
        self.captures += 1
        if self.capture_change:
            self.current_window = mod._Window(52, 31, 123, self.expected.rect)
        return BLACK

    def WindowFromPoint(self, _):
        return self.current_window.hwnd

    def SetCursorPos(self, x, y):
        self.cursor = x, y
        return True

    def GetCursorPos(self, target):
        target._obj.x, target._obj.y = self.cursor
        return True

    def GetAsyncKeyState(self, _):
        return 0x8000 if self.click_held else 0

    def SendInput(self, size, records, item_size):
        assert item_size == ct.sizeof(mod._Input)
        self.inputs.append(tuple(records[i].mouse.flags for i in range(size)))
        return self.input_count


class ReceiverTests(unittest.TestCase):
    def setUp(self):
        self.api = _Screen()
        self.live = True
        self.window = mod._Receiver(self.api, self.api.expected, self.require_live)

    def require_live(self):
        if not self.live:
            raise mod.StateError("native_win_process_unverified")

    def test_capture_owner_revalidated_and_foreign_pid_rejected(self):
        self.assertFalse(self.window.role(124))
        self.assertTrue(self.window.role(123))
        self.api.capture_change = True
        with self.assertRaisesRegex(mod.DiagnosticError, "receiver_unverified"):
            self.window.grab()
        self.assertEqual(self.api.captures, 1)
        with self.assertRaisesRegex(mod.DiagnosticError, "receiver_unverified"):
            self.window.grab()
        self.assertEqual(self.api.captures, 1)

    def test_expired_retained_identity_rejected_before_screen_read(self):
        self.live = False
        with self.assertRaisesRegex(mod.StateError, "native_win_process_unverified"):
            self.window.grab()
        self.assertEqual(self.api.captures, 0)

    def test_only_one_start_pair_and_no_input_if_already_held(self):
        self.window.move(mod.START)
        self.assertEqual(self.api.cursor, (30, 69))
        self.api.click_held = True
        with self.assertRaisesRegex(mod.DiagnosticError, "start_input_guard_rejected"):
            self.window.click_start()
        self.assertEqual(self.api.inputs, [])
        self.api.click_held = False
        self.window.click_start()
        with self.assertRaisesRegex(mod.DiagnosticError, "start_input_guard_rejected"):
            self.window.click_start()
        self.assertEqual(self.api.inputs, [(2, 4)])

    def test_partial_send_can_release_once_but_never_retries_down(self):
        self.window.move(mod.START)
        self.api.input_count = 1
        with self.assertRaisesRegex(mod.DiagnosticError, "start_input_unverified"):
            self.window.click_start()
        with self.assertRaisesRegex(mod.DiagnosticError, "start_input_guard_rejected"):
            self.window.click_start()
        self.assertEqual(self.api.inputs, [(2, 4), (4,)])

    def test_discovery_requires_two_consecutive_identical_observations(self):
        clock = _Clock()
        drift = mod._Window(52, 31, 123, self.api.expected.rect)
        with patch.object(self.api, "current", side_effect=iter([drift, self.api.expected, self.api.expected])) as read:
            got = mod._bind_receiver(self.api, 123, self.require_live, now=clock.now, sleep=clock.sleep)
            self.assertEqual(got.locked, self.api.expected)
            self.assertEqual(read.call_count, 3)


def _fake_geometry_desktop():
    api = mod._Desktop.__new__(mod._Desktop)
    pid, hwnd, tid = 123, 51, 31
    api.GetForegroundWindow = lambda: hwnd

    def owner(_hwnd, out):
        out._obj.value = pid
        return tid

    api.GetWindowThreadProcessId = owner
    api._session = lambda _pid: 2
    api._input_desktop = lambda _tid: None
    api.IsWindowVisible = lambda _hwnd: True
    api.IsIconic = lambda _hwnd: False
    api.GetAncestor = lambda _hwnd, _mode: hwnd

    def gui(_tid, out):
        out._obj.active = out._obj.focus = hwnd
        return True

    def populate_rect(out, dims):
        out._obj.left, out._obj.top, out._obj.right, out._obj.bottom = dims
        return True

    def client_rect(_hwnd, out):
        return populate_rect(out, (0, 0, 640, 480))

    def map_point(_hwnd, out):
        out._obj.x += 17
        out._obj.y += 29
        return True

    def monitor_info(_handle, out):
        out._obj.monitor = mod._Rect(0, 0, 800, 600)
        return True

    api.GetGUIThreadInfo = gui
    api.DwmGetWindowAttribute = lambda *_args: 0
    api.GetClientRect = client_rect
    api.ClientToScreen = map_point
    api.GetWindowRect = lambda _hwnd, out: populate_rect(out, (5, 10, 680, 520))
    api.MonitorFromRect = lambda *_args: 63
    api.GetMonitorInfoW = monitor_info
    api._guard_z_order = lambda *_args: None
    api.WindowFromPoint = lambda _point: hwnd
    return api


class GeometryTests(unittest.TestCase):
    def test_branch_reasons_keep_pixel_rectangle_exact(self):
        api = _fake_geometry_desktop()

        def wide(_hwnd, out):
            out._obj.right, out._obj.bottom = 800, 600
            return True

        def physical(_hwnd, out):
            out._obj.x *= 2
            return True

        def narrow_outer(_hwnd, out):
            out._obj.right, out._obj.bottom = 600, 600
            return True

        def narrow_monitor(_handle, out):
            out._obj.monitor = mod._Rect(0, 0, 500, 500)
            return True

        for function, overrides, stage, expected in (
            ("GetClientRect", {"return_value": False}, "client_read_failed", None),
            ("GetClientRect", {"side_effect": wide}, "client_rect_mismatch", (800, 600)),
            ("ClientToScreen", {"return_value": False}, "client_origin_map_failed", mod.SIZE),
            ("ClientToScreen", {"side_effect": iter([True, False])}, "client_corner_map_failed", mod.SIZE),
            ("ClientToScreen", {"side_effect": physical}, "physical_extent_mismatch", mod.SIZE),
            ("GetWindowRect", {"return_value": False}, "window_rect_read_failed", mod.SIZE),
            ("MonitorFromRect", {"return_value": None}, "monitor_missing", mod.SIZE),
            ("GetMonitorInfoW", {"return_value": False}, "monitor_info_read_failed", mod.SIZE),
            ("GetWindowRect", {"side_effect": narrow_outer}, "outside_window_rect", mod.SIZE),
            ("GetMonitorInfoW", {"side_effect": narrow_monitor}, "outside_monitor_rect", mod.SIZE),
        ):
            with self.subTest(stage=stage), patch.object(api, function, **overrides):
                with self.assertRaisesRegex(mod._GeometryError, "receiver_geometry_mismatch") as cm:
                    api.current(123)
                observed = cm.exception.observation
                self.assertEqual((observed.stage, observed.client_size), (stage, expected))
        self.assertEqual(api.current(123).rect, (17, 29, 657, 509))

    def test_changed_foreground_or_invalid_client_suppresses_shape(self):
        api = _fake_geometry_desktop()

        def giant(_hwnd, out):
            out._obj.right, out._obj.bottom = 100_000, 600
            return True

        with patch.object(api, "GetClientRect", side_effect=giant):
            with self.assertRaises(mod._GeometryError) as cm:
                api.current(123)
            self.assertIsNone(cm.exception.observation.client_size)
            with patch.object(api, "GetForegroundWindow", side_effect=[51, 999]):
                with self.assertRaisesRegex(mod.DiagnosticError, "receiver_unverified") as lost:
                    api.current(123)
                self.assertNotIsInstance(lost.exception, mod._GeometryError)

    def test_only_consecutive_stable_shape_gets_public_receipt(self):
        valid = mod._GeometryObservation("client_rect_mismatch", (51, 31, 123, (0, 0, 800, 600)), (800, 600))
        other = mod._GeometryObservation("client_rect_mismatch", (99, 49, 123, (0, 0, 800, 600)), (800, 600))
        for events, expected in (
            ([valid, valid], valid),
            ([valid, other], None),
            ([valid, None, valid], None),
        ):
            with self.subTest(expected=expected):
                clock, api = _Clock(), _fake_geometry_desktop()
                issues = [
                    mod._GeometryError(s) if s is not None else mod.DiagnosticError("receiver_unverified")
                    for s in events
                ]
                issues += [mod.DiagnosticError("receiver_unverified")]*80
                with patch.object(api, "current", side_effect=issues):
                    with self.assertRaisesRegex(mod.DiagnosticError, "receiver_geometry_mismatch") as cm:
                        mod._bind_receiver(api, 123, lambda: None, now=clock.now, sleep=clock.sleep)
                self.assertEqual(getattr(cm.exception, "observation", None), expected)
                report = json.loads(mod._Receipt().encode(getattr(cm.exception, "observation", None)))
                self.assertEqual(report.get("client_size"), [800, 600] if expected else None)
                self.assertEqual(report.get("geometry_stage"), "client_rect_mismatch" if expected else None)
                self.assertEqual(report["status"], "NOT_RUN")
                for forbidden in ("hwnd", "tid", "pid", "agreement", "rect", "owner"):
                    self.assertNotIn(forbidden, report)

    def test_rejected_geometry_never_blocks_a_subsequent_valid_binding(self):
        api, clock = _fake_geometry_desktop(), _Clock()
        valid = api.current(123)
        wrong = mod._GeometryError(mod._GeometryObservation(
            "client_rect_mismatch", (51, 31, 123, (0, 0, 800, 600)), (800, 600)))
        with patch.object(api, "current", side_effect=[wrong, wrong, valid, valid]) as read:
            self.assertEqual(mod._bind_receiver(api, 123, lambda: None,
                                               now=clock.now, sleep=clock.sleep).locked, valid)
            self.assertEqual(read.call_count, 4)


class StartupRoleTests(unittest.TestCase):
    def setUp(self):
        self.api = _fake_geometry_desktop()
        self.foreground = 51
        self.nodes = {
            51: (123, 31, "TSplashForm", "visible"),
            80: (900, 61, "TGameForm", "visible"),  # never count another process
        }
        self.geometry = mod._GeometryObservation(
            "client_rect_mismatch", (51, 31, 123, (0, 0, 320, 240)), (320, 240))
        api = self.api
        api._enum_proc = lambda fn: fn
        api.GetForegroundWindow = lambda: self.foreground
        api.GetAncestor = lambda hwnd, _mode: hwnd
        api.IsWindowVisible = lambda hwnd: self.nodes[hwnd][3] != "hidden"
        api.IsIconic = lambda hwnd: self.nodes[hwnd][3] == "iconic"

        def owner(hwnd, out):
            if hwnd not in self.nodes:
                return 0
            out._obj.value, tid, _, _ = self.nodes[hwnd]
            return tid

        def class_name(hwnd, out, _size):
            if hwnd not in self.nodes or self.nodes[hwnd][2] is None:
                return 0
            out.value = self.nodes[hwnd][2]
            return len(out.value)

        def cloaked(hwnd, _attribute, out, _size):
            out._obj.value = int(self.nodes[hwnd][3] == "cloaked")
            return 0

        api.GetWindowThreadProcessId = owner
        api.GetClassNameW = class_name
        api.DwmGetWindowAttribute = cloaked
        api.EnumWindows = lambda visit, n: all(visit(hwnd, n) for hwnd in self.nodes)

    def test_no_game_in_complete_owner_census_is_not_a_size_guess(self):
        self.assertEqual(self.api.startup_role(123, self.geometry).role,
                         "splash_foreground_game_not_observed")
        for name, expected in (
            ("AnythingElse", "other_class_foreground"),
            ("TGameForm", "game_form_foreground"),
        ):
            self.nodes[51] = (123, 31, name, "visible")
            self.assertEqual(self.api.startup_role(123, self.geometry).role, expected)
        self.nodes[51] = (123, 31, "TSplashForm", "visible")
        missing_extent = mod._GeometryObservation("client_read_failed", (51, 31, 123), None)
        self.assertEqual(self.api.startup_role(123, missing_extent).role,
                         "splash_class_extent_unverified")

    def test_exact_main_class_visibility_and_ambiguity(self):
        for visibility in ("visible", "hidden", "iconic", "cloaked"):
            self.nodes[60] = (123, 32, "TGameForm", visibility)
            self.assertEqual(self.api.startup_role(123, self.geometry).role,
                             f"splash_foreground_game_{visibility}_nonforeground")
        self.nodes[90] = (123, 39, "TGameForm", "visible")
        self.assertEqual(self.api.startup_role(123, self.geometry).role,
                         "splash_foreground_game_ambiguous")

    def test_incomplete_census_or_changed_owner_never_claims_game_absent(self):
        for overrides in ({"return_value": False}, {"side_effect": lambda cb, lp: cb(999, lp)},
                          {"side_effect": lambda cb, lp: cb(51, lp) and cb(51, lp)}):
            with self.subTest(overrides=overrides), patch.object(self.api, "EnumWindows", **overrides):
                self.assertEqual(self.api.startup_role(123, self.geometry).role,
                                 "splash_foreground_census_unverified")
        with patch.object(mod, "MAX_ENUM_WINDOWS", 1):
            self.assertEqual(self.api.startup_role(123, self.geometry).role,
                             "splash_foreground_census_unverified")
        self.nodes[60] = (123, 32, None, "visible")
        self.assertEqual(self.api.startup_role(123, self.geometry).role,
                         "splash_foreground_census_unverified")
        self.foreground = 80
        self.assertIsNone(self.api.startup_role(123, self.geometry))

    def test_grace_only_for_verified_splash_and_strict_title_bind(self):
        original = _fake_geometry_desktop().current(123)
        clock = _Clock()

        def current(_pid):
            if clock.now() >= 9:
                return original
            raise mod._GeometryError(self.geometry)

        with patch.object(self.api, "current", side_effect=current):
            receiver = mod._bind_receiver(self.api, 123, lambda: None,
                                          now=clock.now, sleep=clock.sleep, startup_probe=True)
        self.assertEqual(receiver.locked, original)
        self.assertGreater(clock.now(), 9)

        for label in ("unknown_class", "already_game", "census_unverified"):
            clock = _Clock()
            self.nodes[51] = (123, 31, "OtherClass" if label == "unknown_class" else "TSplashForm", "visible")
            if label == "already_game":
                self.nodes[58] = (123, 32, "TGameForm", "visible")
            elif label == "census_unverified":
                self.nodes[58] = (123, 32, None, "visible")
            with patch.object(self.api, "current", side_effect=mod._GeometryError(self.geometry)):
                with self.assertRaises(mod._GeometryError) as cm:
                    mod._bind_receiver(self.api, 123, lambda: None, now=clock.now,
                                       sleep=clock.sleep, startup_probe=True)
            self.assertIsNotNone(cm.exception.startup)
            self.assertEqual(clock.now(), 8)

    def test_receipt_sanitizes_keys_and_grace_is_capped(self):
        clock = _Clock()
        with patch.object(self.api, "current", side_effect=mod._GeometryError(self.geometry)):
            with self.assertRaises(mod._GeometryError) as cm:
                mod._bind_receiver(self.api, 123, lambda: None, now=clock.now,
                                   sleep=clock.sleep, startup_probe=True)
        self.assertEqual(clock.now(), 16)
        observed = cm.exception
        report = json.loads(mod._Receipt().encode(
            observed.observation, observed.startup, observed.startup_elapsed_ms))
        self.assertEqual(report["startup_role"], "splash_foreground_game_not_observed")
        self.assertEqual(report["startup_elapsed_ms"], 15900)
        self.assertEqual(report["client_size"], [320, 240])
        self.assertEqual(report["status"], "NOT_RUN")
        self.assertLessEqual(set(report), set(vars(mod._Receipt())) | {
            "status", "geometry_stage", "client_size", "startup_role", "startup_elapsed_ms"})


    def test_independent_owner_inventory_corroborates_with_unknown_or_no_focus(self):
        # The splash/game classes need not own the foreground to be observed.
        self.nodes[51] = (123, 31, "SyntheticSensitiveOther", "visible")
        self.nodes[59] = (123, 32, "TGameForm", "hidden")
        self.nodes[60] = (123, 35, "TSplashForm", "visible")
        a = self.api.owned_startup_census(123)
        self.assertEqual(a.report(a, 12), {
            "status": "verified", "elapsed_ms": 12, "foreground": "other",
            "game": "hidden", "splash": "visible", "other": "present"})
        self.foreground = None
        b = self.api.owned_startup_census(123)
        self.assertEqual(a.roots, b.roots)
        self.assertEqual(b.report(a, 13)["foreground"], "unverified")
        self.assertEqual(b.report(b, 14)["foreground"], "none")
        self.foreground = 80
        x = self.api.owned_startup_census(123)
        self.assertEqual(x.report(x, 15)["foreground"], "not_observed_owned_root")
        self.assertNotIn("SyntheticSensitiveOther", json.dumps(x.report(x, 15)))

    def test_complete_inventory_does_not_coerce_unowned_or_unknown_to_game(self):
        self.nodes[51] = (123, 31, "OtherClass", "visible")
        a = self.api.owned_startup_census(123)
        self.assertEqual(a.report(a, 1)["game"], "not_observed")
        self.assertEqual(a.report(a, 1)["splash"], "not_observed")
        self.assertEqual(a.report(a, 1)["other"], "present")
        self.nodes[59] = (123, 31, None, "visible")
        self.assertIsNone(self.api.owned_startup_census(123))
        del self.nodes[59]
        with patch.object(mod, "MAX_ENUM_WINDOWS", 1):
            self.assertIsNone(self.api.owned_startup_census(123))

    def test_binder_reports_inventory_even_when_no_receiver_is_ever_owned(self):
        clock = _Clock()
        self.foreground = None
        self.nodes[59] = (123, 32, "TGameForm", "hidden")
        with patch.object(self.api, "current", side_effect=mod.DiagnosticError("receiver_unverified")):
            with self.assertRaisesRegex(mod.DiagnosticError, "^receiver_unverified$") as cm:
                mod._bind_receiver(self.api, 123, lambda: None, now=clock.now,
                                   sleep=clock.sleep, startup_probe=True)
        public = json.loads(mod._Receipt().encode(census=cm.exception.census))
        self.assertEqual(public["startup_census"]["game"], "hidden")
        self.assertEqual(public["startup_census"]["foreground"], "none")
        self.assertEqual(clock.now(), 8)
        self.assertEqual(public["status"], "NOT_RUN")
        self.assertEqual(public["attempts"], 0)
        self.assertNotIn("geometry_stage", public)
        self.assertLessEqual(set(public["startup_census"]),
                             {"status", "elapsed_ms", "foreground", "game", "splash", "other"})

    def test_tracking_skips_unconfirmed_and_bounds_poll_count(self):
        a = self.api.owned_startup_census(123)
        self.nodes[59] = (123, 32, "TGameForm", "visible")
        b = self.api.owned_startup_census(123)
        clock, tracker = _Clock(), mod._CensusTracking()
        with patch.object(mod, "MAX_CENSUS_SAMPLES", 4), patch.object(
                self.api, "owned_startup_census", side_effect=[a, None, a, b]) as read:
            for _ in range(40):
                tracker.observe(self.api, 123, lambda: None, clock.now, 0)
                clock.sleep(.1)
            self.assertEqual(read.call_count, 4)
        self.assertEqual(tracker.report(), {"status": "unverified"})

    def test_successful_receiver_binding_never_needs_independent_inventory(self):
        good = _fake_geometry_desktop().current(123)
        clock = _Clock()
        with patch.object(self.api, "current", return_value=good), patch.object(
                self.api, "owned_startup_census", side_effect=AssertionError("not needed")) as read:
            self.assertEqual(mod._bind_receiver(self.api, 123, lambda: None,
                                               now=clock.now, sleep=clock.sleep,
                                               startup_probe=True).locked, good)
        read.assert_not_called()


    def test_auxiliary_census_reports_modal_topology_not_a_dialog_reason(self):
        self.nodes[51] = (123, 31, "#32770", "visible")
        self.nodes[59] = (123, 32, "TGameForm", "hidden")
        self.nodes[60] = (123, 35, "TSplashForm", "visible")
        self.nodes[61] = (123, 31, "TApplication", "visible")
        self.api.GetWindow = lambda h, flag: {51: 61}.get(h) if flag == 4 else None
        self.api.GetLastActivePopup = lambda h: 51 if h == 61 else h
        self.api.IsWindowEnabled = lambda h: h not in {60, 61}
        a, b = [self.api.owned_startup_census(123) for _ in range(2)]
        public = a.report(b, 2)
        self.assertEqual(public["foreground"], "other")
        self.assertEqual(public["foreground_auxiliary"], {
            "kind": "native_dialog", "owner": "vcl_application", "root_owner": "vcl_application",
            "owner_enabled": "disabled", "owner_last_active_popup": "foreground_auxiliary",
            "game_enabled": "enabled", "splash_enabled": "disabled"})
        self.assertNotIn("#32770", json.dumps(public))
        self.assertNotIn("TApplication", json.dumps(public))
        self.api.IsWindowEnabled = lambda _h: True
        c = self.api.owned_startup_census(123)
        self.assertNotIn("foreground_auxiliary", a.report(c, 3))

    def test_auxiliary_will_not_read_a_foreign_owner_or_nonallowlisted_class(self):
        self.nodes[51] = (123, 31, "TApplication", "visible")
        self.api.GetWindow = lambda h, flag: 80 if (h, flag) == (51, 4) else None
        with patch.object(self.api, "GetLastActivePopup", create=True,
                          side_effect=AssertionError("must not inspect foreign popup")):
            a = self.api.owned_startup_census(123)
        public = a.report(a, 3)["foreground_auxiliary"]
        self.assertEqual(public["kind"], "vcl_application")
        self.assertEqual(public["owner"], "outside_owned_census")
        self.assertEqual(public["owner_last_active_popup"], "not_observed")
        self.nodes[51] = (123, 31, "OtherPrivateClass", "visible")
        x = self.api.owned_startup_census(123)
        self.assertNotIn("foreground_auxiliary", x.report(x, 4))

    def test_auxiliary_stale_owner_chain_is_not_published(self):
        self.nodes[51] = (123, 31, "#32770", "visible")
        self.nodes[55] = (123, 31, "TApplication", "visible")
        self.api.GetLastActivePopup = lambda _h: 51
        self.api.IsWindowEnabled = lambda _h: False

        def shifting_owner(window, flag):
            if (window, flag) == (51, 4):
                return next(steps)
            return None

        steps = iter((55, None))
        self.api.GetWindow = shifting_owner
        a = self.api.owned_startup_census(123)
        self.assertIsNotNone(a)
        self.assertIsNone(a.auxiliary)


    def _text_modal(self):
        self.nodes[51] = (123, 31, "#32770", "visible")
        self.nodes[61] = (123, 31, "TApplication", "visible")
        self.nodes[71] = (123, 31, "Static", "visible")
        self.nodes[72] = (123, 31, "Static", "visible")
        self.api.EnumWindows = lambda cb, p: all(cb(h, p) for h in (51, 80, 61))
        self.api.GetWindow = lambda h, flag: 61 if (h, flag) == (51, 4) else None
        self.api.GetLastActivePopup = lambda h: 51 if h == 61 else h
        self.api.IsWindowEnabled = lambda h: h != 61
        self.api.GetAncestor = lambda h, flag: 51 if h in (71, 72) else h
        self.api.FindWindowExW = lambda h, after, kind, title: {None: 72, 72: 71}.get(after)
        self.api.GetWindowLongPtrW = lambda h, flag: 0x40000000 | (3 if h == 72 else 0)
        self.calls = []
        self.payload = "Internal synthetic modal text"
        self.io = "complete"

        def request(child, kind, cap, ptr, flags, timeout, result):
            self.calls.append((child, kind, cap, flags, timeout))
            if self.io == "timeout":
                return 0
            raw = self.payload.encode("utf-16-le")
            ct.memmove(ptr, raw, len(raw))
            result._obj.value = (cap-1) if self.io == "partial" else len(raw)//2
            if self.io == "reparented":
                self.api.GetAncestor = lambda h, mode: 80 if h in (71, 72) else h
            return 1

        self.api.SendMessageTimeoutW = request
        return self.api.owned_startup_census(123)

    def test_bounded_message_reads_one_static_only_and_no_public_text_or_digest(self):
        import hashlib

        census = self._text_modal()
        pin = hashlib.sha256(self.payload.encode("utf-16-le")).digest()
        good = self.api.read_startup_message(123, census, {pin: "legacy_directx_probe_below_7"})
        self.assertEqual(good.branch, "legacy_directx_probe_below_7")
        self.assertEqual(self.calls, [(71, 0x000d, mod._DIALOG_UNITS, 0x23, 80)])
        self.assertNotIn(self.payload, repr(good))
        self.assertNotIn(pin.hex(), repr(good))
        self.assertIsNone(self.api.read_startup_message(123, census, {pin: "invalid_role"}))
        self.assertIsNone(self.api.read_startup_message(123, census, {b"mismatch": good.branch}))

    def test_message_never_uses_unknown_topology_or_ambiguous_static_child(self):
        census = self._text_modal()
        pins = {b"x": "directsound_initialization_failed"}
        self.api.GetWindowLongPtrW = lambda h, idx: 0x40000000  # two visible text children
        self.assertIsNone(self.api.read_startup_message(123, census, pins))
        self.assertEqual(self.calls, [])
        self.api.GetWindowLongPtrW = lambda h, idx: 0x40000000 | (3 if h == 72 else 0)
        self.api.IsWindowEnabled = lambda h: True
        self.assertIsNone(self.api.read_startup_message(123, census, pins))
        self.assertEqual(self.calls, [])

    def test_message_discards_timeout_truncation_and_loss_after_read(self):
        import hashlib

        pins = {hashlib.sha256("Internal synthetic modal text".encode("utf-16-le")).digest():
                "windowed_fullscreen_offer"}
        for io in ("timeout", "partial", "reparented"):
            with self.subTest(io=io):
                census = self._text_modal()
                self.io = io
                self.assertIsNone(self.api.read_startup_message(123, census, pins))
                self.assertEqual(len(self.calls), 1)

    def test_tracking_waits_for_corroborated_topology_and_two_same_message_reads(self):
        census = self._text_modal()
        clock = _Clock()
        track = mod._CensusTracking({b"x": "directdraw_initialization_failed"})
        result = mod._ModalRead("directdraw_initialization_failed", (51, 31, 71))
        drift = mod._ModalRead("directdraw_initialization_failed", (51, 31, 99))
        with patch.object(self.api, "owned_startup_census", return_value=census), patch.object(
                self.api, "read_startup_message", side_effect=[result, drift, result, result]) as read:
            for count in range(5):
                track.observe(self.api, 123, lambda: None, clock.now, 0)
                if count == 0:
                    read.assert_not_called()
                elif count < 4:
                    self.assertNotIn("message_branch", track.report()["foreground_auxiliary"])
                clock.sleep(.3)
            self.assertEqual(read.call_count, 4)
        report = track.report()["foreground_auxiliary"]
        self.assertEqual(report["message_branch"], result.branch)
        self.assertEqual(report["message_elapsed_ms"], 1200)
        self.assertNotIn("71", json.dumps(report))
        newer = mod._OwnedCensus(census.roots, ("none",))
        with patch.object(self.api, "owned_startup_census", return_value=newer):
            track.observe(self.api, 123, lambda: None, clock.now, 0)
        self.assertNotIn("foreground_auxiliary", track.report())

class MessageFingerprintTests(unittest.TestCase):
    def test_native_body_windows_are_bounded_and_ambiguous_map_is_rejected(self):
        import hashlib
        import windows_original_state as state

        image = bytearray(max(offset+size+1 for _, offset, size in state._DIALOG_BODIES))
        expected = {}
        for i, (branch, offset, size) in enumerate(state._DIALOG_BODIES):
            raw = bytes((97+i,)) * size
            image[offset:offset+size] = raw
            expected[hashlib.sha256(raw.decode("ascii").encode("utf-16-le")).digest()] = branch
        self.assertEqual(state._dialog_fingerprints(bytes(image),
                         lambda raw: raw.decode("ascii").encode("utf-16-le")), expected)
        self.assertEqual(state._dialog_fingerprints(bytes(image), lambda _raw: b"A\x00"), {})
        self.assertEqual(state._dialog_fingerprints(bytes(image), lambda _raw: b"A"), {})
        self.assertEqual(state._dialog_fingerprints(bytes(image[:-1]), lambda _raw: b"A\x00"), {})


if __name__ == "__main__":
    unittest.main()
