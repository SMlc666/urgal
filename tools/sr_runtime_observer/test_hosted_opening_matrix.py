import hashlib
import io
import json
import os
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from contextlib import redirect_stdout
from unittest.mock import Mock, patch
import zipfile

import hosted_opening as hosted


GAME_BYTES = b"synthetic original fixture"
WIDE = {"status": "NOT_RUN", "phase": "observed", "exact": 11, "black": 2,
        "stable": True, "startup": None, "crop_shape": None}
CORE = {"status": "NOT_RUN", "phase": "sampled", "attempts": 8, "healthy": 4,
        "black": 3, "cohort": 7, "trace": {"status": "trace_boot_byte_limit"}}


def fake_zip():
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w") as archive:
        archive.writestr("title/SR.exe", GAME_BYTES)
        archive.writestr("title/SR.ini", "unchanged")
    return data.getvalue()


class MatrixEntryTests(unittest.TestCase):
    def drive(self, callback=None, *, locator_pin=None, archive_pin=None, adopted_child=None):
        bundle = fake_zip()
        output = io.StringIO()
        locator = "test-locator-must-not-leak"
        seen = []
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            python = root/"urgal-gdown"/"bin"/"python"
            python.parent.mkdir(parents=True)
            python.touch(mode=0o700)
            stale_artifact = root/"opening-evidence.tar.gpg"
            stale_artifact.write_bytes(b"preexisting ciphertext sentinel")
            env = {"RUNNER_TEMP": tmp, "SR_OPENING_DRIVE_FILE_ID": locator,
                   "SR_OPENING_REFS_DRIVE_FILE_ID": "unused-reference-must-not-leak",
                   "SR_OPENING_EVIDENCE_PASSPHRASE": "not_to_be_passed",
                   "GODOT_BIN": str(root/"must-not-resolve-missing-godot")}
            if locator_pin is not None:
                env["SR_OPENING_EXPECTED_DRIVE_ID_SHA256"] = locator_pin

            def fetch(which, out, child_env, interpreter):
                self.assertEqual(which, locator)
                self.assertEqual(interpreter, str(python))
                self.assertNotIn("SR_OPENING_EVIDENCE_PASSPHRASE", child_env)
                out.write_bytes(bundle)

            def worker(argv, *, env, **kw):
                run = Path(argv[-2])
                self.assertEqual(argv[-4:], [hosted.__file__, "_worker", str(run), ""])
                self.assertEqual(argv[:4], ["/usr/bin/timeout", "--foreground", "--kill-after=35s",
                                           hosted.MATRIX_ARM_TIMEOUT])
                for stream in ("stdin", "stdout", "stderr"):
                    self.assertIs(kw[stream], hosted.subprocess.DEVNULL)
                self.assertEqual(Path(env["HOME"]).parent, run)
                self.assertEqual(Path(env["TMPDIR"]).parent, run)
                self.assertNotIn("SR_OPENING_EVIDENCE_PASSPHRASE", env)
                self.assertNotIn("SR_OPENING_DRIVE_FILE_ID", env)
                self.assertFalse((run/".seal-enabled").exists())
                self.assertTrue((run/"pair").is_dir())
                self.assertEqual((run/"game/SR.exe").read_bytes(), GAME_BYTES)
                self.assertEqual((run/"game/SR.ini").read_text(), "unchanged")
                self.assertEqual((run.parent/"original_zip_sha256.zip").read_bytes(), bundle)
                first = not seen
                if first:
                    self.assertEqual(env["SR_OPENING_NATIVE_WINDOWED_LARGE"], "1")
                    self.assertNotIn("SR_OPENING_NATIVE_PRESENT_TRACE", env)
                    # Neither mutable extraction nor runtime state may reach
                    # the second arm.
                    (run/"game/SR.ini").write_text("mutated by wide")
                    (run/"home/session").touch()
                else:
                    self.assertEqual(env["SR_OPENING_NATIVE_PRESENT_TRACE"], "core")
                    self.assertNotIn("SR_OPENING_NATIVE_WINDOWED_LARGE", env)
                    self.assertFalse(seen[0].exists())
                    self.assertFalse((run/"home/session").exists())
                self.assertFalse(set(env) & {"SR_OPENING_NATIVE_SURFACE_DIAGNOSTIC",
                                            "SR_OPENING_NATIVE_INPUT_DIAGNOSTIC", "SR_OPENING_REAL_VIRTUAL"})
                seen.append(run)
                if callback is not None:
                    changed = callback(first, run)
                    if changed is not None:
                        return SimpleNamespace(wait=lambda: changed)
                report = WIDE if first else CORE
                (run/"report.json").write_text(json.dumps(report), encoding="ascii")
                return SimpleNamespace(wait=lambda: 2)

            calls = 0
            def waitid(*args):
                nonlocal calls
                self.assertEqual(args, (os.P_ALL, 0, os.WEXITED | os.WNOHANG | os.WNOWAIT))
                calls += 1
                if calls == 2 and adopted_child is not None:
                    if adopted_child == "alive":
                        return None
                    if adopted_child == "error":
                        raise PermissionError("private")
                    return SimpleNamespace(si_pid=123)
                raise ChildProcessError()

            old_mask = os.umask(0o077)
            try:
                with patch.dict(os.environ, env, clear=True), \
                        patch.object(sys, "argv", [hosted.__file__, "original-diagnostic-matrix"]), \
                        patch.object(hosted, "pins", return_value={"reference_mode": "native-calibration",
                                     "original_zip_sha256": archive_pin or hashlib.sha256(bundle).hexdigest()}), \
                        patch.object(hosted, "fetch", side_effect=fetch) as downloaded, \
                        patch.object(hosted.subprocess, "Popen", side_effect=worker), \
                        patch.object(os, "waitid", side_effect=waitid), \
                        patch("opening_evidence.publish") as sealed, redirect_stdout(output):
                    self.assertEqual(hosted.main(), 2)
                    sealed.assert_not_called()
                    n_downloads = downloaded.call_count
            finally:
                os.umask(old_mask)
            self.assertEqual({p.name for p in root.iterdir()}, {"urgal-gdown", stale_artifact.name})
            self.assertEqual(stale_artifact.read_bytes(), b"preexisting ciphertext sentinel")
            self.assertTrue(all(not p.exists() for p in seen))

        outcome = output.getvalue()
        for banned in (locator, tmp, env["SR_OPENING_EVIDENCE_PASSPHRASE"],
                       env["SR_OPENING_REFS_DRIVE_FILE_ID"], "ORIGINAL_PAIR=PASS", "ORIGINAL_PAIR=DIFF"):
            self.assertNotIn(banned, outcome)
        return outcome, n_downloads, len(seen)

    def test_one_fetch_two_fresh_unscored_arms_and_cleanup(self):
        out, n_downloads, n_workers = self.drive()
        self.assertEqual((n_downloads, n_workers), (1, 2))
        lines = out.splitlines()
        self.assertEqual(lines[0], "OPENING_MATRIX_ARM=windowed_large CURSOR=windowed_large_observed "
                         "SUMMARY=exact=11 black=2 stable=1")
        self.assertTrue(lines[1].startswith("OPENING_MATRIX_ARM=present_core CURSOR=present_trace_sampled SUMMARY="))
        self.assertEqual(json.loads(lines[1].split(" SUMMARY=", 1)[1]), CORE)
        self.assertEqual(lines[2], "ORIGINAL_PAIR=NOT_RUN CURSOR=original_diagnostic_matrix")

    def test_source_pin_mismatch_never_launches_an_arm(self):
        for kwargs, expected in (
            ({"locator_pin": "0" * 64}, (0, 0, hosted.SourceStage.LOCATOR_PIN_MISMATCH)),
            ({"archive_pin": "1" * 64}, (1, 0, hosted.SourceStage.PIN_MISMATCH)),
        ):
            with self.subTest(kwargs=kwargs):
                out, downloads, workers = self.drive(**kwargs)
                self.assertEqual((downloads, workers), expected[:2])
                self.assertEqual(out, f"ORIGINAL_PAIR=NOT_RUN CURSOR={expected[2].value}\n")

    def test_between_arm_archive_mutation_is_rechecked(self):
        def mutate_zip(first, run):
            if first:
                with (run.parent/"original_zip_sha256.zip").open("ab") as stream:
                    stream.write(b"bad")
        out, downloads, workers = self.drive(callback=mutate_zip)
        self.assertEqual((downloads, workers), (1, 1))
        self.assertIn("CURSOR=windowed_large_observed", out)
        self.assertNotIn("OPENING_MATRIX_ARM=present_core", out)
        self.assertTrue(out.endswith(f"ORIGINAL_PAIR=NOT_RUN CURSOR={hosted.SourceStage.PIN_MISMATCH.value}\n"))

    def test_first_arm_bad_receipt_or_failed_spawn_keeps_second_receipt(self):
        def malformed(first, run):
            if first:
                (run/"report.json").write_text('{"status":"PASS","raw":"not-for-output"}', encoding="ascii")
                return 2
        def symlink(first, run):
            if first:
                (run/"report.json").symlink_to(run.parent/"original_zip_sha256.zip")
                return 2
        def no_spawn(first, _):
            if first:
                raise FileNotFoundError("sensitive spawn path")
        for fake, expected in ((malformed, "opening_worker_report_unverified"),
                               (symlink, "opening_worker_report_unverified"),
                               (no_spawn, "opening_worker_spawn_unavailable")):
            with self.subTest(fake=fake):
                out, downloads, workers = self.drive(callback=fake)
                self.assertEqual((downloads, workers), (1, 2))
                self.assertIn(f"OPENING_MATRIX_ARM=windowed_large CURSOR={expected} SUMMARY=none", out)
                self.assertIn("OPENING_MATRIX_ARM=present_core CURSOR=present_trace_sampled", out)
                self.assertNotIn("not-for-output", out)
                self.assertNotIn("sensitive spawn path", out)

    def test_abnormal_first_worker_exit_never_starts_a_second_fixture(self):
        for rc, reason in ((124, "opening_worker_timeout"), (137, "opening_worker_exit"),
                           (-9, "opening_worker_exit"), (5, "opening_worker_exit"),
                           (0, "opening_worker_exit"), (1, "opening_worker_exit")):
            with self.subTest(rc=rc):
                out, downloads, workers = self.drive(callback=lambda first, _: rc if first else None)
                self.assertEqual((downloads, workers), (1, 1))
                self.assertIn(f"OPENING_MATRIX_ARM=windowed_large CURSOR={reason} SUMMARY=none", out)
                self.assertIn("OPENING_MATRIX_ARM=present_core CURSOR=prior_arm_cleanup_unverified "
                              "SUMMARY=none", out)

    def test_no_follow_on_with_live_or_waitable_adopted_child(self):
        for role in ("alive", "zombie", "error"):
            with self.subTest(role=role):
                out, downloads, workers = self.drive(adopted_child=role)
                self.assertEqual((downloads, workers), (1, 1))
                self.assertIn("CURSOR=opening_worker_cleanup_unverified SUMMARY=none", out)
                self.assertIn("CURSOR=prior_arm_cleanup_unverified SUMMARY=none", out)
                self.assertNotIn("private", out)

    def test_actions_matrix_is_owner_gated_and_never_builds_port_or_uploads(self):
        path = hosted.ROOT/".github/workflows/manual-opening-draft.yml"
        text = path.read_text(encoding="utf-8")
        conditions = {line.strip() for line in text.splitlines() if line.strip().startswith("if:")}
        real = next(c for c in conditions if "inputs.mode == 'real'" in c)
        for gate in ("github.repository == 'SMlc666/urgal'", "github.ref == 'refs/heads/main'",
                     "github.actor == github.repository_owner", "github.triggering_actor == github.repository_owner",
                     "|| inputs.mode == 'original-diagnostic-matrix'"):
            self.assertIn(gate, real)
        self.assertIn("environment: first-opening-approved", text)
        self.assertIn("group: approved-first-opening\n  cancel-in-progress: false", text)
        self.assertIn("surface-virtual-windowed-large, original-diagnostic-matrix]", text)
        for name in ("Install pinned Godot and prepare the asset-free port", "Upload encrypted opening evidence"):
            condition = text.split("- name: " + name, 1)[1].splitlines()[1]
            self.assertIn("inputs.mode != 'original-diagnostic-matrix'", condition)
        self.assertIn('"$OPENING_MODE" != "original-diagnostic-matrix" && -f', text)


if __name__ == "__main__":
    unittest.main()
