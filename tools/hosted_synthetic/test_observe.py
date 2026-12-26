"""Offline assertions for public witnesses; no Wine or X server launches."""
import contextlib
import io
import os
import re
import select
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

import observe as obs


class ComparatorTests(unittest.TestCase):
    def test_omitted_intermediate_is_detected_despite_equal_endpoints(self):
        self.assertEqual(obs.divergences(obs.EXPECTED, obs.EXPECTED, 0), [])
        self.assertEqual(obs.divergences(obs.OMITTED, obs.EXPECTED, 10), ["wipe"])

    def test_wrong_order_and_wrong_mixed_color_are_not_equivalent(self):
        wrong_order = (*obs.EXPECTED[:1], obs.EXPECTED[2], obs.EXPECTED[1], *obs.EXPECTED[3:])
        uniform_fade = (*obs.EXPECTED[:3], ((108, 62, 32),) * 4, obs.EXPECTED[4])
        self.assertEqual(obs.divergences(wrong_order, obs.EXPECTED, 10), ["Wait0", "heartbeat"])
        self.assertEqual(obs.divergences(uniform_fade, obs.EXPECTED, 10), ["wipe"])

    def test_missing_or_malformed_samples_fail(self):
        with self.assertRaises(ValueError):
            obs.divergences(obs.EXPECTED[:4], obs.EXPECTED, 8)
        self.assertFalse(obs.close(((1, 2),), ((1, 2, 3),), 8))
        self.assertFalse(obs.close((), ((1, 2, 3),), 8))

    def test_rgb565_quantization_not_a_missing_phase(self):
        def packed(channel, steps):
            return ((channel * steps // 255) * 255 + steps // 2) // steps
        observed = tuple(tuple(tuple(packed(c, n) for c, n in zip(pixel, (31, 63, 31)))
                               for pixel in phase) for phase in obs.EXPECTED)
        self.assertEqual(obs.divergences(observed, obs.EXPECTED, 8), [])


class ShutdownTests(unittest.TestCase):
    def test_private_wineserver_wait_is_mandatory_even_if_stop_returns_nonzero(self):
        prefix = Path("/synthetic/private-prefix")
        for wait, expected in [(0, []), (1, ["private wineserver -w returned nonzero"])]:
            with self.subTest(wait=wait), patch.object(obs.subprocess, "run", side_effect=[
                    subprocess.CompletedProcess(["wineserver", "-k"], 1),
                    subprocess.CompletedProcess(["wineserver", "-w"], wait),
            ]) as run:
                self.assertEqual(obs.wine_cleanup(prefix), expected)
                self.assertEqual([c.args[0] for c in run.call_args_list],
                                 [["wineserver", "-k"], ["wineserver", "-w"]])
                self.assertTrue(all(c.kwargs["env"]["WINEPREFIX"] == str(prefix)
                                    for c in run.call_args_list))

    def test_role_handoff_stops_then_joins_only_the_live_owned_prefix(self):
        with tempfile.TemporaryDirectory() as temp:
            prefix = Path(temp) / "private-prefix"
            prefix.mkdir(mode=0o700)
            registry = prefix / "system.reg"
            expected = b"WINE REGISTRY Version 2\n;; fake\n\n#arch=win32\n"
            registry.write_bytes(expected)
            stamp = prefix.stat(follow_symlinks=False)
            for stop_rc, wait_rc in ((0, 0), (1, 0), (0, 1)):
                with self.subTest(stop=stop_rc, wait=wait_rc), \
                        patch.dict(obs.os.environ, {"WINEPREFIX": str(prefix)}), \
                        patch.object(obs.subprocess, "run", side_effect=[
                            subprocess.CompletedProcess(["wineserver", "-k"], stop_rc),
                            subprocess.CompletedProcess(["wineserver", "-w"], wait_rc),
                        ]) as run:
                    if wait_rc:
                        with self.assertRaisesRegex(RuntimeError, "handoff failed"):
                            obs.join_wine_role_server(prefix, stamp)
                    else:
                        obs.join_wine_role_server(prefix, stamp)
                    self.assertEqual([c.args[0] for c in run.call_args_list],
                                     [["wineserver", "-k"], ["wineserver", "-w"]])
                    for command in run.call_args_list:
                        self.assertEqual(command.kwargs["env"]["WINEPREFIX"], str(prefix))
                        self.assertEqual(command.kwargs["timeout"], 10)
                    self.assertEqual(registry.read_bytes(), expected)

    def test_role_handoff_rejects_ambient_replaced_and_lost_prefix(self):
        with tempfile.TemporaryDirectory() as temp:
            prefix = Path(temp) / "private-prefix"
            prefix.mkdir(mode=0o700)
            stamp = prefix.stat(follow_symlinks=False)
            with patch.dict(obs.os.environ, {"WINEPREFIX": str(Path(temp) / "ambient")}), \
                    patch.object(obs, "wine_cleanup") as stop:
                with self.assertRaisesRegex(RuntimeError, "active prefix"):
                    obs.join_wine_role_server(prefix, stamp)
            stop.assert_not_called()
            with patch.dict(obs.os.environ, {"WINEPREFIX": str(prefix)}), \
                    patch.object(obs, "wine_cleanup") as stop:
                with self.assertRaisesRegex(RuntimeError, "lost the committed"):
                    obs.join_wine_role_server(prefix, stamp)
                stop.assert_not_called()
                prefix.rename(Path(temp) / "old-prefix")
                prefix.mkdir(mode=0o700)
                with self.assertRaisesRegex(RuntimeError, "original owned private directory"):
                    obs.join_wine_role_server(prefix, stamp)
                stop.assert_not_called()

    def test_role_handoff_revalidates_the_registry_after_join(self):
        with tempfile.TemporaryDirectory() as temp:
            prefix = Path(temp)
            registry = prefix / "system.reg"
            registry.write_bytes(b"WINE REGISTRY Version 2\n;; fake\n\n#arch=win32\n")
            stamp = prefix.stat(follow_symlinks=False)

            def lose_registry(selected):
                self.assertEqual(selected, prefix)
                registry.unlink()
                return []

            with patch.dict(obs.os.environ, {"WINEPREFIX": str(prefix)}), \
                    patch.object(obs, "wine_cleanup", side_effect=lose_registry):
                with self.assertRaisesRegex(RuntimeError, "lost the committed"):
                    obs.join_wine_role_server(prefix, stamp)

    def test_cleanup_fault_fails_success_but_preserves_primary_fault(self):
        auth = Path("/synthetic/private-auth")
        process = Mock()
        process.poll.return_value = 0
        for primary in (None, RuntimeError("primary pixel comparison mismatch")):
            with self.subTest(primary=primary), \
                    patch.object(obs, "wine_cleanup", return_value=["private wait failed"]), \
                    patch.object(obs, "wait_xvfb") as owned_wait, \
                    patch.object(obs.os.path, "lexists", side_effect=lambda path: str(path) != str(auth)), \
                    patch.object(obs.shutil, "rmtree") as cleanup, \
                    contextlib.redirect_stderr(io.StringIO()) as err:
                if primary is None:
                    with self.assertRaisesRegex(RuntimeError, "private wait failed; Xvfb socket or PID lock"):
                        obs.finish_display(None, process, 456, auth, Path("/test"))
                else:
                    def fail_and_clean():
                        try:
                            raise primary
                        finally:
                            obs.finish_display(primary, process, 456, auth, Path("/test"))
                    with self.assertRaisesRegex(RuntimeError, "primary pixel comparison mismatch") as caught:
                        fail_and_clean()
                    self.assertIs(caught.exception, primary)
                    self.assertIn("Additional synthetic cleanup failure: private wait failed", err.getvalue())
                owned_wait.assert_called_once_with(process)
                cleanup.assert_called_once_with(auth)

    def test_only_the_recorded_child_receives_shutdown(self):
        process = Mock()
        process.poll.return_value = None
        process.wait.side_effect = [subprocess.TimeoutExpired("Xvfb", 4), 0]
        obs.wait_xvfb(process)
        process.terminate.assert_called_once_with()
        process.kill.assert_called_once_with()
        self.assertEqual([c.kwargs["timeout"] for c in process.wait.call_args_list], [4, 3])

    def test_failed_cleanup_cannot_emit_a_success_witness(self):
        @contextlib.contextmanager
        def bad_cleanup(*args, **kwargs):
            yield
            raise RuntimeError("failed cleanup")

        with patch.object(obs, "isolated_display", bad_cleanup), \
                patch.object(obs, "sample", return_value=["output"]), \
                patch.object(obs.signal, "signal"), patch.object(obs.signal, "alarm") as alarm, \
                patch.object(Path, "write_text") as write:
            with self.assertRaisesRegex(RuntimeError, "failed cleanup"):
                obs.main("/synthetic/output", 24, "godot", "probe", "fixture")
            write.assert_not_called()
            self.assertEqual([c.args for c in alarm.call_args_list], [(86,), (0,)])


class Win32RoleOrderTests(unittest.TestCase):
    def test_crossover_keeps_both_oracles_roles_and_canonical_results(self):
        run = Path("synthetic")
        for order, roles in (("normal-first", ["win32", "win32-omit"]),
                             ("omit-first", ["win32-omit", "win32"])):
            for depth in (16, 24):
                events = []

                def collect_sample(*args):
                    events.append(args[-1])
                    return args[3]

                with self.subTest(order=order, depth=depth), \
                        patch.object(obs, "enable_subreaper") as subreaper, \
                        patch.object(obs, "collect", side_effect=collect_sample) as collect, \
                        contextlib.redirect_stdout(io.StringIO()) as log:
                    lines = obs.sample(depth, "godot", "probe", "fixture", run, order,
                                       handoff=lambda: events.append("joined"))
                self.assertEqual(events, [roles[0], "joined", roles[1]] + (["godot"] if depth == 24 else []))
                self.assertEqual([c.args[-1] for c in collect.call_args_list],
                                 roles + (["godot"] if depth == 24 else []))
                for c in collect.call_args_list[:2]:
                    role = c.args[-1]
                    omitted = role == "win32-omit"
                    self.assertEqual(c.args,
                                     (["wine", "fixture", "omit-reveal"] if omitted else ["wine", "fixture"],
                                      "Urgal Synthetic Win32", "probe",
                                      obs.OMITTED if omitted else obs.EXPECTED, 8, run, depth, role))
                if depth == 24:
                    self.assertEqual(collect.call_args.args[1:],
                                     (obs.GODOT_X11_TITLE, "probe", obs.EXPECTED, 2, run, depth, "godot"))
                self.assertEqual(lines[:3], [f"depth={depth}", f"win32={obs.EXPECTED}",
                                             f"win32_omit={obs.OMITTED}"])
                self.assertEqual(lines[3:], [f"godot={obs.EXPECTED}"] if depth == 24 else [])
                self.assertEqual(log.getvalue().splitlines(),
                                 [f"depth{depth}: Win32 role order {' then '.join(roles)}",
                                  f"depth{depth}: private Wine server joined after {roles[0]} before {roles[1]}"])
                subreaper.assert_called_once_with()

    def test_order_cannot_admit_an_omission_that_paints_the_wipe(self):
        for order in obs.WIN32_ROLE_ORDERS:
            with self.subTest(order=order), \
                    patch.object(obs, "enable_subreaper"), \
                    patch.object(obs, "collect", return_value=obs.EXPECTED) as collect, \
                    contextlib.redirect_stdout(io.StringIO()):
                with self.assertRaisesRegex(RuntimeError, "did not independently isolate"):
                    obs.sample(24, "godot", "probe", "fixture", Path("synthetic"), order, handoff=lambda: None)
            self.assertEqual(collect.call_count, 2)  # Godot cannot legitimize the failed native oracle.

    def test_bad_order_cannot_start_a_display_fixture_or_supervisor(self):
        with patch.object(obs, "isolated_display") as display, \
                patch.object(obs, "enable_subreaper") as subreaper, \
                patch.object(obs, "collect") as collect:
            with self.assertRaisesRegex(ValueError, "unsupported synthetic Win32 role order"):
                obs.main("/synthetic/out", 24, "godot", "probe", "fixture", "")
            with self.assertRaisesRegex(ValueError, "unsupported synthetic Win32 role order"):
                obs.sample(24, "godot", "probe", "fixture", Path("synthetic"), "--unsafe")
            display.assert_not_called()
            subreaper.assert_not_called()
            collect.assert_not_called()

    def test_no_handoff_or_a_failed_join_cannot_run_the_second_role(self):
        blocked = RuntimeError("old Wine server did not join")
        for order in obs.WIN32_ROLE_ORDERS:
            first = obs.WIN32_ROLE_ORDERS[order][0]
            with self.subTest(order=order), \
                    patch.object(obs, "enable_subreaper") as subreaper, \
                    patch.object(obs, "collect", side_effect=lambda *args: args[3]) as collect, \
                    contextlib.redirect_stdout(io.StringIO()) as log:
                with self.assertRaisesRegex(ValueError, "missing private Wine role handoff"):
                    obs.sample(24, "godot", "probe", "fixture", Path("synthetic"), order)
                subreaper.assert_not_called()
                collect.assert_not_called()
                handoff = Mock(side_effect=blocked)
                with self.assertRaises(RuntimeError) as raised:
                    obs.sample(24, "godot", "probe", "fixture", Path("synthetic"), order, handoff=handoff)
                self.assertIs(raised.exception, blocked)
                handoff.assert_called_once_with()
                self.assertEqual([call.args[-1] for call in collect.call_args_list], [first])
                self.assertNotIn("Wine server joined", log.getvalue())

    def test_either_role_failure_reaps_actual_owned_child_and_cannot_publish(self):
        real_popen = subprocess.Popen
        for order, first in (("normal-first", "win32"), ("omit-first", "win32-omit")):
            for failed_role in (1, 2):
                with self.subTest(order=order, failing=failed_role), tempfile.TemporaryDirectory() as run:
                    events, children = [], []
                    result = Path(run) / "result"
                    missing = RuntimeError("no readiness")
                    wanted = [first] if failed_role == 1 else list(obs.WIN32_ROLE_ORDERS[order])

                    @contextlib.contextmanager
                    def display(*args, **kwargs):
                        events.append("enter")
                        try:
                            yield lambda: events.append("joined")
                        finally:
                            events.append("cleaned")
                            self.assertTrue(all(p.returncode is not None for p in children))

                    def launch(args, **kwargs):
                        self.assertTrue(kwargs["start_new_session"])
                        child = real_popen([sys.executable, "-c", "import time; time.sleep(60)"], **kwargs)
                        children.append(child)
                        return child

                    actual_collect = obs.collect
                    roles = []

                    def collect(*args):
                        roles.append(args[-1])
                        if len(roles) == failed_role:
                            return actual_collect(*args)
                        return args[3]

                    with patch.object(obs, "isolated_display", display), \
                            patch.object(obs, "collect", side_effect=collect), \
                            patch.object(obs.subprocess, "Popen", side_effect=launch), \
                            patch.object(obs, "window", side_effect=missing), \
                            patch.object(obs.signal, "signal"), patch.object(obs.signal, "alarm") as alarm, \
                            contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                        with self.assertRaises(RuntimeError) as raised:
                            obs.main(result, 24, "godot", "probe", "fixture", order)
                    self.assertIs(raised.exception, missing)
                    self.assertEqual(roles, wanted)  # Neither retry nor Godot runs following a block.
                    self.assertEqual(len(children), 1)
                    with self.assertRaises(ChildProcessError):
                        os.waitid(os.P_PID, children[0].pid, os.WEXITED | os.WNOHANG | os.WNOWAIT)
                    self.assertEqual(events, ["enter"] + (["joined"] if failed_role == 2 else []) + ["cleaned"])
                    self.assertFalse(result.exists())
                    self.assertEqual([c.args for c in alarm.call_args_list], [(86,), (0,)])


class FixtureBindingTests(unittest.TestCase):
    def test_exit_snapshot_does_not_reap_the_owned_child_or_expose_receipt_bytes(self):
        for receipt, ready in ((b"unrelated generated detail", 0),
                               (b"FIXTURE_READY", 0), (b"FIXTURE_READY\nextra", 1)):
            with self.subTest(ready=ready), tempfile.TemporaryFile() as witness:
                child = subprocess.Popen([sys.executable, "-c", f"import os; os.write(1, {receipt!r}); os._exit(2)"],
                                         stdout=witness, start_new_session=True)
                try:
                    deadline = time.monotonic() + 3
                    while obs.leader_running(child) and time.monotonic() < deadline:
                        time.sleep(.01)
                    self.assertEqual(obs.fixture_binding_failure(child, witness.fileno()),
                                     f"child=exited status=2 ready={ready}")
                    self.assertIsNone(child.returncode)
                    self.assertFalse(obs.leader_running(child))
                    self.assertEqual(os.getpgid(child.pid), child.pid)
                finally:
                    obs.terminate(child)
                self.assertEqual(child.returncode, 2)
                with self.assertRaises(ChildProcessError):
                    os.waitid(os.P_PID, child.pid, os.WEXITED | os.WNOHANG | os.WNOWAIT)

    def test_unbound_live_child_stays_owned_until_normal_cleanup(self):
        with tempfile.TemporaryFile() as witness:
            child = subprocess.Popen([sys.executable, "-c", "import os,time; os.write(1,b'FIXTURE_READY\\n'); time.sleep(60)"],
                                     stdout=witness, start_new_session=True)
            try:
                deadline = time.monotonic() + 3
                while os.pread(witness.fileno(), 14, 0) != b"FIXTURE_READY\n" and time.monotonic() < deadline:
                    time.sleep(.01)
                self.assertEqual(obs.fixture_binding_failure(child, witness.fileno()),
                                 "child=running status=none ready=1")
                self.assertEqual(obs.fixture_binding_failure(child, -1),
                                 "child=running status=none ready=unknown")
                self.assertTrue(obs.leader_running(child))
            finally:
                obs.terminate(child)
            self.assertEqual(child.returncode, -signal.SIGTERM)
            with self.assertRaises(ChildProcessError):
                os.waitid(os.P_PID, child.pid, os.WEXITED | os.WNOHANG | os.WNOWAIT)

    def test_signal_exit_is_not_reported_as_normal_exit(self):
        with tempfile.TemporaryFile() as witness:
            child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)"],
                                     stdout=witness, start_new_session=True)
            try:
                os.killpg(child.pid, signal.SIGTERM)
                deadline = time.monotonic() + 3
                while obs.leader_running(child) and time.monotonic() < deadline:
                    time.sleep(.01)
                self.assertEqual(obs.fixture_binding_failure(child, witness.fileno()),
                                 f"child=killed status={signal.SIGTERM.value} ready=0")
                self.assertIsNone(child.returncode)
            finally:
                obs.terminate(child)
            self.assertEqual(child.returncode, -signal.SIGTERM)


class GroupShutdownTests(unittest.TestCase):
    def assert_ignoring_descendant_reaped(self, stop):
        obs.enable_subreaper()
        owner = subprocess.Popen([sys.executable, "-c", """
import os, signal, time
if os.fork() == 0:
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    print(os.getpid(), flush=True)
while True:
    time.sleep(60)
"""], start_new_session=True, stdout=subprocess.PIPE, text=True)
        child = child_fd = None
        try:
            self.assertTrue(select.select([owner.stdout], [], [], 3)[0], "fixture fork was not ready")
            child = int(owner.stdout.readline())
            self.assertEqual(os.getpgid(child), owner.pid)
            self.assertEqual(os.getsid(child), owner.pid)
            child_fd = os.pidfd_open(child)
            stop(owner)
            self.assertEqual(owner.returncode, -signal.SIGTERM)
            with self.assertRaises(ChildProcessError):
                os.waitid(os.P_PID, child, os.WEXITED | os.WNOWAIT | os.WNOHANG)
            self.assertTrue(select.select([child_fd], [], [], 0)[0], "owned descendant remains alive")
        finally:
            if child_fd is not None:
                try:
                    signal.pidfd_send_signal(child_fd, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                select.select([child_fd], [], [], 2)
                os.close(child_fd)
            if owner.returncode is None:
                # Own unreaped session, only for test cleanup on a failed assertion.
                if os.getpgid(owner.pid) == os.getsid(owner.pid) == owner.pid:
                    os.killpg(owner.pid, signal.SIGKILL)
                owner.wait(timeout=2)
            if child is not None:
                try:
                    os.waitpid(child, os.WNOHANG)
                except ChildProcessError:
                    pass
            owner.stdout.close()

    def test_term_leader_and_kill_ignoring_same_group_descendant(self):
        self.assert_ignoring_descendant_reaped(lambda owner: obs.terminate(owner, grace=.15, hard=1.5))

    def test_no_group_signal_without_fresh_owned_session(self):
        process = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)"])
        try:
            with patch.object(obs.os, "killpg", wraps=os.killpg) as send:
                with self.assertRaisesRegex(RuntimeError, "without its own anchored session"):
                    obs.terminate(process)
                send.assert_not_called()
                self.assertTrue(obs.leader_running(process))
        finally:
            process.terminate()
            process.wait(timeout=2)

    def test_original_sampling_exception_survives_failed_group_cleanup(self):
        original = RuntimeError("comparison failed")
        def late_cleanup(_process):
            obs.STOP.record("late watchdog")
            raise RuntimeError("cleanup failed")

        with tempfile.TemporaryDirectory() as run, \
                patch.object(obs, "STOP", obs.StopRequest()), \
                patch.object(obs.subprocess, "Popen", return_value=Mock()), \
                patch.object(obs, "window", side_effect=original), \
                patch.object(obs, "terminate", side_effect=late_cleanup), \
                contextlib.redirect_stderr(io.StringIO()) as err:
            with self.assertRaisesRegex(RuntimeError, "comparison failed") as raised:
                obs.collect(["fixture"], "synthetic", "xprobe", (), 0, run, 24, "mock")
            self.assertIs(raised.exception, original)
            self.assertIn("additional fixture shutdown failure: cleanup failed", err.getvalue())


class CancellationTests(unittest.TestCase):
    assert_ignoring_descendant_reaped = GroupShutdownTests.assert_ignoring_descendant_reaped
    def test_both_watchdogs_defer_until_term_ignoring_group_drains(self):
        variants = (
            (signal.SIGALRM, obs.observe_deadline, "checkpoint budget"),
            (signal.SIGTERM, obs.interrupted, "stopped by its watchdog"),
        )
        for sig, handler, reason in variants:
            with self.subTest(signal=sig), patch.object(obs, "STOP", obs.StopRequest()):
                previous = signal.signal(sig, handler)
                try:
                    def stop(owner):
                        timer = threading.Timer(.06, signal.raise_signal, args=(sig,))
                        timer.start()
                        try:
                            obs.terminate(owner, grace=.22, hard=1.5)
                            self.assertIsNotNone(obs.STOP.error)
                        finally:
                            timer.join(timeout=1)
                            timer.cancel()

                    self.assert_ignoring_descendant_reaped(stop)
                    with self.assertRaisesRegex(RuntimeError, reason):
                        obs.STOP.checkpoint()
                finally:
                    signal.signal(sig, previous)

    def test_last_sampling_callback_signal_enters_finally_without_success(self):
        stop = obs.StopRequest()
        proc = Mock()

        def last_frame(*args):
            obs.observe_deadline(signal.SIGALRM, None)
            return obs.EXPECTED[0]

        with tempfile.TemporaryDirectory() as run, \
                patch.object(obs, "STOP", stop), \
                patch.object(obs.subprocess, "Popen", return_value=proc), \
                patch.object(obs, "window", return_value="123"), \
                patch.object(obs, "receiver", return_value=43), \
                patch.object(obs, "command", return_value=subprocess.CompletedProcess([], 0, "123")), \
                patch.object(obs, "frame", side_effect=last_frame), \
                patch.object(obs, "terminate") as cleanup:
            with self.assertRaisesRegex(RuntimeError, "checkpoint budget"):
                obs.collect(["fixture"], "synthetic", "xprobe", obs.EXPECTED[:1], 0, run, 24, "mock")
            cleanup.assert_called_once_with(proc)

    def test_term_during_display_finally_continues_owned_checks_and_blocks_publication(self):
        process = Mock()
        process.poll.return_value = 0
        auth = Path("/synthetic/private-auth")
        stop = obs.StopRequest()

        def request(*args):
            signal.raise_signal(signal.SIGTERM)
            return []

        @contextlib.contextmanager
        def fake_display(*args, **kwargs):
            try:
                yield
            finally:
                obs.finish_display(None, process, 401, auth, Path("/synthetic/private-prefix"))

        previous = signal.signal(signal.SIGTERM, obs.interrupted)
        try:
            with patch.object(obs, "STOP", stop), \
                    patch.object(obs, "isolated_display", fake_display), \
                    patch.object(obs, "sample", return_value=["safe synthetic observation"]), \
                    patch.object(obs, "wine_cleanup", side_effect=request), \
                    patch.object(obs, "wait_xvfb") as wait, \
                    patch.object(obs.os.path, "lexists", return_value=False), \
                    patch.object(obs.shutil, "rmtree") as cleanup, \
                    patch.object(obs.signal, "alarm"), patch.object(Path, "write_text") as write:
                with self.assertRaisesRegex(RuntimeError, "stopped by its watchdog"):
                    obs.main("/synthetic/output", 24, "godot", "probe", "fixture")
                wait.assert_called_once_with(process)
                cleanup.assert_called_once_with(auth)
                write.assert_not_called()
        finally:
            signal.signal(signal.SIGTERM, previous)

    def test_first_signal_wins_and_wineboot_cancels_without_waiting_full_probe(self):
        stop = obs.StopRequest()
        process = Mock()
        process.returncode = None

        def wait(*args, **kwargs):
            if process.kill.called:
                process.returncode = -signal.SIGKILL
                return process.returncode
            obs.observe_deadline(signal.SIGALRM, None)
            obs.interrupted(signal.SIGTERM, None)
            raise subprocess.TimeoutExpired("wineboot", .2)

        process.wait.side_effect = wait
        with patch.object(obs, "STOP", stop), patch.object(obs.subprocess, "Popen", return_value=process):
            with self.assertRaisesRegex(RuntimeError, "checkpoint budget"):
                obs.bootstrap_wine()
            process.kill.assert_called_once_with()
            self.assertEqual(process.wait.call_args_list[-1].kwargs["timeout"], 2)


class FixtureInputEvidenceTests(unittest.TestCase):
    def test_complete_ordered_ingress_receipt_required_but_not_a_pixel_source(self):
        with tempfile.TemporaryDirectory() as run, obs.input_trace(run, "mock") as trace:
            self.assertFalse(trace.received(0))
            os.write(trace.fd, b"ready:0\ndown:1\nphase:1\n")
            self.assertFalse(trace.received(1))
            os.write(trace.fd, b"up:1\n")
            self.assertTrue(trace.received(1))
            os.write(trace.fd, b"down:1\n")
            self.assertFalse(trace.received(1))

    def test_startup_pump_requires_exact_current_ordered_ingress(self):
        with tempfile.TemporaryDirectory() as run, obs.input_trace(run, "win32") as trace:
            candidates = (
                b"", b"ready:0\n", b"pump:0\n", b"pump:0\nready:0\n",
                b"ready:0\npump:1\n", b"ready:0\npump:0",
                b"ready:0\npump:0\nold", b"ready:0\npump:0\npump:0\n",
                b"ready:0\npump:0\ndown:1\nphase:1\nup:1\n",
            )
            for candidate in candidates:
                with self.subTest(marker=candidate):
                    os.ftruncate(trace.fd, 0)
                    os.pwrite(trace.fd, candidate, 0)
                    self.assertFalse(trace.initial_pump())
            os.ftruncate(trace.fd, 0)
            os.pwrite(trace.fd, b"ready:0\npump:0\n", 0)
            self.assertTrue(trace.initial_pump())
            self.assertFalse(trace.received(0))  # The Godot trace format is unchanged.
            self.assertTrue(trace.received(0, require_pump=True))
            os.pwrite(trace.fd, b"down:1\nphase:1\nup:1\n", os.fstat(trace.fd).st_size)
            self.assertTrue(trace.received(1, require_pump=True))
            self.assertFalse(trace.initial_pump())  # It cannot be replayed.
            trace.path.unlink()
            trace.path.write_bytes(b"ready:0\npump:0\n")
            with self.assertRaisesRegex(RuntimeError, "owned inode"):
                trace.initial_pump()

    def test_wrong_inode_and_oversized_content_fail_closed(self):
        with tempfile.TemporaryDirectory() as run, obs.input_trace(run, "mock") as trace:
            os.write(trace.fd, b"ready:0\n" * 50)
            with self.assertRaisesRegex(RuntimeError, "oversized"):
                trace.rows()
            trace.path.unlink()
            trace.path.write_bytes(b"ready:0\n")
            with self.assertRaisesRegex(RuntimeError, "owned inode"):
                trace.rows()

    def test_raw_focus_and_owned_run_required_before_sending_once(self):
        proc = Mock(pid=42)
        ready = subprocess.CompletedProcess([], 0, "_NET_WM_PID = 81\n")
        focused = subprocess.CompletedProcess([], 0, "123\n")
        with patch.object(obs, "owned_anchor"), \
                patch.object(obs.Path, "stat", return_value=Mock(st_uid=os.geteuid())), \
                patch.object(obs.os, "getsid", return_value=42), \
                patch.object(obs.os, "getpgid", return_value=42), \
                patch.object(obs, "command", side_effect=[ready, focused]) as run:
            self.assertEqual(obs.receiver(proc, "123"), 81)
            self.assertEqual(run.call_args.args[0], ["xdotool", "getwindowfocus", "-f"])
        with patch.object(obs, "owned_anchor"), \
                patch.object(obs.Path, "stat", return_value=Mock(st_uid=os.geteuid())), \
                patch.object(obs.os, "getsid", return_value=43), \
                patch.object(obs.os, "getpgid", return_value=42), \
                patch.object(obs, "command", return_value=ready):
            with self.assertRaisesRegex(RuntimeError, "outside"):
                obs.receiver(proc, "123")

    def test_one_f8_and_no_repairs_when_pixels_timeout_with_complete_ingress(self):
        timeout = RuntimeError("display observation missing")
        proc = Mock()
        def capture(*args):
            if args[3] == obs.EXPECTED[0]:
                return obs.EXPECTED[0]
            raise timeout

        with tempfile.TemporaryDirectory() as run, \
                patch.object(obs, "STOP", obs.StopRequest()), \
                patch.object(obs.subprocess, "Popen", return_value=proc), \
                patch.object(obs, "window", return_value="123"), \
                patch.object(obs, "receiver", return_value=43), \
                patch.object(obs.InputTrace, "rows", return_value=("ready:0", "down:1", "phase:1", "up:1")), \
                patch.object(obs, "command", return_value=subprocess.CompletedProcess([], 0)) as send, \
                patch.object(obs, "frame", side_effect=capture), \
                patch.object(obs, "terminate") as clean, contextlib.redirect_stderr(io.StringIO()) as err:
            with self.assertRaises(RuntimeError) as found:
                obs.collect(["fixture"], "synthetic", "probe", obs.EXPECTED[:2], 0, run, 24, "mock")
            self.assertIs(found.exception, timeout)
            self.assertEqual(sum(x.args[0] == ["xdotool", "key", "F8"] for x in send.call_args_list), 1)
            self.assertIn("depth24 role=mock checkpoint=Wait0 ingress=ready:0,down:1,phase:1,up:1", err.getvalue())
            clean.assert_called_once_with(proc)


class Win32ReceiverGateTests(unittest.TestCase):
    @staticmethod
    def write_ack(gate, generation, stage, mask, nonce=None):
        want = (gate.nonces[stage] if nonce is None else nonce).decode("ascii")
        os.write(gate.ack.fd, f"{generation}:{stage}:{want}:{mask}\n".encode())

    def test_host_wait_classes_bind_to_same_unreaped_owned_main_thread(self):
        proc = Mock(pid=42)
        for values, expected in (
            ([b"pipe_read\n"] * 2, "pipe_read"),
            ([b"anon_pipe_read"] * 2, "pipe_read"),
            ([b"unix_stream_read_generic"] * 2, "socket_read"),
            ([b"poll_schedule_timeout.constprop.0"] * 2, "poll"),
            ([b"do_sys_poll"] * 2, "poll"),
            ([b"futex_wait_queue"] * 2, "futex"),
            ([b"0"] * 2, "wait_unclassified"),
            ([b"opaque_host_data"] * 2, "wait_unclassified"),
            ([b"pipe_read", b"futex_wait_queue"], "wait_changed"),
            ([b"pipe_read" + b" " * 56] * 2, "wait_unclassified"),
            ([PermissionError()], "wait_unreadable"),
        ):
            with self.subTest(expected=expected), \
                    patch.object(obs, "owned_anchor", return_value=True), \
                    patch.object(obs.os, "open", return_value=7) as opened, \
                    patch.object(obs.os, "read", side_effect=values), \
                    patch.object(obs.os, "close") as closed:
                self.assertEqual(obs.blocked_main_thread(proc, 42), expected)
                self.assertEqual(opened.call_args.args[0], "/proc/42/wchan")
                self.assertEqual(closed.call_count, opened.call_count)
        with patch.object(obs.os, "open") as opened, \
                patch.object(obs, "owned_anchor", return_value=False):
            self.assertEqual(obs.blocked_main_thread(proc, None), "owner_unknown")
            self.assertEqual(obs.blocked_main_thread(proc, 43), "owner_not_leader")
            self.assertEqual(obs.blocked_main_thread(proc, 42), "anchor_changed")
            opened.assert_not_called()
        with patch.object(obs, "owned_anchor", side_effect=[True, False]), \
                patch.object(obs.os, "open", return_value=7), \
                patch.object(obs.os, "read", return_value=b"pipe_read"), \
                patch.object(obs.os, "close"):
            self.assertEqual(obs.blocked_main_thread(proc, 42), "anchor_changed")

    def test_host_sample_only_on_stalled_peek_without_reply(self):
        for row, reply, sampled in (((1, 1, 0), None, True), ((1, 3, 0), None, False),
                                     ((1, 1, 1), None, False), ((1, 1, 0), 14, False),
                                     ((1, 1, 0), 15, False)):
            with self.subTest(row=row, reply=reply), tempfile.TemporaryDirectory() as run, \
                    obs.win32_gate(run, "win32-omit") as gate:
                tick = 0
                proc = Mock(pid=42)
                self.write_diag(gate, *row)

                def step(delay):
                    nonlocal tick
                    if not tick and reply is not None:
                        self.write_ack(gate, 1, 0, reply)
                    tick += delay

                with patch.object(obs, "leader_running", return_value=True), \
                        patch.object(obs.time, "monotonic", side_effect=lambda: tick), \
                        patch.object(obs.time, "sleep", side_effect=step), \
                        patch.object(obs, "blocked_main_thread", return_value="pipe_read") as probe:
                    if reply == 15:
                        self.assertEqual(gate.ready(proc, 0, seconds=.06, owner=42)[0], (1, 0, 15))
                    else:
                        with self.assertRaises(obs.Win32ReadinessError) as caught:
                            gate.ready(proc, 0, seconds=.06, owner=42)
                        self.assertEqual("peek_wait=pipe_read" in str(caught.exception), sampled)
                    if sampled:
                        probe.assert_called_once_with(proc, 42)
                    else:
                        probe.assert_not_called()

    def test_proc_wait_is_not_attributed_after_phase_progress(self):
        with tempfile.TemporaryDirectory() as run, obs.win32_gate(run, "win32") as gate, \
                patch.object(gate, "diagnostic_snapshot", side_effect=[(1, 1, 0), (2, 2, 1)]), \
                patch.object(obs, "blocked_main_thread", return_value="pipe_read"):
            observed = gate.failure_diagnostic(0, (1, 1, 0), (Mock(), 42))
            self.assertNotIn("peek_wait", observed)

    def test_own_fresh_challenge_requires_paint_and_all_three_native_ownership_bits(self):
        with tempfile.TemporaryDirectory() as run, obs.win32_gate(run, "win32") as gate:
            tick = 0.0

            def step(delay):
                nonlocal tick
                tick += delay
                if tick < .03:
                    self.write_ack(gate, 1, 0, 14)  # No paint yet, never sufficient.
                else:
                    self.write_ack(gate, 2, 0, 15)

            with patch.object(obs, "leader_running", return_value=True), \
                    patch.object(obs.time, "monotonic", side_effect=lambda: tick), \
                    patch.object(obs.time, "sleep", side_effect=step):
                witness = gate.ready(Mock(), 0)
                self.assertEqual(witness[0], (2, 0, 15))
                self.assertEqual(os.pread(gate.request.fd, 35, 0), b"0:" + gate.nonces[0] + b"\n")
                gate.confirm(witness)
                tick += obs.WIN32_GATE_MAX_AGE + .1
                with self.assertRaisesRegex(RuntimeError, "changed or expired"):
                    gate.confirm(witness)
                self.write_ack(gate, 3, 0, 13)
                with self.assertRaisesRegex(RuntimeError, "changed or expired"):
                    gate.confirm(witness)

    def test_raw_focus_alone_grants_neither_native_focus_nor_paint(self):
        for mask, reason in ((13, "focus=0"), (14, "painted=0"), (7, "foreground=0")):
            with self.subTest(mask=mask), tempfile.TemporaryDirectory() as run, \
                    obs.win32_gate(run, "win32-omit") as gate:
                tick = 0.0

                def step(delay):
                    nonlocal tick
                    if tick == 0:
                        self.write_ack(gate, 1, 0, mask)
                    tick += delay

                with patch.object(obs, "leader_running", return_value=True), \
                        patch.object(obs.time, "monotonic", side_effect=lambda: tick), \
                        patch.object(obs.time, "sleep", side_effect=step):
                    with self.assertRaisesRegex(RuntimeError, reason):
                        gate.ready(Mock(), 0, seconds=.06)

    @staticmethod
    def write_diag(gate, serial, ui, io, stage=0):
        value = (serial << 8) | (ui << 4) | io
        os.pwrite(gate.diagnostic.fd, value.to_bytes(4, "little"), stage * 4)

    @staticmethod
    def write_milestones(gate, value):
        os.pwrite(gate.diagnostic.fd, value.to_bytes(4, "little"), obs.WIN32_GATE_DIAG_PHASES * 4)

    def test_sticky_milestones_distinguish_first_peek_and_gate_read_edges(self):
        first_only, returned = (1, "entered", "not_read"), (3, "returned", "not_read")
        cases = (first_only, returned, (7, "returned", "read_entered"), (15, "returned", "read_returned"),
                 (31, "returned", "request_observed"), (63, "returned", "receipt_written"),
                 (12, "not_entered", "read_returned"))
        with tempfile.TemporaryDirectory() as run, obs.win32_gate(run, "win32") as gate:
            self.write_diag(gate, 42, 1, 0)
            for word, peek, request in cases:
                with self.subTest(word=word):
                    # The next phase's full telemetry must not close this phase.
                    self.write_milestones(gate, word | (63 << 6))
                    result = gate.failure_diagnostic(0, (42, 1, 0))
                    self.assertEqual(result, "ui=peek gate=not_tried since_arm=unchanged "
                                             f"first_peek={peek} gate_progress={request}")
                    self.assertEqual(gate.responses(), [])
            self.assertEqual(gate.failure_diagnostic(0, (43, 1, 0)), "diagnostic_unavailable")

    def test_bad_incomplete_or_other_phase_milestones_are_not_evidence(self):
        with tempfile.TemporaryDirectory() as run, obs.win32_gate(run, "win32") as gate:
            self.write_diag(gate, 42, 1, 0)
            for invalid in (0, 2, 8, 16, 32, 1 << 24, 63 << 6, 1 | (32 << 6)):
                self.write_milestones(gate, invalid)
                self.assertIsNone(gate.diagnostic_milestones(0))
            self.write_milestones(gate, 63)
            for samples in ((b"\x03\0\0\0", b"\x07\0\0\0"), (b"\x03\0",)):
                with patch.object(obs.os, "pread", side_effect=samples):
                    self.assertIsNone(gate.diagnostic_milestones(0))
            os.ftruncate(gate.diagnostic.fd, obs.WIN32_GATE_DIAG_BYTES - 1)
            self.assertIsNone(gate.diagnostic_milestones(0))
            gate.diagnostic.path.unlink()
            gate.diagnostic.path.write_bytes(b"\x3f" * obs.WIN32_GATE_DIAG_BYTES)
            self.assertIsNone(gate.diagnostic_milestones(0))

    def test_sticky_evidence_cannot_satisfy_a_missing_or_bad_challenge(self):
        for reply in (None, 14, "wrong_nonce"):
            with self.subTest(reply=reply), tempfile.TemporaryDirectory() as run, \
                    obs.win32_gate(run, "win32") as gate:
                tick = 0.0
                self.write_diag(gate, 42, 3, 11)
                self.write_milestones(gate, 63)

                def step(delay):
                    nonlocal tick
                    if tick == 0 and reply == 14:
                        self.write_ack(gate, 1, 0, reply)
                    if tick == 0 and reply == "wrong_nonce":
                        wrong = b"0" * 32 if gate.nonces[0] != b"0" * 32 else b"1" * 32
                        self.write_ack(gate, 1, 0, 15, wrong)
                    tick += delay

                with patch.object(obs, "leader_running", return_value=True), \
                        patch.object(obs.time, "monotonic", side_effect=lambda: tick), \
                        patch.object(obs.time, "sleep", side_effect=step):
                    if reply == "wrong_nonce":
                        with self.assertRaisesRegex(RuntimeError, "owned challenge"):
                            gate.ready(Mock(), 0, seconds=.06)
                    else:
                        with self.assertRaises(obs.Win32ReadinessError) as caught:
                            gate.ready(Mock(), 0, seconds=.06)
                        self.assertEqual(caught.exception.reason,
                                         "no_reply_deadline" if reply is None else "flags_not_ready_deadline")
                        self.assertIn("first_peek=returned gate_progress=receipt_written", str(caught.exception))
                        self.assertNotIn(gate.nonces[0].decode(), str(caught.exception))

    def test_telemetry_classifies_stalled_and_progressing_no_reply_without_authorizing_f8(self):
        for role in obs.WIN32_GATE_ROLES:
            for update in (None, (2, 2, 4), (2, 3, 11)):
                with self.subTest(role=role, update=update), tempfile.TemporaryDirectory() as run, \
                        obs.win32_gate(run, role) as gate:
                    tick = 0.0
                    self.write_diag(gate, 1, 3, 5)
                    self.write_diag(gate, 999, 2, 11, stage=1)  # Never use another phase.

                    def step(delay):
                        nonlocal tick
                        tick += delay
                        if update is not None:
                            self.write_diag(gate, *update)

                    with patch.object(obs, "leader_running", return_value=True), \
                            patch.object(obs.time, "monotonic", side_effect=lambda: tick), \
                            patch.object(obs.time, "sleep", side_effect=step):
                        with self.assertRaises(obs.Win32ReadinessError) as caught:
                            gate.ready(Mock(), 0, seconds=.06)
                    error = caught.exception
                    self.assertEqual(error.reason, "no_reply_deadline")
                    expected = ("ui=wait gate=empty since_arm=unchanged" if update is None else
                                "ui=gate gate=read_failed since_arm=changed" if update[2] == 4 else
                                "ui=wait gate=acked since_arm=changed")
                    self.assertIn(expected, str(error))
                    self.assertNotIn(str(gate.diagnostic.path), str(error))
                    self.assertNotIn(gate.nonces[0].decode(), str(error))
                    self.assertEqual(gate.responses(), [])

    def test_telemetry_distinguishes_operations_without_guessing_blocked_api(self):
        expected = (
            (1, "peek"), (5, "translate"), (6, "dispatch"), (7, "callback"),
            (8, "default_proc"), (9, "paint_begin"), (10, "paint_draw"),
            (11, "paint_end"), (12, "startup"),
        )
        with tempfile.TemporaryDirectory() as run, obs.win32_gate(run, "win32-omit") as gate:
            for ui, label in expected:
                self.write_diag(gate, 10, ui, 0)
                self.assertEqual(gate.failure_diagnostic(0, (10, ui, 0)),
                                 f"ui={label} gate=not_tried since_arm=unchanged")
                # The same API/IO label was revisited: not a stable stall.
                self.write_diag(gate, 11, ui, 0)
                self.assertEqual(gate.failure_diagnostic(0, (10, ui, 0)),
                                 f"ui={label} gate=not_tried since_arm=changed")
            limit = (1 << 24) - 1
            self.write_diag(gate, limit, 1, 0)
            self.assertEqual(gate.failure_diagnostic(0, (limit, 1, 0)),
                             "ui=peek gate=not_tried since_arm=serial_saturated")
            self.assertEqual(gate.responses(), [])

    def test_telemetry_separates_leader_exit_from_expired_focus_flags(self):
        with tempfile.TemporaryDirectory() as run, obs.win32_gate(run, "win32") as gate:
            self.write_diag(gate, 5, 2, 14)
            with patch.object(obs, "leader_running", return_value=False):
                with self.assertRaises(obs.Win32ReadinessError) as caught:
                    gate.ready(Mock(), 0)
            self.assertEqual(caught.exception.reason, "no_reply_leader_exited")
            self.assertIn("gate=ack_failed", str(caught.exception))

        with tempfile.TemporaryDirectory() as run, obs.win32_gate(run, "win32-omit") as gate:
            tick = 0.0

            def step(delay):
                nonlocal tick
                if tick == 0.0:
                    self.write_ack(gate, 1, 0, 13)
                tick += delay

            with patch.object(obs, "leader_running", return_value=True), \
                    patch.object(obs.time, "monotonic", side_effect=lambda: tick), \
                    patch.object(obs.time, "sleep", side_effect=step):
                with self.assertRaises(obs.Win32ReadinessError) as caught:
                    gate.ready(Mock(), 0, seconds=.06)
            self.assertEqual(caught.exception.reason, "flags_not_ready_deadline")
            self.assertIn("focus=0", str(caught.exception))

    def test_telemetry_rejects_missing_torn_replaced_and_out_of_bounds_words(self):
        with tempfile.TemporaryDirectory() as run, obs.win32_gate(run, "win32") as gate:
            self.assertIsNone(gate.diagnostic_snapshot(0))
            self.assertIsNone(gate.diagnostic_snapshot(4))
            for diag in ((0, 3, 5), (1, 0, 5), (1, 13, 5), (1, 2, 15)):
                self.write_diag(gate, *diag)
                self.assertIsNone(gate.diagnostic_snapshot(0))
            self.write_diag(gate, 9, 3, 6)
            self.assertEqual(gate.diagnostic_snapshot(0), (9, 3, 6))
            self.assertEqual(gate.failure_diagnostic(0, (10, 3, 6)), "diagnostic_unavailable")
            with patch.object(obs.os, "pread", side_effect=[b"\x36\x09\x00\x00", b"\x36\x0a\x00\x00"]):
                self.assertIsNone(gate.diagnostic_snapshot(0))
            os.ftruncate(gate.diagnostic.fd, 15)
            self.assertIsNone(gate.diagnostic_snapshot(0))
            gate.diagnostic.path.unlink()
            gate.diagnostic.path.write_bytes(b"\0" * 16)
            self.assertIsNone(gate.diagnostic_snapshot(0))

    def test_missing_telemetry_does_not_change_positive_or_omission_gate(self):
        for role in obs.WIN32_GATE_ROLES:
            with self.subTest(role=role), tempfile.TemporaryDirectory() as run, \
                    obs.win32_gate(run, role) as gate:
                gate.diagnostic.path.unlink()
                tick = 0.0

                def step(delay):
                    nonlocal tick
                    self.write_ack(gate, 1, 0, 15)
                    tick += delay

                with patch.object(obs, "leader_running", return_value=True), \
                        patch.object(obs.time, "monotonic", side_effect=lambda: tick), \
                        patch.object(obs.time, "sleep", side_effect=step):
                    witness = gate.ready(Mock(), 0)
                    self.assertEqual(witness[0], (1, 0, 15))
                    gate.confirm(witness)

    def test_wrong_nonce_stage_or_duplicate_generation_is_never_a_gate(self):
        variants = (
            ((1, 0, 15, b"a"*32), "owned challenge"),
            ((1, 1, 15, b"a"*32), "owned challenge"),
            ((1, 0, 15, None), "generation"),
            ((2, 0, 15, None), "duplicate Win32 receiver stage"),
        )
        for entry, reason in variants:
            with self.subTest(reason=reason), tempfile.TemporaryDirectory() as run, \
                    obs.win32_gate(run, "win32") as gate:
                self.assertEqual(gate.arm(0), 0)
                if entry[-1] is None:
                    self.write_ack(gate, 1, 0, 15)
                self.write_ack(gate, *entry)
                with self.assertRaisesRegex(RuntimeError, reason):
                    gate.responses()
        with tempfile.TemporaryDirectory() as run, obs.win32_gate(run, "win32") as gate:
            gate.arm(0)
            with self.assertRaisesRegex(RuntimeError, "duplicate"):
                gate.arm(0)
            gate.request.path.unlink()
            gate.request.path.write_bytes(b"")
            with self.assertRaisesRegex(RuntimeError, "owned inode"):
                gate.arm(1)

    def test_wait_diagnostic_never_authorizes_fixture_input(self):
        for label in ("owner_unknown", "owner_not_leader", "anchor_changed",
                      "wait_unreadable", "wait_changed", "wait_unclassified"):
            with self.subTest(label=label), tempfile.TemporaryDirectory() as run:
                gate = Mock()
                gate.environment.return_value = {}
                gate.ready.side_effect = obs.Win32ReadinessError(
                    "no_reply_deadline", "no reply",
                    f"ui=peek gate=not_tried since_arm=unchanged peek_wait={label}",
                )
                with patch.object(obs, "win32_gate", return_value=contextlib.nullcontext(gate)), \
                        patch.object(obs, "receiver", return_value=43), \
                        patch.object(obs.subprocess, "Popen") as launch, \
                        patch.object(obs, "terminate") as terminate, \
                        patch.object(obs, "window", return_value="123"), \
                        patch.object(obs, "frame", return_value=obs.EXPECTED[0]), \
                        patch.object(obs, "command", return_value=subprocess.CompletedProcess([], 0)) as send:
                    with self.assertRaises(obs.Win32ReadinessError) as caught:
                        obs.collect(["fixture"], "title", "probe", obs.EXPECTED[:2], 0, run, 24, "win32")
                self.assertEqual(caught.exception.reason, "no_reply_deadline")
                self.assertIn(f"peek_wait={label}", str(caught.exception))
                self.assertFalse(any(call.args[0][:2] == ["xdotool", "key"] for call in send.call_args_list))
                gate.confirm.assert_not_called()
                terminate.assert_called_once_with(launch.return_value)

    def test_collect_reproves_raw_focus_after_gate_and_sends_at_most_one(self):
        for change, sent in (("unowned", 0), ("not-ready", 0), ("owner-changed", 0), ("valid", 1)):
            with self.subTest(change=change), tempfile.TemporaryDirectory() as run:
                gate = Mock()
                owner = [43, 43, 43, 43, 43]
                if change == "unowned":
                    owner[0] = RuntimeError("unowned X receiver")
                if change == "not-ready":
                    gate.ready.side_effect = RuntimeError("synthetic Native focus missing")
                if change == "owner-changed":
                    owner[-1] = 44

                def capture(*args):
                    if args[3] == obs.EXPECTED[0]:
                        return obs.EXPECTED[0]
                    raise RuntimeError("no frame; never resend")

                with patch.object(obs, "win32_gate", return_value=contextlib.nullcontext(gate)), \
                        patch.object(obs, "receiver", side_effect=owner) as find_owner, \
                        patch.object(obs.subprocess, "Popen"), patch.object(obs, "terminate"), \
                        patch.object(obs, "window", return_value="123"), \
                        patch.object(obs, "frame", side_effect=capture), \
                        patch.object(obs, "command", return_value=subprocess.CompletedProcess([], 0)) as send:
                    gate.environment.return_value = {}
                    with self.assertRaises(RuntimeError):
                        obs.collect(["fixture"], "title", "probe", obs.EXPECTED[:2], 0, run, 24, "win32-omit")
                    argv = [call.args[0] for call in send.call_args_list]
                    self.assertEqual(argv.count(["xdotool", "key", "F8"]), sent)
                    self.assertEqual(find_owner.call_args_list[0].kwargs, {"require_focus": False})
                    if change == "unowned":
                        self.assertEqual(argv, [])
                    if change == "valid":
                        gate.ready.assert_called_once()
                        gate.confirm.assert_called_once()


class FirstPumpSchedulingTests(unittest.TestCase):
    def simulate(self, mode, *, role="win32"):
        """Real private ingress file, deterministic producer and host scheduling."""
        events = []
        now = 0.0
        trace = None
        deadline = obs.FIXTURE_STARTUP_SECONDS
        completed = subprocess.CompletedProcess([], 0)
        order = {"mousemove": "move", "windowfocus": "focus", "key": "F8"}

        def launch(args, **options):
            nonlocal trace
            trace = Path(options["env"]["URGAL_SYNTH_TRACE"])
            self.assertEqual(trace.read_bytes(), b"")
            trace.write_bytes(b"ready:0\n")
            events.append("launch")
            return Mock(pid=42)

        def window(_process, _title, *, end):
            nonlocal now
            self.assertEqual(end, deadline)
            # Most of the existing window budget can already be gone.
            now = end - .03
            events.append("window")
            return "123"

        def sleep(delay):
            nonlocal now
            self.assertLessEqual(delay, deadline - now)
            now += delay
            if mode in ("normal", "no-gate", "reowned") and "returned" not in events:
                # This models a first startup dequeue that would not be
                # independently observable if the host had already focused.
                self.assertNotIn("move", events)
                self.assertNotIn("focus", events)
                trace.write_bytes(b"ready:0\npump:0\n")
                events.append("returned")
            elif mode == "forged" and "forged" not in events:
                trace.unlink()
                trace.write_bytes(b"ready:0\npump:0\n")
                events.append("forged")

        def receiver(_process, _window, *, require_focus=True):
            if mode == "reowned" and "returned" in events:
                return 44
            return 43

        def command(argv):
            action = order[argv[1]]
            events.append(action)
            self.assertIn("returned", events)
            if action == "F8":
                self.assertIn("confirm", events)
                with trace.open("ab") as f:
                    f.write(b"down:1\nphase:1\nup:1\n")
            return completed

        def frame(_proc, _probe, _xid, color, _tolerance, admitted):
            self.assertTrue(admitted())
            events.append("pixels")
            return color

        def ready(_process, stage, *, owner):
            self.assertEqual((stage, owner), (0, 43))
            self.assertEqual(events[-2:], ["focus", "pixels"])
            events.append("nonce")
            if mode == "no-gate":
                raise obs.Win32ReadinessError("no_reply_deadline", "mock nonce unreturned", "unavailable")
            return "fresh-gate"

        def confirm(gate):
            self.assertEqual(gate, "fresh-gate")
            events.append("confirm")

        with tempfile.TemporaryDirectory() as run,                 patch.object(obs, "STOP", obs.StopRequest()),                 patch.object(obs, "leader_running", return_value=True),                 patch.object(obs.time, "monotonic", side_effect=lambda: now),                 patch.object(obs.time, "sleep", side_effect=sleep),                 patch.object(obs.subprocess, "Popen", side_effect=launch),                 patch.object(obs, "window", side_effect=window),                 patch.object(obs, "receiver", side_effect=receiver),                 patch.object(obs, "command", side_effect=command),                 patch.object(obs, "frame", side_effect=frame),                 patch.object(obs.Win32Gate, "ready", side_effect=ready),                 patch.object(obs.Win32Gate, "confirm", side_effect=confirm),                 patch.object(obs, "terminate") as clean,                 contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            if mode == "normal":
                self.assertEqual(obs.collect(["fixture"], "title", "probe", obs.EXPECTED[:2], 8,
                                             run, 16, role), obs.EXPECTED[:2])
            else:
                reason = {
                    "missing": "startup_pump_deadline", "forged": "owned inode", "no-gate": "no_reply_deadline",
                    "reowned": "changed owner before focusing",
                }[mode]
                with self.assertRaisesRegex(RuntimeError, reason):
                    obs.collect(["fixture"], "title", "probe", obs.EXPECTED[:2], 8, run, 16, role)
            clean.assert_called_once()
        self.assertLessEqual(now, deadline)  # No second startup or gate budget in this model.
        return events

    def test_first_completed_dequeue_precedes_host_focus_independently_of_role(self):
        for role in obs.WIN32_GATE_ROLES:
            with self.subTest(role=role):
                self.assertEqual(self.simulate("normal", role=role), [
                    "launch", "window", "returned", "move", "focus", "pixels", "nonce", "confirm", "F8", "pixels",
                ])

    def test_absent_forged_or_reowned_startup_never_moves_pointer_or_focuses(self):
        self.assertEqual(self.simulate("missing"), ["launch", "window"])
        self.assertEqual(self.simulate("forged"), ["launch", "window", "forged"])
        self.assertEqual(self.simulate("reowned"), ["launch", "window", "returned"])

    def test_pump_marker_never_substitutes_for_a_fresh_nonce(self):
        self.assertEqual(self.simulate("no-gate"),
                         ["launch", "window", "returned", "move", "focus", "pixels", "nonce"])


class FixtureTitleTests(unittest.TestCase):
    def test_pinned_debug_title_uses_exact_escaped_parentheses(self):
        title = obs.GODOT_X11_TITLE
        pattern = obs.x_title_pattern(title)
        self.assertEqual(pattern, r"^Urgal Synthetic Godot \(DEBUG\)$")
        self.assertIsNotNone(re.fullmatch(pattern, title))
        for other in ("Urgal Synthetic Godot", "Urgal Synthetic Godot DEBUG", title+" extra", "prefix "+title):
            self.assertIsNone(re.fullmatch(pattern, other))
        process = Mock()
        with patch.object(obs, "leader_running", return_value=True), \
                patch.object(obs, "command", side_effect=[
                    subprocess.CompletedProcess([], 0, "123\n"),
                    subprocess.CompletedProcess([], 0, title+"\n"),
                ]) as run:
            self.assertEqual(obs.window(process, title), "123")
            self.assertEqual(run.call_args_list[0].args[0],
                             ["xdotool", "search", "--onlyvisible", "--name", pattern])
            self.assertEqual(run.call_args_list[1].args[0], ["xdotool", "getwindowname", "123"])

    def test_no_casefold_or_ambiguous_window_can_pass(self):
        title = obs.GODOT_X11_TITLE
        with patch.object(obs, "leader_running", side_effect=[True, False]), \
                patch.object(obs, "command", side_effect=[
                    subprocess.CompletedProcess([], 0, "123\n"),
                    subprocess.CompletedProcess([], 0, title.upper()+"\n"),
                ]):
            with self.assertRaisesRegex(RuntimeError, "window unavailable"):
                obs.window(Mock(), title)
        with patch.object(obs, "leader_running", return_value=True), \
                patch.object(obs, "command", return_value=subprocess.CompletedProcess([], 0, "123\n456\n")):
            with self.assertRaisesRegex(RuntimeError, "ambiguous fixture window"):
                obs.window(Mock(), title)


class WinePrefixReadinessTests(unittest.TestCase):
    REG32 = b"WINE REGISTRY Version 2\n;; All keys relative to K\n\n#arch=win32\n"

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="synthetic-prefix-unit-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.prefix = self.root / "wine16"
        self.prefix.mkdir(mode=0o700)
        self.created = self.prefix.stat()
        self.file = self.prefix / "system.reg"

    def test_delayed_atomic_publication_uses_private_waiter_and_then_proceeds(self):
        # The exact first-run gate threw ENOENT here despite successful wineboot.
        with self.assertRaises(FileNotFoundError):
            self.file.read_bytes()
        waiter = Mock()
        waiter.poll.return_value = None

        def flush(delay):
            temp = self.prefix / "reg.tmp"
            temp.write_bytes(self.REG32)
            temp.replace(self.file)

        with patch.object(obs.subprocess, "Popen", return_value=waiter) as process, \
                patch.object(obs.time, "sleep", side_effect=flush) as pause, \
                patch.dict(os.environ, {"WINEPREFIX": "/ambient/must-not-use"}):
            obs.await_win32_registry(self.prefix, self.created)
            self.assertEqual(process.call_args.args, (["wineserver", "-w"],))
            self.assertEqual(process.call_args.kwargs["env"]["WINEPREFIX"], str(self.prefix))
            pause.assert_called_once()
            waiter.kill.assert_called_once_with()
            waiter.wait.assert_called_once_with(timeout=2)

    def test_never_published_blocks_and_retires_waiter_even_after_clean_server_exit(self):
        waiter = Mock()
        for already_exited in (False, True):
            with self.subTest(already_exited=already_exited):
                waiter.reset_mock()
                waiter.poll.return_value = 0 if already_exited else None
                with patch.object(obs.subprocess, "Popen", return_value=waiter), \
                        patch.object(obs.time, "monotonic", side_effect=[0, 0, .5, 1.0]), \
                        patch.object(obs.time, "sleep"):
                    with self.assertRaisesRegex(RuntimeError, "not committed within"):
                        obs.await_win32_registry(self.prefix, self.created, seconds=1.0)
                self.assertEqual(waiter.kill.call_count, 0 if already_exited else 1)

    def test_precommitted_wrong_arch_is_rejected_without_native_process(self):
        self.file.write_bytes(self.REG32.replace(b"win32", b"win64"))
        with patch.object(obs.subprocess, "Popen") as process:
            with self.assertRaisesRegex(RuntimeError, "does not prove a Win32 prefix"):
                obs.await_win32_registry(self.prefix, self.created)
            process.assert_not_called()

    def test_external_symlink_hardlink_and_wrong_owner_are_rejected(self):
        outside = self.root / "unrelated.reg"
        outside.write_bytes(self.REG32)
        self.file.symlink_to(outside)
        with self.assertRaisesRegex(RuntimeError, "without following links"):
            obs.await_win32_registry(self.prefix, self.created)
        self.file.unlink()
        os.link(outside, self.file)
        with self.assertRaisesRegex(RuntimeError, "not an owned regular file"):
            obs.await_win32_registry(self.prefix, self.created)
        self.file.unlink()
        self.file.write_bytes(self.REG32)
        directory = os.open(self.prefix, os.O_RDONLY | os.O_DIRECTORY)
        try:
            with patch.object(obs.os, "geteuid", return_value=os.geteuid()+1):
                with self.assertRaisesRegex(RuntimeError, "not an owned regular file"):
                    obs.registry_ready(directory)
        finally:
            os.close(directory)
        self.assertEqual(outside.read_bytes(), self.REG32)

    def test_replaced_private_prefix_is_rejected_despite_valid_header(self):
        self.prefix.rename(self.root / "old")
        self.prefix.mkdir(mode=0o700)
        self.file.write_bytes(self.REG32)
        with patch.object(obs.subprocess, "Popen") as process:
            with self.assertRaisesRegex(RuntimeError, "not the original owned private directory"):
                obs.await_win32_registry(self.prefix, self.created)
            process.assert_not_called()

    def test_signal_during_passive_wait_stops_only_its_client_and_blocks_readiness(self):
        waiter = Mock()
        waiter.poll.return_value = None
        with patch.object(obs, "STOP", obs.StopRequest()), \
                patch.object(obs.subprocess, "Popen", return_value=waiter), \
                patch.object(obs.time, "sleep", side_effect=lambda _: obs.interrupted(signal.SIGTERM, None)):
            with self.assertRaisesRegex(RuntimeError, "stopped by its watchdog"):
                obs.await_win32_registry(self.prefix, self.created)
        waiter.kill.assert_called_once_with()
        waiter.wait.assert_called_once_with(timeout=2)


if __name__ == "__main__":
    unittest.main()
