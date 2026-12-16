from contextlib import contextmanager, nullcontext, redirect_stdout
import io
import json
import os
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import hosted_opening as hosted
import hosted_present_trace as present
import native_opening_calibration as cal
import opening_first_route as route
import opening_x11_diagnostic as xdiag


BLACK = xdiag.BLACK
VISIBLE = b"\x80" + BLACK[1:]


def receipt():
    return {"status": "NOT_RUN", "phase": "receipt", "attempts": 4, "healthy": 2, "black": 2,
            "cohort": 4, "trace": {"status": "trace_observed", "renderer": "gdi_copy_observed",
                  "cooperative_fullscreen_requested": True, "cooperative_exclusive_requested": True,
                  "cooperative_normal_requested": False, "event_counts": {"gdi_copy": 3},
                  "transitions": {"black_onset": 1, "colored_recovery": 1},
                  "black_onset_associations": {"gdi_copy": 1}, "colored_recovery_associations": {}}}


class TraceIntegration(unittest.TestCase):
    def test_surface_bracket_requires_uncovered_equal_app_and_root(self):
        connection = Mock()
        tick = Mock(side_effect=[100, 101])
        with patch.object(xdiag, "checked_hierarchy", return_value=False):
            connection.grab.side_effect = [VISIBLE, VISIBLE, VISIBLE]
            self.assertEqual(xdiag._trace_bracket(connection, 1, 2, 3, tick), (100, 101, VISIBLE))
            self.assertEqual([call.args[0] for call in connection.grab.call_args_list], [1, 3, 1])
            for images in ((VISIBLE, BLACK, VISIBLE), (BLACK, BLACK, VISIBLE)):
                connection.grab.side_effect = images
                self.assertIsNone(xdiag._trace_bracket(connection, 1, 2, 3, Mock(return_value=110)))
        with patch.object(xdiag, "checked_hierarchy", return_value=True):
            connection.reset_mock()
            self.assertIsNone(xdiag._trace_bracket(connection, 1, 2, 3, tick))
            connection.grab.assert_not_called()

    def test_burst_cannot_bridge_cover_nonpause_or_lost_native_bracket(self):
        vm = Mock(side_effect=[cal.WaitSample.EXACT_WAIT] * 13 + [cal.WaitSample.LATER_PC])
        rows = ((100, 101, VISIBLE), None, (110, 111, BLACK), (120, 121, VISIBLE),
                (130, 131, VISIBLE), (140, 141, BLACK), (150, 151, BLACK))
        read = Mock(side_effect=rows)
        with patch.object(cal, "calibrated_pause", side_effect=(True, True, False)):
            attempts, black, healthy, cohort = present.burst(
                cal, read, vm, Mock(), Mock(), now=lambda: 0., sleep=lambda _: None)
        self.assertEqual((attempts, black, healthy), (7, 2, 2))
        self.assertEqual([(s.first, s.is_black) for s in cohort], [(110, True), (120, False)])
        self.assertTrue(all(c.args == (vm.wine9_tick_ms,) for c in read.call_args_list))

    def test_publish_rejects_raw_fields_cursors_metadata_and_inconsistent_totals(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.json"
            def publish(row, rc=2):
                path.write_text(json.dumps(row), encoding="ascii")
                return present.published(rc, path, hosted.read_report)

            stage, data = publish(receipt())
            self.assertEqual(stage, "present_trace_receipt")
            self.assertEqual(json.loads(data), receipt())
            positive = receipt()
            self.assertIsNone(publish(positive, rc=0))
            for key, value in (("status", "PASS"), ("attempts", True), ("cohort", 5),
                               ("black", -1), ("phase", "private raw")):
                self.assertIsNone(publish(dict(positive, **{key: value})))
            for key, value in (
                ("raw", "private trace"), ("renderer", "forged"),
                ("cooperative_normal_requested", 0), ("event_counts", {"gdi_copy": True}),
                ("black_onset_associations", {"gdi_copy": 2}),
                ("colored_recovery_associations", {"front_write": 1}),
                ("transitions", {"black_onset": 4}),
            ):
                row = receipt()
                row["trace"][key] = value
                self.assertIsNone(publish(row))
            incomplete = dict(positive, phase="sampled", trace={"status": "trace_tail_unobserved"})
            self.assertIsNotNone(publish(incomplete))
            self.assertIsNotNone(publish(dict(incomplete, trace={"status": "trace_byte_limit"})))
            self.assertIsNone(publish(dict(incomplete, trace={"status": "trace_raw_private"})))
            early = dict(positive, phase="title_ready", healthy=0, black=0, cohort=0, attempts=0,
                         trace={"status": "no_samples"})
            self.assertIsNotNone(publish(early))
            self.assertIsNone(publish(dict(early, trace={"status": "trace_incomplete"})))
            path.write_text('{"status":"PASS","status":"NOT_RUN"}', encoding="ascii")
            self.assertIsNone(present.published(2, path, hosted.read_report))

    def test_copyarea_receipt_has_no_raw_fields_ids_or_unbounded_counts(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.json"
            for fragment, valid in (
                ({"status": "unavailable"}, True),
                ({"status": "exact_target_not_observed"}, True),
                ({"status": "exact_target_requests_observed",
                  "counts": {"owned_full_copy_request": 12, "owned_partial_copy_request": 4}}, True),
                ({"status": "exact_target_requests_observed", "counts": {}}, False),
                ({"status": "exact_target_requests_observed",
                  "counts": {"owned_full_copy_request": 1000, "owned_partial_copy_request": 25}}, False),
                ({"status": "exact_target_requests_observed", "counts": {"xid": 1}}, False),
                ({"status": "exact_target_not_observed", "source": 1}, False),
                ({"status": "source_black"}, False),
            ):
                with self.subTest(fragment=fragment):
                    row = receipt()
                    row["trace"]["x11_copyarea"] = fragment
                    path.write_text(json.dumps(row), encoding="ascii")
                    outcome = present.published(2, path, hosted.read_report)
                    self.assertEqual(outcome is not None, valid)
                    if valid:
                        self.assertEqual(json.loads(outcome[1]), row)

    def test_mit_shm_receipt_publishes_only_fixed_destination_request_counts(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.json"
            observed = {"status": "exact_target_requests_observed", "counts": {
                "owned_full_upload_request": 1, "owned_partial_upload_request": 3}}
            empty = {"status": "exact_target_not_observed"}
            same_stream = {"status": "exact_target_requests_observed", "counts": {
                "owned_partial_copy_request": 36}}
            for copy, upload, allowed in (
                (same_stream, observed, True),
                (empty, {"status": "extension_unavailable"}, True),
                (empty, {"status": "exact_target_not_observed"}, True),
                ({"status": "unavailable"}, {"status": "unavailable"}, True),
                ({"status": "unavailable"}, observed, False),
                (empty, {"status": "unavailable"}, False),
                (None, observed, False),
                (empty, {"status": "completed"}, False),
                (empty, {"status": "exact_target_requests_observed", "counts": {"segment": 1}}, False),
                (empty, {"status": "exact_target_not_observed", "xid": 2}, False),
                (same_stream, {"status": "exact_target_requests_observed", "counts": {
                    "owned_full_upload_request": 1000}}, False),
            ):
                with self.subTest(copy=copy, upload=upload):
                    row = receipt()
                    trace = row["trace"]
                    if copy is not None:
                        trace["x11_copyarea"] = copy
                    trace["x11_shm"] = upload
                    path.write_text(json.dumps(row), encoding="ascii")
                    result = present.published(2, path, hosted.read_report)
                    self.assertEqual(result is not None, allowed)
                    if allowed:
                        self.assertEqual(json.loads(result[1]), row)

    def test_mit_shm_alignment_is_bounded_by_visible_gaps_and_full_requests(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.json"
            for alignment, valid in (
                ({"status": "clock_unavailable"}, True),
                ({"status": "calibrated", "unique": {"black_onset": 1},
                  "ambiguous": {"colored_recovery": 1}}, True),
                ({"status": "calibrated", "unique": {"black_onset": 1, "colored_recovery": 1},
                  "ambiguous": {}}, False),
                ({"status": "calibrated", "unique": {"black_onset": 1},
                  "ambiguous": {"black_onset": 1}}, False),
                ({"status": "calibrated", "unique": {}, "ambiguous": {"unknown": 1}}, False),
                ({"status": "clock_unavailable", "server_time": 52}, False),
            ):
                row = receipt()
                row["trace"].update({
                    "x11_copyarea": {"status": "exact_target_not_observed"},
                    "x11_shm": {"status": "exact_target_requests_observed",
                                "counts": {"owned_full_upload_request": 1}},
                    "x11_shm_alignment": alignment,
                })
                path.write_text(json.dumps(row), encoding="ascii")
                result = present.published(2, path, hosted.read_report)
                self.assertEqual(result is not None, valid)
                if valid:
                    self.assertEqual(json.loads(result[1]), row)

    def test_completion_event_request_count_is_bounded_and_never_a_completion(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.json"
            counts = {"owned_full_upload_request": 3, "owned_partial_upload_request": 1}
            valid = {"status": "exact_target_requests_observed", "counts": counts}
            for field, allowed in (
                ({}, True),  # Legacy receipts leave the bit unknown, not false.
                ({"completion_event_requests": 0}, True),
                ({"completion_event_requests": 4}, True),
                ({"completion_event_requests": -1}, False),
                ({"completion_event_requests": 5}, False),
                ({"completion_event_requests": False}, False),
                ({"completion_event_requests": {"count": 1}}, False),
                ({"completion_events_observed": 1}, False),
                ({"completion_event_requests": 0, "segment": 1}, False),
            ):
                row = receipt()
                row["trace"].update({
                    "x11_copyarea": {"status": "exact_target_not_observed"},
                    "x11_shm": dict(valid, **field),
                })
                path.write_text(json.dumps(row), encoding="ascii")
                result = present.published(2, path, hosted.read_report)
                self.assertEqual(result is not None, allowed)
                if allowed:
                    self.assertEqual(json.loads(result[1]), row)
            for family in ("x11_copyarea", "x11_shm"):
                row = receipt()
                row["trace"][family] = {"status": "exact_target_not_observed", "completion_event_requests": 0}
                path.write_text(json.dumps(row), encoding="ascii")
                self.assertIsNone(present.published(2, path, hosted.read_report))

    def test_optional_interval_metadata_accepts_legacy_and_rejects_inconsistency(self):
        from copy import deepcopy

        old = receipt()
        row = deepcopy(old)
        t = row["trace"]
        t["event_counts"]["front_write"] = 4
        t["black_onset_associations"]["front_write"] = 1
        t["colored_recovery_associations"]["front_write"] = 1
        key = "front_write_intervals"
        t[key] = {"events": {"zero": 2, "positive": 2},
                  "black_onset": {"zero": 1}, "colored_recovery": {"unknown": 1}}
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.json"
            def publish(data):
                path.write_text(json.dumps(data), encoding="ascii")
                return present.published(2, path, hosted.read_report)

            self.assertEqual(json.loads(publish(old)[1]), old)
            self.assertNotIn(key, json.loads(publish(old)[1])["trace"])
            legacy_front = deepcopy(row)
            del legacy_front["trace"][key]
            self.assertEqual(json.loads(publish(legacy_front)[1]), legacy_front)
            self.assertNotIn(key, json.loads(publish(legacy_front)[1])["trace"])
            self.assertEqual(json.loads(publish(row)[1]), row)
            for nested, value in (
                ("events", {"zero": True, "positive": 2, "unknown": 1}),
                ("events", {"zero": 5}), ("events", {"zero": 2}),
                ("events", {"zero": 4, "positive": 0}), ("events", {"zero": 3, "1": 1}),
                ("events", {"zero": 4}),  # impossible mixed/unknown gap
                ("black_onset", {"positive": 2}), ("black_onset", {}),
                ("colored_recovery", {"raw": 1}), ("raw_lines", {"zero": 1}),
            ):
                trial = deepcopy(row)
                trial["trace"][key][nested] = value
                self.assertIsNone(publish(trial))
            trial = deepcopy(row)
            trial["trace"][key]["events"] = {"zero": 1, "positive": 3}
            trial["trace"][key]["colored_recovery"] = {"zero": 1}
            self.assertIsNone(publish(trial))  # cannot spend one event in two gaps
            trial = deepcopy(old)
            trial["trace"][key] = t[key]
            self.assertIsNone(publish(trial))
            blocked = dict(old, phase="sampled", trace={"status": "events_unobserved", key: t[key]})
            self.assertIsNone(publish(blocked))

    def test_x11_surface_status_is_fixed_and_matches_owned_events(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.json"
            event = "x11_surface_flush_attempt"

            def publish(state, count=None, *, include=True, associate=False):
                row = receipt()
                trace = row["trace"]
                if include:
                    trace["x11_surface"] = state
                if count is not None:
                    trace["event_counts"][event] = count
                if associate:
                    trace["black_onset_associations"][event] = 1
                path.write_text(json.dumps(row), encoding="ascii")
                return present.published(2, path, hosted.read_report)

            for state in ("no_owned_attempt", "target_unbound", "budget"):
                self.assertIsNotNone(publish(state))
                self.assertIsNone(publish(state, 1))
            self.assertIsNotNone(publish("owned_attempt", 1, associate=True))
            self.assertIsNone(publish("owned_attempt"))
            self.assertIsNone(publish("owned_attempt", True))
            self.assertIsNone(publish(None, 1, include=False))
            self.assertIsNone(publish("budget", associate=True))
            self.assertIsNone(publish({"raw": "not public"}))
            self.assertIsNone(publish("private-pointer"))

    def test_trace_entry_never_requires_port_or_publishes_evidence(self):
        self._assert_entry_isolated("present-trace-virtual", "full")
        self._assert_entry_isolated("present-trace-core-virtual", "core")
        self._assert_entry_isolated("present-trace-warnings-virtual", "warnings")
        self._assert_entry_isolated("present-trace-warnings-no-shm-virtual", "warnings-no-shm")

    def test_warning_trace_requires_cache_and_authored_profile(self):
        for mode in (hosted.WARNING_TRACE_MODE, hosted.WARNING_TRACE_NO_SHM_MODE):
            for env, stage in (({}, "source_cache_only_invalid"),
                               ({hosted.CACHE_ONLY_NAME: "1", hosted.NOSYNC_NAME: "1"},
                                "source_diagnostic_nosync_invalid")):
                with patch.dict(os.environ, env, clear=True), \
                     patch.object(sys, "argv", ["observer", mode]), \
                     patch.object(hosted, "fetch") as fetch, \
                     patch.object(hosted.subprocess, "run") as run, redirect_stdout(io.StringIO()) as out:
                    self.assertEqual(hosted.main(), 2)
                    self.assertIn("CURSOR="+stage, out.getvalue())
                    fetch.assert_not_called()
                    run.assert_not_called()


    def _assert_entry_isolated(self, mode, preset):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            binary = base/"urgal-gdown"/"bin"/"python"
            binary.parent.mkdir(parents=True)
            binary.touch(mode=0o700)
            env = {"RUNNER_TEMP": tmp, "SR_OPENING_DRIVE_FILE_ID": "mock-locator-not-downloaded",
                   "SR_OPENING_EVIDENCE_PASSPHRASE": "never-forwarded-env"}
            if preset.startswith("warnings"):
                env[hosted.CACHE_ONLY_NAME] = "1"
            output = io.StringIO()
            seen = []
            def run(argv, *, env, **kw):
                self.assertEqual(env["SR_OPENING_NATIVE_PRESENT_TRACE"], preset)
                self.assertNotIn("SR_OPENING_NATIVE_INPUT_DIAGNOSTIC", env)
                self.assertNotIn("SR_OPENING_NATIVE_SURFACE_DIAGNOSTIC", env)
                self.assertNotIn("SR_OPENING_EVIDENCE_PASSPHRASE", env)
                self.assertNotIn("SR_OPENING_DRIVE_FILE_ID", env)
                self.assertIs(kw["stdout"], hosted.subprocess.DEVNULL)
                self.assertIs(kw["stderr"], hosted.subprocess.DEVNULL)
                worker = Path(argv[-2])
                self.assertEqual(argv[-1], "")
                self.assertFalse((worker/".seal-enabled").exists())
                row = receipt()
                if preset == "warnings-no-shm":
                    row["xvfb_mit_shm"] = "verified_absent"
                    row["trace"]["x11_copyarea"] = {"status": "exact_target_not_observed"}
                    row["trace"]["x11_shm"] = {"status": "extension_unavailable"}
                (worker/"report.json").write_text(json.dumps(row), encoding="ascii")
                seen.append(worker)
                return SimpleNamespace(returncode=2)

            old = os.umask(0o077)
            try:
                with patch.dict(os.environ, env, clear=True), patch.object(sys, "argv", ["script", mode]), \
                     patch.object(hosted, "pins", return_value={"reference_mode": "native-calibration", "original_zip_sha256": "1"*64}), \
                     patch.object(hosted, "fetch") as fetch, patch.object(hosted, "unpack"), \
                     patch("opening_zip_cache.OriginalCache.restore", return_value=preset.startswith("warnings")), \
                     patch("opening_zip_cache.OriginalCache.seal") as seal, \
                     patch.object(hosted.subprocess, "run", side_effect=run), \
                     patch("opening_evidence.publish") as publish, redirect_stdout(output):
                    self.assertEqual(hosted.main(), 2)
                    publish.assert_not_called()
                    if preset.startswith("warnings"):
                        fetch.assert_not_called()
                        seal.assert_not_called()
            finally:
                os.umask(old)
            self.assertEqual(len(seen), 1)
            self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=present_trace_receipt", output.getvalue())
            self.assertNotIn(tmp, output.getvalue())
            self.assertNotIn("never-forwarded", output.getvalue())
            self.assertFalse(seen[0].exists())

    def test_worker_preserves_title_breadcrumb_and_uses_only_trace_role(self):
        run = Path("/fixture")
        obs = SimpleNamespace(STOP=SimpleNamespace(checkpoint=Mock()))
        calls = []

        @contextmanager
        def role(*args, **kwargs):
            calls.append((args[2], args[3], kwargs))
            yield SimpleNamespace(pid=1), "32"

        output = io.BytesIO()
        with patch.object(present, "verify_wine9", return_value=True), \
                patch.object(route, "VirtualOpeningWindow"), patch.dict(os.environ, {"DISPLAY": ":99"}), \
                patch.object(cal, "owned_wait", return_value=nullcontext(Mock())), \
                patch.object(cal, "observe_title", return_value=Mock()), \
                patch.object(cal, "start_verified", side_effect=ValueError("raw private error")):
            self.assertEqual(present.diagnose(role, obs, run, "", run/"game", {}, output), 2)
        self.assertEqual(json.loads(output.getvalue())["phase"], "title_ready")
        self.assertNotIn(b"raw private error", output.getvalue())
        self.assertEqual(len(calls), 1)
        self.assertEqual(calls[0][:2], ("present-diagnostic", "original"))
        self.assertTrue(calls[0][2]["virtual"])
        self.assertIsInstance(calls[0][2]["present_trace"], present.LiveTrace)

    def test_native_warning_entry_runs_one_shared_tap_only_when_qualified(self):
        run, obs = Path("/fixture"), SimpleNamespace(STOP=SimpleNamespace(checkpoint=Mock()))

        @contextmanager
        def role(*_args, **_kwargs):
            yield SimpleNamespace(pid=1), "32"

        for warnings, pinned in ((True, True), (True, False), (False, True)):
            with self.subTest(warnings=warnings, pinned=pinned):
                window = Mock(xid=32)
                vm = Mock(return_value=cal.WaitSample.EXACT_WAIT)
                tap = Mock()
                tap.result.return_value = {"status": "exact_target_not_observed"}
                tap.alignment.return_value = {"status": "calibrated", "unique": {}, "ambiguous": {}}
                tap.shm_result.return_value = {"status": "exact_target_requests_observed",
                                               "counts": {"owned_partial_upload_request": 1}}
                with (patch.object(present, "verify_wine9", return_value=True),
                      patch.object(route, "VirtualOpeningWindow", return_value=window),
                      patch.dict(os.environ, {"DISPLAY": ":99"}),
                      patch.object(cal, "owned_wait", return_value=nullcontext(vm)),
                      patch.object(cal, "observe_title"), patch.object(cal, "start_verified"),
                      patch.object(xdiag, "trace_sampler", return_value=nullcontext(Mock())),
                      patch.object(present, "burst", return_value=(4, 2, 2, [Mock()] * 4)),
                      patch.object(present.LiveTrace, "summarize", return_value=receipt()["trace"]),
                      patch("xrecord_copyarea.verify_package", return_value=pinned) as qualify,
                      patch("xrecord_copyarea.watch", return_value=nullcontext(tap)) as watch):
                    output = io.BytesIO()
                    self.assertEqual(present.diagnose(role, obs, run, "", run/"game", {}, output,
                                                      warnings=warnings), 2)
                row = json.loads(output.getvalue())
                self.assertEqual(row["status"], "NOT_RUN")
                self.assertEqual(row["phase"], "receipt")
                self.assertEqual(qualify.call_count, int(warnings))
                self.assertEqual(watch.call_count, int(pinned and warnings))
                if pinned and warnings:
                    self.assertEqual(row["trace"]["x11_copyarea"], tap.result.return_value)
                    self.assertEqual(row["trace"]["x11_shm"], tap.shm_result.return_value)
                    self.assertEqual(row["trace"]["x11_shm_alignment"], tap.alignment.return_value)
                elif warnings:
                    self.assertEqual(row["trace"]["x11_copyarea"], {"status": "unavailable"})
                    self.assertEqual(row["trace"]["x11_shm"], {"status": "unavailable"})
                else:
                    self.assertNotIn("x11_copyarea", row["trace"])
                    self.assertNotIn("x11_shm", row["trace"])

    def test_no_shm_report_requires_complete_absence_not_unobserved_or_unavailable(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.json"
            for (state, xstate), valid in (
                (("verified_absent", "extension_unavailable"), True),
                (("verified_absent", "exact_target_not_observed"), False),
                (("verified_absent", "unavailable"), False),
                (("unverified", "extension_unavailable"), False),
            ):
                row = receipt()
                row["xvfb_mit_shm"] = state
                row["trace"]["x11_copyarea"] = {
                    "status": "unavailable" if xstate == "unavailable" else "exact_target_not_observed"}
                row["trace"]["x11_shm"] = {"status": xstate}
                path.write_text(json.dumps(row), encoding="ascii")
                self.assertEqual(present.published(2, path, hosted.read_report, no_mit_shm=True) is not None, valid)
                self.assertIsNone(present.published(2, path, hosted.read_report))
            row = {"status": "NOT_RUN", "phase": "shm_control_unverified", "attempts": 0,
                   "black": 0, "healthy": 0, "cohort": 0, "trace": {"status": "no_samples"},
                   "xvfb_mit_shm": "unverified"}
            path.write_text(json.dumps(row), encoding="ascii")
            self.assertIsNotNone(present.published(2, path, hosted.read_report, no_mit_shm=True))
            self.assertIsNone(present.published(2, path, hosted.read_report))
            row["xvfb_mit_shm"] = "verified_absent"
            path.write_text(json.dumps(row), encoding="ascii")
            self.assertIsNone(present.published(2, path, hosted.read_report, no_mit_shm=True))

    def test_no_shm_worker_only_publishes_qualified_absence(self):
        run, obs = Path("/fixture"), SimpleNamespace(STOP=SimpleNamespace(checkpoint=Mock()))
        calls = []

        @contextmanager
        def role(*args, **kwargs):
            calls.append((args[2], args[3], kwargs))
            yield SimpleNamespace(pid=1), "32"

        for xstate, verified in (("extension_unavailable", True), ("exact_target_not_observed", False)):
            with self.subTest(xstate=xstate):
                window = Mock(xid=32)
                vm = Mock(return_value=cal.WaitSample.EXACT_WAIT)
                tap = Mock()
                tap.result.return_value = {"status": "exact_target_not_observed"}
                tap.shm_result.return_value = {"status": xstate}
                with (patch.object(present, "verify_wine9", return_value=True),
                      patch.object(route, "VirtualOpeningWindow", return_value=window),
                      patch.dict(os.environ, {"DISPLAY": ":99"}),
                      patch.object(cal, "owned_wait", return_value=nullcontext(vm)),
                      patch.object(cal, "observe_title"), patch.object(cal, "start_verified"),
                      patch.object(xdiag, "trace_sampler", return_value=nullcontext(Mock())),
                      patch.object(present, "burst", return_value=(4, 2, 2, [Mock()] * 4)),
                      patch.object(present.LiveTrace, "summarize", return_value=receipt()["trace"]),
                      patch("xrecord_copyarea.verify_package", return_value=True),
                      patch("xrecord_copyarea.watch", return_value=nullcontext(tap))):
                    output = io.BytesIO()
                    self.assertEqual(present.diagnose(role, obs, run, "", run/"game", {}, output,
                                                      warnings=True, no_mit_shm=True), 2)
                row = json.loads(output.getvalue())
                self.assertEqual(row["xvfb_mit_shm"], "verified_absent" if verified else "unverified")
                self.assertEqual(row["phase"], "receipt" if verified else "shm_control_unverified")
                self.assertEqual(row["cohort"], 4 if verified else 0)
                self.assertEqual(calls[-1][:2], ("present-diagnostic", "original"))
                self.assertIs(calls[-1][2]["no_mit_shm"], True)
