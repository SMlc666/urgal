import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zipfile

from hosted_opening import SourceFailure
from opening_zip_cache import CACHE_NAME, OriginalCache
from windows_original_cache import (CacheRejected, authenticate_and_unpack, find_gpg,
                                    regular_input, windows_parts)


def fixture_seal(root, source, digest, key, max_zip):
    if sys.platform == "linux":
        cache = OriginalCache(root, digest, key, "populate", max_zip)
        if not cache.seal(source):
            raise RuntimeError("Linux fixture seal failed")
        return cache.path
    # Windows fixture transport uses a generated ZIP and throwaway password, not
    # game assets. Confirm the same GPG profile can be opened on the live runner.
    home = root / "fixture-gpg"
    home.mkdir()
    path = root / CACHE_NAME
    subprocess.run(
        [find_gpg(), "--no-options", "--homedir", str(home), "--batch", "--yes", "--no-tty",
         "--pinentry-mode", "loopback", "--no-symkey-cache", "--passphrase-fd", "0",
         "--rfc4880", "--force-mdc", "--symmetric", "--cipher-algo", "AES256",
         "--s2k-mode", "3", "--s2k-digest-algo", "SHA512", "--s2k-count", "65011712",
         "--compress-algo", "none", "--output", str(path), str(source)],
        input=(key + "\n").encode("ascii"), stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL, timeout=20, check=True,
    )
    return path


class WindowsCacheTests(unittest.TestCase):
    def test_windows_part_validation(self):
        for name in ["a.dat", "シンフォニック＝レイン", "a b", "CONverted.txt"]:
            self.assertTrue(windows_parts((name,)), name)
        for name in ["COM1.txt", "NUL", "AUX", "LPT¹", "a:", "a. ", "a.",
                     "a*", "a\\b", "\x1d", "a/b"]:
            self.assertFalse(windows_parts((name,)), name)

    @unittest.skipUnless(sys.platform in {"linux", "win32"}, "available on the supported runners")
    def test_authenticated_roundtrip_and_rejection_controls(self):
        if sys.platform == "linux" and not find_gpg():
            self.skipTest("needs GnuPG")
        self.assertIsNotNone(find_gpg(), "Windows runner requires GnuPG for the authenticated cache")
        key = "AAAAAAAABBBBBBBB"
        max_zip = 1 << 20
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "source.zip"
            with zipfile.ZipFile(source, "w") as z:
                z.writestr("original/SR.exe", b"fixture")
                z.writestr("original/data/片.dat", b"fixture asset")
                z.writestr("original/setup.exe", b"not extracted")
            digest = hashlib.sha256(source.read_bytes()).hexdigest()
            fixture = fixture_seal(root, source, digest, key, max_zip).read_bytes()
            for case, ciphertext, candidate_key, candidate_digest, ok in [
                ("happy", fixture, key, digest, True),
                ("truncation", fixture[:-2], key, digest, False),
                ("wrong-key", fixture, "BBBBBBBBAAAAAAAA", digest, False),
                ("wrong-pin", fixture, key, "0"*64, False),
                ("small-limit", fixture, key, digest, False),
            ]:
                with self.subTest(case=case):
                    work = root / case
                    work.mkdir()
                    encrypted = work / "cipher.gpg"
                    encrypted.write_bytes(ciphertext)
                    args = (encrypted, work, candidate_key, candidate_digest, find_gpg())
                    limit = 64 if case == "small-limit" else max_zip
                    if ok:
                        game = authenticate_and_unpack(*args, limit=limit)
                        self.assertEqual((game / "data" / "片.dat").read_bytes(), b"fixture asset")
                        self.assertFalse((game / "setup.exe").exists())
                    else:
                        with self.assertRaises(CacheRejected):
                            authenticate_and_unpack(*args, limit=limit)
                        self.assertFalse((work / "game").exists())
                    self.assertFalse((work / "passphrase").exists())
                    self.assertFalse((work / "verified.zip").exists())

            unsafe = root / "unsafe"
            unsafe.mkdir()
            unsafe_src = unsafe / "unsafe.zip"
            with zipfile.ZipFile(unsafe_src, "w") as z:
                z.writestr("SR.exe", b"fixture")
                z.writestr("folder/NUL.dat", b"not a file")
            unsafe_digest = hashlib.sha256(unsafe_src.read_bytes()).hexdigest()
            bad = fixture_seal(unsafe, unsafe_src, unsafe_digest, key, max_zip)
            with self.assertRaises(SourceFailure):
                authenticate_and_unpack(bad, unsafe, key, unsafe_digest,
                                        find_gpg(), limit=max_zip)
            self.assertFalse((unsafe / "game").exists())

    def test_cipher_input_rejects_link_and_limit(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "source"
            source.write_bytes(b"abc")
            with self.assertRaises(CacheRejected):
                regular_input(source, 2)
            if hasattr(Path, "symlink_to"):
                link = root / "link"
                try:
                    link.symlink_to(source)
                except OSError:
                    self.skipTest("symlink not available")
                with self.assertRaises(CacheRejected):
                    regular_input(link, 3)


if __name__ == "__main__":
    unittest.main()
