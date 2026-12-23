"""Generated, asset-free controls for the opaque signed-package byte cache."""
import hashlib
from pathlib import Path
import tempfile
import subprocess
import sys
import unittest

from ci_signed_apt_cache import parse_plan, transfer


def row(name, payload, url="http://archive.ubuntu.com/ubuntu/pool/pkg.deb"):
    return f"'{url}' {name} {len(payload)} SHA256:{hashlib.sha256(payload).hexdigest()}\n".encode()


class SignedPackageCache(unittest.TestCase):
    def setUp(self):
        self.a = b"generated package bytes A"
        self.b = b"generated package bytes B"
        self.rows = parse_plan(b"Reading package lists...\n" + row("a_1_amd64.deb", self.a)
                               + row("b_2_all.deb", self.b))
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.archives = self.root / "archives"
        self.cache = self.root / "cache"
        self.archives.mkdir()
        self.cache.mkdir()

    def blob(self, index):
        return self.cache / (self.rows[index].digest + ".deb")

    def test_exact_bytes_roundtrip(self):
        self.blob(0).write_bytes(self.a)
        self.blob(1).write_bytes(self.b)
        self.assertEqual(transfer(self.rows, self.archives, self.cache, restore=True),
                         (2, len(self.a) + len(self.b)))
        self.assertEqual((self.archives / self.rows[0].name).read_bytes(), self.a)
        self.assertEqual((self.archives / self.rows[1].name).read_bytes(), self.b)
        saved = self.root / "save"
        saved.mkdir()
        self.assertEqual(transfer(self.rows, self.archives, saved, restore=False),
                         (2, len(self.a) + len(self.b)))
        self.assertEqual((saved / self.blob(0).name).read_bytes(), self.a)
        self.assertEqual((saved / self.blob(1).name).read_bytes(), self.b)

    def test_same_size_changed_stale_and_missing_are_cache_misses(self):
        self.blob(0).write_bytes(self.b)  # Same byte count, different digest.
        (self.cache / "stale_1_amd64.deb").write_bytes(self.a)
        (self.cache / "unrelated.deb").write_bytes(self.b)
        self.assertEqual(transfer(self.rows, self.archives, self.cache, restore=True), (0, 0))
        self.assertEqual(list(self.archives.iterdir()), [])
        self.blob(1).write_bytes(self.b[:-1])  # Truncated.
        self.assertEqual(transfer(self.rows, self.archives, self.cache, restore=True), (0, 0))
        self.assertEqual(list(self.archives.iterdir()), [])

    def test_refuse_symlink_soft_directory_and_hardlink_inputs(self):
        external = self.root / "external.deb"
        external.write_bytes(self.a)
        self.blob(0).symlink_to(external)
        self.blob(1).mkdir()
        self.assertEqual(transfer(self.rows, self.archives, self.cache, restore=True), (0, 0))
        self.blob(0).unlink()
        self.blob(0).hardlink_to(external)
        self.assertEqual(transfer(self.rows, self.archives, self.cache, restore=True), (0, 0))
        self.assertEqual(list(self.archives.iterdir()), [])
        linked_cache = self.root / "linked_cache"
        linked_cache.symlink_to(self.cache, target_is_directory=True)
        self.assertEqual(transfer(self.rows, self.archives, linked_cache, restore=True), (0, 0))

    def test_parse_only_explicit_unique_bounded_sha256_rows(self):
        a = row("a_1_amd64.deb", self.a)
        for bad in (
            b"", b"Reading package lists...\n", b"not a signed plan\n",
            a.replace(b"SHA256:", b"MD5Sum:"), a.replace(b"SHA256:", b"SHA1:"),
            a.replace(b"SHA256:", b""), a.replace(b"\n", b" extra\n"),
            a.replace(b"a_1_amd64.deb", b"../a_1_amd64.deb"),
            a.replace(b"a_1_amd64.deb", b"/a_1_amd64.deb"),
            a.replace(b"25 SHA", b"1234567890 SHA"),  # over budget
            a.replace(b"http://", b"ftp://"),
            a + a, a + row("a_1_amd64.deb", self.b),
            a + row("different_1_all.deb", self.a),
            a + b"http://bad/team.deb token SHA256:bogus\n",
        ):
            with self.subTest(bad=bad[:100]), self.assertRaises(ValueError):
                parse_plan(bad)

    def test_missing_corrupt_or_linked_fresh_plan_uses_no_cache(self):
        self.blob(0).write_bytes(self.a)
        plan = self.root / "plan"
        valid = self.root / "actual"
        valid.write_bytes(row("a_1_amd64.deb", self.a))
        script = Path(__file__).with_name("ci_signed_apt_cache.py")
        def use_plan():
            result = subprocess.run([sys.executable, "-I", str(script), "restore", str(plan),
                                     str(self.archives), str(self.cache)],
                                    capture_output=True, check=False, timeout=5)
            self.assertEqual(result.returncode, 2)
            self.assertIn(b"cache unavailable", result.stderr)
            self.assertEqual(list(self.archives.iterdir()), [])
        use_plan()  # absent fresh plan
        plan.write_bytes(b"unrecognized or stale data")
        use_plan()
        plan.unlink()
        plan.symlink_to(valid)
        use_plan()

    def test_export_rechecks_current_plan_and_ignores_other_files(self):
        (self.archives / self.rows[0].name).write_bytes(self.b)
        (self.archives / self.rows[1].name).write_bytes(self.b)
        (self.archives / "extra_1_all.deb").write_bytes(self.a)
        self.assertEqual(transfer(self.rows, self.archives, self.cache, restore=False), (1, len(self.b)))
        self.assertEqual([x.name for x in self.cache.iterdir()], [self.blob(1).name])


if __name__ == "__main__":
    unittest.main()
