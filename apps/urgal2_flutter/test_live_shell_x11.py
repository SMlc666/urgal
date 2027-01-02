"""Generated XWD parser controls, not an actual window test."""
import contextlib
import io
import os
from pathlib import Path
import signal
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
import live_shell_x11
from live_shell_x11 import (RED, GREEN, colors_from_xwd, OwnedGroups,
                            owned_members, native_argv, Shell)


def image(left, right, byte_order=0, bpp=32, *, masks=(0xff0000, 0xff00, 0xff)):
    width = height = 32
    stride = width * (bpp // 8)
    header = [100, 7, 2, 24, width, height, 0, byte_order, 32, 0, 32,
              bpp, stride, 4, *masks, 8, 256, 0, width, height, 0, 0, 0]
    order = "little" if byte_order == 0 else "big"
    def pixel(color):
        return ((color[0] << 16) | (color[1] << 8) | color[2]).to_bytes(bpp // 8, order)
    row = (pixel(left) * (width // 2)) + (pixel(right) * (width // 2))
    return struct.pack(">25I", *header) + row * height


class CaptureParser(unittest.TestCase):
    def test_endianness_and_bpp(self):
        for order in (0, 1):
            for bpp in (24, 32):
                for left, right in ((GREEN, RED), (RED, GREEN)):
                    self.assertEqual(colors_from_xwd(image(left, right, order, bpp)), (left, right))

    def test_bounds_and_format_refusal(self):
        raw = image(GREEN, RED)
        for corrupt in (raw[:99], raw[:-1], raw + b'0', image(GREEN, RED, masks=(0xff, 0xff00, 0xff0000))):
            self.assertIsNone(colors_from_xwd(corrupt))

    def test_nonuniform_generated_sample_refusal(self):
        raw = bytearray(image(GREEN, RED))
        # Center of the left 3x3 sample; no generic image matching fallback.
        raw[100 + (16 * 32 + 8) * 4:100 + (16 * 32 + 8) * 4 + 4] = b'\0\0\0\0'
        self.assertIsNone(colors_from_xwd(raw))


class NativeChoice(unittest.TestCase):
    def test_exact_generated_args_and_unknown_refusal(self):
        executable=Path('/generated/native-player')
        for engine,flag in [('demo',b'--generated'),('siglus',b'--generated-siglus'),('ethornell',b'--generated-ethornell'),('entis',b'--generated-entis')]:
            self.assertEqual(native_argv(executable,17,engine),[b'/generated/native-player',b'window-player',b'--session-id',b'17',flag])
        with self.assertRaises(RuntimeError):
            native_argv(executable,17,'--arbitrary')

    def test_reuses_exact_native_entis_pixel_witness(self):
        witness = live_shell_x11.entis_witness()
        frames = [witness.expected_pixels(320, 240, stage) for stage in (0,1,2)]
        self.assertEqual(len(set(frames)), 3)
        for stage,frame in enumerate(frames):
            self.assertEqual(len(frame), 320 * 240 * 3)
            self.assertEqual(frame[:3], b'\0\0\0')
            center = (120 * 320 + 160) * 3
            self.assertEqual(frame[center:center+3], bytes(((144,48,32),(48,96,96),(64,112,96))[stage]))


class HistoryWitness(unittest.TestCase):
    def test_inactive_history_bytes_include_absence_and_detect_rewrite(self):
        with tempfile.TemporaryDirectory() as directory:
            paths = live_shell_x11.history_paths(Path(directory))
            self.assertEqual(set(paths), {"demo", "hy", "siglus", "ethornell", "entis"})
            paths["demo"].write_bytes(b'{"completedSessions":2}')
            before = live_shell_x11.history_snapshot(paths, "entis")
            self.assertEqual(before, {
                "demo": b'{"completedSessions":2}',
                "hy": None, "siglus": None, "ethornell": None,
            })
            # Active history is excluded; same-count inactive rewrite is not.
            paths["entis"].write_bytes(b"active completion")
            self.assertEqual(live_shell_x11.history_snapshot(paths, "entis"), before)
            paths["demo"].write_bytes(b'{ "completedSessions":2 }')
            self.assertNotEqual(live_shell_x11.history_snapshot(paths, "entis"), before)
            paths["demo"].write_bytes(before["demo"])
            paths["hy"].write_bytes(b"")
            self.assertNotEqual(live_shell_x11.history_snapshot(paths, "entis"), before)


class ShellRetirement(unittest.TestCase):
    def test_actual_clean_nonzero_and_signal_exits(self):
        for action, expected in (
            ("sys.exit(0)", None),
            ("sys.exit(17)", r"phase=reopened-shelf .*exit=17 signal=-"),
            ("os.kill(os.getpid(), signal.SIGTERM)",
             r"phase=reopened-shelf .*exit=-15 signal=SIGTERM"),
        ):
            with self.subTest(action=action), tempfile.TemporaryDirectory() as directory:
                exe = Path(directory) / "generated-shell"
                exe.write_text(
                    f"#!{sys.executable}\nimport os, signal, sys\n"
                    "print('SHELL/1 LIBRARY 2', flush=True)\n"
                    "print('generated diagnostic', file=sys.stderr, flush=True)\n"
                    f"{action}\n"
                )
                exe.chmod(0o700)
                groups = OwnedGroups()
                shell = Shell(exe, dict(os.environ), groups)
                try:
                    if expected is None:
                        shell._wait_retired("reopened-shelf")
                    else:
                        with self.assertRaisesRegex(RuntimeError, expected + r".*LIBRARY 2"):
                            shell._wait_retired("reopened-shelf")
                    self.assertEqual(shell.stderr_tail, b"generated diagnostic\n")
                    self.assertFalse(any(t.is_alive() for t in shell.threads))
                finally:
                    groups.cleanup()
                    for pipe in (shell.proc.stdout, shell.proc.stderr):
                        assert pipe is not None
                        pipe.close()

    def test_sigsegv_retirement_includes_timings_and_bounded_stderr_tail(self):
        with tempfile.TemporaryDirectory() as directory:
            exe = Path(directory) / "generated-shell"
            exe.write_text(
                f"#!{sys.executable}\nimport os, resource, signal, sys\n"
                "resource.setrlimit(resource.RLIMIT_CORE, (0, 0))\n"
                "print('SHELL/1 LIBRARY 2', flush=True)\n"
                "sys.stderr.buffer.write(b'X' * 5000 + b'\\xffSIGSEGV_TAIL_MARKER\\n')\n"
                "sys.stderr.buffer.flush()\n"
                "os.kill(os.getpid(), signal.SIGSEGV)\n"
            )
            exe.chmod(0o700)
            groups = OwnedGroups()
            shell = Shell(exe, dict(os.environ), groups)
            try:
                with self.assertRaisesRegex(
                    RuntimeError,
                    r"shell unclean exit: phase=reopened-shelf pid=\d+ exit=-11 "
                    r"signal=SIGSEGV elapsed_s=\d+\.\d{3} wait_s=\d+\.\d{3} "
                    r".*last_receipts=\['SHELL/1 LIBRARY 2'\] "
                    r".*stderr_tail='.*SIGSEGV_TAIL_MARKER\\n'",
                ) as caught:
                    shell._wait_retired("reopened-shelf")
                message = str(caught.exception)
                self.assertEqual(len(shell.stderr_tail), 4096)
                self.assertLessEqual(message.count("X"), 4096)
                self.assertIn("\ufffdSIGSEGV_TAIL_MARKER", message)
                self.assertFalse(any(t.is_alive() for t in shell.threads))
                captured = io.StringIO()
                with contextlib.redirect_stderr(captured):
                    shell.emit_stderr()
                    shell.emit_stderr()
                self.assertEqual(captured.getvalue().count("SIGSEGV_TAIL_MARKER"), 1)
                self.assertIn("\ufffdSIGSEGV_TAIL_MARKER", captured.getvalue())
            finally:
                groups.cleanup()
                for pipe in (shell.proc.stdout, shell.proc.stderr):
                    assert pipe is not None
                    pipe.close()

    def test_wait_retired_timeout_includes_timings_and_stderr_tail(self):
        with tempfile.TemporaryDirectory() as directory:
            exe = Path(directory) / "generated-shell"
            exe.write_text(
                f"#!{sys.executable}\nimport sys, time\n"
                "print('TIMEOUT_TAIL_MARKER', file=sys.stderr, flush=True)\n"
                "time.sleep(60)\n"
            )
            exe.chmod(0o700)
            groups = OwnedGroups()
            shell = Shell(exe, dict(os.environ), groups)
            try:
                live_shell_x11.poll(lambda: b"TIMEOUT_TAIL_MARKER" in shell.stderr_tail,
                                    "stderr marker", 5)
                with mock.patch.object(
                    shell.proc, "wait",
                    side_effect=subprocess.TimeoutExpired(cmd=str(exe), timeout=10),
                ):
                    with self.assertRaisesRegex(
                        RuntimeError,
                        r"shell retirement timeout: phase=reopened-shelf pid=\d+ exit=None "
                        r"signal=- elapsed_s=\d+\.\d{3} wait_s=\d+\.\d{3} "
                        r".*stderr_tail='.*TIMEOUT_TAIL_MARKER\\n'",
                    ):
                        shell._wait_retired("reopened-shelf")
            finally:
                groups.cleanup()
                for thread in shell.threads:
                    thread.join(timeout=2)
                for pipe in (shell.proc.stdout, shell.proc.stderr):
                    assert pipe is not None
                    pipe.close()

    def test_retire_when_already_exited_includes_timings_and_stderr_tail(self):
        with tempfile.TemporaryDirectory() as directory:
            exe = Path(directory) / "generated-shell"
            exe.write_text(
                f"#!{sys.executable}\nimport os, resource, signal, sys\n"
                "resource.setrlimit(resource.RLIMIT_CORE, (0, 0))\n"
                "print('EARLY_CRASH_MARKER', file=sys.stderr, flush=True)\n"
                "os.kill(os.getpid(), signal.SIGSEGV)\n"
            )
            exe.chmod(0o700)
            groups = OwnedGroups()
            shell = Shell(exe, dict(os.environ), groups)
            try:
                self.assertEqual(shell.proc.wait(timeout=5), -signal.SIGSEGV)
                with mock.patch.object(live_shell_x11, "associated_window"):
                    with self.assertRaisesRegex(
                        RuntimeError,
                        r"shell exited before retirement: phase=reopened-shelf pid=\d+ "
                        r"exit=-11 signal=SIGSEGV elapsed_s=\d+\.\d{3} wait_s=- "
                        r".*stderr_tail='.*EARLY_CRASH_MARKER\\n'",
                    ):
                        shell.retire("12345", "reopened-shelf")
            finally:
                groups.cleanup()
                for thread in shell.threads:
                    thread.join(timeout=2)
                for pipe in (shell.proc.stdout, shell.proc.stderr):
                    assert pipe is not None
                    pipe.close()

    def test_retirement_input_failure_keeps_x11_error_and_shell_diagnostic(self):
        shell = Shell.__new__(Shell)
        shell.proc = mock.Mock(pid=123)
        shell.proc.poll.side_effect = [None, -signal.SIGSEGV]
        shell.threads = [mock.Mock(), mock.Mock()]
        shell._retirement_diagnostic = mock.Mock(return_value="phase=reopened-shelf signal=SIGSEGV")
        shell._wait_retired = mock.Mock()
        error = subprocess.CalledProcessError(1, ["xdotool", "key"])
        with mock.patch.object(live_shell_x11, "associated_window"), mock.patch.object(
            live_shell_x11, "key", side_effect=error
        ) as send_key:
            with self.assertRaisesRegex(
                RuntimeError, "shell retirement input failed: phase=reopened-shelf signal=SIGSEGV"
            ) as caught:
                shell.retire("12345", "reopened-shelf")
        self.assertIs(caught.exception.__cause__, error)
        send_key.assert_called_once_with("12345", "alt+F4")
        shell.threads[1].join.assert_called_once_with(timeout=1)
        shell._wait_retired.assert_not_called()


class OwnedCleanup(unittest.TestCase):
    def test_crashed_shell_reaps_orphan_but_not_unrelated_child(self):
        groups = OwnedGroups()
        unrelated = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(60)'],
                                     start_new_session=True)
        group = None
        try:
            # This owned leader exits while its own generated child is alive.
            group = groups.spawn([sys.executable, '-c',
                'import subprocess,sys; p=subprocess.Popen([sys.executable,"-c","import time; time.sleep(60)"], '
                'stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL); print(p.pid,flush=True)'],
                stdout=subprocess.PIPE)
            assert group.proc.stdout is not None
            child_pid = int(group.proc.stdout.readline())
            self.assertEqual(group.proc.wait(timeout=2), 0)
            self.assertIn(child_pid, owned_members(group.session_id))
            self.assertEqual(group.cleanup(), 1)
            self.assertFalse(owned_members(group.session_id))
            self.assertIsNone(unrelated.poll())
            with self.assertRaises(ProcessLookupError):
                os.pidfd_open(child_pid)
        finally:
            groups.cleanup()
            if group is not None and group.proc.stdout is not None:
                group.proc.stdout.close()
            unrelated.terminate()
            unrelated.wait(timeout=2)

    def test_actual_sigterm_unwinds_owned_group(self):
        groups = OwnedGroups()
        group = groups.spawn([sys.executable, '-c', 'import time; time.sleep(60)'])
        prior = signal.signal(signal.SIGTERM, groups.interrupt)
        try:
            with self.assertRaises(InterruptedError):
                try:
                    os.kill(os.getpid(), signal.SIGTERM)
                finally:
                    groups.cleanup()
            self.assertEqual(group.proc.poll(), -signal.SIGKILL)
            self.assertFalse(owned_members(group.session_id))
        finally:
            signal.signal(signal.SIGTERM, prior)
            groups.cleanup()

    def test_interrupt_during_spawn_registration_still_cleans(self):
        groups = OwnedGroups()
        groups.spawning = True
        groups.interrupt(signal.SIGTERM, None)
        with self.assertRaises(InterruptedError):
            groups.spawn([sys.executable, '-c', 'import time; time.sleep(60)'])
        self.assertEqual(len(groups.groups), 1)
        group = groups.groups[0]
        groups.cleanup()
        self.assertEqual(group.proc.poll(), -signal.SIGKILL)
        self.assertFalse(owned_members(group.session_id))


if __name__ == '__main__':
    unittest.main()
