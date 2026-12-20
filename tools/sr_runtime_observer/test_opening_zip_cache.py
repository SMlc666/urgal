import contextlib
import hashlib
import io
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zipfile

import hosted_opening as hosted
import opening_zip_cache as cache


TEST_KEY = "fixture_test_123"
SECOND_KEY = "another_test_123"
LOCATOR = "unit-test-locator-never-print"
MAX = 1024 * 1024


def make_zip(path, ini=b"synthetic config"):
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("fixture/SR.exe", b"synthetic program")
        archive.writestr("fixture/SR.ini", ini)
    return hashlib.sha256(path.read_bytes()).hexdigest()


class ZipCacheTests(unittest.TestCase):
    def setUp(self):
        self.base = tempfile.TemporaryDirectory()
        self.addCleanup(self.base.cleanup)
        self.root = Path(self.base.name)
        self.zip = self.root / "fixture.zip"
        self.digest = make_zip(self.zip)
        self.output = io.StringIO()

    def cached(self, mode, key=TEST_KEY, digest=None, limit=MAX):
        return cache.OriginalCache(self.root, self.digest if digest is None else digest,
                                   key, mode, limit)

    def seal(self):
        writer = self.cached("populate")
        with contextlib.redirect_stdout(self.output):
            self.assertTrue(writer.seal(self.zip))
        return writer.path

    @unittest.skipUnless(Path(cache.GPG).is_file(), "GPG integration requires the Linux runner binary")
    def test_round_trip_and_bad_hit_never_overwritten_or_promoted(self):
        encrypted = self.seal()
        self.assertEqual(stat.S_IMODE(encrypted.stat().st_mode), 0o600)
        self.assertFalse(encrypted.read_bytes().startswith(b"PK"))
        dest = self.root / "restored.zip"
        good_bytes = encrypted.read_bytes()
        with contextlib.redirect_stdout(self.output):
            self.assertTrue(self.cached("restore").restore(dest))
            self.assertEqual(dest.read_bytes(), self.zip.read_bytes())
            dest.unlink()
            for wrong in (self.cached("restore", key=SECOND_KEY),
                          self.cached("restore", digest="1"*64),
                          self.cached("restore", limit=16)):
                self.assertFalse(wrong.restore(dest))
                self.assertFalse(dest.exists())
            damaged = good_bytes[:-1] + bytes([good_bytes[-1] ^ 1])
            encrypted.write_bytes(damaged)
            self.assertFalse(self.cached("restore").restore(dest))
            self.assertFalse(self.cached("populate").seal(self.zip))
            self.assertFalse(dest.exists())
        self.assertEqual(encrypted.read_bytes(), damaged)
        self.assertEqual({p.name for p in self.root.iterdir()}, {encrypted.name, self.zip.name})
        self.assertNotIn(TEST_KEY, self.output.getvalue())
        self.assertNotIn(str(self.root), self.output.getvalue())

    @unittest.skipUnless(Path(cache.GPG).is_file(), "GPG integration requires the Linux runner binary")
    def test_authenticated_aes128_with_correct_pin_does_not_count(self):
        dest = self.root / "restored.zip"
        encrypted = self.root / cache.CACHE_NAME
        real_popen = subprocess.Popen

        def change_cipher(argv, **kwargs):
            argv = ["AES128" if arg == "AES256" else arg for arg in argv]
            return real_popen(argv, **kwargs)

        with tempfile.TemporaryDirectory(dir=self.root) as gpg_home, \
                self.zip.open("rb") as src, encrypted.open("x+b") as dst, \
                patch.object(cache.subprocess, "Popen", side_effect=change_cipher):
            # GPG has written a full, authenticated AES128 message, but our
            # publishing helper rejects the mismatched cipher status.
            with self.assertRaisesRegex(ValueError, "unauthenticated cache crypto"):
                cache._crypt(Path(gpg_home), src, dst, TEST_KEY, MAX, encrypt=True)
        self.assertGreater(encrypted.stat().st_size, self.zip.stat().st_size)
        encrypted.chmod(0o600)
        with contextlib.redirect_stdout(self.output):
            self.assertFalse(self.cached("restore").restore(dest))
        self.assertFalse(dest.exists())

    def test_missing_key_and_untrusted_cache_nodes_do_not_launch_gpg(self):
        dest = self.root / "read.zip"
        source = self.root / cache.CACHE_NAME
        writable = self.root / "generated-data"
        writable.write_bytes(b"cache data")
        with patch.object(cache, "_crypt") as gpg, contextlib.redirect_stdout(self.output):
            self.assertFalse(self.cached("populate", key="").seal(self.zip))
            self.assertFalse(self.cached("restore", key="").restore(dest))
            self.assertFalse(self.cached("populate", digest="1"*64).seal(self.zip))
            self.assertFalse(self.cached("restore").restore(dest))
            source.symlink_to(writable)
            self.assertFalse(self.cached("restore").restore(dest))
            source.unlink()
            writable.chmod(0o600)
            os.link(writable, source)
            self.assertFalse(self.cached("restore").restore(dest))
            source.unlink()
            source.write_bytes(b"private-chmod-required")
            source.chmod(0o644)
            self.assertFalse(self.cached("restore").restore(dest))
            source.chmod(0o600)
            with source.open("r+b") as stream:
                stream.truncate(MAX + cache.CIPHERTEXT_OVERHEAD + 1)
            self.assertFalse(self.cached("restore").restore(dest))
        gpg.assert_not_called()

    def test_key_and_outputs_carry_only_public_pin_and_literal_receipt(self):
        self.assertIsNone(cache.cache_key(self.digest, ""))
        self.assertIsNone(cache.cache_key("not a hash", TEST_KEY))
        key = cache.cache_key(self.digest, TEST_KEY)
        out = self.root / "workflow-output"
        with patch.dict(os.environ, {"GITHUB_OUTPUT": str(out)}, clear=True):
            cache.output("key", key)
            cache.output("cache_sealed", "true")
            with self.assertRaises(ValueError):
                cache.output("key", TEST_KEY)
        self.assertEqual(out.read_text(), f"key={cache.CACHE_KEY_PREFIX}{self.digest}\ncache_sealed=true\n")

    @unittest.skipUnless(Path(cache.GPG).is_file(), "GPG integration requires the Linux runner binary")
    def test_hosted_matrix_hit_is_byte_exact_and_never_calls_drive(self):
        self.seal()
        out, downloaded, runner = self._host("original-diagnostic-matrix", "restore")
        self.assertIn("OPENING_ORIGINAL_CACHE=HIT", out)
        self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=original_diagnostic_matrix", out)
        self.assertEqual((downloaded, runner), (0, 1))

    @unittest.skipUnless(Path(cache.GPG).is_file(), "GPG integration requires the Linux runner binary")
    def test_hosted_bad_hit_falls_back_to_drive_and_does_not_reseed(self):
        putative_hit = self.root / cache.CACHE_NAME
        bad = b"not ciphertext"
        putative_hit.write_bytes(bad)
        putative_hit.chmod(0o600)
        out, downloaded, runner = self._host("surface-virtual-windowed-large", "restore")
        self.assertIn("OPENING_ORIGINAL_CACHE=REJECTED", out)
        self.assertIn("ORIGINAL_PAIR=NOT_RUN", out)
        self.assertEqual(putative_hit.read_bytes(), bad)
        self.assertEqual((downloaded, runner), (1, 1))
        self.assertFalse((self.root / "workflow-output").exists())

    @unittest.skipUnless(Path(cache.GPG).is_file(), "GPG integration requires the Linux runner binary")
    def test_hosted_not_run_still_issues_ciphertext_save_receipt_after_pin(self):
        out, downloaded, runner = self._host("surface-virtual-windowed-large", "populate")
        self.assertEqual((downloaded, runner), (1, 1))
        self.assertIn("OPENING_ORIGINAL_CACHE=SEALED", out)
        self.assertIn("ORIGINAL_PAIR=NOT_RUN", out)
        self.assertEqual((self.root / "workflow-output").read_text(), "cache_sealed=true\n")
        self.assertTrue((self.root / cache.CACHE_NAME).is_file())

    @unittest.skipUnless(Path(cache.GPG).is_file(), "GPG integration requires the Linux runner binary")
    def test_worker_cannot_seed_cache_from_mutated_original_zip(self):
        out, downloaded, runner = self._host("surface-virtual-windowed-large", "populate", mutate=True)
        self.assertEqual((downloaded, runner), (1, 1))
        self.assertNotIn("OPENING_ORIGINAL_CACHE=SEALED", out)
        self.assertFalse((self.root / "workflow-output").exists())
        self.assertFalse((self.root / cache.CACHE_NAME).exists())

    def test_bad_pin_is_never_encrypted_or_saved(self):
        for mode in ("surface-virtual-windowed-large", "original-diagnostic-matrix"):
            with self.subTest(mode=mode):
                out, downloaded, runner = self._host(mode, "populate", wrong_pin=True)
                self.assertEqual((downloaded, runner), (1, 0))
                self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=source_pin_mismatch", out)
                self.assertFalse((self.root / "workflow-output").exists())
                self.assertFalse((self.root / cache.CACHE_NAME).exists())

    @unittest.skipUnless(Path(cache.GPG).is_file(), "GPG integration requires the Linux runner binary")
    def test_cache_only_authenticated_hit_runs_exactly_one_native_worker_without_fetch_or_seal(self):
        self.seal()
        with patch.object(cache.OriginalCache, "seal") as seal:
            out, downloaded, runner = self._host("surface-virtual-windowed-large", "restore",
                                                  cache_only="1")
            seal.assert_not_called()
        self.assertEqual((downloaded, runner), (0, 1))
        self.assertIn("OPENING_ORIGINAL_CACHE=HIT", out)
        self.assertEqual(out.splitlines()[-1], "ORIGINAL_PAIR=NOT_RUN CURSOR=opening_worker_report_unverified")
        self.assertFalse((self.root / "workflow-output").exists())

    @unittest.skipUnless(Path(cache.GPG).is_file(), "GPG integration requires the Linux runner binary")
    def test_cache_only_missing_auth_or_pin_failure_never_fetches_runs_or_seals(self):
        mode = "surface-virtual-windowed-large"
        unavailable = "ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified"

        def rejected(state, **kwargs):
            with patch.object(cache.OriginalCache, "seal") as seal:
                out, downloaded, runner = self._host(mode, state, cache_only="1", **kwargs)
                seal.assert_not_called()
            self.assertEqual((downloaded, runner), (0, 0))
            self.assertEqual(out.splitlines()[-1], unavailable)
            self.assertFalse((self.root / "workflow-output").exists())

        for state in ("restore", "populate", "disabled", "bad"):
            with self.subTest(missing_cache_state=state):
                rejected(state)
        encrypted = self.seal()
        rejected("restore", key=SECOND_KEY)
        rejected("restore", wrong_pin=True)
        encrypted.write_bytes(b"not authenticated ciphertext")
        rejected("restore")
        self.assertEqual(encrypted.read_bytes(), b"not authenticated ciphertext")

    def test_cache_only_rejects_non_native_modes_and_non_boolean_env(self):
        for mode, flag in (("real", "1"), ("input-diagnostic", "1"), ("rehearse", "1"),
                           ("surface-virtual-windowed-large", "true"),
                           ("surface-virtual-windowed-large", ""),
                           ("surface-virtual-windowed-large", " 1")):
            with self.subTest(mode=mode, flag=flag):
                with patch.object(cache.OriginalCache, "restore") as restore, \
                        patch.object(cache.OriginalCache, "seal") as seal:
                    out, downloaded, runner = self._host(mode, "restore", cache_only=flag)
                    restore.assert_not_called()
                    seal.assert_not_called()
                self.assertEqual((out.strip(), downloaded, runner),
                                 ("ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_invalid", 0, 0))

    @unittest.skipUnless(Path(cache.GPG).is_file(), "GPG integration requires the Linux runner binary")
    def test_nosync_and_authored_use_one_worker_and_never_change_the_cache(self):
        authored = b"[SR]\r\nFPSMode=Full\r\nCaption=\x83\x65\r\n[Other]\r\nFull=other\r\n"
        nosync = authored.replace(b"FPSMode=Full", b"FPSMode=NoSync")
        self.digest = make_zip(self.zip, authored)
        archive = self.zip.read_bytes()
        encrypted = self.seal()
        ciphertext = encrypted.read_bytes()
        with patch.object(hosted, "ORIGINAL_WINDOW_INI", hashlib.sha256(authored).hexdigest()), \
                patch.object(cache.OriginalCache, "seal") as seal, \
                patch("opening_evidence.publish") as publish:
            for choice, expected, label in ((None, authored, "authored"), ("0", authored, "authored"),
                                             ("1", nosync, "nosync")):
                with self.subTest(choice=choice):
                    out, fetched, workers = self._host(hosted.CORE_TRACE_MODE, "restore",
                                                       cache_only="1", nosync=choice, worker_ini=expected)
                    self.assertEqual((fetched, workers), (0, 1))
                    self.assertIn(f"OPENING_FPS_PROFILE={label}", out.splitlines())
                    self.assertEqual(out.splitlines()[-1],
                                     "ORIGINAL_PAIR=NOT_RUN CURSOR=opening_worker_report_unverified")
                    self.assertFalse((self.root / "workflow-output").exists())
                    self.assertEqual(encrypted.read_bytes(), ciphertext)
                    self.assertEqual(self.zip.read_bytes(), archive)
            seal.assert_not_called()
            publish.assert_not_called()

    @unittest.skipUnless(Path(cache.GPG).is_file(), "GPG integration requires the Linux runner binary")
    def test_nosync_rejects_unverified_restore_or_config_before_worker(self):
        authored = b"[SR]\r\nFPSMode=Full\r\n"
        bad_configs = (b"[Other]\r\nFPSMode=Full\r\n",
                       b"[SR]\r\nFPSMode=Full\r\nFPSMode=NoSync\r\n",
                       b"[Other]\r\nfpsmode=Full\r\n[SR]\r\nFPSMode=Full\r\n",
                       b"[SR]\r\nFPSMode= Full\r\n",
                       b"[SR]\nFPSMode=Full\n",
                       b"[SR]\r\nFPSMode=Full\r\n[SR]\r\n",
                       b"[SR]\r\nFPSMode=Full")
        encrypted = self.root / cache.CACHE_NAME
        missing, fetched, workers = self._host(hosted.CORE_TRACE_MODE, "restore",
                                               cache_only="1", nosync="1")
        self.assertEqual((fetched, workers), (0, 0))
        self.assertEqual(missing.splitlines()[-1], "ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified")
        self.assertNotIn("OPENING_FPS_PROFILE=", missing)
        cases = [(raw, hashlib.sha256(raw).hexdigest()) for raw in bad_configs]
        for raw, test_digest in cases + [(authored, "4" * 64)]:
            with self.subTest(raw=raw, test_digest=test_digest):
                self.digest = make_zip(self.zip, raw)
                self.seal()
                ciphertext = encrypted.read_bytes()
                with patch.object(hosted, "ORIGINAL_WINDOW_INI", test_digest), \
                        patch.object(cache.OriginalCache, "seal") as seal, \
                        patch("opening_evidence.publish") as publish:
                    out, fetched, workers = self._host(hosted.CORE_TRACE_MODE, "restore",
                                                       cache_only="1", nosync="1")
                    seal.assert_not_called()
                    publish.assert_not_called()
                self.assertEqual((fetched, workers), (0, 0))
                self.assertEqual(out.splitlines()[-1],
                                 "ORIGINAL_PAIR=NOT_RUN CURSOR=source_diagnostic_nosync_ini_unverified")
                self.assertNotIn("OPENING_FPS_PROFILE=", out)
                self.assertFalse((self.root / "workflow-output").exists())
                self.assertEqual(encrypted.read_bytes(), ciphertext)
                encrypted.unlink()

    def test_nosync_option_requires_exact_boolean_core_trace_and_verified_cache_policy(self):
        for mode, cache_flag, choice in ((hosted.CORE_TRACE_MODE, "0", "1"),
                                          ("present-trace-virtual", "1", "1"),
                                          ("surface-virtual-windowed-large", "1", "1"),
                                          ("original-diagnostic-matrix", "1", "1"),
                                          ("rehearse", "0", "1"),
                                          (hosted.CORE_TRACE_MODE, "1", "true"),
                                          (hosted.CORE_TRACE_MODE, "1", "")):
            with self.subTest(mode=mode, cache_flag=cache_flag, choice=choice):
                with patch.object(cache.OriginalCache, "restore") as restore, \
                        patch.object(cache.OriginalCache, "seal") as seal, \
                        patch("opening_evidence.publish") as publish:
                    out, fetched, workers = self._host(mode, "restore",
                                                       cache_only=cache_flag, nosync=choice)
                    restore.assert_not_called()
                    seal.assert_not_called()
                    publish.assert_not_called()
                self.assertEqual((out.strip(), fetched, workers),
                                 ("ORIGINAL_PAIR=NOT_RUN CURSOR=source_diagnostic_nosync_invalid", 0, 0))

    def test_nosync_rejects_bad_config_nodes_without_touching_targets(self):
        authored = b"[SR]\r\nFPSMode=Full\r\n"
        other = self.root / "other.ini"
        other.write_bytes(authored)
        game = self.root / "game"
        game.mkdir(mode=0o700)
        ini = game / "SR.ini"
        with patch.object(hosted, "ORIGINAL_WINDOW_INI", hashlib.sha256(authored).hexdigest()):
            for unsafe in (lambda: ini.symlink_to(other), lambda: os.link(other, ini),
                           lambda: ini.mkdir(mode=0o700), lambda: os.mkfifo(ini, 0o600)):
                unsafe()
                with self.assertRaises(hosted.SourceFailure) as failed:
                    hosted.set_diagnostic_nosync(game)
                self.assertEqual(failed.exception.stage, hosted.SourceStage.NOSYNC_INI_UNVERIFIED)
                self.assertEqual(other.read_bytes(), authored)
                if ini.is_dir():
                    ini.rmdir()
                else:
                    ini.unlink()
            alias = self.root / "linked-game"
            alias.symlink_to(game, target_is_directory=True)
            ini.write_bytes(authored)
            with self.assertRaises(hosted.SourceFailure):
                hosted.set_diagnostic_nosync(alias)
            self.assertEqual(ini.read_bytes(), authored)

    @unittest.skipUnless(Path(cache.GPG).is_file(), "GPG integration requires the Linux runner binary")
    def test_matched_pair_requires_calibrated_cache_and_cannot_export(self):
        authored = b"[SR]\r\nFPSMode=Full\r\n"
        self.digest = make_zip(self.zip, authored)
        encrypted = self.seal()
        before = encrypted.read_bytes()
        mode = hosted.VIRTUAL_PAIR_MODE
        stale = self.root / "opening-evidence.tar.gpg"
        with patch.object(cache.OriginalCache, "seal") as seal, \
                patch("opening_evidence.publish") as publish, \
                patch.object(hosted, "ORIGINAL_WINDOW_INI", hashlib.sha256(authored).hexdigest()):
            for cache_flag, nosync, key, references, cursor in (
                    ("1", "1", TEST_KEY, True, "source_cache_only_invalid"),
                    ("1", None, TEST_KEY, False, "source_cache_only_invalid"),
                    ("0", "1", TEST_KEY, False, "source_diagnostic_nosync_invalid"),
                    ("1", "1", SECOND_KEY, False, "source_cache_only_unverified")):
                with self.subTest(cursor=cursor, nosync=nosync):
                    out, fetched, workers = self._host(mode, "restore", cache_only=cache_flag,
                                                       nosync=nosync, key=key, references=references)
                    self.assertEqual((fetched, workers), (0, 0))
                    self.assertEqual(out.splitlines()[-1], "ORIGINAL_PAIR=NOT_RUN CURSOR=" + cursor)
                    self.assertNotIn("OPENING_FPS_PROFILE=", out)
            for old_file in (False, True):
                if old_file:
                    stale.write_bytes(b"stale")
                out, fetched, workers = self._host(mode, "restore", cache_only="1", nosync="1",
                                                   worker_ini=authored.replace(b"=Full", b"=NoSync"))
                self.assertEqual((fetched, workers), (0, 1))
                self.assertIn("OPENING_FPS_PROFILE=matched_nosync", out.splitlines())
                self.assertEqual(out.splitlines()[-1],
                                 "ORIGINAL_PAIR=NOT_RUN CURSOR=opening_worker_report_unverified")
                if not old_file:
                    self.assertFalse(stale.exists())
            seal.assert_not_called()
            publish.assert_not_called()
        self.assertEqual(encrypted.read_bytes(), before)
        self.assertFalse((self.root / "workflow-output").exists())
        self.assertEqual((self.root / "opening-evidence.tar.gpg").read_bytes(), b"stale")

    @unittest.skipUnless(Path(cache.GPG).is_file(), "GPG integration requires the Linux runner binary")
    def test_profile_matrix_needs_cache_and_native_calibration(self):
        encrypted = self.seal()
        before = encrypted.read_bytes()
        mode = hosted.FPS_MATRIX_MODE
        with patch.object(cache.OriginalCache, "seal") as seal, patch("opening_evidence.publish") as publish:
            for cache_flag, references, key, nosync, cursor in (
                    ("0", False, TEST_KEY, None, "source_cache_only_invalid"),
                    ("1", True, TEST_KEY, None, "source_cache_only_invalid"),
                    ("1", False, SECOND_KEY, None, "source_cache_only_unverified"),
                    ("1", False, TEST_KEY, "1", "source_diagnostic_nosync_invalid"),
                    ("1", False, TEST_KEY, None, "original_fps_matrix")):
                out, fetched, workers = self._host(mode, "restore", cache_only=cache_flag,
                                                   references=references, key=key, nosync=nosync)
                self.assertEqual((fetched, workers), (0, int(cursor == "original_fps_matrix")))
                self.assertEqual(out.splitlines()[-1], "ORIGINAL_PAIR=NOT_RUN CURSOR=" + cursor)
            seal.assert_not_called()
            publish.assert_not_called()
        self.assertEqual(encrypted.read_bytes(), before)
        self.assertFalse((self.root/"workflow-output").exists())

    @unittest.skipUnless(Path(cache.GPG).is_file(), "GPG integration requires the Linux runner binary")
    def test_explicit_esc_portable_reads_native_seal_without_legacy_fallback(self):
        from opening_cache_seed import native_cache_library

        authored = b"[SR]\r\nFPSMode=Full\r\n"
        nosync = authored.replace(b"FPSMode=Full", b"FPSMode=NoSync")
        self.digest = make_zip(self.zip, authored)
        repo = self.root / "checkout"
        repo.mkdir()
        portable = repo / hosted.PORTABLE_HY_CACHE_DIR / cache.CACHE_NAME
        old_umask = os.umask(0o077)
        try:
            native_cache_library().seal(
                self.zip, portable, TEST_KEY, size=self.zip.stat().st_size,
                digest=self.digest, scratch_dir=self.root,
            )
        finally:
            os.umask(old_umask)
        capture = dict(cache_only="1", nosync="1", worker_ini=nosync, repo=repo)
        selected = dict(capture, portable_choice="1", locator="")
        unverified = "ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified"
        sealed = portable.read_bytes()
        with patch.object(hosted, "ORIGINAL_WINDOW_INI", hashlib.sha256(authored).hexdigest()), \
                patch.object(cache.OriginalCache, "seal") as seal, patch("opening_evidence.publish") as publish:
            out, fetched, workers = self._host(hosted.ESCAPE_PAIR_MODE, "restore", **selected)
            self.assertIn("OPENING_ORIGINAL_CACHE=HIT", out)
            self.assertEqual((fetched, workers), (0, 1))
            self.assertFalse((self.root / cache.CACHE_NAME).exists())
            self.assertFalse((self.root / "urgal-gdown").exists())
            self.assertEqual(portable.read_bytes(), sealed)

            # The default legacy source never sees the portable entry.
            out, fetched, workers = self._host(hosted.ESCAPE_PAIR_MODE, "restore", **capture)
            self.assertEqual((out.splitlines()[-1], fetched, workers), (unverified, 0, 0))
            seal.assert_not_called()
            publish.assert_not_called()
        legacy = self.seal()
        before_legacy = legacy.read_bytes()
        with patch.object(hosted, "ORIGINAL_WINDOW_INI", hashlib.sha256(authored).hexdigest()), \
                patch.object(cache.OriginalCache, "seal") as seal, patch("opening_evidence.publish") as publish:
            for state, changed in (
                ("disabled", {}), ("populate", {}), ("restore", {"key": SECOND_KEY}),
                ("restore", {"wrong_pin": True}),
            ):
                with self.subTest(state=state, changed=changed):
                    out, fetched, workers = self._host(hosted.ESCAPE_PAIR_MODE, state, **selected, **changed)
                    self.assertEqual((out.splitlines()[-1], fetched, workers), (unverified, 0, 0))

            portable.write_bytes(b"not authenticated ciphertext")
            out, fetched, workers = self._host(hosted.ESCAPE_PAIR_MODE, "restore", **selected)
            self.assertEqual((out.splitlines()[-1], fetched, workers), (unverified, 0, 0))
            self.assertEqual(portable.read_bytes(), b"not authenticated ciphertext")

            # A corrupt portable entry cannot override a legacy run.
            out, fetched, workers = self._host(hosted.ESCAPE_PAIR_MODE, "restore", **capture)
            self.assertIn("OPENING_ORIGINAL_CACHE=HIT", out)
            self.assertEqual((fetched, workers), (0, 1))

            portable.unlink()
            out, fetched, workers = self._host(hosted.ESCAPE_PAIR_MODE, "restore", **selected)
            self.assertEqual((out.splitlines()[-1], fetched, workers), (unverified, 0, 0))
            portable.parent.rmdir()
            portable.parent.symlink_to(self.root, target_is_directory=True)
            out, fetched, workers = self._host(hosted.ESCAPE_PAIR_MODE, "restore", **selected)
            self.assertEqual((out.splitlines()[-1], fetched, workers), (unverified, 0, 0))
            seal.assert_not_called()
            publish.assert_not_called()
        self.assertFalse((self.root / "workflow-output").exists())
        self.assertEqual(legacy.read_bytes(), before_legacy)

    def test_portable_selection_refuses_wrong_mode_flags_or_locator_before_io(self):
        for mode, overrides in (
            (hosted.VIRTUAL_PAIR_MODE, {}),
            ("rehearse", {}),
            (hosted.ESCAPE_PAIR_MODE, {"cache_only": "0"}),
            (hosted.ESCAPE_PAIR_MODE, {"nosync": "0"}),
            (hosted.ESCAPE_PAIR_MODE, {"portable_choice": "/tmp/not-a-switch"}),
            (hosted.ESCAPE_PAIR_MODE, {"locator": LOCATOR}),
        ):
            with self.subTest(mode=mode, overrides=overrides), patch.object(cache.OriginalCache, "restore") as restore:
                kwargs = dict(portable_choice="1", cache_only="1", nosync="1", locator="")
                out, fetched, workers = self._host(mode, "restore", **(kwargs | overrides))
                self.assertIn("ORIGINAL_PAIR=NOT_RUN", out)
                self.assertEqual((fetched, workers), (0, 0))
                restore.assert_not_called()

    def _host(self, mode, state, *, wrong_pin=False, mutate=False, cache_only=None,
              key=TEST_KEY, nosync=None, worker_ini=None, references=False,
              portable_choice=None, repo=None, locator=LOCATOR):
        python = self.root / "urgal-gdown/bin/python"
        godot = python if portable_choice is None else self.root / "godot-stub"
        godot.parent.mkdir(parents=True, exist_ok=True)
        godot.touch(mode=0o700)
        out = io.StringIO()
        env = {"RUNNER_TEMP": str(self.root), "SR_OPENING_DRIVE_FILE_ID": locator,
               "GITHUB_OUTPUT": str(self.root / "workflow-output"), cache.KEY_NAME: key,
               "GODOT_BIN": str(godot),
               cache.MODE_NAME: state}
        if portable_choice is not None:
            env[hosted.PORTABLE_ESC_CACHE_NAME] = portable_choice
        if cache_only is not None:
            env[hosted.CACHE_ONLY_NAME] = cache_only
        if nosync is not None:
            env[hosted.NOSYNC_NAME] = nosync
        restricted = {cache.KEY_NAME, cache.MODE_NAME, hosted.CACHE_ONLY_NAME,
                      hosted.NOSYNC_NAME, hosted.PORTABLE_ESC_CACHE_NAME, "GITHUB_OUTPUT"}

        def fetch(file_id, bundle, child_env, interpreter):
            self.assertEqual(file_id, LOCATOR)
            self.assertEqual(interpreter, str(python))
            self.assertFalse(set(child_env) & restricted)
            bundle.write_bytes(self.zip.read_bytes())

        matrix_started = 0

        def matrix(run, bundle, digest, *, fps_profiles=False):
            nonlocal matrix_started
            self.assertEqual(fps_profiles, mode == hosted.FPS_MATRIX_MODE)
            hosted.unpack(bundle, run / "game", digest)
            matrix_started += 1

        def process(args, *, env, **kwargs):
            run = Path(args[-2])
            self.assertEqual((run / "game/SR.exe").read_bytes(), b"synthetic program")
            self.assertFalse(set(env) & restricted)
            if mode in (hosted.VIRTUAL_PAIR_MODE, hosted.ESCAPE_PAIR_MODE) and nosync == "1":
                self.assertEqual(env[hosted.MATCHED_NOSYNC_WORKER], "1")
                if mode == hosted.ESCAPE_PAIR_MODE:
                    self.assertEqual(env[hosted.ESCAPE_PAIR_WORKER], "1")
                self.assertEqual(env["SR_OPENING_REAL_VIRTUAL"], "1")
                self.assertFalse((run / ".seal-enabled").exists())
                self.assertEqual(args[-1], str(godot))
            else:
                self.assertNotIn(hosted.MATCHED_NOSYNC_WORKER, env)
            if worker_ini is not None:
                self.assertEqual((run / "game/SR.ini").read_bytes(), worker_ini)
                self.assertEqual((run / "original_zip_sha256.zip").read_bytes(), self.zip.read_bytes())
                self.assertFalse((run / "game/.diagnostic-nosync").exists())
            if mutate:
                (run / "original_zip_sha256.zip").write_bytes(b"PK\x03\x04untrusted")
            return SimpleNamespace(returncode=2)

        pinned = {"reference_mode": "native-calibration",
                  "original_zip_sha256": "4"*64 if wrong_pin else self.digest}
        if references:
            pinned.pop("reference_mode")
            pinned["references_zip_sha256"] = "b" * 64
        old = os.umask(0o077)
        try:
            with patch.dict(os.environ, env, clear=True), contextlib.redirect_stdout(out), \
                    patch.object(sys, "argv", [hosted.__file__, mode]), \
                    patch.object(hosted, "pins", return_value=pinned), \
                    patch.object(hosted, "ROOT", repo or hosted.ROOT), \
                    patch.object(hosted, "fetch", side_effect=fetch) as downloaded, \
                    patch.object(hosted, "run_original_diagnostic_matrix", side_effect=matrix) as diag, \
                    patch.object(hosted.subprocess, "run", side_effect=process) as worker:
                self.assertEqual(hosted.main(), 2)
        finally:
            os.umask(old)
        self.assertNotIn(TEST_KEY, out.getvalue())
        self.assertNotIn(SECOND_KEY, out.getvalue())
        self.assertNotIn(LOCATOR, out.getvalue())
        self.assertNotIn(str(self.root), out.getvalue())
        return out.getvalue(), downloaded.call_count, matrix_started + worker.call_count

    def test_workflow_esc_portable_is_explicit_exact_and_never_writes_a_cache(self):
        workflows = hosted.ROOT / ".github/workflows"
        text = (workflows / "manual-opening-draft.yml").read_text()
        native = (workflows / "native-runtime-profile.yml").read_text()
        real = text.split("\n  real:\n", 1)[1].split("\n  port-seed:\n", 1)[0]
        admit, steps = real.split("    steps:\n", 1)
        self.assertIn("default: legacy\n        options: [legacy, portable]", text)
        self.assertIn("inputs.esc_original_cache == 'portable' && inputs.mode == 'escape-panel-virtual' "
                      "&& inputs.cache_only && inputs.diagnostic_nosync", admit)
        self.assertIn("    environment: first-opening-approved", admit)
        restore = steps.split("- name: Restore the exact portable Hy ciphertext\n", 1)[1].split("      - name:", 1)[0]
        for token in ("inputs.esc_original_cache == 'portable'",
                      "outputs.key == steps.opening_portable_key.outputs.legacy",
                      "actions/cache/restore@5a3ec84eff668545956fd18022155c47e93e2684",
                      "path: .urgal-native-hy-cache/opening-original.zip.gpg", "enableCrossOsArchive: true"):
            self.assertIn(token, restore)
        self.assertIn("path: .urgal-native-hy-cache/opening-original.zip.gpg", native)
        self.assertNotIn("restore-keys:", restore)
        receipt = steps.split("- name: Require the exact portable cache receipt before provisioning\n", 1)[1]
        receipt = receipt.split("      - name: Check source presence without fetching", 1)[0]
        for token in ("outcome == 'success'", "outputs.cache-hit == 'true'",
                      "outputs.cache-matched-key == steps.opening_portable_key.outputs.portable",
                      "PORTABLE_UNVERIFIED ORIGINAL_PAIR=NOT_RUN", "exit 2"):
            self.assertIn(token, receipt)
        legacy = steps.split("- name: Select the exact encrypted original cache\n", 1)[1].split("      - name:", 1)[0]
        self.assertIn("if: inputs.esc_original_cache == 'legacy'", legacy)
        save = steps.split("- name: Save verified encrypted original ZIP\n", 1)[1].split("      - name:", 1)[0]
        self.assertIn("&& !inputs.cache_only", save)
        self.assertNotIn(".urgal-native-hy-cache", save)

    def test_workflow_saves_only_ciphertext_and_only_after_verified_receipt(self):
        text = (hosted.ROOT / ".github/workflows/manual-opening-draft.yml").read_text()
        for gate in ("github.repository == 'SMlc666/urgal'", "github.ref == 'refs/heads/main'",
                     "github.actor == github.repository_owner", "github.triggering_actor == github.repository_owner",
                     "environment: first-opening-approved"):
            self.assertIn(gate, text)
        self.assertNotIn("restore-keys:", text)
        for step, uses in (("Restore encrypted original ZIP", "restore"),
                           ("Save verified encrypted original ZIP", "save")):
            block = text.split("- name: " + step, 1)[1].split("      - name:", 1)[0]
            self.assertIn(f"actions/cache/{uses}@5a3ec84eff668545956fd18022155c47e93e2684", block)
            self.assertEqual([line.strip() for line in block.splitlines() if "path:" in line],
                             ["path: ${{ runner.temp }}/opening-original.zip.gpg"])
            self.assertNotIn(cache.KEY_NAME, block)
        self.assertIn("!cancelled() && steps.opening.outputs.cache_sealed == 'true'", text)
        self.assertEqual(text.count("&& !inputs.cache_only }}"), 2)
        self.assertIn('if [[ "$SR_OPENING_CACHE_ONLY" != "1" && ', text)
        self.assertIn("outputs.cache-hit == 'true' && 'restore'", text)
        self.assertIn("options: [primary, alternate, third]", text)
        self.assertIn("cache_only:\n        description: Require a verified cached original "
                      "(native diagnostic or matched NoSync pair)\n        type: boolean\n        required: false\n"
                      "        default: false", text)
        self.assertIn("SR_OPENING_CACHE_ONLY: ${{ inputs.cache_only && '1' || '0' }}", text)
        self.assertIn("diagnostic_nosync:\n        description: Use NoSync instead of the authored FPS profile "
                      "(cache-only core present trace or virtual pair)\n        type: boolean\n        required: false\n"
                      "        default: false", text)
        self.assertIn("SR_OPENING_DIAGNOSTIC_NOSYNC: ${{ inputs.diagnostic_nosync && '1' || '0' }}", text)
        self.assertIn('THIRD_LOCATOR_PIN_MISSING ORIGINAL_PAIR=NOT_RUN', text)
        for secret_name in ("SR_OPENING_THIRD_DRIVE_FILE_ID", "SR_OPENING_THIRD_DRIVE_ID_SHA256"):
            self.assertEqual(text.count("inputs.drive_source == 'third' && '" + secret_name + "'"), 2)


if __name__ == "__main__":
    unittest.main()
