import errno
import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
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


class ProfileMatrixTests(unittest.TestCase):
    def test_same_host_three_clean_arms_and_reap_gate(self):
        authored = b"[SR]\r\nFPSMode=Full\r\n"
        nosync = authored.replace(b"=Full", b"=NoSync")
        for interrupted in (False, True):
            with self.subTest(interrupted=interrupted), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                archive = root/"original_zip_sha256.zip"
                with zipfile.ZipFile(archive, "w") as z:
                    z.writestr("game/SR.exe", GAME_BYTES)
                    z.writestr("game/SR.ini", authored)
                pin = hashlib.sha256(archive.read_bytes()).hexdigest()
                calls = []
                out = io.StringIO()

                def worker(argv, *, env, **options):
                    run = Path(argv[-2])
                    i = len(calls)
                    self.assertEqual(env["SR_OPENING_NATIVE_PRESENT_TRACE"], "core")
                    self.assertFalse((run/".seal-enabled").exists())
                    self.assertEqual((run/"game"/"SR.ini").read_bytes(), nosync if i == 1 else authored)
                    self.assertEqual(Path(env["HOME"]).parent, run)
                    self.assertFalse((run/"prior-write").exists())
                    self.assertTrue(all(not old.exists() for old in calls))
                    calls.append(run)
                    (run/"prior-write").touch()
                    (run/"game"/"SR.ini").write_text("mutated")
                    (run/"report.json").write_text(json.dumps(CORE), encoding="ascii")
                    return SimpleNamespace(wait=lambda: 2)

                with patch.object(sys, "path", [str(hosted.ROOT/"tools/hosted_synthetic"), *sys.path]), \
                        patch.object(hosted, "ORIGINAL_WINDOW_INI", hashlib.sha256(authored).hexdigest()), \
                        patch.object(hosted, "matrix_has_no_children", return_value=True), \
                        patch.object(hosted, "matrix_drain_adopted_children",
                                     side_effect=["confirmed", "children_still_live" if interrupted else "confirmed",
                                                  "confirmed"]), \
                        patch("observe.enable_subreaper"), patch.object(hosted.subprocess, "Popen", side_effect=worker), \
                        patch.object(hosted, "set_diagnostic_nosync", wraps=hosted.set_diagnostic_nosync) as edit, \
                        patch.object(hosted, "verify_diagnostic_full", wraps=hosted.verify_diagnostic_full) as verify, \
                        redirect_stdout(out):
                    hosted.run_original_diagnostic_matrix(root, archive, pin, fps_profiles=True)
                self.assertEqual(edit.call_count, 1)
                self.assertEqual(verify.call_count, 1 if interrupted else 2)
                rows = out.getvalue().splitlines()
                self.assertEqual([line.split()[0] for line in rows],
                                 ["OPENING_MATRIX_ARM=full_before", "OPENING_MATRIX_ARM=nosync",
                                  "OPENING_MATRIX_ARM=full_after"])
                self.assertEqual(len(calls), 2 if interrupted else 3)
                self.assertEqual("prior_arm_cleanup_unverified" in rows[-1], interrupted)
                self.assertEqual(hashlib.sha256(archive.read_bytes()).hexdigest(), pin)


    def test_each_arm_authenticates_pristine_full_profile_before_launch(self):
        authored = b"[SR]\r\nFPSMode=Full\r\n"
        roles = ("full_before", "nosync", "full_after")
        for arm, kind in ((0, "missing"), (0, "wrong"), (1, "wrong"), (2, "link")):
            with self.subTest(arm=arm, kind=kind), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                archive = root/"original_zip_sha256.zip"
                survivor = root/"unowned.ini"
                survivor.write_bytes(authored)
                with zipfile.ZipFile(archive, "w") as z:
                    z.writestr("fixture/SR.exe", GAME_BYTES)
                    z.writestr("fixture/SR.ini", authored)
                pin = hashlib.sha256(archive.read_bytes()).hexdigest()
                real_unpack = hosted.unpack
                extracted, launched = [], []
                out = io.StringIO()

                def unpack(source, game, digest):
                    real_unpack(source, game, digest)
                    extracted.append(game)
                    if len(extracted) != arm + 1:
                        return
                    ini = game/"SR.ini"
                    if kind == "wrong":
                        ini.write_bytes(authored.replace(b"=Full", b"=NoSync"))
                    else:
                        ini.unlink()
                        if kind == "link":
                            ini.symlink_to(survivor)

                def worker(argv, **_):
                    run = Path(argv[-2])
                    launched.append(run)
                    (run/"report.json").write_text(json.dumps(CORE), encoding="ascii")
                    return SimpleNamespace(wait=lambda: 2)

                with patch.object(sys, "path", [str(hosted.ROOT/"tools/hosted_synthetic"), *sys.path]), \
                        patch.object(hosted, "ORIGINAL_WINDOW_INI", hashlib.sha256(authored).hexdigest()), \
                        patch.object(hosted, "unpack", side_effect=unpack), \
                        patch.object(hosted, "matrix_has_no_children", return_value=True), \
                        patch.object(hosted, "matrix_drain_adopted_children", return_value="confirmed"), \
                        patch("observe.enable_subreaper"), patch.object(hosted.subprocess, "Popen", side_effect=worker), \
                        redirect_stdout(out), self.assertRaises(hosted.SourceFailure) as caught:
                    hosted.run_original_diagnostic_matrix(root, archive, pin, fps_profiles=True)
                self.assertEqual(caught.exception.stage, hosted.SourceStage.NOSYNC_INI_UNVERIFIED)
                self.assertEqual(len(launched), arm)
                self.assertEqual(len(extracted), arm + 1)
                self.assertEqual(out.getvalue().splitlines()[-1], f"OPENING_MATRIX_ARM={roles[arm]} "
                                 "CURSOR=source_diagnostic_nosync_ini_unverified SUMMARY=none")
                self.assertEqual(survivor.read_bytes(), authored)
                self.assertEqual(hashlib.sha256(archive.read_bytes()).hexdigest(), pin)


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
            def waitid(selector, value, flags):
                nonlocal calls
                self.assertEqual((selector, value), (os.P_ALL, 0))
                if calls == 0:
                    self.assertEqual(flags, os.WEXITED | os.WNOHANG | os.WNOWAIT)
                else:
                    self.assertEqual(flags, os.WEXITED | os.WNOHANG)
                    if len(seen) == 1 and adopted_child == "alive":
                        return None
                    if len(seen) == 1 and adopted_child == "error":
                        raise PermissionError(errno.EACCES, "private")
                    if calls == 1 and adopted_child == "zombie":
                        calls += 1
                        return SimpleNamespace(si_pid=123)
                calls += 1
                raise ChildProcessError(errno.ECHILD, "no children")

            fake_tick = [0.]
            drain = hosted.matrix_drain_adopted_children
            def bounded_drain():
                def sleep(delay):
                    fake_tick[0] += delay
                return drain(grace=.05, now=lambda: fake_tick[0], sleep=sleep)

            old_mask = os.umask(0o077)
            try:
                with patch.dict(os.environ, env, clear=True), \
                        patch.object(sys, "argv", [hosted.__file__, "original-diagnostic-matrix"]), \
                        patch.object(hosted, "pins", return_value={"reference_mode": "native-calibration",
                                     "original_zip_sha256": archive_pin or hashlib.sha256(bundle).hexdigest()}), \
                        patch.object(hosted, "fetch", side_effect=fetch) as downloaded, \
                        patch.object(hosted.subprocess, "Popen", side_effect=worker), \
                        patch.object(os, "waitid", side_effect=waitid), \
                        patch.object(hosted, "matrix_drain_adopted_children", side_effect=bounded_drain), \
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
        def fifo(first, run):
            if first:
                os.mkfifo(run/"report.json")
                return 2
        def aliased(first, run):
            if first:
                local = run/"wide-report"
                local.write_text(json.dumps(WIDE))
                os.link(local, run/"report.json")
                return 2
        def no_spawn(first, _):
            if first:
                raise FileNotFoundError("sensitive spawn path")
        for fake, expected in ((malformed, "opening_worker_report_unverified"),
                               (symlink, "opening_worker_report_unverified"),
                               (fifo, "opening_worker_report_unverified"),
                               (aliased, "opening_worker_report_unverified"),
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

    def test_waitable_adopted_child_is_reaped_before_follow_on(self):
        out, downloads, workers = self.drive(adopted_child="zombie")
        self.assertEqual((downloads, workers), (1, 2))
        self.assertIn("CURSOR=windowed_large_observed SUMMARY=exact=11", out)
        self.assertIn("CURSOR=present_trace_sampled SUMMARY=", out)
        self.assertNotIn("123", out)

    def test_no_follow_on_with_live_or_error_but_preserve_typed_receipt(self):
        for role, reason in (("alive", "children_still_live"), ("error", "wait_error")):
            with self.subTest(role=role):
                out, downloads, workers = self.drive(adopted_child=role)
                self.assertEqual((downloads, workers), (1, 1))
                self.assertIn(f"CURSOR=opening_worker_cleanup_unverified CLEANUP={reason} "
                              "DIAGNOSTIC_CURSOR=windowed_large_observed SUMMARY=exact=11", out)
                self.assertIn("CURSOR=prior_arm_cleanup_unverified SUMMARY=none", out)
                self.assertNotIn("private", out)

    def test_unknown_cleanup_never_emits_malformed_receipt(self):
        def malformed(first, run):
            if first:
                (run/"report.json").write_text('{"status":"PASS","raw":"not-for-output"}')
                return 2
        out, downloads, workers = self.drive(adopted_child="error", callback=malformed)
        self.assertEqual((downloads, workers), (1, 1))
        self.assertIn("CURSOR=opening_worker_cleanup_unverified CLEANUP=wait_error SUMMARY=none", out)
        self.assertNotIn("not-for-output", out)

    def test_stale_wait_error_and_budget_do_not_imply_terminal_echild(self):
        with patch.object(os, "waitid", return_value=SimpleNamespace(si_pid=123)) as waiting:
            result = hosted.matrix_drain_adopted_children(now=lambda: 0., sleep=lambda _: None)
            self.assertEqual(result, "reap_budget")
            self.assertEqual(waiting.call_count, hosted.MATRIX_REAP_LIMIT)
        with patch.object(os, "waitid", side_effect=ChildProcessError(errno.EIO, "private")):
            self.assertFalse(hosted.matrix_has_no_children())
            self.assertEqual(hosted.matrix_drain_adopted_children(), "wait_error")

    @unittest.skipUnless(sys.platform.startswith("linux") and hasattr(os, "waitid"),
                         "requires Linux child subreaping")
    def test_linux_kernel_adopts_short_and_still_live_workers(self):
        # Study the actual kernel in a dedicated subprocess, not the unittest
        # runner. Two pipe-driven game-free orphans, each with bounded lifetime.
        script = """
import os, subprocess, sys, threading
import hosted_opening as h
from observe import enable_subreaper
enable_subreaper()
assert h.matrix_has_no_children()
worker_source = '''
import os, sys
fd = int(sys.argv[1])
if os.fork():
    os._exit(0)
os.read(fd, 1)
os._exit(0)
'''
for short in (True, False):
    read_fd, release = os.pipe()
    try:
        worker = subprocess.Popen([sys.executable, "-B", "-c", worker_source, str(read_fd)],
                                  pass_fds=(read_fd,))
    finally:
        os.close(read_fd)
    try:
        assert worker.wait(timeout=2) == 0
        assert not h.matrix_has_no_children()
        if short:
            timer = threading.Timer(.06, os.write, args=(release, b"x"))
            timer.start()
            try:
                assert h.matrix_drain_adopted_children(grace=1) == "confirmed"
            finally:
                timer.join()
        else:
            assert h.matrix_drain_adopted_children(grace=.08) == "children_still_live"
            assert not h.matrix_has_no_children()
    finally:
        os.close(release)
    assert h.matrix_drain_adopted_children(grace=1) == "confirmed"
    assert h.matrix_has_no_children()
print("kernel subreaper cases verified")
"""
        env = dict(os.environ, PYTHONPATH=os.pathsep.join(
            str(hosted.ROOT/"tools"/d) for d in ("sr_runtime_observer", "hosted_synthetic")))
        p = subprocess.run([sys.executable, "-B", "-c", script], env=env, capture_output=True,
                           text=True, timeout=6)
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(p.stdout, "kernel subreaper cases verified\n")

    def test_actions_matrix_is_owner_gated_and_never_builds_port_or_uploads(self):
        path = hosted.ROOT/".github/workflows/manual-opening-draft.yml"
        text = path.read_text(encoding="utf-8")
        conditions = {line.strip() for line in text.splitlines() if line.strip().startswith("if:")}
        real = next(c for c in conditions if "inputs.mode == 'real'" in c)
        for gate in ("github.repository == 'SMlc666/urgal'", "github.ref == 'refs/heads/main'",
                     "github.actor == github.repository_owner", "github.triggering_actor == github.repository_owner",
                     "|| inputs.mode == 'original-diagnostic-matrix'", "|| inputs.mode == 'original-fps-matrix'"):
            self.assertIn(gate, real)
        self.assertIn("environment: first-opening-approved", text)
        self.assertIn("group: approved-first-opening\n  cancel-in-progress: false", text)
        self.assertIn("surface-virtual-windowed-large, original-diagnostic-matrix, original-fps-matrix]", text)
        for name in ("Install pinned Godot and prepare the asset-free port", "Upload encrypted opening evidence"):
            condition = text.split("- name: " + name, 1)[1].splitlines()[1]
            for mode in ("original-diagnostic-matrix", "original-fps-matrix"):
                self.assertIn(f"inputs.mode != '{mode}'", condition)
        self.assertIn('"$OPENING_MODE" != "original-diagnostic-matrix" && "$OPENING_MODE" != "original-fps-matrix" && -f',
                      text)


if __name__ == "__main__":
    unittest.main()
