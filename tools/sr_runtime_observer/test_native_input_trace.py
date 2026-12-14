"""Generated Wine 9 lines only, no original resources or trace."""
import contextlib
import io
import json
import os
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import hosted_opening
import native_opening_calibration as cal

import native_input_trace as trace
import xserver_button as xbutton
import wine_virtual_desktop as desktop


MAP = b"0024:trace:x11drv:map_window win 00010072/20001c\n"
ROOT_XID = 0x50D
ROOT_COORD = (b"0024:trace:cursor:map_event_coords hwnd 00010072, window 20001c, "
              b"event_root 50d, x_root 80, y_root 48, input 0012fe78\n")
DOWN_CARRIER = b"0024:trace:cursor:X11DRV_ButtonPress hwnd 00010072/20001c button 0 pos 79,47\n"
UP_CARRIER = b"0024:trace:cursor:X11DRV_ButtonRelease hwnd 00010072/20001c button 0 pos 79,47\n"
DOWN = DOWN_CARRIER + ROOT_COORD
UP = UP_CARRIER + ROOT_COORD
WD = (b'0024:trace:message:spy_enter_message  (00010072) L"example"  '
      b'[0201] WM_LBUTTONDOWN dispatched  wp=00000001 lp=00300050\n')
WU = (b'0024:trace:message:spy_enter_message  (00010072) L"example"  '
      b'[0202] WM_LBUTTONUP dispatched  wp=00000000 lp=00300050\n')


class InputTrace(unittest.TestCase):
    def start(self):
        probe = trace.InputWitness()
        probe.feed(MAP)
        probe.arm(0x20001c, (80, 48), root_xid=ROOT_XID)
        return probe

    def test_known_wine9_ingress_and_dispatch_require_both_edges(self):
        probe = self.start()
        probe.feed(DOWN[:15])
        probe.feed(DOWN[15:] + WD)
        self.assertEqual(probe.result(), trace.UNAVAILABLE)
        probe.releasing()
        probe.feed(UP)
        self.assertEqual(probe.result(), trace.INGRESS_ONLY)
        probe.feed(WU)
        self.assertEqual(probe.result(), trace.DISPATCHED)

    def test_posted_send_wrong_hwnd_coordinates_and_thread_not_delivered(self):
        probe = self.start()
        probe.feed(DOWN + WD.replace(b"dispatched", b"posted")
                   + WD.replace(b"00010072", b"00010073")
                   + WD.replace(b"0024", b"014c")
                   + WD.replace(b"00300050", b"00310050"))
        probe.releasing()
        probe.feed(UP + WU)
        # Even a valid-looking isolated up cannot establish a dispatch pair.
        self.assertEqual(probe.result(), trace.INGRESS_ONLY)

    def test_nonleft_button_wrong_xid_and_old_msg_format_not_ingress(self):
        probe = self.start()
        probe.feed(DOWN.replace(b"button 0", b"button 1")
                   + DOWN.replace(b"20001c", b"20001d") + WD)
        probe.releasing()
        probe.feed(UP.replace(b"button 0", b"button 1") + WU)
        self.assertEqual(probe.result(), trace.FOREIGN_CARRIER)

    def test_child_xid_counts_only_when_wine_bound_it_to_the_owned_whole(self):
        for child in (b"20001d", b"20001e"):
            probe = self.start()
            probe.feed(b"0024:trace:x11drv:create_client_window 00010072 xwin 20001c/20001d\n"
                       + DOWN.replace(b"20001c", child) + WD)
            probe.releasing()
            probe.feed(UP.replace(b"20001c", child) + WU)
            self.assertEqual(probe.result(), trace.DISPATCHED if child == b"20001d" else trace.FOREIGN_CARRIER)

    def test_exact_map_must_be_unique_before_and_during_gesture(self):
        for reverse in (False, True):
            probe = trace.InputWitness()
            probe.feed(MAP)
            if reverse:
                probe.arm(0x20001c, (80, 48), root_xid=ROOT_XID)
            probe.feed(MAP.replace(b"00010072", b"00010073") + MAP)
            if not reverse:
                probe.arm(0x20001c, (80, 48), root_xid=ROOT_XID)
            probe.feed(DOWN + WD)
            probe.releasing()
            probe.feed(UP + WU)
            self.assertEqual(probe.result(), trace.UNAVAILABLE)

    def test_premature_up_and_prearm_edges_cannot_make_evidence(self):
        probe = self.start()
        probe.feed(DOWN + UP)
        probe.releasing()
        probe.feed(WU)
        self.assertEqual(probe.result(), trace.UNAVAILABLE)
        probe = trace.InputWitness()
        probe.feed(MAP + DOWN + WD)
        probe.arm(0x20001c, (80, 48), root_xid=ROOT_XID)
        probe.releasing()
        self.assertEqual(probe.result(), trace.HANDLER_UNOBSERVED)

    def test_flood_or_unframed_lines_discard_even_a_valid_pair(self):
        for limit in ("MAX_BYTES", "MAX_LINE"):
            probe = self.start()
            probe.feed(DOWN + WD)
            probe.releasing()
            probe.feed(UP + WU)
            self.assertEqual(probe.result(), trace.DISPATCHED)
            with patch.object(trace, limit, 128):
                probe.feed(b"x"*256)
            self.assertEqual(probe.result(), trace.UNAVAILABLE)
            self.assertEqual(probe._tail, b"")

    def test_diagnostic_returns_only_not_run_without_calibrating_or_comparing(self):
        report = io.BytesIO()
        root = Path("/unused")
        obs = SimpleNamespace(STOP=SimpleNamespace(checkpoint=Mock()))
        role = contextlib.nullcontext((SimpleNamespace(pid=75), "2097180"))
        with patch.object(hosted_opening, "owned_role", return_value=role) as owned, patch(
            "opening_first_route.OwnedOpeningWindow", return_value=Mock()
        ), patch.dict(os.environ, {"DISPLAY": ":97"}), patch.object(
            xbutton, "XButtonWitness", return_value=contextlib.nullcontext(Mock(result=Mock(
                return_value=xbutton.OFF_DOWN_OFF)))
        ), patch.object(
            trace.LiveInputWitness, "result", return_value=trace.DISPATCHED
        ), patch.object(trace, "owned_root_xid", return_value=ROOT_XID), patch.object(
            cal, "owned_wait", return_value=contextlib.nullcontext(Mock())
        ), patch.object(
            cal, "observe_title"
        ), patch.object(cal, "start_verified") as start, patch.object(cal, "save_refs") as refs, patch.object(
            hosted_opening, "private_child"
        ) as child, patch.object(hosted_opening.time, "monotonic", side_effect=[0, 2]):
            rc = hosted_opening.diagnose_input(obs, root, "unused", root, {}, report)
        self.assertEqual(rc, 2)
        self.assertEqual(json.loads(report.getvalue()),
                         {"status": "NOT_RUN", "first": trace.DISPATCHED,
                          "xbutton": xbutton.OFF_DOWN_OFF})
        self.assertEqual(owned.call_args.args[2:4], ("input-diagnostic", "original"))
        self.assertIs(start.call_args.kwargs["witness"], owned.call_args.kwargs["witness"])
        self.assertEqual(start.call_args.kwargs["root_xid"], ROOT_XID)
        refs.assert_not_called()
        child.assert_not_called()

    def test_requires_root_mapping_not_just_carrier_coordinates(self):
        for down_map, status in (
            (b"", trace.ROOT_UNVERIFIED),
            (ROOT_COORD.replace(b"50d", b"60001e"), trace.ROOT_UNVERIFIED),
            (ROOT_COORD.replace(b"0024", b"0025"), trace.ROOT_UNVERIFIED),
            (ROOT_COORD.replace(b"20001c", b"20001e"), trace.ROOT_UNVERIFIED),
            (ROOT_COORD.replace(b"y_root 48", b"y_root 47"), trace.ROOT_POINT_MISMATCH),
            (b"0024:trace:cursor:X11DRV_MotionNotify unrelated\n" + ROOT_COORD, trace.ROOT_UNVERIFIED),
        ):
            with self.subTest(status=status, down_map=down_map):
                probe = self.start()
                probe.feed(DOWN_CARRIER + down_map + WD)
                probe.releasing()
                probe.feed(UP + WU)
                self.assertEqual(probe.result(), status)

    def test_missing_verified_root_cannot_give_ingress_credit(self):
        probe = trace.InputWitness()
        probe.feed(MAP)
        probe.arm(0x20001c, (80, 48))
        probe.feed(DOWN + WD)
        probe.releasing()
        probe.feed(UP + WU)
        self.assertEqual(probe.result(), trace.ROOT_UNVERIFIED)

    def test_missing_owned_edges_are_classified_without_new_credit(self):
        for down, up, expected in (
            (b"", b"", trace.HANDLER_UNOBSERVED),
            (DOWN.replace(b"0024", b"0036"), UP.replace(b"0024", b"0036"),
             trace.FOREIGN_CARRIER),
            (DOWN, b"", trace.OWNED_DOWN_ONLY),
            (b"", UP, trace.OWNED_UP_ONLY),
            (DOWN, UP.replace(b"00010072", b"00010073"), trace.OWNED_DOWN_UNBOUND_UP),
            (DOWN.replace(b"20001c", b"20001d"), UP, trace.OWNED_UP_UNBOUND_DOWN),
            (DOWN.replace(b"20001c", b"20001d") + DOWN, b"", trace.OWNED_DOWN_ONLY),
            (b"", UP.replace(b"00010072", b"00010073") + UP, trace.OWNED_UP_ONLY),
            (DOWN + DOWN, b"", trace.OWNED_ORDER),
            (DOWN, UP + UP, trace.OWNED_ORDER),
            (b"", UP + DOWN, trace.OWNED_ORDER),
        ):
            with self.subTest(expected=expected):
                probe = self.start()
                probe.feed(down)
                probe.releasing()
                probe.feed(up)
                # Even apparent Win32 pairs cannot upgrade an unproven
                # carrier sequence. Actual dispatch still needs its ingress.
                probe.feed(WD + WU)
                self.assertEqual(probe.result(), expected)

    def test_root_focus_only_comes_from_last_existing_pre_down_check(self):
        for prechecks in ((False, False, True), (True, True, False)):
            window = Mock(xid=0x20001c)
            window.check.side_effect = prechecks
            witness = Mock()
            with patch.object(cal.sr_accept, "classify", return_value=("hover", None)):
                cal.start_verified(window, Mock(), sleep=Mock(), witness=witness, root_xid=ROOT_XID)
            witness.arm.assert_called_once_with(0x20001c, (80, 48), root_xid=ROOT_XID,
                                                root_focus=prechecks[-1])
            self.assertEqual(window.check.call_count, 3)

    def test_owned_root_query_requires_unique_identifier(self):
        row = b'xwininfo: Window id: 0x50d (the root window) (has no name)\n'
        env = {"DISPLAY": ":97", "XAUTHORITY": "/unused"}
        with patch.object(trace.subprocess, "check_output", return_value=row) as read:
            self.assertEqual(trace.owned_root_xid(env), ROOT_XID)
            read.assert_called_once_with(["xwininfo", "-root"], env=env,
                                         stderr=trace.subprocess.DEVNULL, timeout=2)
            read.return_value = row + row
            with self.assertRaises(ValueError):
                trace.owned_root_xid(env)

    def test_hosted_focus_marker_only_accepts_fixed_diagnostic_boolean(self):
        path = Mock()
        for allow_pair, raw_marker, first, expected in (
            (False, True, trace.HANDLER_UNOBSERVED, {"root_focus_fallback": True}),
            (True, True, trace.HANDLER_UNOBSERVED, {}),
            (False, "true", trace.HANDLER_UNOBSERVED, {}),
            (False, 1, trace.HANDLER_UNOBSERVED, {}),
            (False, True, "native_title_unverified", {}),
            (False, True, "arbitrary result", {}),
        ):
            path.open.return_value = io.BytesIO(json.dumps(
                {"status": "NOT_RUN", "first": first, "root_focus_fallback": raw_marker}).encode())
            details = {}
            hosted_opening.published_status(2, path, allow_pair=allow_pair, input_details=details)
            self.assertEqual(details, expected)

    def test_virtual_desktop_without_an_owned_app_child_never_clicks(self):
        report = io.BytesIO()
        root = Path("/unused")
        obs = SimpleNamespace(STOP=SimpleNamespace(checkpoint=Mock()))
        role = contextlib.nullcontext((SimpleNamespace(pid=75), "2097180"))
        window = Mock()
        with patch.object(hosted_opening, "owned_role", return_value=role), patch(
            "opening_first_route.OwnedOpeningWindow", return_value=window
        ) as owner, patch.dict(os.environ, {"DISPLAY": ":97"}), patch.object(
            trace, "owned_root_xid", return_value=ROOT_XID
        ), patch.object(desktop, "verify_parent", side_effect=desktop.UnverifiedDesktop(desktop.NO_CHILD)), patch.object(
            cal, "start_verified"
        ) as start, patch.object(cal, "save_refs") as save:
            self.assertEqual(hosted_opening.diagnose_input(obs, root, "unused", root, {},
                                                         report, virtual=True), 2)
        self.assertEqual(json.loads(report.getvalue()), {"status": "NOT_RUN", "first": desktop.NO_CHILD})
        self.assertIs(owner.call_args.kwargs["exact_focus"], True)
        start.assert_not_called()
        save.assert_not_called()
        window.command.assert_not_called()

    def test_only_fixed_xserver_state_can_accompany_a_native_diagnostic(self):
        report = Mock()
        for allow_pair, value, expected in (
            (False, xbutton.OFF_DOWN_OFF, {"xbutton": xbutton.OFF_DOWN_OFF}),
            (False, xbutton.UNAVAILABLE, {"xbutton": xbutton.UNAVAILABLE}),
            (True, xbutton.OFF_DOWN_OFF, {}),
            (False, xbutton.OFF_DOWN_OFF + " raw", {}),
            (False, ["private"], {}),
        ):
            report.open.return_value = io.BytesIO(json.dumps({
                "status": "NOT_RUN", "first": trace.OWNED_DOWN_ONLY, "xbutton": value,
            }).encode())
            details = {}
            self.assertEqual(hosted_opening.published_status(2, report, allow_pair=allow_pair,
                                                           input_details=details),
                             ("NOT_RUN", trace.OWNED_DOWN_ONLY))
            self.assertEqual(details, expected)

    def test_xserver_telemetry_error_cannot_skip_actual_release(self):
        window = Mock(xid=0x20001c)
        tracker = Mock()
        tracker.hold.side_effect = KeyboardInterrupt
        witness = Mock()
        with patch.object(cal.sr_accept, "classify", return_value=("hover", None)):
            with self.assertRaises(KeyboardInterrupt):
                cal.start_verified(window, Mock(), witness=witness,
                                   xbutton=tracker, root_xid=ROOT_XID)
        window.command.assert_called_with("mouseup", "1")
        witness.releasing.assert_called_once()
        tracker.after.assert_not_called()

    def test_published_input_result_cannot_upgrade_to_pass_or_leak(self):
        path = Mock()
        for code in sorted(trace.TERMINALS):
            for rc, value, expected in ((2, code, code), (0, code, "unverified"),
                                        (2, code + " private", "unverified")):
                path.open.return_value = io.BytesIO(json.dumps(
                    {"status":"NOT_RUN", "first":value}).encode())
                self.assertEqual(hosted_opening.published_status(rc, path), ("NOT_RUN", expected))


class DiagnosticCreditTests(unittest.TestCase):
    def test_parent_refuses_valid_comparison_report_in_diagnostic_mode(self):
        from pathlib import Path
        import json
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.json"
            path.write_text(json.dumps({
                "scope": "sampled_opening_visual_checkpoints", "status": "OBSERVED_VISUAL_PASS",
                "checkpoints": hosted_opening.EXPECTED_CHECKPOINTS,
                "vm_wait": "NOT_RUN", "audio": "NOT_RUN",
            }))
            self.assertEqual(hosted_opening.published_status(0, path),
                             ("PASS", "first_visual_pause"))
            self.assertEqual(hosted_opening.published_status(0, path, allow_pair=False),
                             ("NOT_RUN", "unverified"))


if __name__ == "__main__":
    unittest.main()
