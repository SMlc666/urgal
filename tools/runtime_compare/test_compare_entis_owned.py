import hashlib
import json
import subprocess
import sys
from pathlib import Path
import tempfile
import time
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import compare_entis_owned as owned


def trace(header, events):
    return ("\n".join(json.dumps(row) for row in [header, *events, {"end": True}]) + "\n").encode()


class EntisOwnedTests(unittest.TestCase):
    def test_missing_windows_codec_does_not_start_original(self):
        with patch.object(owned, "os", SimpleNamespace(name="nt")), patch.object(owned, "command") as command:
            result, status = owned.compare_owned(None, None, None, route="config")
        self.assertEqual((status, result["first"]["kind"]), (2, "entis_codec_unavailable"))
        command.assert_not_called()

    def test_file_capture_waits_for_primary_not_inherited_pipe_eof(self):
        primary = """
import os, pathlib, subprocess, sys, time
who, directory = sys.argv[1:]
descendant = '''
import pathlib, sys, time
base = pathlib.Path(sys.argv[1])
(base / "started").touch()
until = time.monotonic() + 12
while not (base / "release").exists() and time.monotonic() < until:
    time.sleep(.01)
print("descendant retained stdout", flush=True)
print("descendant retained stderr", file=sys.stderr, flush=True)
(base / "finished").touch()
'''
base = pathlib.Path(directory)
subprocess.Popen([sys.executable, "-c", descendant, directory], stdin=subprocess.DEVNULL)
until = time.monotonic() + 5
while not (base / "started").exists() and time.monotonic() < until:
    time.sleep(.01)
assert (base / "started").exists()
print("owned primary stdout", flush=True)
print("owned primary stderr", file=sys.stderr, flush=True)
os._exit(0)
"""
        for file_capture in (False, True):
            with self.subTest(file_capture=file_capture), tempfile.TemporaryDirectory() as scratch:
                base = Path(scratch)
                argv = [sys.executable, "-c", primary, "fixture", scratch]
                process = None
                try:
                    if file_capture:
                        result = owned.command(argv, 6, file_capture=True)
                        self.assertEqual(result.returncode, 0)
                        self.assertEqual(result.stdout.splitlines(), [b"owned primary stdout"])
                        self.assertEqual(result.stderr.splitlines(), [b"owned primary stderr"])
                    else:
                        # Paired control: the same child really exited, but
                        # its descendant prevents communicate() completing.
                        process = subprocess.Popen(argv, stdin=subprocess.DEVNULL,
                                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                        self.assertEqual(process.wait(timeout=6), 0)
                        with self.assertRaises(subprocess.TimeoutExpired):
                            process.communicate(timeout=.2)
                    self.assertTrue((base / "started").exists())
                    self.assertFalse((base / "finished").exists())
                finally:
                    (base / "release").touch()
                    if process is not None:
                        tail = process.communicate(timeout=6)
                        self.assertIn(b"descendant retained stdout", tail[0])
                        self.assertIn(b"descendant retained stderr", tail[1])
                    until = time.monotonic() + 6
                    while not (base / "finished").exists() and time.monotonic() < until:
                        time.sleep(.01)
                    self.assertTrue((base / "finished").exists())

    def test_file_capture_bounds_output_and_discards_timeout_stdout(self):
        oversized = ("import sys; sys.stdout.buffer.write(b'x' * %d); "
                     "sys.stderr.buffer.write(b'y' * %d)")
        result = owned.command([sys.executable, "-c", oversized % (
            owned.NATIVE_RECEIPT_LIMIT + 1, owned.NATIVE_DIAGNOSTICS_LIMIT + 1)], 4, file_capture=True)
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, None, None))
        hanging = ("import sys,time; print('not a timely receipt',flush=True); "
                   "print('ENTIS_FIRST_DIALOGUE_PHASE=host_entered',file=sys.stderr,flush=True); "
                   "time.sleep(30)")
        with self.assertRaises(subprocess.TimeoutExpired) as caught:
            owned.command([sys.executable, "-c", hanging], 2, file_capture=True)
        self.assertIsNone(caught.exception.stdout)
        self.assertEqual(owned.dialogue_diagnostics(caught.exception.stderr), ("host_entered", None, ""))

    def test_first_dialogue_timeouts_name_only_the_phase_and_stop(self):
        phases = (("prepare", 55, "port_prepare_timeout"),
                  ("native", 115, "native_capture_timeout"),
                  ("import", 115, "port_import_timeout"),
                  ("port", 85, "port_trace_timeout"))
        for failing, budget, reason in phases:
            for route in ("first_dialogue", "new_game"):
                with self.subTest(phase=failing, route=route), tempfile.TemporaryDirectory() as scratch:
                    run = Path(scratch)
                    game = run / "game"
                    (game / "system").mkdir(parents=True)
                    fixture = b"generated fixture"
                    (game / "yosuga.exe").write_bytes(fixture)
                    (game / "system/yosuga.csx").write_bytes(fixture)
                    digest = hashlib.sha256(fixture).hexdigest()
                    reached = []

                    def command(argv, timeout, **options):
                        if "rev-parse" in argv:
                            return SimpleNamespace(returncode=0, stdout=b"1" * 40)
                        if "--quiet" in argv:
                            return SimpleNamespace(returncode=0)
                        stage = ("prepare" if Path(argv[1]).name == "prepare_entis_player.py" else
                                 "native" if Path(argv[2]).name == "capture_entis_inline.py" else
                                 "import" if "--import" in argv else "port")
                        reached.append(stage)
                        if stage == "native":
                            self.assertEqual(options["file_capture"], route == "first_dialogue")
                        if stage == failing:
                            self.assertEqual(timeout, budget)
                            partial = b"private log\n"
                            if stage == "native":
                                partial += self._phase_wire("host_entered", "spawn_begin", "spawned")
                                partial += b"ENTIS_FIRST_DIALOGUE_PHASE=attached private path\n"
                                partial += b"ENTIS_FIRST_DIALOGUE_PHASE=attached"  # No newline: not a receipt.
                            raise subprocess.TimeoutExpired(["private path"], timeout,
                                                            output=b"private output", stderr=partial)
                        stderr = self._phase_wire(*owned.DIALOGUE_PHASES) if stage == "native" else b""
                        return SimpleNamespace(returncode=0, stdout=b"synthetic native", stderr=stderr)

                    with patch.object(owned, "os", SimpleNamespace(name="nt", environ={})), \
                            patch.object(owned, "command", command), \
                            patch.multiple(owned.native, EXE_SHA256=digest, CSX_SHA256=digest):
                        args = (game, run / "godot", run)
                        kwargs = {"route": route, "windows_codec": run / "codec.dll"}
                        if route == "first_dialogue":
                            first = {"kind": reason}
                            if failing == "native":
                                first["native_phase"] = "spawned"
                            self.assertEqual(owned.compare_owned(*args, **kwargs),
                                             ({"status": "not_run", "first": first}, 2))
                        else:
                            with self.assertRaises(subprocess.TimeoutExpired):
                                owned.compare_owned(*args, **kwargs)
                    self.assertEqual(reached, [p[0] for p in phases][:[p[0] for p in phases].index(failing) + 1])

    @staticmethod
    def _phase_wire(*phases):
        return b"".join((owned.DIALOGUE_PHASE_PREFIX + phase + "\r\n").encode() for phase in phases)

    def test_dialogue_phases_require_complete_ordered_bounded_lines(self):
        wire = self._phase_wire
        start = wire("host_entered", "spawn_begin", "spawned")
        finish = wire("cleanup_begin", "child_stopped", "cleanup_done")
        for raw, expected in (
                (None, (None, None, "")),
                (b"x" * 4097 + start, (None, None, "")),
                (wire("host_entered", "spawned"), (None, None, "")),
                (start + wire("spawned", "attached"), (None, None, "")),
                (start + b"ENTIS_FIRST_DIALOGUE_PHASE=attached", ("spawned", None, "")),
                (start + finish + b"inline_dialogue_wait_timeout\r\n",
                 ("cleanup_done", None, "inline_dialogue_wait_timeout")),
                (start + finish + b"inline_private_fake_path\n", ("cleanup_done", None, "")),
                (start + b"/private/path\n" + wire("attached"), ("attached", None, ""))):
            with self.subTest(expected=expected):
                self.assertEqual(owned.dialogue_diagnostics(raw), expected)

    def test_flushed_cli_phase_survives_real_wrapper_timeout(self):
        # Launch only a Python fixture for the existing CLI; no game or Frida.
        stub = """
import sys, time
import capture_entis_inline as capture
def hold(_game, *, route, progress, close_provider):
    assert route == 'first_dialogue' and close_provider
    progress('spawn_begin')
    progress('spawned')
    sys.stdout.write('private raw stdout')
    sys.stdout.flush()
    time.sleep(30)
capture.win.observe = hold
sys.argv = ['capture_entis_inline.py', 'unused-fixture', '--route', 'first_dialogue']
capture.main()
"""
        with self.assertRaises(subprocess.TimeoutExpired) as caught:
            owned.command([sys.executable, "-c", stub],
                          2, env=owned.os.environ | {"PYTHONPATH": str(owned.HERE)},
                          capture=True, diagnostics=True)
        self.assertEqual(owned.dialogue_diagnostics(caught.exception.stderr), ("spawned", None, ""))

    def test_only_clean_dedicated_capture_bypasses_hung_atexit_with_exact_status(self):
        # A real child runs the actual CLI with synthetic native receipts.
        # This deliberately blocks interpreter exit, not a mock subprocess.
        stub = """
import atexit, runpy, sys, time
from native import windows_yosuga_inline as win
case = sys.argv[1]
selected = 'new_game' if case == 'legacy' else 'first_dialogue'
sys.argv = ['capture_entis_inline.py', 'unused-fixture', '--route', selected]
def teardown():
    print('synthetic_atexit_entered', file=sys.stderr, flush=True)
    time.sleep(30)
atexit.register(teardown)
def observe(_game, *, route, progress=None, close_provider=False):
    assert route == selected
    if route == 'new_game':
        assert progress is None and not close_provider
        return [win.TITLE], None
    assert close_provider
    for phase in win.DIALOGUE_PHASES[1:11]:
        progress(phase)  # Through start_seen, not yet dialogue_seen.
    if case == 'ready':
        progress('dialogue_seen')
    for phase in ('cleanup_begin', 'child_stopped', 'cleanup_done', 'provider_close_begin'):
        progress(phase)
    if case == 'dirty':
        return None, 'inline_provider_close_unavailable'
    progress('provider_closed')
    if case != 'ready':
        return None, 'inline_dialogue_wait_timeout'
    return [win.TITLE, {'event':'scene.entered', 't_us':1, 'fields':{'scene':'00_Z000'}},
            {'event':'dialogue.ready', 't_us':2,
             'fields':{'scene':'00_Z000','wait':'first_user_advance'}}], None
win.observe = observe
if case == 'library':
    import capture_entis_inline
    sys.exit(capture_entis_inline.main())
runpy.run_module('capture_entis_inline', run_name='__main__')
"""
        for case, code in (("ready", 0), ("negative", 2), ("dirty", None), ("legacy", None), ("library", None)):
            with self.subTest(case=case):
                argv = [sys.executable, "-c", stub, case]
                env = owned.os.environ | {"PYTHONPATH": str(owned.HERE)}
                if code is None:
                    with self.assertRaises(subprocess.TimeoutExpired) as caught:
                        owned.command(argv, 2, env=env, capture=True, diagnostics=True)
                    self.assertIn(b"synthetic_atexit_entered",
                                  caught.exception.stderr.splitlines())
                    if case == "dirty":
                        self.assertEqual(owned.dialogue_diagnostics(caught.exception.stderr)[:2],
                                         ("provider_close_begin", "start_seen"))
                    continue
                result = owned.command(argv, 4, env=env, capture=True, diagnostics=True)
                self.assertEqual(result.returncode, code)
                self.assertNotIn(b"synthetic_atexit_entered", result.stderr)
                records = [json.loads(line) for line in result.stdout.splitlines()]
                if case == "ready":
                    self.assertEqual(owned.dialogue_diagnostics(result.stderr),
                                     ("result_flushed", "dialogue_seen", ""))
                    self.assertEqual(records[0], owned.native.header(True))
                    self.assertEqual([row["event"] for row in records[1:-1]],
                                     ["scene.ready", "scene.entered", "dialogue.ready"])
                    self.assertEqual(records[-1], {"end": True})
                else:
                    self.assertEqual(owned.dialogue_diagnostics(result.stderr),
                                     ("result_flushed", "start_seen", "inline_dialogue_wait_timeout"))
                    self.assertEqual(records, [owned.native.header(False)])

    def test_normal_native_failure_keeps_reason_and_phase_without_stderr(self):
        with tempfile.TemporaryDirectory() as scratch:
            run = Path(scratch)
            game = run / "game"
            (game / "system").mkdir(parents=True)
            for file in (game / "yosuga.exe", game / "system/yosuga.csx"):
                file.write_bytes(b"fixture")
            digest = hashlib.sha256(b"fixture").hexdigest()
            stderr = self._phase_wire(*owned.DIALOGUE_PHASES[:owned.DIALOGUE_PHASES.index("dialogue_seen")],
                                      "cleanup_begin", "child_stopped", "cleanup_done",
                                      "provider_close_begin", "provider_closed")
            stderr += b"[unexpected library warning with private path]\ninline_dialogue_wait_timeout\n"
            stderr += self._phase_wire("result_flushed")
            unavailable = json.dumps(owned.native.header(False)).encode() + b"\n"
            calls = [SimpleNamespace(returncode=0, stdout=b"1" * 40),
                     SimpleNamespace(returncode=0), SimpleNamespace(returncode=0),
                     SimpleNamespace(returncode=2, stdout=unavailable, stderr=stderr)]
            with patch.object(owned, "os", SimpleNamespace(name="nt", environ={})), \
                    patch.object(owned, "command", side_effect=calls) as command, \
                    patch.multiple(owned.native, EXE_SHA256=digest, CSX_SHA256=digest):
                result, rc = owned.compare_owned(game, run / "godot", run, route="first_dialogue",
                                                 windows_codec=run / "codec.dll")
            self.assertEqual(rc, 2)
            self.assertEqual(command.call_count, 4)
            self.assertEqual(result["first"]["native_phase"], "result_flushed")
            self.assertEqual(result["first"]["native_observed"], "start_seen")
            self.assertEqual(result["first"]["native_reason"], "inline_dialogue_wait_timeout")
            self.assertNotIn("private", json.dumps(result))

    def test_complete_native_output_must_be_closed_flushed_and_exit_in_time(self):
        events = [
            {"event": "scene.ready", "t_us": 0, "fields": {"scene": "title"}},
            {"event": "scene.entered", "t_us": 1, "fields": {"scene": "00_Z000"}},
            {"event": "dialogue.ready", "t_us": 2,
             "fields": {"scene": "00_Z000", "wait": "first_user_advance"}},
        ]
        output = trace(owned.native.header(True), events)
        for ending in ("cleanup_done", "provider_close_begin", "provider_closed", "result_flushed", "expired", "contradictory"):
            with self.subTest(ending=ending), tempfile.TemporaryDirectory() as scratch:
                run = Path(scratch)
                game = run / "game"
                (game / "system").mkdir(parents=True)
                for file in (game / "yosuga.exe", game / "system/yosuga.csx"):
                    file.write_bytes(b"fixture")
                digest = hashlib.sha256(b"fixture").hexdigest()
                last = "result_flushed" if ending in ("expired", "contradictory") else ending
                stderr = self._phase_wire(*owned.DIALOGUE_PHASES[:owned.DIALOGUE_PHASES.index(last) + 1])
                if ending == "contradictory":
                    stderr += b"inline_cleanup_unavailable\n"
                owned_result = (subprocess.TimeoutExpired(["internal argv"], 115, output=output, stderr=stderr)
                                if ending == "expired" else
                                SimpleNamespace(returncode=0, stdout=output, stderr=stderr))
                calls = [SimpleNamespace(returncode=0, stdout=b"1" * 40),
                         SimpleNamespace(returncode=0), SimpleNamespace(returncode=0), owned_result]
                if ending == "result_flushed":
                    # Only a finished native receipt may proceed to Godot import.
                    calls.append(SimpleNamespace(returncode=1))
                with patch.object(owned, "os", SimpleNamespace(name="nt", environ={})), \
                        patch.object(owned, "command", side_effect=calls) as command, \
                        patch.multiple(owned.native, EXE_SHA256=digest, CSX_SHA256=digest):
                    report, code = owned.compare_owned(game, run / "godot", run, route="first_dialogue",
                                                       windows_codec=run / "codec.dll")
                self.assertEqual(code, 2)
                if ending == "result_flushed":
                    self.assertEqual(command.call_count, 5)
                    self.assertEqual(report["first"]["kind"], "port_import_failed")
                else:
                    self.assertEqual(command.call_count, 4)
                    kind = "native_capture_timeout" if ending == "expired" else "native_receipt_unsealed"
                    self.assertEqual(report["first"], {"kind": kind, "native_phase": last,
                                                       "native_observed": "dialogue_seen"})

    def test_config_is_explicit_and_stock_title_is_unchanged(self):
        for route, expected in (("title", ["title"]), ("config", ["title", "config"])):
            with self.subTest(route=route), tempfile.TemporaryDirectory() as scratch:
                run = Path(scratch)
                game = run / "game"
                (game / "system").mkdir(parents=True)
                (game / "yosuga.exe").write_bytes(b"generated fixture")
                (game / "system/yosuga.csx").write_bytes(b"generated fixture")
                digest = hashlib.sha256(b"generated fixture").hexdigest()
                godot = run / "godot"
                windows_codec = run / "yzk_codec.dll" if route == "config" else None
                tree = "1" * 40
                native_header = owned.native.header(True)
                calls = []

                def command(argv, _timeout, **options):
                    calls.append(argv)
                    stdout = b""
                    if "rev-parse" in argv:
                        stdout = tree.encode()
                    elif len(argv) > 2 and Path(argv[2]).name == "capture_entis_inline.py":
                        self.assertEqual(argv[-2:], ["--route", route])
                        header = native_header
                        stdout = trace(header, [{"event": "scene.ready",
                                                 "fields": {"scene": scene},
                                                 "t_us": i} for i, scene in enumerate(expected)])
                    elif "--max-fps" in argv:
                        env = options["env"]
                        if route == "config":
                            self.assertIn("res://tools/runtime_compare/drivers/entis_config.gd", argv)
                            self.assertEqual(argv[-2:], ["--", str(game)])
                            self.assertEqual(env["URGAL_RUNTIME_TRACE_EVENTS"], "scene.ready")
                        else:
                            self.assertEqual(argv[-2:], ["--", f"--game-dir={game}"])
                            self.assertNotIn("URGAL_RUNTIME_TRACE_EVENTS", env)
                        target = Path(env["URGAL_RUNTIME_TRACE_DIR"]) / "runtime.jsonl"
                        header = {"schema": 1, "adapter": "entis_port_v1", "fingerprint": tree, "status": "ready"}
                        target.write_bytes(trace(header, [{"event": "scene.ready", "fields": {"scene": scene},
                                                           "t_us": i} for i, scene in enumerate(expected)]))
                    return SimpleNamespace(returncode=0, stdout=stdout)

                with patch.object(owned, "os", SimpleNamespace(name="nt", environ={})), \
                        patch.object(owned, "command", command), \
                        patch.multiple(owned.native, EXE_SHA256=digest, CSX_SHA256=digest):
                    result, status = owned.compare_owned(game, godot, run, route=route,
                                                         windows_codec=windows_codec)
                self.assertEqual((status, result["status"], result["counts"]["compared"]),
                                 (0, "pass", len(expected)))
                self.assertEqual(result["original"], "owned_windows_inline")
                self.assertEqual(Path(calls[2][1]).name, "prepare_entis_player.py")
                self.assertEqual(calls[2][2:], ["--windows-codec", str(windows_codec)] if windows_codec else [])
