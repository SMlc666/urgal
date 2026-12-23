import ast
import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
from queue import Empty
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import patch

import run_hy_port_authored_smoke as smoke
from compare import Refused
from owned_explorer_pipe import OwnedActionWindow, OwnedPort, OwnedPortFailure, _save_scope_entry
from title_channel import (HY_POINTER_ADAPTER, _HY_PLAY_WINDOW_RECEIVE_SECONDS, _HY_RHYTHM_WINDOW_FIELDS,
                           _HY_RHYTHM_WINDOW_REFUSALS, _hy_pointer_state, _hy_rhythm_window, _stream,
                           _verify_hy_pointer_saves, accepted_action)

_OBSERVED = {"status": "observed", "key_voice": "started", "note_motion": "bounced",
             "software_mix": "nonquiet", "treble": "animated", "upper_art": "matched_samples"}
_NO_NOTE = {"status": "not_run", "reason": "note_overlap"}


class PointerSession:
    """Typed test-only child. Its choices, not a sender route, lead the walk."""
    def __init__(self, profile, *, problem=None, rhythm=False):
        self.header = {"schema": 1, **profile["right"], "status": "ready"}
        self.problem, self.observations, self.rhythm = problem, 0, rhythm
        self.history = []
        self.action_limit = 8
        self.sealed = False
        self.actions = {name: lambda name=name: self.submit(name)
                        for name in ("free_play", "start", "next", "back", "exit", "play")}

    def observe(self):
        self.observations += 1
        state, enabled = {
            (): (("title", "none"), ["free_play", "start"]),
            ("free_play",): (("song_select", "SR01"), ["next", "exit"]),
            ("free_play", "exit"): (("title", "none"), ["free_play", "start"]),
            ("free_play", "exit", "start"): (("story_wait", "none"), []),
            ("free_play", "play"): (("rhythm_ready", "SR02" if self.problem == "wrong_song" else "SR01"), []),
        }[tuple(self.history)]
        if self.problem == "stale" and self.observations == 2:
            enabled = ["start"]
        if tuple(self.history) == ("free_play",):
            if self.problem == "unsupported":
                enabled = ["play"]
            elif self.rhythm and self.problem != "no_play":
                # A fresh Play outranks the equally fresh, alphabetically earlier Exit.
                enabled = [*enabled, "play"]
        scene, selection = state
        return {"state": {"event": "scene.ready", "t_us": 0,
                          "fields": {"scene": scene, "selection": selection}},
                "enabled": enabled, "catalog_complete": False, "terminal": False}

    @property
    def closed_action_window(self):
        if not self.sealed or self.history[-1] != "play":
            raise Refused("explore_action_receipt")
        return _OBSERVED.copy()

    @contextlib.contextmanager
    def submit(self, name):
        assert name in self.observe()["enabled"]
        self.history.append(name)
        rows = [self.header, accepted_action(name), self.observe()["state"]]
        if self.problem != "truncated":
            rows.append({"end": True})
        yield _stream(*rows)


class HyRhythmWindowWireTests(unittest.TestCase):
    def wire(self, packet, *, play_present=True, close_present=True, side_window=True, ordinary_extra=False):
        nonce, prefix = "a" * 32, b"GENERATED "
        pending, budgets, sent = [], [], []
        push = lambda kind, step, **fields: pending.append(json.dumps(
            {"kind": kind, "step": step, "nonce": nonce, **fields}).encode())
        push("offer", 0, state={"scene": "title"}, enabled=["free_play"])

        def send(request):
            sent.append(request[-1:])
            op = request[-1:]
            if op == b"F":
                push("action", 1, state={"scene": "song_select", "selection": "SR01"},
                     enabled=["play"], accepted="free_play", **({"post_action": _OBSERVED} if ordinary_extra else {}))
            elif op == b"P" and packet is not ...:
                push("action", 2, state={"scene": "rhythm_ready", "selection": "SR01"},
                     enabled=[], accepted="play", **({"post_action": packet} if play_present else {}))
            elif op == b"X" and close_present:
                push("closed", 2)
                pending.append(None)
            return len(request)

        def read(*, timeout):
            budgets.append(timeout)
            if not pending:
                raise Empty()
            return pending.pop(0)

        proc = SimpleNamespace(poll=lambda: None, wait=lambda **__: 0,
                               stdin=SimpleNamespace(write=send, flush=lambda: None, close=lambda: None))
        with patch("owned_explorer_pipe.Thread"):
            port = OwnedPort(proc, {"schema": 1, "adapter": HY_POINTER_ADAPTER, "fingerprint": "t", "status": "ready"},
                             nonce, prefix, {"free_play": b"F", "play": b"P"},
                             lambda state: _hy_pointer_state(state, rhythm_entry=True), timeout=65, action_limit=8,
                             action_window=OwnedActionWindow("play", _HY_PLAY_WINDOW_RECEIVE_SECONDS, _hy_rhythm_window)
                             if side_window else None)
        port.records = SimpleNamespace(get=read, empty=lambda: not pending)
        port._ready_reply()
        return port, budgets, sent

    @staticmethod
    def send(port, action):
        with port.actions[action]() as window:
            return json.loads(window.readline())

    def test_finite_vocabulary_matches_child_and_public_projection(self):
        source = (smoke.ROOT / "tools/runtime_compare/drivers/hy_owned_rhythm_window.gd").read_text()
        reasons = source.split("const REFUSALS := ", 1)[1].split("\nconst OUTPUTS", 1)[0]
        fields = source.split("const OUTPUTS := ", 1)[1].split("\n\n", 1)[0]
        self.assertEqual(set(ast.literal_eval(reasons)), _HY_RHYTHM_WINDOW_REFUSALS)
        self.assertEqual({k: set(v) for k, v in ast.literal_eval(fields).items()}, _HY_RHYTHM_WINDOW_FIELDS)
        wf = (smoke.ROOT / ".github/workflows/native-runtime-profile.yml").read_text()
        public = wf.split("function Read-HyRhythmWindow", 1)[1].split("$reasons = '", 1)[1].split("'", 1)[0]
        self.assertEqual(set(public.split("|")), _HY_RHYTHM_WINDOW_REFUSALS)

    def test_only_play_uses_extension_and_sidecar_stays_private_until_cleanup(self):
        for packet in (_OBSERVED, _NO_NOTE):
            with self.subTest(packet=packet):
                port, budgets, sent = self.wire(packet)
                self.send(port, "free_play")
                self.send(port, "play")
                with self.assertRaises(Refused):
                    _ = port.closed_action_window
                port.close()
                with self.assertRaises(Refused):
                    _ = port.closed_action_window
                port._action_window_sealed = port._closed  # The factory also checks saves and temporary removal.
                self.assertEqual(port.closed_action_window, packet)
                self.assertEqual(sent, [b"F", b"P", b"X"])
                self.assertEqual(budgets[:2] + budgets[3:], [65, 65, 65, 65])
                self.assertGreater(budgets[2], 82.0)
                self.assertLessEqual(budgets[2], 83.0)
        # Floating-point deadline addition/subtraction can round a few ULPs
        # above the exact configured budget on a different monotonic clock.
        now = 45.009
        self.assertGreater((now + 83) - now, 83)
        port._reply_deadline = now + 83
        with patch("owned_explorer_pipe.monotonic", return_value=now):
            self.assertEqual(port._remaining(), 83)
        port._reply_deadline = 110
        with patch("owned_explorer_pipe.monotonic", return_value=110):
            with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                port._remaining()

    def test_missing_invalid_wrong_action_or_timed_out_sidecar_never_seals(self):
        for packet, opts in (
                (_OBSERVED, {"play_present": False}), (_OBSERVED, {"side_window": False}),
                (_OBSERVED, {"ordinary_extra": True}), ({**_OBSERVED, "software_mix": False}, {}),
                ({**_OBSERVED, "selection": "private"}, {}), ({"status": "not_run", "reason": "unrecognized"}, {}),
                ({"status": "not_run", "reason": "note_overlap", "extra": 1}, {}), (None, {}), (..., {})):
            with self.subTest(packet=packet, opts=opts):
                port, budgets, sent = self.wire(packet, **opts)
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                    self.send(port, "free_play")
                    self.send(port, "play")
                port.close()
                with self.assertRaises(Refused):
                    _ = port.closed_action_window
                self.assertNotIn(b"X", sent)
                self.assertIsNone(port._reply_deadline)
                self.assertEqual(port._remaining(), 65)
                if packet is ...:
                    self.assertGreater(budgets[-1], 82.0)
        port, budgets, _ = self.wire(_OBSERVED, close_present=False)
        self.send(port, "free_play")
        self.send(port, "play")
        with self.assertRaises(Refused):
            port.close()
        with self.assertRaises(Refused):
            _ = port.closed_action_window
        self.assertEqual(budgets[-1], 65)

    def test_ordinary_readiness_wire_does_not_request_or_infer_a_window(self):
        port, budgets, _ = self.wire(_OBSERVED, play_present=False, side_window=False)
        self.send(port, "free_play")
        self.send(port, "play")
        port.close()
        self.assertEqual(budgets, [65] * 5)
        with self.assertRaises(Refused):
            _ = port.closed_action_window


class OwnedHySaveScopeTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.external = Path(scratch.name)
        self.sentinel = self.external / "outside"
        self.sentinel.write_bytes(b"do not change")
        self.folder = self.external / "owned-saves"
        self.folder.mkdir()
        self.installation = self.folder / ("symphonic_rain-" + "f" * 32)
        self.installation.mkdir()

    def check_refused(self):
        with self.assertRaisesRegex(Refused, "^owned_save_scope$"):
            _verify_hy_pointer_saves(self.folder)
        self.assertEqual(self.sentinel.read_bytes(), b"do not change")

    def test_only_known_save_files_in_single_exact_installation_scope(self):
        _verify_hy_pointer_saves(self.folder)
        for name in ("SRAuthoredRead-v1.dat", "SRSys.sav"):
            (self.installation / name).write_bytes(b"not read")
        _verify_hy_pointer_saves(self.folder)
        for relative in (".unknown", "symphonic_rain-" + "0" * 32):
            other = self.folder / relative
            other.mkdir()
            self.check_refused()
            other.rmdir()
        other = self.installation / ".unknown"
        other.write_bytes(b"not read")
        self.check_refused()
        other.unlink()
        lock = self.installation / "SRAuthoredRead-v1.dat.lock"
        lock.mkdir()
        self.check_refused()
        lock.rmdir()
        save = self.installation / "SRSys.sav"
        save.unlink()
        save.mkdir()
        self.check_refused()

    def test_unsafe_file_and_directory_links_never_enter_the_scope(self):
        known_link = self.installation / "SRAuthoredRead-v1.dat"
        os.link(self.sentinel, known_link)
        self.check_refused()
        known_link.unlink()
        try:
            known_link.symlink_to(self.sentinel)
        except OSError:
            self.skipTest("this host cannot create symbolic links")
        self.check_refused()
        known_link.unlink()
        self.installation.rmdir()
        self.installation.symlink_to(self.external, target_is_directory=True)
        self.check_refused()

    def test_windows_reparse_attributes_reject_even_apparently_ordinary_types(self):
        for mode, expected in ((stat.S_IFREG, stat.S_ISREG), (stat.S_IFDIR, stat.S_ISDIR)):
            hostile = SimpleNamespace(st_mode=mode, st_file_attributes=stat.FILE_ATTRIBUTE_REPARSE_POINT)
            mock_path = SimpleNamespace(lstat=lambda: hostile)
            with self.assertRaisesRegex(Refused, "^owned_save_scope$"):
                _save_scope_entry(mock_path, expected)


class AuthoredHyPortSmoke(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        # The CLI canonicalizes all inputs before calling outcome. Windows
        # may spell the temporary parent via an 8.3 alias.
        base = Path(temp.name).resolve(strict=True)
        self.scratch = base / "run"
        self.scratch.mkdir()
        self.root = base / "source"
        self.root.mkdir()
        self.game = self.scratch / "game"
        self.game.mkdir()
        (self.game / "SR.exe").write_bytes(b"generated fixture")
        (self.game / "SR.pak").write_bytes(b"generated archive")
        self.clef_pin = b"HY_CLEF_BMP_SHA256=" + b"e" * 64
        self.codec = self.scratch / "urgal-native/Release/urgal_native.dll"
        self.codec.parent.mkdir(parents=True)
        self.codec.write_bytes(b"generated codec")
        self.godot = self.scratch / "godot/Godot_v4.7-stable_win64_console.exe"
        self.godot.parent.mkdir()
        self.godot.write_bytes(b"never execute this")
        self.installed = self.root / "native/bin/windows/urgal_native.dll"
        self.log = io.StringIO()
        self.calls = []
        self.missing = None
        self.duplicate = None
        self.timed_out = None
        self.actor_failure = None
        self.receipts = {
            "clef_pin": self.clef_pin + b"\nprivate child detail\n",
            "hover": b"HY_AUTHORED_TITLE_HOVER=playback_active\nHY_AUTHORED_TITLE_HOVER=playback_muted\n",
            "title_mix": b"HY_TITLE_SOFTWARE_MIX=pass\r\n",
            "actor_normal": b"ACTOR_WEATHER simple=false changes=[8, 75, 75, 10] phases=[8, 75, 10]\n",
            "actor_simple": b"ACTOR_WEATHER simple=true changes=[0, 0, 0, 10] phases=[0, 0, 10]\n",
            "dialogue_crop": b"MES_X_AUTHORED crop=[(540, 120), (545, 120)] phases=6+6 submits=16\n",
            "a01_skip": b"HY_A01_AUTHORED_SKIP=ctrl_release_and_unread\n",
        }

    def invoke(self, args, root, run, env, *, timeout, capture=False):
        self.assertEqual((root, run), (self.root, self.scratch))
        self.assertTrue(all(Path(env[key]).is_dir() for key in smoke.HOME_KEYS))
        self.assertTrue(all(Path(env[key]).is_relative_to(run) for key in smoke.HOME_KEYS))
        self.assertFalse(any(key in env for key in ("SR_OPENING_EVIDENCE_PASSPHRASE", "KOGADO_SR_DIR",
                                                    "YOSUGA_GAME_DIR", "URGAL_RUNTIME_TRACE_DIR")))
        phase = Path(env["HOME"]).parent.name
        self.calls.append((phase, args, env, capture, timeout))
        if args == ["git", "rev-parse", "HEAD^{tree}"]:
            return 0, b"d" * 40 + b"\n"
        self.assertEqual(self.installed.exists(), phase != "port-setup")
        if phase == "port-setup":
            return 0, b""
        if phase == "actor_normal" and self.actor_failure is not None:
            return self.actor_failure
        if phase == self.timed_out:
            raise subprocess.TimeoutExpired(args, timeout)
        if phase == self.missing:
            return 0, b"private game path from child\n"
        if phase == self.duplicate:
            return 0, self.receipts[phase] * 2
        return 0, self.receipts[phase]

    def exercise(self, *, continuous_pointer=False, progress=lambda _: None):
        fixture_sha = hashlib.sha256((self.game / "SR.exe").read_bytes()).hexdigest()
        pack = b"generated archive"
        with patch.object(smoke, "PACK_SIZE", len(pack)), \
                patch.object(smoke, "PACK_DIGEST", hashlib.sha256(pack).hexdigest()), \
                patch.object(smoke, "EXE_SHA256", fixture_sha), patch.object(smoke, "invoke", self.invoke), \
                patch.dict(os.environ, {"SR_OPENING_EVIDENCE_PASSPHRASE": "private", "KOGADO_SR_DIR": "ambient",
                                        "YOSUGA_GAME_DIR": "ambient", "URGAL_RUNTIME_TRACE_DIR": "ambient",
                                        "URGAL_SR_DIR": "wrong"}), contextlib.redirect_stdout(self.log):
            result = smoke.outcome(self.game, self.godot, self.scratch, self.codec, root=self.root,
                                   continuous_pointer=continuous_pointer, progress=progress)
        self.assertFalse(self.installed.exists())
        return result

    def test_exact_commands_no_original_and_isolated_children(self):
        self.assertEqual(self.exercise(), ("PASS", 0))
        self.assertEqual([call[0] for call in self.calls],
                         ["port-setup"] * 4 + ["clef_pin", "hover", "title_mix", "actor_normal", "actor_simple", "dialogue_crop",
                                              "a01_skip"])
        self.assertEqual(self.calls[3][1][-3:], ["--editor", "--import", "--quit"])
        base = [str(self.godot), "--headless", "--audio-driver", "Dummy", "--path", str(self.root)]
        expect = (
            ["--script", "res://tools/runtime_compare/drivers/hy_song_clef_pin.gd"],
            ["--script", "res://tests/kogado_hy/test_hy_ui_sounds.gd"],
            ["--script", "res://tools/runtime_compare/drivers/hy_title_mix.gd", "--", str(self.game)],
            ["--script", "res://tests/kogado_hy/test_hy_actor_story_weather.gd"],
            ["--script", "res://tests/kogado_hy/test_hy_actor_story_weather.gd", "--", "--simple"],
            ["--script", "res://tests/kogado_hy/test_hy_meswin_story_x.gd"],
            ["--script", "res://tests/kogado_hy/test_hy_authored_skip_live.gd"],
        )
        for index, (_, args, env, capture, timeout) in enumerate(self.calls[-7:]):
            self.assertEqual(args, base + expect[index])
            self.assertEqual(env.get("URGAL_SR_DIR"), None if index == 2 else str(self.game))
            self.assertTrue(capture)
            self.assertEqual(timeout, 105)
        self.assertEqual(len({call[2]["APPDATA"] for call in self.calls[-7:]}), 7)
        self.assertEqual(self.log.getvalue().splitlines(), [
            self.clef_pin.decode(),
            "HY_PORT_AUTHORED_CASE=clef_pin:PASS",
            "HY_PORT_AUTHORED_CASE=hover:PASS",
            "HY_PORT_AUTHORED_CASE=title_mix:PASS",
            "HY_PORT_AUTHORED_CASE=actor_normal:PASS",
            "HY_PORT_AUTHORED_CASE=actor_simple:PASS",
            "HY_PORT_AUTHORED_CASE=dialogue_crop:PASS",
            "HY_PORT_AUTHORED_CASE=a01_skip:PASS",
            "HY_PORT_AUTHORED_TREE=" + "d" * 40,
        ])

    def test_continuous_pointer_uses_only_owned_launcher_and_closed_scalar_receipt(self):
        sessions = []

        @contextlib.contextmanager
        def start(godot, profile, game, *, port_tree, project, diagnostic, progress, acceptance_timing, dialogue_timing, extended_continuation):
            self.assertFalse(extended_continuation)
            self.assertTrue(diagnostic)
            self.assertTrue(callable(progress))
            self.assertFalse(acceptance_timing)
            self.assertTrue(dialogue_timing)
            self.assertEqual((godot, game, project), (self.godot, self.game, self.root))
            self.assertEqual(profile["right"], {"adapter": HY_POINTER_ADAPTER, "fingerprint": port_tree})
            self.assertEqual(port_tree, "d" * 40)
            self.assertTrue(self.installed.is_file())
            session = PointerSession(profile)
            sessions.append(session)
            yield session

        with patch.object(smoke, "start_hy_authored_pointer_port", start):
            result, code = self.exercise(continuous_pointer=True)
        self.assertEqual(code, 3)  # A right-only observation, not a parity pass.
        self.assertEqual(result, {
            "status": "not_run", "first": {"kind": "original_not_run"}, "original": "not_run",
            "right": {"status": "observed", "catalog_complete": False, "frontier": "actions_unverified",
                      "verified_steps": 3},
        })
        self.assertEqual([s.history for s in sessions], [["free_play", "exit", "start"]])
        self.assertEqual([row[0] for row in self.calls], ["port-setup"] * 4)
        self.assertEqual(self.log.getvalue(), "")

    def test_continuous_pointer_rejects_scope_drift_unsealed_windows_and_close(self):
        for fault, actions in (("unsupported", ["free_play"]), ("stale", []),
                               ("truncated", ["free_play"]), ("close", ["free_play", "exit", "start"])):
            with self.subTest(fault=fault):
                sessions = []

                @contextlib.contextmanager
                def start(_godot, profile, _game, **_kwargs):
                    session = PointerSession(profile, problem=fault)
                    sessions.append(session)
                    yield session
                    if fault == "close":
                        raise Refused("private raw host details")

                with patch.object(smoke, "start_hy_authored_pointer_port", start):
                    self.assertEqual(smoke._pointer_only(self.game, self.godot, "d" * 40, self.root),
                                     ("POINTER_UNVERIFIED", 2))
                self.assertEqual([s.history for s in sessions], [actions])

    def test_rhythm_goal_needs_a_fresh_offer_and_matching_song_successor(self):
        for fault, expected in ((None, ["free_play", "play"]), ("wrong_song", ["free_play", "play"]),
                                ("no_play", ["free_play", "exit", "start"])):
            with self.subTest(fault=fault):
                sessions = []

                @contextlib.contextmanager
                def start(_godot, profile, _game, **options):
                    self.assertTrue(options.get("rhythm_entry"))
                    self.assertTrue(options.get("rhythm_window"))
                    self.assertFalse(options.get("dialogue_timing"))
                    self.assertFalse(options.get("extended_continuation"))
                    self.assertFalse(options.get("acceptance_timing"))
                    session = PointerSession(profile, problem=fault, rhythm=True)
                    sessions.append(session)
                    yield session
                    session.sealed = True

                with patch.object(smoke, "start_hy_authored_pointer_port", start):
                    result, code = smoke._pointer_only(self.game, self.godot, "d" * 40, self.root, rhythm_entry=True)
                self.assertEqual([session.history for session in sessions], [expected])
                if fault is None:
                    self.assertEqual(code, 3)
                    self.assertEqual(result, {"status": "not_run", "first": {"kind": "original_not_run"},
                        "original": "not_run", "right": {"status": "observed", "catalog_complete": False,
                        "frontier": "actions_unverified", "verified_steps": 2, "rhythm_ready": True,
                        "rhythm_window": _OBSERVED}})
                else:
                    self.assertEqual((result, code), ("POINTER_UNVERIFIED", 2))

    def test_pointer_phase_reports_sealed_child_refusal_without_a_prefix(self):
        for phase in ("port_boot", "port_offer", "port_dispatch", "port_settlement", "port_close", "port_game_close"):
            with self.subTest(phase=phase):
                progress = []
                with patch.object(smoke, "start_hy_authored_pointer_port", side_effect=OwnedPortFailure(phase)):
                    self.assertEqual(smoke._pointer_only(self.game, self.godot, "d" * 40,
                                                         self.root, progress.append, acceptance_timing=True),
                                     ("POINTER_UNVERIFIED", 2))
                self.assertEqual(progress, ["port_launch", phase])

    def test_continuous_cli_serializes_known_phases_and_never_exception_text(self):
        argv = ["smoke", *(str(path) for path in (self.game, self.godot, self.scratch, self.codec)),
                "--continuous-pointer"]

        def outcome(*args, **kwargs):
            kwargs["progress"]("port_import")
            kwargs["progress"]("private/raw diagnostic")
            raise OSError("private/raw exception")

        with patch.object(sys, "argv", argv), patch.object(smoke, "outcome", outcome):
            with contextlib.redirect_stdout(self.log):
                self.assertEqual(smoke.main(), 2)
        self.assertEqual(json.loads(self.log.getvalue()), {"status": "not_run", "first": {
            "kind": "port_pointer_unverified", "phase": "port_import"}})

    def test_a_staged_dll_cleanup_failure_is_not_a_verified_owned_window(self):
        unlink = Path.unlink

        def block(path, *args, **kwargs):
            if path == self.installed:
                raise PermissionError("mock private DLL details")
            return unlink(path, *args, **kwargs)

        phases = []
        with patch.object(smoke, "_pointer_only", return_value=({"private result": True}, 3)), \
                patch.object(Path, "unlink", block):
            with self.assertRaises(PermissionError):
                self.exercise(continuous_pointer=True, progress=phases.append)
        self.assertEqual(phases[-2:], ["port_install", "port_codec_cleanup"])
        self.assertEqual(self.log.getvalue(), "")
        self.assertTrue(self.installed.is_file())

    def test_extended_continuation_rejects_other_modes_before_any_fixture_work(self):
        for option in ({"extended_continuation": 1, "continuous_pointer": True},
                       {"extended_continuation": True},
                       {"extended_continuation": True, "continuous_pointer": True, "acceptance_timing": True}):
            self.assertEqual(smoke.outcome(None, None, None, None, root=self.root, **option),
                             ("POINTER_UNVERIFIED", 2))

    def test_rhythm_entry_rejects_incompatible_modes_before_fixture_work(self):
        for options in ({}, {"continuous_pointer": True, "acceptance_timing": True},
                        {"continuous_pointer": True, "extended_continuation": True}):
            self.assertEqual(smoke.outcome(None, None, None, None, root=self.root, rhythm_entry=True, **options),
                             ("POINTER_UNVERIFIED", 2))
        self.assertEqual(smoke.outcome(None, None, None, None, root=self.root,
                                       continuous_pointer=True, rhythm_entry=1), ("POINTER_UNVERIFIED", 2))

    def test_continuous_pointer_does_not_bypass_fixture_pins(self):
        (self.game / "SR.pak").write_bytes(b"altered!! archive")
        with patch.object(smoke, "start_hy_authored_pointer_port") as start:
            self.assertEqual(self.exercise(continuous_pointer=True), ("FIXTURE_UNVERIFIED", 2))
        start.assert_not_called()
        self.assertEqual(self.calls, [])

    def test_ignored_authored_case_is_not_a_pass_and_private_output_is_not_printed(self):
        self.missing = "hover"
        self.assertEqual(self.exercise(), ("HOVER_FAILED", 1))
        self.assertEqual(self.calls[-1][0], "hover")
        self.assertEqual(self.log.getvalue().splitlines(),
                         [self.clef_pin.decode(), "HY_PORT_AUTHORED_CASE=clef_pin:PASS"])

    def test_duplicate_receipt_and_timeout_are_refusals(self):
        for name, expected in (("duplicate", ("ACTOR_NORMAL_FAILED", 1)),
                               ("timed_out", ("ACTOR_NORMAL_TIMEOUT", 2))):
            with self.subTest(name=name):
                setattr(self, name, "actor_normal")
                self.assertEqual(self.exercise(), expected)
                self.assertEqual(self.calls[-1][0], "actor_normal")
                self.assertNotIn("actor_simple:PASS", self.log.getvalue())
                setattr(self, name, None)
                for folder in ("port-setup", "clef_pin", "hover", "title_mix", "actor_normal"):
                    shutil.rmtree(self.scratch / folder)

    def test_final_state_only_cannot_pass_dialogue_crop(self):
        self.receipts["dialogue_crop"] = self.receipts["dialogue_crop"].replace(b"6+6", b"1+1")
        self.assertEqual(self.exercise(), ("DIALOGUE_CROP_FAILED", 1))
        self.assertNotIn("dialogue_crop:PASS", self.log.getvalue())

    def test_skip_release_alone_cannot_certify_unread_and_private_lines_are_not_quoted(self):
        self.receipts["a01_skip"] = b"HY_A01_AUTHORED_SKIP=ctrl_release\\nprivate child detail\\n"
        self.assertEqual(self.exercise(), ("A01_SKIP_FAILED", 1))
        self.assertEqual(self.calls[-1][0], "a01_skip")
        self.assertNotIn("a01_skip:PASS", self.log.getvalue())
        self.assertNotIn("private child detail", self.log.getvalue())

    def test_actor_failure_publishes_only_allowlisted_fixed_reason(self):
        self.actor_failure = (4, b"private path from child\nHY_ACTOR_WEATHER_FAILURE=eye_phases_short\n")
        self.assertEqual(self.exercise(), ("ACTOR_NORMAL_FAILED", 1))
        self.assertEqual(self.log.getvalue().splitlines(), [
            self.clef_pin.decode(),
            "HY_PORT_AUTHORED_CASE=clef_pin:PASS",
            "HY_PORT_AUTHORED_CASE=hover:PASS",
            "HY_PORT_AUTHORED_CASE=title_mix:PASS",
            "HY_PORT_AUTHORED_ACTOR_DIAG=actor_normal:eye_phases_short",
        ])

    def test_actor_unrecognized_diagnostic_is_not_echoed_or_false_pass(self):
        self.actor_failure = (0, self.receipts["actor_normal"] +
                              b"HY_ACTOR_WEATHER_FAILURE=private path from child\n")
        self.assertEqual(self.exercise(), ("ACTOR_NORMAL_FAILED", 1))
        self.assertEqual(self.log.getvalue().splitlines(), [
            self.clef_pin.decode(),
            "HY_PORT_AUTHORED_CASE=clef_pin:PASS",
            "HY_PORT_AUTHORED_CASE=hover:PASS",
            "HY_PORT_AUTHORED_CASE=title_mix:PASS",
        ])

    def test_clef_pin_refuses_missing_duplicate_uppercase_and_private_suffix(self):
        for invalid in (b"", self.clef_pin + b"\n" + self.clef_pin, self.clef_pin.upper(),
                        self.clef_pin + b" private path", self.clef_pin + b"\nHY_CLEF_BMP_SHA256=private"):
            with self.subTest(receipt=invalid):
                self.receipts["clef_pin"] = invalid + b"\nprivate child detail"
                self.assertEqual(self.exercise(), ("CLEF_PIN_FAILED", 1))
                self.assertEqual(self.log.getvalue(), "")
                self.assertEqual(self.calls[-1][0], "clef_pin")
                for folder in ("port-setup", "clef_pin"):
                    shutil.rmtree(self.scratch / folder)

    def test_altered_same_size_pack_never_launches(self):
        (self.game / "SR.pak").write_bytes(b"altered!! archive")
        self.assertEqual(self.exercise(), ("FIXTURE_UNVERIFIED", 2))
        self.assertEqual(self.calls, [])
        self.assertEqual(self.log.getvalue(), "")

    def test_wrong_alternate_source_never_launches(self):
        claims = self.scratch / "downloaded"
        claims.mkdir()
        with patch.object(smoke, "invoke", self.invoke):
            self.assertEqual(smoke.outcome(claims, self.godot, self.scratch, self.codec, root=self.root),
                             ("FIXTURE_UNVERIFIED", 2))
        self.assertEqual(self.calls, [])


if __name__ == "__main__":
    unittest.main()
