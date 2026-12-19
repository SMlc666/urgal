"""Generated child + file identities; no Wine or X server launched."""
from contextlib import contextmanager, redirect_stdout
import io
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import observe as obs


class PrivateLeaseTest(unittest.TestCase):
    def setUp(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        auth = root / "authority"
        auth.mkdir(mode=0o700)
        self.cookie = auth / "cookie"
        self.cookie.touch(mode=0o600)
        self.lock = root / "l"
        self.address = root / "s"
        # Exercise real identity changes even in executors that deny
        # creating AF_UNIX sockets. Only the fixture's socket type is modeled.
        self.address.touch()
        self.proc = subprocess.Popen(["sleep", "60"])
        self.addCleanup(self.reap)
        self.lock.write_text(str(self.proc.pid), encoding="ascii")
        self.enterContext(patch.dict(os.environ, DISPLAY=":999", XAUTHORITY=str(self.cookie)))
        with patch.object(obs.stat, "S_ISSOCK", obs.stat.S_ISREG):
            self.lease = obs._DisplayLease(self.proc, ":999", self.cookie, self.lock, self.address)

    def reap(self):
        self.proc.kill()
        self.proc.wait(timeout=2)

    def test_display_switch_permanently_revokes(self):
        self.assertTrue(self.lease.live())
        with patch.dict(os.environ, DISPLAY=":998"):
            self.assertFalse(self.lease.live())
        self.assertFalse(self.lease.live())

    def test_cookie_switch_permanently_revokes(self):
        self.assertTrue(self.lease.live())
        with patch.dict(os.environ, XAUTHORITY=str(self.lock)):
            self.assertFalse(self.lease.live())
        self.assertFalse(self.lease.live())

    def test_explicit_revoke(self):
        self.assertTrue(self.lease.live())
        self.lease._revoke()
        self.assertFalse(self.lease.live())

    def test_socket_replacement(self):
        self.address.rename(self.address.with_suffix(".old"))
        self.address.touch()
        self.assertFalse(self.lease.live())

    def test_unmodeled_regular_file_is_never_admitted_as_socket(self):
        with self.assertRaisesRegex(ValueError, "type or owner"):
            obs._DisplayLease(self.proc, ":999", self.cookie, self.lock, self.address)

    def test_cookie_in_place_rewrite_is_not_the_authenticated_cookie(self):
        self.cookie.write_bytes(b"replacement")
        self.assertFalse(self.lease.live())

    def test_lock_rewrite_preserves_owner_but_invalidates_lease(self):
        self.lock.write_text(str(self.proc.pid + 1), encoding="ascii")
        self.assertFalse(self.lease.live())

    def test_zombie_is_not_live_and_predicate_does_not_reap_it(self):
        self.proc.kill()
        os.waitid(os.P_PID, self.proc.pid, os.WEXITED | os.WNOWAIT)
        self.assertFalse(self.lease.live())
        result = os.waitid(os.P_PID, self.proc.pid, os.WEXITED | os.WNOWAIT)
        self.assertEqual(result.si_pid, self.proc.pid)


class GeneratedLeaseReceiptTest(unittest.TestCase):
    def observe(self, mode):
        output = Path(self.enterContext(tempfile.TemporaryDirectory())) / "generated"
        live = {"value": False}
        lines = io.StringIO()

        def expected_handoff():
            return None

        @contextmanager
        def display(run, depth, *, private_lease, role_handoff):
            self.assertEqual((run, depth), (output.parent, 16))
            self.assertTrue(role_handoff)
            live["value"] = True
            private_lease(lambda: live["value"])
            try:
                yield expected_handoff
            finally:
                live["value"] = mode == "survives_teardown"
            if mode == "cleanup_failed":
                raise RuntimeError("cleanup failed")

        def sample(*args, handoff):
            self.assertIs(handoff, expected_handoff)
            if mode == "lost_during_sample":
                live["value"] = False
            return ("fixed generated row",)

        with (patch.object(obs.signal, "signal"), patch.object(obs.signal, "alarm"),
              patch.object(obs, "isolated_display", display), patch.object(obs, "sample", sample),
              redirect_stdout(lines)):
            if mode == "positive":
                obs.main(output, 16, "godot", "probe", "fixture")
                self.assertEqual(output.read_text(), "fixed generated row\n")
                self.assertIn("GENERATED_PRIVATE_XVFB_LEASE=VERIFIED_AND_REVOKED", lines.getvalue())
            else:
                with self.assertRaises(RuntimeError):
                    obs.main(output, 16, "godot", "probe", "fixture")
                self.assertFalse(output.exists())
                self.assertNotIn("GENERATED_PRIVATE_XVFB_LEASE=VERIFIED_AND_REVOKED", lines.getvalue())

    def test_only_live_then_disposed_is_reported(self):
        for mode in ("positive", "lost_during_sample", "survives_teardown", "cleanup_failed"):
            with self.subTest(mode=mode):
                self.observe(mode)


if __name__ == "__main__":
    unittest.main()
