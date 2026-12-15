import io
import shutil
import subprocess
import tarfile
import tempfile
import unittest
from pathlib import Path

from opening_evidence import ARCHIVE_NAME, publish


@unittest.skipUnless(shutil.which("gpg"), "requires GnuPG")
class SealTests(unittest.TestCase):
    def setUp(self):
        context = tempfile.TemporaryDirectory()
        self.addCleanup(context.cleanup)
        self.root = Path(context.name)
        self.run = self.root / "run"
        self.run.mkdir()
        self.dest = self.root / ARCHIVE_NAME

    def file(self, name, data=b"fixture"):
        path = self.run / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return path

    def decrypt(self, key):
        return subprocess.run(
            ["/usr/bin/gpg", "--batch", "--no-options", "--homedir", str(self.root),
             "--no-symkey-cache", "--pinentry-mode", "loopback", "--passphrase-fd", "0",
             "--decrypt", str(self.dest)], input=(key + "\n").encode(),
            capture_output=True, timeout=20,
        )

    def test_ciphertext_roundtrip_excludes_raw_assets(self):
        frame = "pair/opening/original/" + "a" * 64 + ".png"
        self.file(frame, b"fake capture")
        self.file("pair/opening/original/manifest.json", b"{}")
        self.file("calibration-evidence/tail-15.png")
        self.file("pair/refs/wait_atlas.png")
        self.file("pair/refs/title.png")
        self.file("game/SR.exe")
        key = "Fixture16-Only_X"
        self.assertTrue(publish(self.run, self.dest, key))
        self.assertNotIn(b"fake capture", self.dest.read_bytes())
        self.assertNotEqual(self.decrypt("A-Wrong-Key-X123").returncode, 0)
        good = self.decrypt(key)
        self.assertEqual(good.returncode, 0, good.stderr)
        with tarfile.open(fileobj=io.BytesIO(good.stdout)) as tar:
            self.assertEqual(set(tar.getnames()), {
                frame, "pair/opening/original/manifest.json", "pair/refs/title.png",
                "calibration-evidence/tail-15.png",
            })
            self.assertEqual(tar.extractfile(frame).read(), b"fake capture")
        self.assertFalse(list(self.root.glob("seal-*")))

    def test_invalid_secret_and_links_fail_closed(self):
        fixture = self.file("unrelated")
        with self.assertRaises(ValueError):
            publish(self.run, self.dest, "too-short")
        self.assertFalse(publish(self.run, self.dest, "Fixture16-Only_X"))
        self.assertFalse(self.dest.exists())
        sub = self.run / "calibration-evidence"
        sub.mkdir()
        (sub / "title.png").symlink_to(fixture)
        with self.assertRaises(OSError):
            publish(self.run, self.dest, "Fixture16-Only_X")
        self.assertFalse(self.dest.exists())
        self.assertFalse(list(self.root.glob("seal-*")))
