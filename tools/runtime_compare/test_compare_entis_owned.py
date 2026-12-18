import hashlib
import json
import subprocess
from pathlib import Path
import tempfile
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

                    def command(argv, timeout, **_):
                        if "rev-parse" in argv:
                            return SimpleNamespace(returncode=0, stdout=b"1" * 40)
                        if "--quiet" in argv:
                            return SimpleNamespace(returncode=0)
                        stage = ("prepare" if Path(argv[1]).name == "prepare_entis_player.py" else
                                 "native" if Path(argv[2]).name == "capture_entis_inline.py" else
                                 "import" if "--import" in argv else "port")
                        reached.append(stage)
                        if stage == failing:
                            self.assertEqual(timeout, budget)
                            raise subprocess.TimeoutExpired(["private path"], timeout,
                                                            output=b"private output", stderr=b"private log")
                        return SimpleNamespace(returncode=0, stdout=b"synthetic native")

                    with patch.object(owned, "os", SimpleNamespace(name="nt", environ={})), \
                            patch.object(owned, "command", command), \
                            patch.multiple(owned.native, EXE_SHA256=digest, CSX_SHA256=digest):
                        args = (game, run / "godot", run)
                        kwargs = {"route": route, "windows_codec": run / "codec.dll"}
                        if route == "first_dialogue":
                            self.assertEqual(owned.compare_owned(*args, **kwargs),
                                             ({"status": "not_run", "first": {"kind": reason}}, 2))
                        else:
                            with self.assertRaises(subprocess.TimeoutExpired):
                                owned.compare_owned(*args, **kwargs)
                    self.assertEqual(reached, [p[0] for p in phases][:[p[0] for p in phases].index(failing) + 1])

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
