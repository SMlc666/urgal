"""Generated cache transport controls; never reads an actual game archive."""
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from types import SimpleNamespace
import tempfile
import unittest
from unittest.mock import patch

import native_entis_cache as entis
from native_hy_cache import CacheRefused, PORTABLE_KEY as HY_KEY, seal


class EntisCacheTests(unittest.TestCase):
    def test_only_explicit_entis_pin_becomes_a_different_cache_key(self):
        self.assertTrue(entis.PORTABLE_KEY.endswith(entis.ZIP_SHA256))
        self.assertNotEqual(entis.PORTABLE_KEY, HY_KEY)

    def test_receipt_requires_full_http_zip_and_never_retries(self):
        source_id = "generated_identifier_only"
        with tempfile.TemporaryDirectory() as root:
            dst = Path(root) / "source.zip"
            for body, report, ret, allowed in (
                (b"PK\x03\x04", b"200 4", 0, True),
                (b"PK\x03\x04", b"206 4", 0, False),
                (b"PK\x03\x04", b"200 4", 33, False),
                (b"PK\x03\x04", b"unobserved", 0, False),
                (b"<html>download quota exceeded</html>", b"200 35", 0, False),
                (b"PK\x03\x04a", b"200 5", 0, False),
            ):
                with self.subTest(report=report, ret=ret):
                    dst.write_bytes(body)
                    receipt = StringIO()
                    with (patch.object(entis, "ZIP_SIZE", 4), redirect_stdout(receipt),
                          patch.object(entis.subprocess, "run", return_value=SimpleNamespace(
                              returncode=ret, stdout=report,
                          )) as run):
                        if allowed:
                            entis.fetch(source_id, dst)
                            self.assertIn("zip_candidate", receipt.getvalue())
                        else:
                            with self.assertRaisesRegex(CacheRefused, "^DOWNLOAD_UNVERIFIED$"):
                                entis.fetch(source_id, dst)
                        run.assert_called_once()
                        argv = run.call_args.args[0]
                    self.assertNotIn("--retry", argv)
                    self.assertNotIn("--location", argv)
                    self.assertNotIn(source_id, receipt.getvalue())
                    self.assertNotIn(str(dst), receipt.getvalue())

    def test_wrong_full_archive_pin_never_opens_gpg_or_cache_path(self):
        with tempfile.TemporaryDirectory() as root:
            src, dst = Path(root) / "source.zip", Path(root) / "sealed.gpg"
            data = b"PK\x03\x04not the pinned archive"
            src.write_bytes(data)
            with patch.object(entis.subprocess, "run") as run:
                with self.assertRaisesRegex(CacheRefused, "^PIN_UNVERIFIED$"):
                    seal(src, dst, "asset-free-test1", size=len(data), digest="0" * 64)
            run.assert_not_called()
            self.assertFalse(dst.exists())
