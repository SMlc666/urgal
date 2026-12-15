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


if __name__ == "__main__":
    unittest.main()
