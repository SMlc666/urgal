import io
import json
import os
import re
from pathlib import Path
import subprocess
import sys
import tempfile
from textwrap import dedent
import unittest
from unittest.mock import patch
import zipfile

from hy_paired_evidence import BoundedStream, PairEvidence, package
from native.hy_sr_freeplay_navigation import SELECTOR_HOVER_PROBE_BUCKETS
from native_hy_cache import CANARY_KEY, GPG, KEY_ENV, _command
from run_hy_paired_natural import WORKER_ENV, _run_pair
from test_run_hy_paired_natural import CHILD, WORKFLOW


class PairEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        env = patch.dict(os.environ, {"RUNNER_TEMP": str(self.root)})
        env.start()
        self.addCleanup(env.stop)

    def run_generated(self, missing=False):
        gate = self.root / "gate"
        gate.mkdir()
        evidence = PairEvidence(self.root / "private")
        child = CHILD.replace("wait('go')", """wait('go')
print('generated stdout only', flush=True)
print('generated stderr only', file=sys.stderr, flush=True)""")
        specs = {
            side: ([sys.executable, "-B", "-c", child, str(gate), side,
                    "missing" if missing and side == "godot" else "normal"],
                   self.root, os.environ.copy())
            for side in ("original", "godot")
        }
        result, code = _run_pair(specs, gate, timeout=6, evidence=evidence,
                                 progress=lambda phase: evidence.phase("coordinator", phase))
        evidence.finish(result, code)
        return evidence.root, result, code

    def open_zip(self, cipher, key):
        with tempfile.TemporaryDirectory(dir=self.root) as home:
            done = subprocess.run(_command() + [
                "--status-fd", "2", "--max-output", str(1024 * 1024),
                "--output", "-", "--decrypt", cipher.as_posix(),
            ], input=(key + "\n").encode("ascii"), capture_output=True,
                cwd=home, timeout=20, check=False)
        lines = done.stderr.splitlines()
        if done.returncode or b"[GNUPG:] DECRYPTION_INFO 2 9 0" not in lines or b"[GNUPG:] GOODMDC" not in lines:
            return None
        return zipfile.ZipFile(io.BytesIO(done.stdout))

    def test_bounded_logs_route_trace_fragments_out_and_report_truncation(self):
        log = BoundedStream(limit=8)
        log.feed(b"012345\n")
        log.feed(b"HY_COMPOSITE_TRACE={secret")
        log.feed(b" trace fragment}\n")
        log.feed(b"not retained\n")
        log.finish(False)
        data, status = log.snapshot()
        self.assertEqual(data, b"0123ned\n")
        self.assertFalse(status["eof"])
        self.assertTrue(status["truncated"])
        self.assertEqual(status["trace_lines_routed"], 1)
        self.assertEqual(status["trace_bytes_routed"], len(b"HY_COMPOSITE_TRACE={secret trace fragment}\n"))

    def test_preparation_failure_preserves_final_error_and_independent_exit(self):
        from run_hy_paired_natural import _run_preparation

        evidence = PairEvidence(self.root / "prep")
        command = [sys.executable, "-c",
                   "import sys; sys.stdout.buffer.write(b'overlay loaded\\r\\n'); "
                   "sys.stderr.write('begin' + 'x'*300_000 + 'last import error'); sys.exit(17)"]
        self.assertFalse(_run_preparation("port_editor_import", command, 5, self.root,
                                          os.environ.copy(), evidence))
        evidence.finish({"status": "not_run", "reason": "port_import_failed"}, 2)
        path = evidence.root / "logs"
        self.assertEqual((path / "port_editor_import.stdout").read_bytes(), b"overlay loaded\r\n")
        retained = (path / "port_editor_import.stderr").read_bytes()
        self.assertTrue(retained.startswith(b"begin"))
        self.assertTrue(retained.endswith(b"last import error"))
        status = json.loads((path / "manifest.json").read_text())["streams"]["port_editor_import.stderr"]
        self.assertTrue(status["truncated"])
        self.assertGreater(status["middle_bytes_omitted"], 0)
        outcome = json.loads((path / "outcome.json").read_text())
        self.assertEqual(outcome["exit_code"], 2)
        self.assertEqual(outcome["process_exits"]["port_editor_import"],
                         {"state": "exited", "exit_code": 17})

    def test_real_worker_pipes_are_private_and_missing_side_is_not_padded(self):
        source, result, code = self.run_generated(missing=True)
        self.assertEqual((result["reason"], code), ("godot_trace_unverified", 2))
        self.assertEqual({p.name for p in (source / "traces").iterdir()}, {"original.json"})
        manifest = json.loads((source / "logs/manifest.json").read_text())
        for side in ("original", "godot"):
            self.assertEqual((source / f"logs/{side}.stdout").read_bytes().count(b"generated stdout only"), 1)
            self.assertEqual((source / f"logs/{side}.stderr").read_bytes().strip(), b"generated stderr only")
            self.assertNotIn(b"HY_COMPOSITE_TRACE=", (source / f"logs/{side}.stdout").read_bytes())
            self.assertTrue(manifest["streams"][f"{side}.stderr"]["eof"])
        outcome = json.loads((source / "logs/outcome.json").read_text())
        self.assertEqual(outcome["process_exits"], {
            "original": {"before_cleanup": 0, "after_cleanup": 0},
            "godot": {"before_cleanup": 0, "after_cleanup": 0}})
        phases = json.loads((source / "logs/phases.json").read_text())["milestones"]
        self.assertIn({"scope": "coordinator", "phase": "paired_play_released"},
                      [{k: v for k, v in row.items() if k != "elapsed_us"} for row in phases])

    @unittest.skipUnless(GPG.is_file(), "requires the existing portable GnuPG provider")
    def test_categories_decrypt_independently_without_crossing_data_or_password(self):
        source, result, code = self.run_generated()
        self.assertEqual((result["status"], code), ("natural_judgment_agrees_visual_unverified", 3))
        destination = self.root / "published"
        self.assertEqual(package(source, destination, CANARY_KEY),
                         {"logs": "ready", "traces": "ready", "screenshots": "absent"})
        self.assertEqual({p.name for p in destination.iterdir()}, {"logs.zip.gpg", "traces.zip.gpg"})
        logs, traces = (destination / (name + ".zip.gpg") for name in ("logs", "traces"))
        for cipher in (logs, traces):
            self.assertNotIn(CANARY_KEY.encode(), cipher.read_bytes())
            self.assertNotIn(b"generated stdout only", cipher.read_bytes())
            self.assertIsNone(self.open_zip(cipher, "wrong-test-value"))
        with self.open_zip(logs, CANARY_KEY) as decoded:
            self.assertEqual(set(decoded.namelist()), {
                "manifest.json", "phases.json", "outcome.json", "original.stdout",
                "original.stderr", "godot.stdout", "godot.stderr",
            })
            self.assertIn(b"generated stderr only", decoded.read("original.stderr"))
            self.assertNotIn(b"HY_COMPOSITE_TRACE=", decoded.read("original.stdout"))
        with self.open_zip(traces, CANARY_KEY) as decoded:
            self.assertEqual(set(decoded.namelist()), {"original.json", "godot.json"})
            self.assertEqual(json.loads(decoded.read("original.json"))["source"], "original")
            self.assertNotIn(b"generated stdout only", decoded.read("original.json"))

    @unittest.skipUnless(GPG.is_file(), "requires the existing portable GnuPG provider")
    def test_failed_category_does_not_publish_plaintext_or_mask_the_other(self):
        source, _, _ = self.run_generated()
        (source / "traces/unapproved.bin").write_bytes(b"prohibited extra fake payload")
        published = self.root / "published"
        self.assertEqual(package(source, published, CANARY_KEY),
                         {"logs": "ready", "traces": "failed", "screenshots": "absent"})
        self.assertEqual({p.name for p in published.iterdir()}, {"logs.zip.gpg"})
        wrong = self.root / "bad-secret"
        self.assertEqual(package(source, wrong, "")["logs"], "failed")
        self.assertEqual(list(wrong.iterdir()), [])
        absent = self.root / "absent"
        self.assertEqual(package(absent, wrong, CANARY_KEY),
                         {"logs": "absent", "traces": "absent", "screenshots": "absent"})

    @unittest.skipUnless(GPG.is_file(), "requires the existing portable GnuPG provider")
    def test_fake_passphrase_in_log_refuses_only_that_category(self):
        source, _, _ = self.run_generated()
        with (source / "logs/original.stderr").open("ab") as out:
            out.write(CANARY_KEY.encode("ascii"))
        destination = self.root / "published"
        self.assertEqual(package(source, destination, CANARY_KEY),
                         {"logs": "failed", "traces": "ready", "screenshots": "absent"})
        self.assertEqual({p.name for p in destination.iterdir()}, {"traces.zip.gpg"})

    def test_seal_cli_public_output_contains_only_fixed_states(self):
        source, _, _ = self.run_generated()
        out = subprocess.run([sys.executable, "-B", "-m", "hy_paired_evidence",
                              str(source), str(self.root / "published")],
                             cwd=Path(__file__).resolve().parent,
                             env={**os.environ, KEY_ENV: "invalid-secret", "GITHUB_OUTPUT": str(self.root / "out")},
                             capture_output=True, timeout=15, check=False)
        self.assertEqual(out.returncode, 2)
        self.assertEqual(out.stderr, b"")
        self.assertEqual(json.loads(out.stdout.split(b"=", 1)[1]),
                         {"logs": "failed", "traces": "failed", "screenshots": "absent"})
        self.assertEqual((self.root / "out").read_text(), "logs=failed\ntraces=failed\nscreenshots=absent\n")


    def test_completed_recorder_admits_current_evidence_with_only_fixed_output(self):
        report = self.root / "job-out"
        evidence = PairEvidence(self.root / "private-result")
        evidence.finish({"status": "not_run", "reason": "synthetic_only"}, 2)
        with patch.dict(os.environ, {"GITHUB_OUTPUT": str(report)}):
            evidence.announce()
        self.assertEqual(report.read_text().splitlines(), ["paired_evidence_ready=true"])

    def test_protected_job_can_upload_only_authorized_ciphertext_files(self):
        job = WORKFLOW.split("\n  capture:\n", 1)[1]
        self.assertIn("environment: first-opening-approved", job)
        self.assertIn("exit $pairedExit", job)
        self.assertIn("hy-paired-private-", job)
        self.assertIn("Remove-Item -LiteralPath $plain -Recurse -Force", job)
        self.assertIn("steps.owned_capture.outputs.paired_evidence_ready", job)
        self.assertNotIn(KEY_ENV, WORKER_ENV)
        upload_paths = [line.strip() for line in job.splitlines()
                        if line.strip().startswith("path:") and "hy-paired-" in line]
        self.assertEqual([path.rsplit("/", 1)[1] for path in upload_paths], ["logs.zip.gpg", "traces.zip.gpg"])
        for category in ("logs", "traces"):
            self.assertIn(f"steps.paired_evidence.outputs.{category} == 'ready'", job)
        self.assertIn("always() && inputs.profile == 'hy-sr-paired-natural'", job)
        self.assertNotIn("outputs.screenshots == 'ready'", job)



class SealedReaderTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        job = WORKFLOW.split("\n  read_sealed_hy_logs:\n", 1)[1]
        script = job.split("python3 -I -B - <<'PY'\n", 1)[1].split("\n          PY", 1)[0]
        cls.reader = {}
        exec(compile(dedent(script), "native-profile sealed reader", "exec"), cls.reader)

    def test_reader_dispatch_excludes_every_other_job(self):
        profile = "hy-sr-inspect-sealed-logs"
        lanes = WORKFLOW.split("\njobs:\n", 1)[1]
        headers = {}
        for name in ("cache_canary_seed", "contract", "hy_cache_relay",
                     "entis_cache_seed", "capture", "read_sealed_hy_logs"):
            section = lanes.split(f"\n  {name}:\n", 1)[1] if not lanes.startswith(f"  {name}:\n") else lanes
            headers[name] = section.split("    runs-on:", 1)[0]
        read = headers["read_sealed_hy_logs"]
        for condition in ("github.event_name == 'workflow_dispatch'", f"inputs.profile == '{profile}'",
                          "github.repository == 'SMlc666/urgal'", "github.ref == 'refs/heads/main'",
                          "github.actor == github.repository_owner",
                          "github.triggering_actor == github.repository_owner",
                          "environment: first-opening-approved"):
            self.assertIn(condition, read)
        for name in ("capture", "contract"):
            self.assertIn(f"inputs.profile != '{profile}'", headers[name])
        self.assertIn("if: github.event_name == 'pull_request'", headers["cache_canary_seed"])
        for name, allowed in (("hy_cache_relay", ("hy-sr-port-authored-smoke", "hy-sr-rhythm-natural",
                                                  "hy-sr-paired-natural", "hy-sr-title-census", "hy-sr-title-explore")),
                              ("entis_cache_seed", ("entis-yosuga-first-dialogue", "entis-yosuga-config",
                                                    "entis-yosuga-title-static", "entis-yosuga-port-title"))):
            self.assertEqual(set(re.findall(r"inputs[.]profile == '([^']+)'", headers[name])), set(allowed))
            self.assertNotIn(profile, headers[name])

    def test_source_run_and_artifact_provenance(self):
        reject = self.reader["Refusal"]
        run_id = self.reader["run_id"]
        run = run_id("12345678901")
        for raw in ("", "0", "012", "1e2", "1/job", "-1", "1.0", "１", "1\n", "9" * 16):
            with self.subTest(raw=raw), self.assertRaises(reject):
                run_id(raw)
        head = "a" * 40
        name = "hy-paired-logs-attempt-1"
        canonical = self.reader["REPOSITORY_ID"]
        artifact = {"name": name, "id": 23, "size_in_bytes": 45, "digest": "sha256:" + "b" * 64,
                    "expired": False, "workflow_run": {"id": run, "head_branch": "main",
                    "head_sha": head, "repository_id": canonical, "head_repository_id": canonical}}
        verify = self.reader["verified_artifact"]
        self.assertEqual(verify({"total_count": 1, "artifacts": [artifact]}, run, name, head),
                         (23, 45, "b" * 64))
        for item in ({"total_count": 2, "artifacts": [artifact, artifact]},
                     {"total_count": 2, "artifacts": [artifact]},
                     {"total_count": 1, "artifacts": [{**artifact, "name": "hy-paired-traces-attempt-1"}]},
                     {"total_count": 1, "artifacts": [{**artifact, "workflow_run":
                         {**artifact["workflow_run"], "id": run + 1}}]},
                     {"total_count": 1, "artifacts": [{**artifact, "workflow_run":
                         {**artifact["workflow_run"], "head_repository_id": canonical + 1}}]}):
            with self.subTest(item=item), self.assertRaises(reject):
                verify(item, run, name, head)

    def test_probe_vocabulary_matches_native_writer_and_reader(self):
        here = Path(__file__).resolve().parent
        probe = (here / "native/hy_sr_freeplay_probe.js").read_text(encoding="utf-8")
        pump = (here / "native/hy_sr_ui_pump.js").read_text(encoding="utf-8")
        host = (here / "capture_hy_rhythm_natural.py").read_text(encoding="utf-8")

        def literals(text):
            return set(re.findall(r"['\"]([a-z0-9_]+)['\"]", text))

        def assignments(source, name):
            written = re.findall(rf"\b{name}\s*=(?!=)\s*([^;\n]+)", source)
            initial = re.findall(rf"\b{name}\s*:\s*'([a-z0-9_]+)'", source)
            return literals("\n".join(written)) | set(initial)

        # This note is used only for the live selector. Scope-only title and
        # unsupported-surface returns cannot be supplied by that caller.
        guards = set(re.findall(r"return '([a-z0-9_]+)';", probe)) - {"title_scope", "surface"}
        components = literals(re.search(r"const component = ([^;]+)", probe)[1])
        gates = set(re.findall(r"return component \+ '_([a-z0-9_]+)';", probe))
        guards.update(f"{component}_{gate}" for component in components for gate in gates)
        self.assertEqual(guards, self.reader["PROBE_READ_GUARDS"])

        prefixes = re.findall(r"'(read_(?:flip_)?)' \+", probe)
        fixed = set(re.findall(r"'(read_[a-z]+(?:_[a-z]+)*)'", probe))
        native_read = assignments(pump, "probe") | fixed | {
            prefix + guard for prefix in prefixes for guard in guards}
        producer = (native_read, assignments(pump, "hit"), assignments(host, "hover_rpc_timing"))
        self.assertEqual(producer, SELECTOR_HOVER_PROBE_BUCKETS)
        self.assertEqual(self.reader["PROBE_BUCKETS"], tuple(values | {"unknown"} for values in producer))

    def test_trace_route_requires_sealed_trace_upload_not_logs(self):
        complete = [
            ("Run the selected owned game profile", "failure"),
            ("Seal paired diagnostic categories after capture", "success"),
            ("Upload sealed paired logs only", "success"),
            ("Upload sealed paired scalar traces only", "skipped"),
        ]
        def require_capture(rows, category):
            head = "a" * 40
            job = {"name": "capture", "status": "completed", "conclusion": "failure",
                   "workflow_name": "Native runtime profile", "head_branch": "main", "head_sha": head,
                   "run_id": 45, "run_attempt": 1, "steps": [
                       {"name": name, "conclusion": result, "status": "completed", "number": i + 1}
                       for i, (name, result) in enumerate(rows)]}
            self.reader["require_capture"]({"total_count": 1, "jobs": [job]}, 45, 1, head, category)
        require_capture(complete, "logs")
        with self.assertRaises(self.reader["Refusal"]):
            require_capture(complete, "traces")
        complete[-1] = (complete[-1][0], "success")
        require_capture(complete, "traces")
        with self.assertRaises(self.reader["Refusal"]):
            require_capture(complete + complete[-1:], "traces")

    def test_trace_summary_counts_distinguish_missing_last_from_zero_never_seen(self):
        def frame(t, seq, dy=None):
            row = {"kind": "frame", "t_us": t, "seq": seq}
            return row if dy is None else {**row, "note_dy": dy}
        def anchor(t, name, **extra):
            return {"kind": "anchor", "t_us": t, "action_id": "first_l", "name": name, **extra}
        judgment = 95000
        zero = frame(judgment - 16001, 0, 0)
        positive = frame(judgment - 10000, 1, 4)
        missing = frame(judgment - 2000, 2)
        same_clock = frame(judgment, 3, 0)
        judged = anchor(judgment, "judgment", score_delta=0)
        followup = frame(judgment + 175000, 4, 0)
        end = anchor(judgment + 175000, "window_end")
        original = [zero, positive, missing, same_clock, judged, followup, end]
        port = [frame(judgment - 50000, 0, -5), judged, frame(judgment + 1000, 1), end]

        def fixture(a, b, extra=None, port_label="godot"):
            data = io.BytesIO()
            with zipfile.ZipFile(data, mode="w") as archive:
                for name, label, rows in (("original", "original", a), ("godot", port_label, b)):
                    if rows is not None:
                        packet = {**self.reader["TRACE_HEADER"], "source": label, "records": rows}
                        archive.writestr(name + ".json", json.dumps(packet))
                if extra:
                    archive.writestr(extra, b"fixture")
            return data.getvalue()

        summarize = self.reader["summarize_traces"]
        result = summarize(fixture(original, port))
        self.assertEqual(result["status"], "verified")
        self.assertEqual(result["original"], {
            "pre_frames": 3, "pre_recognized_zero": 1, "pre_recognized_positive": 1, "pre_recognized_negative": 0,
            "pre_omitted": 1, "last_pre_frame": "missing", "last_zero_age": "up_to_33_ms", "post_frames": 2,
            "post_omitted": 0, "post_contiguous_recognized": 2, "post_followup": "at_least_175_ms",
            "reports_sequence_gap": False, "reports_producer_gap": False})
        # Both sides of each known gap have recognized samples, including
        # the 175 ms boundary; neither a sequence gap nor a producer gap
        # can justify continuous coverage even then.
        for case, rows, seq_gap, producer_gap in (
                ("sequence", [*original[:5], {**followup, "seq": 5}, end], True, False),
                ("producer", [*original[:5], {"kind": "gap", "t_us": judgment + 20000},
                               followup, end], False, True)):
            with self.subTest(gap=case):
                side = summarize(fixture(rows, port))["original"]
                self.assertEqual(side["post_frames"], 2)
                self.assertEqual(side["post_omitted"], 0)
                self.assertEqual(side["post_contiguous_recognized"], 0)
                self.assertEqual(side["post_followup"], "unverified_gap")
                self.assertEqual(side["reports_sequence_gap"], seq_gap)
                self.assertEqual(side["reports_producer_gap"], producer_gap)
        self.assertEqual(result["godot"]["last_pre_frame"], "negative")
        self.assertEqual(result["godot"]["pre_recognized_negative"], 1)
        self.assertEqual(result["godot"]["last_zero_age"], "none")
        self.assertEqual(result["godot"]["post_omitted"], 1)
        self.assertEqual(result["godot"]["post_followup"], "none")
        self.assertEqual(summarize(fixture(original, [judged, end]))["godot"]["last_pre_frame"], "no_frame")
        self.assertNotIn(str(judgment), json.dumps(result))
        self.assertNotIn("note_dy", json.dumps(result))
        for blob in (fixture(original, None), fixture(original, port, "logs.zip.gpg"),
                     fixture(original, port, port_label="original"),
                     fixture(original + [end], port), fixture(original[:4] + [{**judged, "score_delta": 35}, end], port),
                     fixture([{**zero, "note_dy": True}, *original[1:]], port),
                     fixture([{**zero, "path": "private fixture"}, *original[1:]], port),
                     fixture([same_clock, *original], port)):
            with self.assertRaises(self.reader["Refusal"]):
                summarize(blob)

    def test_keyed_trace_diagnostic_keeps_displacement_before_first_unknown_without_claiming_parity(self):
        def frame(t, seq, dy=None):
            return {"kind": "frame", "t_us": t, "seq": seq, **({} if dy is None else {"note_dy": dy})}

        def anchor(t, name, **extra):
            return {"kind": "anchor", "t_us": t, "action_id": "first_l", "name": name, **extra}

        before = frame(61023, 0, 0)
        received = anchor(65026, "input_received")
        judged = anchor(75091, "judgment", score_delta=35)
        displaced = frame(86088, 1, 16)
        unknown = frame(99006, 2)
        later = frame(120091, 3, -4)
        end = anchor(later["t_us"], "window_end")
        original = [before, received, judged, displaced, unknown, later, end]

        def fixture(a, b=None, extra=None, side="godot"):
            output = io.BytesIO()
            with zipfile.ZipFile(output, "w") as bundle:
                for name, source, rows in (("original", "original", a), ("godot", side, b)):
                    if rows is not None:
                        data = {**self.reader["TRACE_HEADER"], "source": source, "records": rows}
                        bundle.writestr(name + ".json", json.dumps(data))
                if extra:
                    bundle.writestr(extra, "fixture-only not admissible")
            return output.getvalue()

        summarize = self.reader["summarize_traces"]
        single = summarize(fixture(original), True)
        self.assertEqual((single["status"], single["scope"], single["godot_status"], single["godot"]),
                         ("verified", "keyed_trace_diagnostic_only", "absent", None))
        result = single["original"]
        self.assertEqual((result["last_pre_input_frame"], result["first_unknown"]),
                         ("zero", "after_judgment"))
        self.assertEqual((result["post_displaced_before_unknown"], result["post_displaced_total"]), (1, 2))
        self.assertEqual((result["post_frames"], result["post_omitted"], result["reports_elapsed_gap"]), (3, 1, False))
        for key, value in (("earliest after", "after_judgment"), ("none", "none")):
            rows = original if key == "earliest after" else original[:4] + [{**unknown, "note_dy": 0}] + original[5:]
            pair = summarize(fixture(original, rows), True)
            self.assertEqual(pair["godot"]["first_unknown"], value)
            self.assertEqual(pair["original"], result)
            self.assertEqual(pair["godot_status"], "verified")
            self.assertNotIn("note_dy", json.dumps(pair))
            for t in (61023, 65026, 75091, 86088, 99006, 120091):
                self.assertNotIn(str(t), json.dumps(pair))
        for name, bad, expected in (
                ("baseline", [{k: v for k, v in before.items() if k != "note_dy"}, *original[1:]], "baseline"),
                ("pre-judgment", [before, received, frame(71500, 1), judged,
                                 *[{**row, "seq": row["seq"] + 1} for row in original[3:-1]], end],
                 "before_judgment"),
                ("at judgment", [before, received, judged, {**unknown, "seq": 1, "t_us": judged["t_us"]},
                                 {**later, "seq": 2}, end], "at_judgment"),
                ("no baseline", [received, judged, {**displaced, "seq": 0}, {**unknown, "seq": 1},
                                 anchor(unknown["t_us"], "window_end")], "no_baseline")):
            with self.subTest(name=name):
                got = summarize(fixture(bad), True)["original"]
                self.assertEqual(got["first_unknown"], expected)
                self.assertEqual(got["post_displaced_before_unknown"], 0)
        gap = summarize(fixture(original[:-2] + [{**later, "t_us": 205091}, anchor(205091, "window_end")]),
                        True)["original"]
        self.assertTrue(gap["reports_elapsed_gap"])
        different_godot_clock = [{**received, "t_us": judged["t_us"]}, *original[2:-1],
                                anchor(end["t_us"] + 100, "window_end")]
        self.assertEqual(summarize(fixture(original, [before, *different_godot_clock]), True)["godot_status"],
                         "verified")  # Godot finish can follow its final submitted frame.
        invalid_peer = summarize(fixture(original, original, side="original"), True)
        self.assertEqual((invalid_peer["original"], invalid_peer["godot_status"], invalid_peer["godot"]),
                         (result, "invalid", None))
        for blob in (fixture(None, original), fixture(original, extra="private.json"),
                     fixture([before, {**received, "t_us": judged["t_us"]}, *original[2:]]),
                     fixture(original[:-1] + [anchor(end["t_us"] + 100, "window_end")]),
                     fixture(None), fixture([before, *original[2:]]),
                     fixture([before, received, {**judged, "score_delta": 0}, *original[3:]]),
                     fixture([before, received, {**judged, "score_delta": 8}, *original[3:]]),
                     fixture([before, received, received, *original[2:]])):
            with self.assertRaises(self.reader["Refusal"]):
                summarize(blob, True)
        with self.assertRaises(self.reader["Refusal"]):
            summarize(fixture(original, original))  # Natural is still the default and rejects keyed.

    def test_original_optics_requires_clean_single_original_stderr_and_complete_natural_receipts(self):
        prefix = b"HY_PAIR_ORIGINAL_OPTICS="
        base = {"schema": 1, "last_pre": "no_pre_frame", "post_total": 1, "post": {"no_crop": 1}}
        complete = {"status": "natural_judgment_agrees_visual_unverified",
                    "host_receipt_overlap_us": 218000, "scores": {"original": 0, "godot": 0}}
        normal = {"before_cleanup": 0, "after_cleanup": 0}
        preparation = {"state": "exited", "exit_code": 0}
        prepared = {"port_overlay_stage": preparation, "port_editor_import": preparation}
        coordinator = {"scope": "coordinator", "phase": "paired_traces_verified"}
        def marker(packet):
            return prefix + json.dumps(packet, separators=(",", ":")).encode("ascii") + b"\n"
        def bundle(raw, *, stream="original.stderr", eof=True, truncated=False, receipt=complete,
                   phases=(coordinator,), omitted=0, code=3, original_exit=normal, retained=None,
                   prep_exits=prepared):
            outcome = {"exit_code": code, "result": receipt,
                       "process_exits": {"original": original_exit, "godot": normal, **prep_exits}}
            info = {"eof": eof, "truncated": truncated, "retained_bytes": len(raw) if retained is None else retained}
            members = {"manifest": {"schema": 1, "category": "logs", "streams": {stream: info}},
                       "outcome": outcome, "phases": {"milestones": list(phases), "omitted": omitted}}
            out = io.BytesIO()
            with zipfile.ZipFile(out, mode="w") as z:
                z.writestr(stream, raw)
                for name, body in members.items():
                    z.writestr(name + ".json", json.dumps(body))
            return out.getvalue()
        event = marker(base)
        summarize = self.reader["summarize"]
        good = summarize(bundle(b"fixture-only private line\r\n" + event.replace(b"\n", b"\r\n") + b"later\n"))
        self.assertEqual(good["original_optics"], base)
        self.assertNotIn("fixture-only", json.dumps(good))
        self.assertEqual(good["phase_counts"], {})  # old summary surface is unchanged
        for status, code in (("no_resolved_difference_observed", 0), ("observed_difference", 1),
                             ("observed_timing_difference", 1)):
            with self.subTest(status=status):
                self.assertEqual(summarize(bundle(event, receipt={**complete, "status": status},
                                                  code=code))["original_optics"], base)
        limit = {**base, "last_pre": "matched_displaced", "post_total": 256,
                 "post": {"no_cursor": 2, "matched_zero": 254}}
        self.assertEqual(summarize(bundle(marker(limit)))["original_optics"], limit)
        old = summarize(bundle(b"fixture-only private line\n"))
        self.assertEqual(old, {**good, "original_optics": None})
        for case, raw, alters in (
                ("wrong stderr", event, {"stream": "godot.stderr"}),
                ("wrong stdout", event, {"stream": "original.stdout"}),
                ("duplicate", event * 2, {}),
                ("partial", event.rstrip(b"\n"), {}),
                ("not EOF", event, {"eof": False}),
                ("truncated", event, {"truncated": True}),
                ("inline marker", b"prefix " + event, {}),
                ("not a JSON record", prefix + b"{fixture-only private raw}\n", {}),
                ("line oversized", prefix + b" " * 513 + event[len(prefix):], {}),
                ("duplicate top-level JSON key", event.replace(b'"schema":1', b'"schema":1,"schema":1'), {}),
                ("duplicate post JSON key", event.replace(b'"no_crop":1', b'"no_crop":1,"no_crop":1'), {}),
                ("wrong coordinator", event, {"phases": ({**coordinator, "scope": "godot"},)}),
                ("duplicate phase", event, {"phases": (coordinator, coordinator)}),
                ("omitted phases", event, {"omitted": 1}),
                ("absent phase", event, {"phases": ()}),
                ("wrong path", event, {"receipt": {**complete, "status": "not_run"}, "code": 2}),
                ("no overlap", event, {"receipt": {**complete, "host_receipt_overlap_us": 0}}),
                ("wrong score", event, {"receipt": {**complete, "scores": {"original": 35, "godot": 0}}}),
                ("false score", event, {"receipt": {**complete, "scores": {"original": False, "godot": 0}}}),
                ("wrong exit code", event, {"code": 2}),
                ("failed cleanup", event, {"original_exit": {**normal, "after_cleanup": 2}}),
                ("fixture-only worker receipts", event, {"prep_exits": {}}),
                ("missing editor receipt", event, {"prep_exits": {"port_overlay_stage": preparation}}),
                ("swapped preparation receipt shape", event,
                 {"prep_exits": {**prepared, "port_editor_import": normal}}),
                ("unrecognized extra receipt", event,
                 {"prep_exits": {**prepared, "different_stage": preparation}}),
                ("failed overlay receipt", event,
                 {"prep_exits": {**prepared, "port_overlay_stage": {**preparation, "exit_code": 1}}}),
                ("boolean editor exit", event,
                 {"prep_exits": {**prepared, "port_editor_import": {**preparation, "exit_code": False}}}),
                ("timed-out editor receipt", event,
                 {"prep_exits": {**prepared, "port_editor_import": {"state": "timed_out", "exit_code": None}}}),
                ("unknown initial state", marker({**base, "last_pre": "fixture-only"}), {}),
                ("invalid initial type", marker({**base, "last_pre": []}), {}),
                ("unknown post state", marker({**base, "post": {"fixture-only": 1}}), {}),
                ("pre-only post state", marker({**base, "post": {"no_pre_frame": 1}}), {}),
                ("wrong sum", marker({**base, "post_total": 2}), {}),
                ("zero counter", marker({**base, "post": {"no_crop": 1, "matched_zero": 0}}), {}),
                ("negative counter", marker({**base, "post": {"no_crop": 2, "matched_zero": -1}}), {}),
                ("counter too large", marker({**base, "post_total": 257, "post": {"no_crop": 257}}), {}),
                ("boolean schema", marker({**base, "schema": True}), {}),
                ("boolean total", marker({**base, "post_total": True}), {}),
                ("boolean count", marker({**base, "post": {"no_crop": True}}), {}),
                ("floating count", marker({**base, "post": {"no_crop": 1.0}}), {}),
                ("extra key", marker({**base, "detail": "fixture-only"}), {})):
            with self.subTest(case=case):
                summary = summarize(bundle(raw, **alters))
                self.assertIsNone(summary["original_optics"])
                self.assertEqual(summary["status"], "verified")
                self.assertNotIn("fixture-only", json.dumps(summary))
        with self.assertRaises(self.reader["Refusal"]):
            summarize(bundle(event, retained=len(event) - 1))

    def test_classification_requires_single_valid_original_probe(self):
        prefix = b"HY_PAIR_CHILD="
        previous = (prefix + b"selector_input_hover_missing\n"
                    + prefix + b"selector_hover_evidence:point:target:unobserved\n")
        probe = prefix + b"selector_hover_probe:pump_revoked:different_binding:no_late_receipt\n"
        live_read = probe.replace(b"pump_revoked:different_binding", b"read_flip_selector_preview:same_binding")
        selector = {"reason": "hover_missing", "hover": {"cursor": "point", "route": "target",
                                                        "queue": "unobserved"}}
        outcome = {"exit_code": 2, "result": {"status": "not_run", "reason": "original_child_failed",
                   "last_child_phase": {"original": "free_play_selector_input_refused"},
                   "original_selector": selector}}
        for case, original, other, eof, truncated, released, expected in (
                ("valid", previous + probe, b"", True, False, True,
                 {"read": "pump_revoked", "binding": "different_binding", "timing": "no_late_receipt"}),
                ("valid read discriminator", previous + live_read, b"", True, False, True,
                 {"read": "read_flip_selector_preview", "binding": "same_binding", "timing": "no_late_receipt"}),
                ("unlisted read predicate", previous + live_read.replace(
                     b"read_flip_selector_preview", b"read_flip_private_fixture"), b"", True, False, True, None),
                ("legacy", previous, b"", True, False, True, None),
                ("duplicate", previous + probe * 2, b"", True, False, True, None),
                ("wrong worker", previous, probe, True, False, True, None),
                ("malformed", previous + probe.replace(b"pump_revoked", b"private fixture"), b"", True, False, True, None),
                ("truncated", previous + probe, b"", True, True, True, None),
                ("no eof", previous + probe, b"", False, False, True, None),
                ("no release", previous + probe, b"", True, False, False, None)):
            with self.subTest(case=case):
                streams = {"original.stdout": original, "godot.stdout": other}
                manifest = {"schema": 1, "category": "logs", "streams": {
                    name: {"eof": eof, "truncated": truncated, "retained_bytes": len(raw)}
                    for name, raw in streams.items()}}
                phase = {"scope": "coordinator", "phase": "paired_play_released"}
                phases = {"milestones": [phase] if released else [], "omitted": 0}
                output = io.BytesIO()
                with zipfile.ZipFile(output, mode="w") as bundle:
                    for name, blob in streams.items():
                        bundle.writestr(name, blob)
                    for name, value in (("manifest", manifest), ("outcome", outcome), ("phases", phases)):
                        bundle.writestr(name + ".json", json.dumps(value))
                summary = self.reader["summarize"](output.getvalue())
                self.assertEqual(summary["selector"], selector)
                self.assertEqual(summary["original_hover_probe"], expected)
                self.assertNotIn("private fixture", json.dumps(summary))
                self.assertNotIn("read_flip_private_fixture", json.dumps(summary))

    def test_keyed_motion_uses_canonical_judgment_anchored_comparison_only(self):
        from compare_hy_first_l_frames import summarize_keyed_observation

        frame_times = (0, 18_000, 38_000, 58_000, 78_000, 98_000, 118_000, 138_000, 158_000, 178_000)
        displacements = (0, 16, 12, 8, 0, 0, 0, 0, 0, 0)

        def packet(side, *, offset=0, input_ahead=8_000, shifts=displacements, phase=0, score=35,
                   dropped=False, reported_gap=False, unknown=False, wrong_profile=False, pre_score=0,
                   visual_delay=0):
            judgment = 93141 + offset

            def frame(t, index, dy):
                return {"kind": "frame", "seq": index, "t_us": t, **({} if dy is None else {"note_dy": dy})}

            def anchor(t, name, **extra):
                return {"kind": "anchor", "t_us": t, "action_id": "first_l", "name": name, **extra}

            records = [frame(judgment - 15_000, 0, pre_score),
                       anchor(judgment - input_ahead, "input_received"), anchor(judgment, "judgment", score_delta=score)]
            extra = 0
            for i, (t, d) in enumerate(zip(frame_times, shifts), 1):
                if i == 2 and 25_000 <= visual_delay <= 50_000:
                    records.append(frame(judgment + visual_delay, i, 0))
                    extra = 1
                if dropped and i == 3:
                    continue
                if reported_gap and i == 3:
                    records.append({"kind": "gap", "t_us": records[-1]["t_us"]})
                dy = None if unknown and i == 2 else d
                records.append(frame(judgment + t + phase + (visual_delay if i > 1 else 0), i + extra, dy))
            records.append(anchor(records[-1]["t_us"], "window_end"))
            data = {**self.reader["TRACE_HEADER"], "source": side, "records": records}
            if wrong_profile:
                data["profile"] = "wrong_profile"
            return data

        def summary(a, b=None, observer=summarize_keyed_observation):
            output = io.BytesIO()
            with zipfile.ZipFile(output, "w") as bundle:
                for label, data in (("original", a), ("godot", b)):
                    if data is not None:
                        bundle.writestr(label + ".json", json.dumps(data))
            return self.reader["summarize_traces"](output.getvalue(), True, observer)

        original = packet("original")
        # Same motion timing relative to judgment despite unrelated clocks,
        # different input leads and the comparator's generic input timing verdict.
        port = packet("godot", offset=184233, input_ahead=2_000)
        pair = summary(original, port)
        self.assertEqual(pair["keyed_motion_observation"], {
            "status": "observed_trace_only", "original_motion": "observed_excursion_return",
            "godot_motion": "observed_excursion_return",
            "displacement": "aligned_samples_no_difference_observed",
            "first_change": "observation_brackets_overlap", "return": "observation_brackets_overlap",
            "timing_bounds_us": {"anchor": "judgment",
                "original": {"first_change": [0, 18_000], "return": [58_000, 78_000]},
                "godot": {"first_change": [0, 18_000], "return": [58_000, 78_000]}}})
        self.assertNotIn("strict", repr(pair))
        self.assertNotIn("attribution", repr(pair))
        self.assertNotIn("key_receipt", repr(pair))
        self.assertNotIn("parity", repr(pair))
        for private in ("93141", "184233", "note_dy", "timing_difference", "input_to"):
            self.assertNotIn(private, repr(pair))

        motion_delta = packet("godot", shifts=(0, 4, *displacements[2:]))
        self.assertEqual(summary(original, motion_delta)["keyed_motion_observation"]["displacement"],
                         "aligned_difference_observed")
        lag = packet("godot", visual_delay=25_000)
        observed = summary(original, lag)["keyed_motion_observation"]
        self.assertEqual((observed["displacement"], observed["first_change"], observed["return"]),
                         ("sampling_unaligned", "godot_later", "godot_later"))
        self.assertEqual(observed["timing_bounds_us"]["godot"],
                         {"first_change": [25_000, 43_000], "return": [83_000, 103_000]})
        early = summary(packet("original", visual_delay=25_000), port)["keyed_motion_observation"]
        self.assertEqual((early["first_change"], early["return"]), ("godot_earlier", "godot_earlier"))
        phase = packet("godot", phase=2_001)
        self.assertEqual(summary(original, phase)["keyed_motion_observation"]["displacement"], "sampling_unaligned")
        flat = packet("godot", shifts=(0,) * len(frame_times))
        self.assertEqual(summary(original, flat)["keyed_motion_observation"]["godot_motion"], "observed_flat")
        for opts in ({"dropped": True}, {"reported_gap": True}, {"unknown": True},
                     {"visual_delay": 55_000}, {"pre_score": 4}):
            with self.subTest(opts=opts):
                limited = summary(original, packet("godot", **opts))["keyed_motion_observation"]
                self.assertEqual(set(limited[k] for k in ("godot_motion", "displacement", "first_change", "return")),
                                 {"inconclusive"})
                self.assertNotIn("timing_bounds_us", limited)
        for bad_port, state in ((None, "absent"), (packet("godot", score=0), "invalid"),
                                (packet("godot", wrong_profile=True), "invalid")):
            with self.subTest(state=state):
                bad = summary(original, bad_port)
                self.assertEqual(bad["godot_status"], state)
                obs = bad["keyed_motion_observation"]
                self.assertEqual((obs["godot_motion"], obs["original_motion"], obs["displacement"]),
                                 ("unavailable", "observed_excursion_return", "inconclusive"))
                self.assertNotIn("timing_bounds_us", obs)
        unavailable = summary(original, port, observer=None)
        self.assertEqual(unavailable["keyed_motion_observation"], {"status": "comparator_unavailable"})
        self.assertEqual(unavailable["original"], pair["original"])
        self.assertEqual(unavailable["godot"], pair["godot"])
        poisoned = summary(original, port, observer=lambda *_, **__: {"original_motion": "fixture secret field"})
        self.assertEqual(poisoned["keyed_motion_observation"], {"status": "motion_unverified"})
        for change in ("bool", "overflow", "unordered", "wide", "wrong_anchor", "wrong_motion", "contradiction", "extra"):
            with self.subTest(change=change):
                forged = summarize_keyed_observation(original, port, include_timing_bounds=True)
                bounds = forged["timing_bounds_us"]
                row = bounds["godot"]
                if change == "bool": row["first_change"][0] = False
                if change == "overflow": row["return"] = [999_999, 1_000_001]
                if change == "unordered": row["return"] = [100, 1]
                if change == "wide": row["return"] = [1, 60_000]
                if change == "wrong_anchor": bounds["anchor"] = "absolute"
                if change == "wrong_motion": forged["godot_motion"] = "observed_flat"
                if change == "contradiction": forged["return"] = "godot_later"
                if change == "extra": row["raw_time"] = 93141
                bad = summary(original, port, observer=lambda *_, **__: forged)
                self.assertEqual(bad["keyed_motion_observation"], {"status": "motion_unverified"})

    def test_keyed_observer_staging_is_anonymous_and_bound_to_current_workflow(self):
        job = WORKFLOW.split("\n  read_sealed_hy_logs:\n", 1)[1]
        stage = job.split("      - name: Stage canonical keyed comparator without credentials\n", 1)[1]
        stage, reader = stage.split("      - name: Summarize only one existing same-run sealed evidence category", 1)
        self.assertIn("if: inputs.hy_sealed_inspect_traces && inputs.hy_sealed_keyed_trace", stage)
        self.assertNotIn("continue-on-error:", stage)
        self.assertIn("if: ${{ !cancelled() }}", reader)
        self.assertIn("github.workflow_sha", stage)
        self.assertIn("https://github.com/SMlc666/urgal.git", stage)
        self.assertIn("FETCH_HEAD^{commit}", stage)
        self.assertIn("tools/runtime_compare/compare_hy_first_l_frames.py", stage)
        for absent in ("SOURCE_RUN", "EVIDENCE_TOKEN", "EVIDENCE_KEY", "github.token", "secrets.", "Authorization"):
            self.assertNotIn(absent, stage)
        self.assertLess(reader.index("del token, key"), reader.index("load_keyed_observer(comparator_path)"))
        self.assertNotIn("contents:", job)


if __name__ == "__main__":
    unittest.main()
