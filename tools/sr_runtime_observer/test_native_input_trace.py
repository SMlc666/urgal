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


MAP = b"0024:trace:x11drv:map_window win 00010072/20001c\n"
DOWN = b"0024:trace:cursor:X11DRV_ButtonPress hwnd 00010072/20001c button 0 pos 80,48\n"
UP = b"0024:trace:cursor:X11DRV_ButtonRelease hwnd 00010072/20001c button 0 pos 80,48\n"
WD = (b'0024:trace:message:spy_enter_message  (00010072) L"example"  '
      b'[0201] WM_LBUTTONDOWN dispatched  wp=00000001 lp=00300050\n')
WU = (b'0024:trace:message:spy_enter_message  (00010072) L"example"  '
      b'[0202] WM_LBUTTONUP dispatched  wp=00000000 lp=00300050\n')


class InputTrace(unittest.TestCase):
    def start(self):
        probe = trace.InputWitness()
        probe.feed(MAP)
        probe.arm(0x20001c, (80, 48))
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
        self.assertEqual(probe.result(), trace.MISSING)

    def test_child_xid_counts_only_when_wine_bound_it_to_the_owned_whole(self):
        for child in (b"20001d", b"20001e"):
            probe = self.start()
            probe.feed(b"0024:trace:x11drv:create_client_window 00010072 xwin 20001c/20001d\n"
                       + DOWN.replace(b"20001c", child) + WD)
            probe.releasing()
            probe.feed(UP.replace(b"20001c", child) + WU)
            self.assertEqual(probe.result(), trace.DISPATCHED if child == b"20001d" else trace.MISSING)

    def test_exact_map_must_be_unique_before_and_during_gesture(self):
        for reverse in (False, True):
            probe = trace.InputWitness()
            probe.feed(MAP)
            if reverse:
                probe.arm(0x20001c, (80, 48))
            probe.feed(MAP.replace(b"00010072", b"00010073") + MAP)
            if not reverse:
                probe.arm(0x20001c, (80, 48))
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
        probe.arm(0x20001c, (80, 48))
        probe.releasing()
        self.assertEqual(probe.result(), trace.MISSING)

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
            trace.LiveInputWitness, "result", return_value=trace.DISPATCHED
        ), patch.object(cal, "owned_wait", return_value=contextlib.nullcontext(Mock())), patch.object(
            cal, "observe_title"
        ), patch.object(cal, "start_verified") as start, patch.object(cal, "save_refs") as refs, patch.object(
            hosted_opening, "private_child"
        ) as child, patch.object(hosted_opening.time, "monotonic", side_effect=[0, 2]):
            rc = hosted_opening.diagnose_input(obs, root, "unused", root, {}, report)
        self.assertEqual(rc, 2)
        self.assertEqual(json.loads(report.getvalue()), {"status": "NOT_RUN", "first": trace.DISPATCHED})
        self.assertEqual(owned.call_args.args[2:4], ("input-diagnostic", "original"))
        self.assertIs(start.call_args.kwargs["witness"], owned.call_args.kwargs["witness"])
        refs.assert_not_called()
        child.assert_not_called()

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
