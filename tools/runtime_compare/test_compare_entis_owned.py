import hashlib
import json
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
