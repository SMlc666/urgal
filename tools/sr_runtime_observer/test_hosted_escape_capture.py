import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

import hosted_escape_capture as escape
import hosted_opening as opening


SCORED = {"status":"OBSERVED", "first_row_ms":[49,68], "settled_rows_ms":[340,370],
          "settled_samples":15, "distinct_motion":8, "background_ratio_permille":710,
          "cadence":{"status":"NO_LONG_REPEAT_OBSERVED", "blind_intervals":0,
                     "max_sample_span_ms":25, "longest_repeat_ms":44}}


class HostedEscape(unittest.TestCase):
    def test_report_keeps_two_typed_roles_and_rejects_fake_metrics(self):
        good = {"original":SCORED, "port":{"status":"NOT_RUN", "stage":"keymap_unverified"}}
        self.assertEqual(escape.published(good), good)
        for bounds in ([55,True], [100,87], [30,400], [30,2300]):
            self.assertIsNone(escape.published({**good, "original":{**SCORED, "first_row_ms":bounds}}))
        self.assertIsNone(escape.published({**good, "original":{**SCORED, "pixels":"secret"}}))
        self.assertIsNone(escape.published({"original":SCORED}))
        self.assertIsNone(escape.published({**good, "port":{"status":"NOT_RUN", "stage":"!private"}}))

    def test_report_validates_cadence_envelope_and_rejects_raw_or_conflicting_fields(self):
        for changes in ({"blind_intervals":False}, {"blind_intervals":2},
                        {"max_sample_span_ms":26}, {"longest_repeat_ms":75},
                        {"max_sample_span_ms":0}, {"longest_repeat_ms":999},
                        {"status":"DROPPED_FRAMES"}, {"pixels":"not for export"}):
            with self.subTest(changes=changes):
                malformed = {**SCORED, "cadence":{**SCORED["cadence"], **changes}}
                self.assertFalse(escape.valid_result(malformed))
        for status, span, blind, repeat in (
            ("COVERAGE_SPARSE", 26, 1, 10), ("LONG_REPEAT_OBSERVED", 25, 0, 75),
            ("LONG_REPEAT_OBSERVED", 38, 2, 100)):
            observed = {**SCORED, "cadence":{"status":status, "max_sample_span_ms":span,
                                           "blind_intervals":blind, "longest_repeat_ms":repeat}}
            self.assertTrue(escape.valid_result(observed))

    def test_never_injects_when_manifest_is_missing(self):
        with patch.object(escape, "opening_refs"), \
                patch.object(escape.opening_pair, "inspect", side_effect=ValueError("original/private.png")), \
                patch.object(escape, "observe") as observe:
            status = escape.receipt(Mock(), Path("/root"), Path("/game"), "original", Mock(), "33")
        observe.assert_not_called()
        self.assertEqual(status, {"status":"NOT_RUN", "stage":"opening_prefix"})

    def test_native_vm_prerequisite_releases_no_escape(self):
        def mock_observe(_window, approve, _stop):
            approve()
            raise AssertionError("Escape must not be sent")
        with patch.dict("os.environ", {"DISPLAY":":99"}), \
                patch.object(escape, "opening_refs"), patch.object(escape.opening_pair, "inspect"), \
                patch.object(escape, "VirtualOpeningWindow"), \
                patch.object(escape.cal, "owned_wait", return_value=contextlib.nullcontext(None)), \
                patch.object(escape, "observe", side_effect=mock_observe):
            status = escape.receipt(Mock(), Path("/root"), Path("/game"), "original", Mock(), "33")
        self.assertEqual(status, {"status":"NOT_RUN", "stage":"exact_vm_wait"})

    def test_baseline_verdict_does_not_depend_on_escape_and_opt_in_is_required(self):
        temp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        report = temp/"report"
        esc = {"original":SCORED, "port":{"status":"NOT_RUN", "stage":"motion_unobserved"}}
        doc = {"status":"OBSERVED_VISUAL_PASS", "scope":"sampled_opening_visual_checkpoints",
               "checkpoints":opening.EXPECTED_CHECKPOINTS, "vm_wait":"NOT_RUN", "audio":"NOT_RUN",
               "escape_panel":esc}
        report.write_text(json.dumps(doc))
        for matched, requested, expected in ((True, True, esc), (True, False, None), (False, True, None)):
            with self.subTest(matched=matched, requested=requested):
                details = {}
                self.assertEqual(opening.published_status(0, report, matched_nosync=matched,
                                                           opening_details=details, escape_probe=requested),
                                 ("PASS", "first_visual_pause"))
                self.assertEqual(details.get("escape_panel"), expected)

    def test_owner_runner_mode_needs_cache_only_and_nosync_before_source(self):
        for cache, nosync in (("0","0"), ("1","0"), ("0","1")):
            with patch.object(opening.sys, "argv", ["hosted_opening.py", opening.ESCAPE_PAIR_MODE]), \
                    patch.dict(opening.os.environ, {opening.CACHE_ONLY_NAME:cache, opening.NOSYNC_NAME:nosync}, clear=True), \
                    patch.object(opening, "pins") as pins, patch("sys.stdout", io.StringIO()) as output:
                self.assertEqual(opening.main(), 2)
                pins.assert_not_called()
                self.assertIn("CURSOR=source_diagnostic_nosync_invalid", output.getvalue())
