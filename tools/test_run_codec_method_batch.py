"""Generated Linux process controls for the codec method worker gate."""
import os
from pathlib import Path
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory
import time
import unittest

HELPER = Path(__file__).with_name("run_codec_method_batch.py").resolve()
FIXTURE = r'''
import os
from pathlib import Path
import subprocess
import sys
import time
import unittest
root = Path(os.environ["CODEC_BATCH_TEST_ROOT"])
class Cases(unittest.TestCase):
    def barrier(self, name, other):
        (root/name).write_text(os.environ["HOME"])
        end = time.monotonic()+5
        while not (root/other).exists() and time.monotonic()<end: time.sleep(.02)
        self.assertTrue((root/other).exists())
        self.assertNotEqual(os.environ["HOME"], (root/other).read_text())
        for key in ("HOME", "TMPDIR", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_CONFIG_HOME", "XDG_STATE_HOME"):
            self.assertTrue(Path(os.environ[key]).is_dir())
    def test_a(self): self.barrier("a", "b")
    def test_b(self): self.barrier("b", "a")
    def test_c(self): self.assertTrue((root/"a").exists())
    def spawn_marker(self, escaped=False, lifetime=15):
        ready = root/"ready"
        program = (
            "import pathlib,signal,sys,time\n"
            "signal.signal(signal.SIGTERM,signal.SIG_IGN)\n"
            "pathlib.Path(sys.argv[1]).touch()\n"
            "end=time.monotonic()+float(sys.argv[2])\n"
            "while time.monotonic()<end and not pathlib.Path(sys.argv[3]).exists(): time.sleep(.05)\n"
        )
        child = subprocess.Popen([sys.executable, "-c", program,
            str(ready), str(lifetime), str(root/"release")], **({"process_group": 0} if escaped else {}))
        end = time.monotonic()+5
        while not ready.exists() and time.monotonic()<end: time.sleep(.02)
        self.assertTrue(ready.exists())
        pid, group, session = child.pid, os.getpgid(child.pid), os.getsid(child.pid)
        self.assertEqual(session, os.getsid(0))
        self.assertEqual(os.getpgid(0), os.getsid(0))
        self.assertEqual(group, pid if escaped else session)
        (root/"child").write_text(f"{pid} {group} {session}")
    def test_fail(self):
        end=time.monotonic()+5
        while not (root/"child").exists() and time.monotonic()<end: time.sleep(.02)
        self.assertTrue((root/"child").exists())
        self.fail("expected scheduler refusal")
    def test_block(self):
        self.spawn_marker()
        time.sleep(15)
    def test_dangling(self):
        self.spawn_marker()
    def test_other_group(self):
        self.spawn_marker(escaped=True, lifetime=30)
    def test_never(self): (root/"unexpected").touch()
    @unittest.skip("expected scheduler refusal")
    def test_skip(self): pass
    def test_timeout(self): time.sleep(15)
'''


@unittest.skipUnless(sys.platform.startswith("linux"), "Linux-only codec worker")
class CodecMethodBatchTests(unittest.TestCase):
    def setUp(self):
        self.tmp = TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.addCleanup(self.release_fixture)
        (self.root/"test_codec_worker_fixture.py").write_text(FIXTURE)
        self.env = {**os.environ, "CODEC_BATCH_TEST_ROOT": str(self.root),
                    "PYTHONPATH": os.pathsep.join((str(self.root), str(HELPER.parent)))}

    def spawn(self, *names, seconds=120):
        # The internal API admits a one-second generated timeout control; the
        # shipped CLI exposes only its two unchanged production deadlines.
        if seconds == 1:
            argv = [sys.executable, "-B", "-c",
                    "import sys; from pathlib import Path; from run_codec_method_batch import execute; "
                    "raise SystemExit(execute(sys.stdin.read().splitlines(),Path(sys.argv[1]),1))",
                    str(self.root/"batch")]
        else:
            argv = [sys.executable, "-B", str(HELPER), str(self.root/"batch"), str(seconds)]
        child = subprocess.Popen(argv, env=self.env, stdin=subprocess.PIPE,
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.addCleanup(self.reap, child)
        child.stdin.write("".join(f"test_codec_worker_fixture.Cases.test_{n}\n" for n in names).encode())
        child.stdin.close()
        child.stdin = None
        return child

    @staticmethod
    def reap(child):
        if child.poll() is None:
            child.terminate()
            try:
                child.communicate(timeout=20)
            except subprocess.TimeoutExpired:
                child.kill()
                child.communicate(timeout=5)
                raise

    def release_fixture(self):
        # Even a failing assertion or broken candidate must release the
        # finite synthetic child before removing its private test directory.
        (self.root/"release").touch()
        marker = self.root/"child"
        if marker.exists():
            _, group, session = map(int, marker.read_text().split())
            self.child_closed(escaped=group != session)

    def run_batch(self, *names, seconds=120):
        child = self.spawn(*names, seconds=seconds)
        output, _ = child.communicate(timeout=25)
        return child.returncode, output

    def child_closed(self, escaped=False):
        marker = self.root/"child"
        self.assertTrue(marker.exists())
        pid, group, session = map(int, marker.read_text().split())
        self.assertEqual(group, pid if escaped else session)
        end = time.monotonic()+4
        while True:
            try:
                fields = Path(f"/proc/{pid}/stat").read_text().split(") ",1)[1].split()
            except FileNotFoundError:
                return
            # The fixture may already be gone and PID reused. Never signal it.
            if fields[0] in ("Z","X") or (int(fields[2]),int(fields[3])) != (group,session):
                return
            if time.monotonic() >= end:
                self.fail("synthetic owned child remains live")
            time.sleep(.02)

    def test_two_workers_complete_unique_methods_with_private_state(self):
        code, output = self.run_batch("a", "b", "c")
        self.assertEqual(code, 0, output)
        self.assertEqual(output.count(b"status=pass"), 3)
        self.assertIn(b"PASS codec method batch: methods=3 workers=2", output)

    def test_duplicate_methods_are_refused(self):
        code, output = self.run_batch("a", "a")
        self.assertNotEqual(code, 0, output)
        self.assertFalse((self.root/"batch").exists())

    def test_failure_cancels_owned_child_and_stops_new_methods(self):
        code, output = self.run_batch("fail", "block", "never")
        self.assertEqual(code, 1, output)
        self.assertIn(b"failed_or_cancelled", output)
        self.assertFalse((self.root/"unexpected").exists())
        self.child_closed()

    def test_successful_unittest_with_dangling_child_is_refused_and_cleaned(self):
        code, output = self.run_batch("dangling")
        self.assertEqual(code, 1, output)
        self.assertIn(b"owned session did not close", output)
        self.assertIn(b"\nOK\n", output)
        self.assertNotIn(b"status=pass", output)
        self.child_closed()

    def test_different_group_in_same_session_never_claims_cleanup(self):
        try:
            code, output = self.run_batch("other_group")
            self.assertNotEqual(code, 0, output)
            self.assertIn(b"owned session did not close", output)
            self.assertIn(b"codec worker process cleanup failed", output)
            self.assertNotIn(b"status=pass", output)
        finally:
            # Release only our synthetic other-group fixture; never signal a
            # potentially reused group id to make the test pass.
            (self.root/"release").touch()
        self.child_closed(escaped=True)

    def test_skip_is_not_an_accepted_method(self):
        code, output = self.run_batch("skip")
        self.assertEqual(code, 1, output)
        self.assertIn(b"OK (skipped=1)", output)
        self.assertNotIn(b"status=pass", output)

    def test_timeout_preserves_exit_code(self):
        code, output = self.run_batch("timeout", seconds=1)
        self.assertEqual(code, 124, output)

    def test_external_term_cancels_owned_group(self):
        child = self.spawn("block")
        end=time.monotonic()+5
        while not (self.root/"child").exists() and time.monotonic()<end: time.sleep(.02)
        self.assertTrue((self.root/"child").exists())
        child.send_signal(signal.SIGTERM)
        output, _ = child.communicate(timeout=20)
        self.assertEqual(child.returncode, 143, output)
        self.child_closed()


if __name__ == "__main__":
    unittest.main()
