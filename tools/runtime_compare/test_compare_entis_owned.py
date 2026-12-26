from contextlib import contextmanager
import hashlib
import io
import json
import re
import subprocess
import sys
from pathlib import Path
import tempfile
import time
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zipfile

import compare_entis_owned as owned
import stage_entis_original as staging


def trace(header, events):
    return ("\n".join(json.dumps(row) for row in [header, *events, {"end": True}]) + "\n").encode()


class EntisOwnedTests(unittest.TestCase):
    def test_missing_windows_codec_does_not_start_original(self):
        with patch.object(owned, "os", SimpleNamespace(name="nt")), patch.object(owned, "command") as command:
            result, status = owned.compare_owned(None, None, None, route="config")
        self.assertEqual((status, result["first"]["kind"]), (2, "entis_codec_unavailable"))
        command.assert_not_called()

    def test_authored_right_title_uses_actual_declared_channel_and_is_not_paired(self):
        tree = "a" * 40
        header = {"schema": 1, "adapter": owned.ENTIS_AUTHORED_ADAPTER,
                  "fingerprint": tree, "status": "ready"}
        sent = []

        @contextmanager
        def choose():
            sent.append("continue")
            port.scene = "load"
            yield io.BytesIO(trace(header, (owned.accepted_action("continue"), owned.scene_state("load"))))

        class Port:
            scene = "title"
            successor_catalog = None
            actions = {"continue": choose}

            def observe(self):
                return {"state": owned.scene_state(self.scene),
                        "enabled": ["continue"] if self.scene == "title" else [],
                        "terminal": self.scene != "title"}

        port = Port()
        port.header = header

        @contextmanager
        def start(_godot, profile, _game, *, port_tree, progress):
            self.assertEqual(profile["right"]["fingerprint"], port_tree)
            self.assertNotIn("left", profile)
            progress("port_offer_ready")
            yield port

        with patch.object(owned, "start_entis_authored_title_port", start), \
             patch.object(owned, "_port_env", return_value={}), \
             patch.object(owned, "command", return_value=SimpleNamespace(returncode=0)) as command:
            outcome, rc = owned._port_title_only(Path("game"), Path("godot"), Path("run"), tree)
            self.assertEqual((rc, outcome["status"], outcome["original"]), (3, "not_run", "not_run"))
            self.assertEqual(outcome["right"], {"status": "observed", "enabled": ["continue"],
                                                "accepted": "continue", "scene": "load"})
            self.assertEqual(sent, ["continue"])
            self.assertEqual(command.call_count, 1)  # editor import only, never capture/stock
            self.assertIn("--import", command.call_args.args[0])
            for successor in ("observed", "unverified", ["not allowed"]):
                port.scene = "title"
                port.successor_catalog = successor
                extended, code = owned._port_title_only(Path("game"), Path("godot"), Path("run"), tree)
                want = dict(outcome["right"])
                if type(successor) is str:
                    want["successor_catalog"] = successor
                self.assertEqual((extended, code), (dict(outcome, right=want), rc))

            @contextmanager
            def cleanup_fails(godot, profile, game, *, port_tree, progress):
                port.scene = "title"
                port.successor_catalog = "observed"
                yield port
                progress("port_temp_cleanup")
                raise OSError("private cleanup detail")

            with patch.object(owned, "start_entis_authored_title_port", cleanup_fails):
                self.assertEqual(owned._port_title_only(Path("game"), Path("godot"), Path("run"), tree),
                                 ({"status": "not_run", "first": {"kind": "port_cleanup_unverified"}}, 2))
            # A receipt alone cannot claim a settled branch if the live state
            # remains Title, even when the stream contains a destination row.
            port.scene = "title"

            @contextmanager
            def unchanged():
                yield io.BytesIO(trace(header, (owned.accepted_action("continue"), owned.scene_state("load"))))

            port.actions = {"continue": unchanged}
            self.assertEqual(owned._port_title_only(Path("game"), Path("godot"), Path("run"), tree),
                             ({"status": "not_run", "first": {"kind": "port_ready_unverified"}}, 2))

    def test_right_title_workflow_allows_only_the_fixed_optional_catalog_values(self):
        workflow = (owned.ROOT / ".github/workflows/native-runtime-profile.yml").read_text()
        gate, = re.findall(r"(?m)^\s+\$seen = '([^']+successor_catalog[^']+)'\s*$", workflow)
        # Translate the three .NET regex spellings so the hosted gate is tested on Linux too.
        gate = gate.replace("(?<", "(?P<").replace(r"\z", r"\Z")
        gate = re.sub(r"\\k<(\w+)>", lambda match: "(?P=" + match[1] + ")", gate)
        right = {"accepted": "config", "enabled": ["config", "continue"], "scene": "config", "status": "observed"}

        def serialized(right):
            return json.dumps({"first": {"kind": "original_not_run"}, "original": "not_run",
                               "right": right, "status": "not_run"}, sort_keys=True, separators=(",", ":"))

        record = serialized(right)
        self.assertIsNone(re.fullmatch(gate, record)["catalog"])
        for catalog in ("observed", "unverified"):
            record = serialized(dict(right, successor_catalog=catalog))
            self.assertLessEqual(len(record), 256)
            self.assertEqual(re.fullmatch(gate, record)["catalog"], catalog)
        for catalog in ("not allowed", ["not allowed"], None, True):
            self.assertIsNone(re.fullmatch(gate, serialized(dict(right, successor_catalog=catalog))))
        self.assertIsNone(re.fullmatch(gate, serialized(dict(right, successor_catalog="observed", commands=[]))))

    def test_right_title_hard_pins_before_port_and_never_invokes_stock(self):
        tree = "b" * 40

        class Stage:
            def __truediv__(self, filename):
                return SimpleNamespace(open=lambda _mode: io.BytesIO(filename.encode("ascii")))

        def digest(reader, _codec):
            expected = {"yosuga.exe": owned.native.EXE_SHA256,
                        "system/yosuga.csx": owned.native.CSX_SHA256}
            return SimpleNamespace(hexdigest=lambda: expected[reader.getvalue().decode("ascii")])

        result = {"status": "not_run", "first": {"kind": "original_not_run"}}
        game, godot, run, codec = Stage(), Path("godot"), Path("run"), Path("fixture.dll")
        with patch.object(owned, "os", SimpleNamespace(name="nt")), \
             patch.object(owned.hashlib, "file_digest", side_effect=digest), \
             patch.object(owned, "_port_title_only", return_value=(result, 3)) as port, \
             patch.object(owned, "command", side_effect=[
                 SimpleNamespace(returncode=0, stdout=tree.encode("ascii")),
                 SimpleNamespace(returncode=0), SimpleNamespace(returncode=0)]) as command:
            self.assertEqual(owned.compare_owned(game, godot, run, route=owned.RIGHT_TITLE_ROUTE,
                                                windows_codec=codec), (result, 3))
            port.assert_called_once_with(game, godot, run, tree)
            self.assertEqual([call.args[0][0] for call in command.call_args_list], ["git", "git", sys.executable])
            self.assertIn("--windows-codec", command.call_args_list[-1].args[0])

    def test_right_title_failure_is_fixed_and_keeps_phase_or_cleanup(self):
        cases = (
            ("port_spawn", OSError("private child path"), "port_launch_unverified"),
            ("port_offer", owned.TitlePortFailure("channel_timeout"), "port_offer_timeout"),
            ("port_offer", owned.Refused("bad row private"), "port_offer_unverified"),
            ("port_offer", owned.TitlePortFailure("port_codec_not_loaded"), "port_codec_not_loaded"),
            ("port_response", owned.TitlePortFailure("channel_timeout"), "port_response_timeout"),
            ("port_response", owned.TitlePortFailure("private/secret/path"), "port_response_unverified"),
            ("port_response", owned.TitlePortFailure("port_child_exit_unverified"), "port_child_exit_unverified"),
            ("port_response", owned.TitlePortFailure("port_action_unverified"), "port_action_unverified"),
            ("port_response", owned.TitlePortFailure("port_consume_arm_unverified"), "port_consume_arm_unverified"),
            ("port_response", owned.TitlePortFailure("port_consume_not_observed"), "port_consume_not_observed"),
            ("port_response", owned.TitlePortFailure("port_ready_unverified"), "port_ready_unverified"),
            ("port_temp_cleanup", owned.TitlePortFailure("port_codec_not_loaded"), "port_cleanup_unverified"),
        )
        for stage, error, reason in cases:
            with self.subTest(stage=stage, reason=reason):
                @contextmanager
                def start(godot, profile, game, *, port_tree, progress):
                    progress(stage)
                    progress("private/unsupported/phase")
                    raise error
                    yield  # Context entry fails before a port is yielded.

                with patch.object(owned, "_port_env", return_value={}), \
                     patch.object(owned, "command", return_value=SimpleNamespace(returncode=0)), \
                     patch.object(owned, "start_entis_authored_title_port", start):
                    report, status = owned._port_title_only(None, None, None, "a" * 40)
                self.assertEqual((report, status), ({"status": "not_run", "first": {"kind": reason}}, 2))

    def test_right_title_distinguishes_bootstrap_and_import_without_a_stock_launch(self):
        tree = "b" * 40

        class Stage:
            def __truediv__(self, filename):
                return SimpleNamespace(open=lambda _mode: io.BytesIO(filename.encode("ascii")))

        def digest(reader, _algorithm):
            expected = {"yosuga.exe": owned.native.EXE_SHA256,
                        "system/yosuga.csx": owned.native.CSX_SHA256}
            return SimpleNamespace(hexdigest=lambda: expected[reader.getvalue().decode("ascii")])

        for failing, exception, reason in (
            ("tree", OSError("private git invocation"), "unverified_port_tree"),
            ("pin", OSError("private staged paths"), "unsupported_game_build"),
            ("prepare", OSError("private preparer"), "port_prepare_failed"),
            ("prepare", subprocess.TimeoutExpired(["private"], 55), "port_prepare_timeout"),
            ("import", OSError("private import error"), "port_import_failed"),
            ("import", subprocess.TimeoutExpired(["private"], 115), "port_import_timeout"),
        ):
            with self.subTest(reason=reason):
                reached = []

                def command(argv, _timeout, **kwargs):
                    kind = ("tree" if argv[0] == "git" else "import" if "--import" in argv else "prepare")
                    self.assertNotIn("capture_entis_inline.py", " ".join(argv))
                    reached.append(kind)
                    if kind == failing:
                        raise exception
                    return SimpleNamespace(returncode=0, stdout=tree.encode("ascii"))

                with patch.object(owned, "os", SimpleNamespace(name="nt")), \
                     patch.object(owned, "command", side_effect=command), \
                     patch.object(owned.hashlib, "file_digest", side_effect=exception if failing == "pin" else digest), \
                     patch.object(owned, "_port_env", return_value={}), \
                     patch.object(owned, "start_entis_authored_title_port") as launch:
                    report, status = owned.compare_owned(Stage(), Path("godot"), Path("run"),
                                                         route=owned.RIGHT_TITLE_ROUTE, windows_codec=Path("codec.dll"))
                launch.assert_not_called()
                self.assertEqual((report, status), ({"status": "not_run", "first": {"kind": reason}}, 2))
                self.assertEqual(reached[-1], "tree" if failing == "pin" else failing)

    def test_right_title_never_reads_a_prior_original_trace(self):
        with patch.object(owned, "command") as command:
            report, code = owned.compare_owned(None, None, None, route=owned.RIGHT_TITLE_ROUTE,
                                                prior_original_trace=Path("not-approved"))
            self.assertEqual((code, report["first"]["kind"]), (2, "profile_unavailable"))
        command.assert_not_called()

    def test_continuous_port_stages_exact_filter_before_launch_and_cleans_it(self):
        tree = "c" * 40
        members = {name: ("generated " + name).encode() for name in staging.MEMBERS}
        members["system/input.xml"] = b"<generated-filter/>"
        with tempfile.TemporaryDirectory() as tmp:
            parent = Path(tmp)
            archive = parent / "fixture.zip"
            with zipfile.ZipFile(archive, "w") as out:
                for name, data in members.items():
                    out.writestr("demo/" + name, data)
                for n in range(45 - len(members)):
                    out.writestr("demo/unused-%d" % n, "")
            data = archive.read_bytes()
            paths = []
            result = {"status": "not_run", "original": "not_run"}

            def port_only(game, _godot, _run, fingerprint, *, acceptance_timing, extended_continuation):
                self.assertTrue(acceptance_timing)
                self.assertFalse(extended_continuation)
                paths.append(game)
                self.assertEqual(fingerprint, tree)
                self.assertEqual((game / "system/input.xml").read_bytes(), members["system/input.xml"])
                return result, 3

            with patch.object(owned, "os", SimpleNamespace(name="nt")), \
                 patch.object(staging, "ZIP_SIZE", len(data)), \
                 patch.object(staging, "ZIP_SHA256", hashlib.sha256(data).hexdigest()), \
                 patch.object(owned.native, "EXE_SHA256", hashlib.sha256(members["yosuga.exe"]).hexdigest()), \
                 patch.object(owned.native, "CSX_SHA256", hashlib.sha256(members["system/yosuga.csx"]).hexdigest()), \
                 patch.object(owned, "_port_input_only", side_effect=port_only) as walk, \
                 patch.object(owned, "_port_title_only") as legacy, \
                 patch.object(owned, "command", side_effect=[
                     SimpleNamespace(returncode=0, stdout=tree.encode("ascii")),
                     SimpleNamespace(returncode=0), SimpleNamespace(returncode=0)]) as command:
                options = {"route": owned.RIGHT_TITLE_ROUTE, "port_continuous": True,
                           "windows_codec": Path("codec.dll"), "acceptance_timing": True}
                self.assertEqual(owned.compare_owned(archive, None, parent, **options), (result, 3))
                self.assertFalse(paths[0].parent.exists())
                self.assertEqual(owned.compare_owned(parent, None, parent, **options),
                                 ({"status": "not_run", "first": {"kind": "port_stage_unverified"}}, 2))
                archive.write_bytes(data[:-1] + bytes([data[-1] ^ 1]))
                self.assertEqual(owned.compare_owned(archive, None, parent, **options),
                                 ({"status": "not_run", "first": {"kind": "port_stage_unverified"}}, 2))
                self.assertEqual(tuple(parent.iterdir()), (archive,))
                walk.assert_called_once()
                legacy.assert_not_called()
                self.assertEqual([call.args[0][0] for call in command.call_args_list], ["git", "git", sys.executable])
                self.assertIn("--windows-codec", command.call_args_list[-1].args[0])

    def test_continuous_opt_in_never_enters_original_route(self):
        with patch.object(owned, "command") as command, patch.object(owned, "stage") as stage:
            for route, prior in (("title", None), ("config", None), (owned.RIGHT_TITLE_ROUTE, Path("unknown"))):
                report, rc = owned.compare_owned(None, None, None, route=route, prior_original_trace=prior,
                                                 port_continuous=True)
                self.assertEqual((report, rc), ({"status": "not_run", "first": {"kind": "profile_unavailable"}}, 2))
            report, rc = owned.compare_owned(None, None, None, route=owned.RIGHT_TITLE_ROUTE,
                                             acceptance_timing=True)
            self.assertEqual((report, rc), ({"status": "not_run", "first": {"kind": "profile_unavailable"}}, 2))
            for options in ({"route": "title", "port_continuous": True, "extended_continuation": True},
                            {"route": owned.RIGHT_TITLE_ROUTE, "extended_continuation": True},
                            {"route": owned.RIGHT_TITLE_ROUTE, "port_continuous": True, "extended_continuation": 1},
                            {"route": owned.RIGHT_TITLE_ROUTE, "port_continuous": True,
                             "extended_continuation": True, "acceptance_timing": True}):
                self.assertEqual(owned.compare_owned(None, None, None, **options),
                                 ({"status": "not_run", "first": {"kind": "profile_unavailable"}}, 2))
            command.assert_not_called()
            stage.assert_not_called()

    def test_owned_input_open_frontier_does_not_release_a_partial_walk(self):
        tree = "c" * 40
        profile = {"right": {"adapter": owned.ENTIS_INPUT_ADAPTER, "fingerprint": tree},
                   "events": owned._ENTIS_INPUT_EVENTS}
        header = {"schema": 1, **profile["right"], "status": "ready"}

        def state(scene, depth):
            return {"event": "scene.ready", "t_us": 0, "fields": {"scene": scene, "modal_depth": depth}}

        @contextmanager
        def open_port(_godot, _profile, _game, *, port_tree, progress, acceptance_timing, extended_continuation):
            self.assertTrue(acceptance_timing)
            self.assertFalse(extended_continuation)
            self.assertEqual(port_tree, tree)
            progress("port_offer_ready")
            title = {"state": state("title", 0), "enabled": ["continue"],
                     "terminal": False, "catalog_complete": False}
            modal = dict(title, state=state("front_modal", 1), enabled=["cancel_request"])
            live = title

            @contextmanager
            def choose():
                nonlocal live
                live = modal
                yield io.BytesIO(trace(header, [owned.accepted_action("continue"), modal["state"]]))

            @contextmanager
            def lost():
                raise owned.Refused("private asset path: no independent successor")
                yield

            yield SimpleNamespace(header=header, observe=lambda: live, action_limit=8,
                                  actions={"continue": choose, "cancel_request": lost})

        with patch.object(owned, "_import_owned_port", return_value=None), \
             patch.object(owned, "start_entis_authored_input_port", open_port):
            self.assertEqual(owned._port_input_only(None, None, None, tree, acceptance_timing=True),
                             ({"status": "not_run", "first": {"kind": "port_response_unverified"},
                               "original": "not_run", "right": {"status": "incomplete",
                                                                 "catalog_complete": False}}, 2))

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

    def test_owned_clean_empty_dialogue_keeps_independently_verified_port_receipt(self):
        class MemoryPath:
            def __init__(self, name):
                self.name = name

            def __truediv__(self, member):
                return MemoryPath(self.name + "/" + member)

            def __str__(self):
                return self.name

            def mkdir(self):
                pass

            def is_file(self):
                return self.name in files

            def open(self, mode):
                self_check.assertEqual(mode, "rb")
                if self.name not in files:
                    raise OSError("fixture has no file")
                return io.BytesIO(files[self.name])

            def as_posix(self):
                return self.name

        self_check = self
        tree = "1" * 40
        exe = csx = b"owned generated source"
        digest = hashlib.sha256(exe).hexdigest()
        unavailable = json.dumps(owned.native.header(False)).encode() + b"\n"
        reasons = (
            "inline_dialogue_first_latch_empty",
            "inline_dialogue_first_latch_empty_after_authored_calls",
            "inline_dialogue_first_latch_empty_input_empty",
            "inline_dialogue_first_latch_empty_authored_input_empty",
            "inline_dialogue_first_latch_empty_input_present",
            "inline_dialogue_first_latch_empty_authored_input_present",
        )
        before = [phase for phase in owned.DIALOGUE_PHASES[:-1] if phase != "dialogue_seen"]

        def wire(reason=reasons[0], *, phases=before):
            return self._phase_wire(*phases) + reason.encode() + b"\r\n" + self._phase_wire("result_flushed")

        port_header = {"schema": 1, "adapter": "entis_port_v1", "fingerprint": tree, "status": "ready"}
        ready = [{"event": event, "t_us": i, "fields": fields} for i, (event, fields) in enumerate((
            ("scene.ready", {"scene": "title"}),
            ("scene.entered", {"scene": "00_Z000"}),
            ("dialogue.ready", {"scene": "00_Z000", "wait": "first_user_advance"}),
        ))]
        source = trace(port_header, ready)
        scoped_env = dict(owned._FIRST_DIALOGUE_RUN_SCOPE)

        for label, options, want in (
            *((reason, {"reason": reason}, "logical_wait_observed") for reason in reasons),
            ("CPU ink", {"cpu": b"unreported\r\nENTIS_PORT_FIRST_PAGE_CPU=ink_present\r\n",
                         "cpu_expected": "ink_present"}, "logical_wait_observed"),
            ("logical wait but blank CPU", {"cpu": b"ENTIS_PORT_FIRST_PAGE_CPU=no_ink\n",
                                            "cpu_expected": "no_ink"}, "logical_wait_observed"),
            ("contradictory CPU", {"cpu": b"ENTIS_PORT_FIRST_PAGE_CPU=no_ink\n"
                                         b"ENTIS_PORT_FIRST_PAGE_CPU=ink_present\n"}, "logical_wait_observed"),
            ("partial CPU", {"cpu": b"ENTIS_PORT_FIRST_PAGE_CPU=ink_present"}, "logical_wait_observed"),
            ("unknown CPU", {"cpu": b"ENTIS_PORT_FIRST_PAGE_CPU=private\n"}, "logical_wait_observed"),
            ("wrong source fingerprint", {"stdout": json.dumps({**owned.native.header(False),
                                                                  "fingerprint": "sha256:wrong"}).encode()+b"\n"}, None),
            ("source extra records", {"stdout": unavailable + b'{"end":true}\n'}, None),
            ("wrong return code", {"exit": 3}, None),
            ("other route", {"route": "new_game"}, None),
            ("vague negative", {"stderr": wire("inline_dialogue_wait_timeout")}, None),
            ("contradictory negative", {"stderr": wire().replace(reasons[0].encode(), b"inline_cleanup_unavailable\r\n"
                                                                  + reasons[0].encode())}, None),
            ("unlisted suffix", {"stderr": wire(reasons[-1] + "_other")}, None),
            ("duplicated qualified reason", {"stderr": wire(reasons[-1] + "\r\n" + reasons[-1])}, None),
            ("contradictory qualified reasons", {"stderr": wire(reasons[-2] + "\r\n" + reasons[-1])}, None),
            ("qualified reason without cleanup", {"stderr": wire(reasons[-1], phases=before[:-1])}, None),
            ("no Start", {"stderr": wire(phases=before[:10] + before[11:])}, None),
            ("early cleanup", {"stderr": wire(phases=before[:9] + before[11:])}, None),
            ("unsealed phase", {"stderr": wire().removesuffix(self._phase_wire("result_flushed"))}, None),
            ("partial line", {"stderr": wire().removesuffix(b"\r\n")}, None),
            ("after terminal", {"stderr": wire() + reasons[1].encode() + b"\r\n"}, None),
            ("native deadline", {"deadline": True}, None),
            ("right wrong profile", {"port": trace({**port_header, "adapter": "different"}, ready)}, "port_trace_unverified"),
            ("right wrong wait", {"port": trace(port_header, ready[:2] + [
                {**ready[2], "fields": {**ready[2]["fields"], "wait": "different_wait"}}])}, "port_trace_unverified"),
            ("right wrong route order", {"port": trace(port_header, [ready[0], {**ready[2], "t_us": 1},
                                                                        {**ready[1], "t_us": 2}])}, "port_trace_unverified"),
            ("right missing", {"port": trace(port_header, ready[:2])}, "port_trace_unverified"),
            ("right extra", {"port": trace(port_header, ready + [ready[2]])}, "port_trace_unverified"),
            ("right unavailable", {"port": None}, "port_trace_unavailable"),
            ("right import deadline", {"right_failure": "import_timeout"}, "port_import_timeout"),
            ("right execution deadline", {"right_failure": "trace_timeout"}, "port_trace_timeout"),
            ("verified private source", {"env": {**scoped_env, "ENTIS_CONFIG_SOURCE": "private-release",
                "URGAL_NATIVE_PRIVATE_BUNDLE_VERIFIED": "entis"}}, "logical_wait_observed"),
            ("private source without marker", {"env": {**scoped_env, "ENTIS_CONFIG_SOURCE": "private-release"}}, None),
            ("foreign private marker", {"env": {**scoped_env, "ENTIS_CONFIG_SOURCE": "private-release",
                "URGAL_NATIVE_PRIVATE_BUNDLE_VERIFIED": "hy"}}, None),
            ("foreign actor private marker", {"env": {**scoped_env, "ENTIS_CONFIG_SOURCE": "private-release",
                "URGAL_NATIVE_PRIVATE_BUNDLE_VERIFIED": "entis", "GITHUB_TRIGGERING_ACTOR": "foreign"}}, None),
            *((f"scope {key}", {"env": {**scoped_env, key: "different"}}, None) for key in scoped_env),
        ):
            with self.subTest(case=label):
                calls = []
                files = {"game/yosuga.exe": exe, "game/system/yosuga.csx": csx}

                def command(argv, timeout, **args):
                    if "rev-parse" in argv:
                        return SimpleNamespace(returncode=0, stdout=tree.encode())
                    if "--quiet" in argv or "prepare_entis_player.py" in argv[1]:
                        return SimpleNamespace(returncode=0)
                    if "capture_entis_inline.py" in argv[2]:
                        calls.append("original")
                        self.assertEqual(argv[-2:], ["--route", options.get("route", "first_dialogue")])
                        stderr = options.get("stderr", wire(options.get("reason", reasons[0])))
                        if options.get("deadline"):
                            raise subprocess.TimeoutExpired(argv, timeout, stderr=stderr)
                        return SimpleNamespace(returncode=options.get("exit", 2), stderr=stderr,
                                               stdout=options.get("stdout", unavailable))
                    if "--import" in argv:
                        calls.append("import")
                        if options.get("right_failure") == "import_timeout":
                            raise subprocess.TimeoutExpired(argv, timeout)
                        return SimpleNamespace(returncode=0)
                    calls.append("godot")
                    self.assertEqual(argv[-3:], ["--", "game", "--first-dialogue"])
                    self.assertEqual(args["env"]["URGAL_RUNTIME_TRACE_EVENTS"],
                                     "scene.ready,scene.entered,dialogue.ready")
                    self.assertTrue(args["file_capture"])
                    if options.get("right_failure") == "trace_timeout":
                        raise subprocess.TimeoutExpired(argv, timeout)
                    if (packet := options.get("port", source)) is not None:
                        files["run/port/runtime.jsonl"] = packet
                    return SimpleNamespace(returncode=0, stdout=options.get("cpu"))

                with patch.object(owned, "os", SimpleNamespace(name="nt", environ=options.get("env", scoped_env))), \
                        patch.object(owned, "command", command), \
                        patch.multiple(owned.native, EXE_SHA256=digest, CSX_SHA256=digest):
                    outcome, code = owned.compare_owned(MemoryPath("game"), MemoryPath("godot"), MemoryPath("run"),
                                                        route=options.get("route", "first_dialogue"),
                                                        windows_codec=MemoryPath("codec"))
                self.assertEqual((outcome["status"], code), ("not_run", 2))
                self.assertNotIn("dialogue.ready", json.dumps(outcome))
                self.assertNotIn("unreported", json.dumps(outcome))
                self.assertNotIn("private", json.dumps(outcome))
                if want == "logical_wait_observed":
                    self.assertEqual(outcome["port_first_page_cpu"], options.get("cpu_expected", "unverified"))
                else:
                    self.assertNotIn("port_first_page_cpu", outcome)
                if want is None:
                    self.assertEqual(calls, ["original"])
                    self.assertNotIn("port_dialogue", outcome)
                else:
                    self.assertEqual(outcome.get("port_dialogue"), want)
                    self.assertEqual(outcome["first"], {"kind": "adapter_unavailable", "side": "left",
                                                       "native_phase": "result_flushed", "native_observed": "start_seen",
                                                       "native_reason": options.get("reason", reasons[0])})
                    self.assertEqual(outcome["counts"], {"expected": 3, "left": None, "right": None, "compared": 0})
                    self.assertEqual(calls, ["original", "import"] +
                                     ([] if want == "port_import_timeout" else ["godot"]))
