"""Generated cold original Config replay isolation; no game or media bytes."""
from contextlib import contextmanager
import hashlib
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import capture_hy_inline as capture
import hy_title_explore as explorer
from compare import Refused

FULL = b"[SR]\r\nFPSMode=Full\r\n"
FPS30 = FULL.replace(b"Full", b"30")
UNRELATED = b"generated technical executable fixture, not a PE"


class ColdReplayIniTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.run = self.root / "run"
        self.game = self.run / "game"
        self.game.mkdir(parents=True)
        self.exe, self.ini = self.game / "SR.exe", self.game / "SR.ini"
        self.exe.write_bytes(UNRELATED)
        self.ini.write_bytes(FULL)
        p = patch.dict(os.environ, RUNNER_TEMP=str(self.root)); p.start(); self.addCleanup(p.stop)
        p = patch.object(capture, "STAGED_CONFIG", hashlib.sha256(FULL).hexdigest()); p.start(); self.addCleanup(p.stop)
        p = patch.object(capture.vm, "EXE_SHA256", hashlib.sha256(UNRELATED).hexdigest()); p.start(); self.addCleanup(p.stop)

    def scoped(self):
        return capture.ColdReplayIni(self.game, self.run)

    def test_old_reverify_red_and_new_cold_fps_green(self):
        scope = self.scoped()
        scope.begin()
        self.ini.write_bytes(FPS30)
        # This is exactly the former next-pair gate, while the live pair's
        # generated FPS30 setting must stay in place.
        with self.assertRaisesRegex(ValueError, "^unsupported_native_build$"):
            capture.verified_game(self.game)
        self.assertEqual(self.ini.read_bytes(), FPS30)
        # Other generated files are outside this narrow state reset.
        sys = self.game / "SRSys.sav"; sys.write_bytes(b"generated progress")
        self.assertEqual(scope.finish(True), "restored")
        self.assertEqual(self.ini.read_bytes(), FULL)
        self.assertEqual(sys.read_bytes(), b"generated progress")
        self.assertEqual(self.exe.read_bytes(), UNRELATED)
        capture.verified_game(self.game)
        scope.begin()
        self.assertEqual(scope.finish(True), "unchanged")
        self.assertFalse(list(self.game.glob(".urgal-cold-ini-*")))

    def test_code_review_only_existing_verified_stage_before_pair(self):
        import inspect_hy_metadata_static as metadata
        scope=self.scoped()
        result={"status":"static_review","paint":"unverified"}
        decoder=lambda *_: ""
        def review(stream,size,seen_decoder):
            self.assertEqual(Path(stream.name),self.exe)
            self.assertEqual(stream.mode,"rb")
            self.assertEqual(size,len(UNRELATED))
            self.assertIs(seen_decoder,decoder)
            return result
        with patch.object(metadata,"rhythm_paint_decoder",return_value=decoder) as factory, \
             patch.object(metadata,"inspect_rhythm_paint_code",side_effect=review) as worker:
            self.assertEqual(scope.review_musicu_paint_code(),result)
            factory.assert_called_once_with(self.exe)
            self.assertEqual(scope.review_musicu_paint_code(),{"status":"unavailable"})
            self.assertEqual(worker.call_count,1)
            scope.begin()
            self.assertEqual(scope.review_musicu_paint_code(),{"status":"unavailable"})
            self.assertEqual(worker.call_count,1)
            scope.finish(True)
            scope=self.scoped()
            changed=self.game/"changed"
            changed.write_bytes(UNRELATED);os.replace(changed,self.exe)
            self.assertEqual(scope.review_musicu_paint_code(),{"status":"unavailable"})
            self.assertEqual(worker.call_count,1)
        self.assertEqual(self.ini.read_bytes(),FULL)

    def test_changed_technical_file_during_review_refuses_scalar(self):
        import inspect_hy_metadata_static as metadata
        scope=self.scoped()
        def mutate(*_):
            self.exe.write_bytes(UNRELATED+b"gen")
            return {"status":"static_review","paint":"unverified"}
        with patch.object(metadata,"inspect_rhythm_paint_code",side_effect=mutate):
            self.assertEqual(scope.review_musicu_paint_code(),{"status":"unavailable"})

    def test_optional_technical_worker_failure_never_poisons_valid_pair(self):
        import inspect_hy_metadata_static as metadata
        scope=self.scoped()
        with patch.object(metadata,"inspect_rhythm_paint_code",side_effect=RuntimeError("private decoder error")):
            self.assertEqual(scope.review_musicu_paint_code(),{"status":"unavailable"})
        scope.begin()
        self.assertEqual(scope.finish(True),"unchanged")

    def test_actual_scope_wrapper_resets_only_after_owned_close(self):
        scope = self.scoped()
        profile = explorer.title_profile("1" * 40, control_identity=True)
        diagnostic, launches = {}, []
        def verify(game, *, progress):
            cwd, exe = capture.verified_game(game)
            return None, cwd, exe, RuntimeError
        @contextmanager
        def owned(device, cwd, exe, error, *, progress, **kw):
            launches.append(cwd)
            progress("spawn")
            try:
                yield object()
            finally:
                # A real pair's state stays changed until the owned child
                # has closed. Only the existing closure label is accepted.
                self.assertEqual(self.ini.read_bytes(), FPS30)
                progress("closed")
        with patch.object(explorer, "verified_runtime", side_effect=verify), \
                patch.object(explorer, "owned_hy_child", side_effect=owned), \
                patch.object(explorer, "OriginalControlCatalog"):
            for _ in range(2):
                with explorer.start_hy_original_control(self.game, profile, lambda _: None, diagnostic,
                        control_identity=True, cold_ini=scope):
                    self.ini.write_bytes(FPS30)
                    self.assertEqual(self.ini.read_bytes(), FPS30)
                self.assertEqual(self.ini.read_bytes(), FULL)
        self.assertEqual(launches, [self.game, self.game])
        self.assertEqual(diagnostic["cold_ini_outcomes"], {"restored": 2})

    def test_unclosed_child_cannot_restore_or_start_another_pair(self):
        scope = self.scoped()
        profile = explorer.title_profile("1" * 40, control_identity=True)
        diagnostic = {}
        def verify(game, *, progress):
            cwd, exe = capture.verified_game(game)
            return None, cwd, exe, RuntimeError
        @contextmanager
        def owned(device, cwd, exe, error, *, progress, **kw):
            progress("spawn")
            yield object()  # Deliberately no successful owned close receipt.
        with patch.object(explorer, "verified_runtime", side_effect=verify) as verified, \
                patch.object(explorer, "owned_hy_child", side_effect=owned), \
                patch.object(explorer, "OriginalControlCatalog"):
            with self.assertRaisesRegex(Refused, "explore_action_receipt"):
                with explorer.start_hy_original_control(self.game, profile, lambda _: None, diagnostic,
                        control_identity=True, cold_ini=scope):
                    self.ini.write_bytes(FPS30)
            self.assertEqual(self.ini.read_bytes(), FPS30)
            with self.assertRaisesRegex(Refused, "adapter_unavailable"):
                with explorer.start_hy_original_control(self.game, profile, lambda _: None, diagnostic,
                        control_identity=True, cold_ini=scope):
                    self.fail("unclosed original allowed another pair")
            self.assertEqual(verified.call_count, 1)
        self.assertEqual(diagnostic["cold_ini_outcomes"], {"not_closed": 1})

    def test_regular_stock_replacement_supported_but_foreign_files_refused(self):
        scope = self.scoped(); scope.begin()
        changed = self.game / "generated-temporary.ini"
        changed.write_bytes(FPS30); os.replace(changed, self.ini)
        self.assertEqual(scope.finish(True), "restored")
        scope.begin(); self.ini.write_bytes(FPS30)
        mutable = self.game / "generated-executable"
        mutable.write_bytes(UNRELATED); os.replace(mutable, self.exe)
        with self.assertRaises(capture.NativeLaunchRefused):
            scope.finish(True)
        self.assertEqual(self.ini.read_bytes(), FPS30)
        with self.assertRaises(capture.NativeLaunchRefused):
            scope.ready()

    def test_missing_oversized_and_atomic_failure_do_not_restore(self):
        for fault in ("missing", "oversized", "atomic"):
            with self.subTest(fault=fault):
                self.ini.write_bytes(FULL)
                scope = self.scoped(); scope.begin()
                self.ini.write_bytes(FPS30 if fault != "oversized" else b"X" * 4097)
                if fault == "missing": self.ini.unlink()
                if fault == "atomic":
                    with patch.object(capture.os, "replace", side_effect=PermissionError):
                        with self.assertRaises(PermissionError): scope.finish(True)
                    self.assertEqual(self.ini.read_bytes(), FPS30)
                else:
                    with self.assertRaises((OSError, capture.NativeLaunchRefused)): scope.finish(True)
                with self.assertRaises(capture.NativeLaunchRefused): scope.ready()
                self.assertFalse(list(self.game.glob(".urgal-cold-ini-*")))

    def test_symlink_and_hardlink_refusal_never_modifies_other_file(self):
        other = self.root / "foreign.ini"
        other.write_bytes(FPS30)
        for kind in ("symlink", "hardlink"):
            with self.subTest(kind=kind):
                self.ini.write_bytes(FULL)
                scope = self.scoped(); scope.begin()
                self.ini.unlink()
                try:
                    if kind == "symlink": self.ini.symlink_to(other)
                    else: os.link(other, self.ini)
                except (OSError, NotImplementedError):
                    continue  # Windows may not grant symlink creation.
                with self.assertRaises(capture.NativeLaunchRefused): scope.finish(True)
                self.assertEqual(other.read_bytes(), FPS30)
                self.ini.unlink()
                with self.assertRaises(capture.NativeLaunchRefused): scope.ready()
        self.assertEqual(other.read_bytes(), FPS30)

    def test_replaced_owned_directory_never_receives_baseline(self):
        scope = self.scoped(); scope.begin(); self.ini.write_bytes(FPS30)
        former = self.run / "former-game"
        self.game.rename(former)
        self.game.mkdir()
        self.exe.write_bytes(UNRELATED); self.ini.write_bytes(FPS30)
        with self.assertRaises(capture.NativeLaunchRefused): scope.finish(True)
        self.assertEqual(self.ini.read_bytes(), FPS30)
        self.assertEqual((former / "SR.ini").read_bytes(), FPS30)
        with self.assertRaises(capture.NativeLaunchRefused): scope.ready()

    def test_initial_scope_and_pin_required(self):
        with self.assertRaises(capture.NativeLaunchRefused):
            capture.ColdReplayIni(self.game, self.root)
        self.ini.write_bytes(FPS30)
        with self.assertRaisesRegex(capture.NativeLaunchRefused, "unsupported_native_build"):
            self.scoped()
