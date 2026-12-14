"""Generated X protocol tests; no owned user display or native game required."""
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import xserver_button as xb


class Clock:
    def __init__(self):
        self.now = 3.

    def monotonic(self):
        return self.now

    def sleep(self, delay):
        self.now += delay


class XServerButton(unittest.TestCase):
    def test_exact_root_owner_and_point_or_no_sample(self):
        args = [0x1FF, 0x200001, (80, 48), True, 0x1FF, 0x200001, 80, 48, xb.BUTTON1]
        self.assertIs(xb._decode(*args), True)
        for i, value in ((3, False), (4, 0x1FE), (5, 0x200002), (6, 81), (7, 49)):
            bad = list(args)
            bad[i] = value
            self.assertIsNone(xb._decode(*bad))
        args[8] = 1 << 9
        self.assertIs(xb._decode(*args), False)

    def test_virtual_needs_same_button_state_at_both_owned_boundaries(self):
        for pair, expected in (((True, True), True), ((False, False), False),
                               ((True, False), None), ((False, None), None)):
            query = Mock(side_effect=pair)
            self.assertIs(xb._query_owned(query, 1, 3, 2), expected)
            self.assertEqual([call.args for call in query.call_args_list], [(1, 2), (2, 3)])
        query = Mock(return_value=None)
        self.assertIsNone(xb._query_owned(query, 1, 3, 2))
        query.assert_called_once_with(1, 2)

    def test_authority_scope_disallows_remote_and_unowned_auth(self):
        env = {"DISPLAY": ":97", "XAUTHORITY": "/owned/cookie", "UNRELATED": "not inherited"}
        with patch.object(Path, "lstat", return_value=SimpleNamespace(
                st_uid=xb.os.getuid(), st_mode=0o100600)) as check:
            private = xb._scope(env, 0x50D, 0x20001c, (80, 48))
            self.assertEqual(set(private), {"DISPLAY", "XAUTHORITY", "LC_ALL"})
            with self.assertRaises(ValueError):
                xb._scope(dict(env, DISPLAY="remote:97"), 0x50D, 0x20001c, (80, 48))
            check.return_value.st_mode = 0o100644
            with self.assertRaises(ValueError):
                xb._scope(env, 0x50D, 0x20001c, (80, 48))

    def test_off_down_off_and_polling_do_not_extend_hold(self):
        for states, result in (([False, True, False], xb.OFF_DOWN_OFF),
                               ([False, False, False], xb.NOT_OBSERVED),
                               ([False, None, False], xb.UNAVAILABLE)):
            probe = xb.XButtonWitness({}, 0x50D, 0x20001c, (80, 48))
            probe._proc = object()
            clock = Clock()
            state = [states[0]]

            def query(deadline):
                clock.sleep(min(.01, deadline-clock.monotonic()))
                return state[0]

            with patch.object(probe, "_query", side_effect=query), patch.object(
                xb.time, "monotonic", clock.monotonic
            ), patch.object(xb.time, "sleep", clock.sleep):
                probe.before()
                state[0] = states[1]
                start = clock.monotonic()
                probe.hold(.35)
                self.assertAlmostEqual(clock.monotonic()-start, .35)
                state[0] = states[2]
                probe.after()
            self.assertEqual(probe.result(), result)

    def test_timeout_retires_pipe_instead_of_matching_later_reply(self):
        probe = xb.XButtonWitness({}, 0x50D, 0x20001c, (80, 48))
        probe._proc = SimpleNamespace(stdin=Mock(), stdout=Mock())
        with patch.object(xb.os, "write", return_value=1), patch.object(
            xb.select, "select", return_value=([], [], [])
        ) as wait, patch.object(xb.os, "read") as read:
            self.assertIsNone(probe._query(xb.time.monotonic() + .1))
            self.assertIsNone(probe._query(xb.time.monotonic() + .1))
            wait.assert_called_once()
            read.assert_not_called()
        self.assertTrue(probe._dead)
        self.assertEqual(probe.result(), xb.UNAVAILABLE)

    def test_child_shutdown_is_bounded_even_if_term_times_out(self):
        probe = xb.XButtonWitness({}, 0x50D, 0x20001c, (80, 48))
        proc = Mock()
        proc.wait.side_effect = [xb.subprocess.TimeoutExpired("helper", .15), 0]
        probe._proc = proc
        probe.__exit__()
        proc.stdin.close.assert_called_once()
        proc.stdout.close.assert_called_once()
        proc.terminate.assert_called_once()
        proc.kill.assert_called_once()
        self.assertEqual(proc.wait.call_count, 2)


if __name__ == "__main__":
    unittest.main()
