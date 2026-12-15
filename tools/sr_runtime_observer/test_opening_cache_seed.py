"""No network and no real passphrase used by these seed tests."""
import contextlib
from email.message import Message
import hashlib
import io
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch
from urllib.request import Request
import zipfile

import hosted_opening
import opening_cache_seed as seed
import opening_zip_cache as cache


KEY = "synthetic_key_00"
STORE = "https://release-assets.githubusercontent.com/github-production-release-asset/123/a-b?sig=private"


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


class Response(io.BytesIO):
    def __init__(self, raw, *, final=STORE, code=200, lengths=(), encoding=None):
        super().__init__(raw)
        self.final, self.code = final, code
        self.headers = Message()
        for size in lengths:
            self.headers.add_header("Content-Length", str(size))
        if encoding:
            self.headers.add_header("Content-Encoding", encoding)

    def geturl(self):
        return self.final

    def getcode(self):
        return self.code


class SeedTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.data = (b"generated-first", b"generated-second")
        self.part_pins = tuple(digest(x) for x in self.data)
        self.pin = "a" * 64

    def network(self, chunks=None):
        opener = Mock()
        chunks = self.data if chunks is None else chunks

        def open_part(req, *, timeout):
            self.assertEqual(timeout, 25)
            self.assertNotIn("Authorization", req.headers)
            self.assertIn(req.full_url, seed.URLS)
            body = chunks[seed.URLS.index(req.full_url)]
            return Response(body, lengths=[len(body)])

        opener.open.side_effect = open_part
        return opener

    def test_fixed_urls_and_official_storage_only(self):
        self.assertTrue(seed.storage_url(STORE))
        self.assertTrue(seed.storage_url(
            "https://objects.githubusercontent.com/github-production-release-asset-2e65be/123/a-b"))
        redirect = seed.ReleaseRedirect()
        req = Request(seed.URLS[0])
        moved = redirect.redirect_request(req, None, 302, "", {}, STORE)
        self.assertEqual(moved.full_url, STORE)
        with self.assertRaises(seed.Rejected):
            redirect.redirect_request(moved, None, 302, "", {}, STORE)
        for invalid in (
            STORE.replace("https:", "http:"),
            STORE.replace(".com/", ".com.evil.invalid/"),
            STORE.replace(".com/", ".com@evil.invalid/"),
            STORE.replace(".com/", ".com:444/"),
            STORE.replace("/123/a-b", "/../../confused"),
            STORE + "#bad",
            seed.URLS[1],
        ):
            with self.subTest(invalid=invalid), self.assertRaises(seed.Rejected):
                redirect.redirect_request(req, None, 302, "", {}, invalid)

    def test_part_checks_http_url_encoding_pin_length_and_stream_bound(self):
        origin = seed.URLS[0]
        blob = self.data[0]
        token = digest(blob)
        cases = [
            Response(blob, code=206), Response(blob, encoding="gzip"), Response(blob, final="https://other.invalid"),
            Response(blob, lengths=[len(blob)+1]), Response(blob, lengths=[len(blob), len(blob)]),
            Response(blob, lengths=[0]), Response(blob + b"x", lengths=[len(blob)]), Response(b"wrong"),
        ]
        for result in cases:
            with self.subTest(response=result), self.assertRaises(seed.Rejected):
                seed.fetch_part(Mock(**{"open.return_value": result}), origin, token, io.BytesIO(), 0)
        for total in (0, 26):
            with patch.object(seed, "PART_CAP", 16), patch.object(seed, "COMBINED_CAP", 32):
                dest = io.BytesIO()
                with self.assertRaises(seed.Rejected):
                    seed.fetch_part(Mock(**{"open.return_value": Response(b"x"*17)}), origin,
                                    digest(b"x"*17), dest, total)
                self.assertEqual(dest.getvalue(), b"")

    def test_missing_key_bad_hash_partial_hit_and_existing_path_do_not_download(self):
        opener = self.network()
        for key, pins, state, expected in (
            ("", self.part_pins, "miss", "INPUT_REJECTED"),
            (KEY, ("bad", self.part_pins[1]), "miss", "INPUT_REJECTED"),
            (KEY, (self.part_pins[0],)*2, "miss", "INPUT_REJECTED"),
            (KEY, self.part_pins, "blocked", "CACHE_BLOCKED"),
        ):
            self.assertEqual(seed.seed(self.root, self.pin, key, pins, state, opener=opener), expected)
        cached = self.root / cache.CACHE_NAME
        cached.symlink_to("unowned-ciphertext")
        self.assertEqual(seed.seed(self.root, self.pin, KEY, self.part_pins, "miss", opener=opener), "CACHE_BLOCKED")
        self.assertTrue(cached.is_symlink())
        opener.open.assert_not_called()

    @unittest.skipUnless(Path(cache.GPG).is_file(), "GPG required")
    def test_verified_seed_rejoins_ciphertext_and_is_compatible_with_opening_cache(self):
        initial = self.root / "fixture.zip"
        with zipfile.ZipFile(initial, "w") as zip_file:
            zip_file.writestr("fixture/SR.exe", "synthetic fixture")
        pin = digest(initial.read_bytes())
        with tempfile.TemporaryDirectory(dir=self.root) as scratch, contextlib.redirect_stdout(io.StringIO()):
            writer = cache.OriginalCache(Path(scratch), pin, KEY, "populate", seed.MAX_ZIP)
            self.assertTrue(writer.seal(initial))
            sealed = writer.path.read_bytes()
        half = len(sealed) // 2
        chunks = sealed[:half], sealed[half:]
        pins = tuple(digest(x) for x in chunks)
        opener = self.network(chunks)
        self.assertEqual(seed.seed(self.root, pin, KEY, pins[::-1], "miss", opener=opener), "PARTS_REJECTED")
        self.assertFalse((self.root / cache.CACHE_NAME).exists())
        self.assertEqual(seed.seed(self.root, "1"*64, KEY, pins, "miss", opener=opener), "CIPHERTEXT_REJECTED")
        self.assertEqual(seed.seed(self.root, pin, KEY, pins, "miss", opener=opener), "SEED_VERIFIED")
        self.assertEqual({p.name for p in self.root.iterdir()}, {cache.CACHE_NAME, initial.name})
        self.assertEqual((self.root / cache.CACHE_NAME).read_bytes(), sealed)
        self.assertEqual((self.root / cache.CACHE_NAME).stat().st_mode & 0o777, 0o600)
        untouched = Mock()
        self.assertEqual(seed.seed(self.root, pin, KEY, pins, "hit", opener=untouched), "EXACT_HIT")
        self.assertEqual(seed.seed(self.root, "1"*64, KEY, pins, "hit", opener=untouched), "EXACT_HIT_REJECTED")
        self.assertEqual((self.root / cache.CACHE_NAME).read_bytes(), sealed)
        untouched.open.assert_not_called()
        with contextlib.redirect_stdout(io.StringIO()):
            dest = self.root / "restored.zip"
            self.assertTrue(cache.OriginalCache(self.root, pin, KEY, "restore", seed.MAX_ZIP).restore(dest))
        self.assertEqual(dest.read_bytes(), initial.read_bytes())

    def test_cli_output_only_public_key_and_verified_save_receipt(self):
        env = {seed.KEY_NAME: KEY, "RUNNER_TEMP": str(self.root),
               "SR_SEED_PART_1_SHA256": self.part_pins[0], "SR_SEED_PART_2_SHA256": self.part_pins[1],
               "GITHUB_OUTPUT": str(self.root / "receipt"), "SR_SEED_CACHE_STATE": "miss"}
        old = os.umask(0o077)
        try:
            with patch.dict(os.environ, env, clear=True), patch.object(seed, "pins", return_value={
                    "original_zip_sha256": self.pin}), patch.object(sys, "argv", ["seed", "select"]), \
                    patch.object(seed, "seed", return_value="SEED_VERIFIED") as imported, \
                    contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(seed.main(), 0)
                imported.assert_not_called()
                os.environ[seed.KEY_NAME] = KEY
                sys.argv[1] = "import"
                self.assertEqual(seed.main(), 0)
                self.assertNotIn(KEY, out.getvalue())
                self.assertNotIn(STORE, out.getvalue())
                self.assertNotIn(str(self.root), out.getvalue())
            self.assertEqual((self.root / "receipt").read_text(),
                             f"key={cache.CACHE_KEY_PREFIX}{self.pin}\ncache_sealed=true\n")
        finally:
            os.umask(old)

    def test_workflow_uses_same_cache_version_scope_and_only_ciphertext(self):
        workflows = hosted_opening.ROOT / ".github/workflows"
        ordinary = (workflows / "manual-opening-draft.yml").read_text()
        importer = (workflows / "seed-opening-original-cache.yml").read_text()
        for gate in ("github.repository == 'SMlc666/urgal'", "github.ref == 'refs/heads/main'",
                     "github.actor == github.repository_owner", "github.triggering_actor == github.repository_owner",
                     "environment: first-opening-approved", "  group: approved-first-opening",
                     "  contents: read", "  workflow_dispatch:"):
            self.assertIn(gate, importer)
        for act in ("restore", "save"):
            marker = f"actions/cache/{act}@5a3ec84eff668545956fd18022155c47e93e2684"
            path = 'path: ${{ runner.temp }}/opening-original.zip.gpg'
            for text in (ordinary, importer):
                block = text.split(marker, 1)[1].split("      - name:", 1)[0]
                self.assertIn(path, block)
                self.assertNotIn(cache.KEY_NAME, block)
        for unsafe in ("restore-keys:", "upload-artifact@", "gh release", "actions: write",
                       "contents: write", "pull_request"):
            self.assertNotIn(unsafe, importer)
        self.assertIn("outputs.cache-matched-key == steps.key.outputs.key", importer)
        self.assertIn("steps.seed.outputs.cache_sealed == 'true'", importer)


if __name__ == "__main__":
    unittest.main()
