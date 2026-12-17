from pathlib import Path
import tempfile
import unittest

from entis_download_receipt import classify


class EntisDownloadReceiptTests(unittest.TestCase):
    def test_small_http_interstitial_is_not_an_archive_or_pin(self):
        cases = (
            (b"", 4, "empty"),
            (b"HTTP partial", 4, "non_zip"),
            (b" \n<!DocType HTMl><title>Too many users have viewed or downloaded this file</title>", 4, "html_quota"),
            (b"<html>unexpected page</html>", 4, "html_other"),
            (b"PK\x03\x04truncated", 4, "zip_size_mismatch"),
            (b"PK\x03\x04", 4, "zip_candidate"),
        )
        with tempfile.TemporaryDirectory() as tmp:
            artifact = Path(tmp) / "artifact.zip"
            self.assertEqual(classify(artifact, 4), "unavailable")
            for content, expected_size, kind in cases:
                with self.subTest(kind=kind):
                    artifact.write_bytes(content)
                    self.assertEqual(classify(artifact, expected_size), kind)
