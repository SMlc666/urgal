import hashlib
import stat
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

import siglus_publisher_replay as replay


class PublisherReplayInputs(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.source = Path(temp.name) / "generated.zip"
        self.output = Path(temp.name) / "game"

    def make_zip(self, extra=()):
        with zipfile.ZipFile(self.source, "w", compression=zipfile.ZIP_DEFLATED) as bundle:
            bundle.writestr("benchmark/Gameexe.dat", "generated configuration")
            bundle.writestr("benchmark/Scene.pck", "generated script")
            for member in extra:
                bundle.writestr(member, "")
        return hashlib.sha256(self.source.read_bytes()).hexdigest()

    def test_stages_one_generated_root(self):
        digest = self.make_zip(("benchmark/README.txt",))
        root = replay.stage_archive(self.source, self.output, digest)
        self.assertEqual(root, self.output / "benchmark")
        self.assertEqual((root / "Scene.pck").read_bytes(), b"generated script")

    def test_requires_exact_sha256_before_extracting(self):
        self.make_zip()
        for value in ("01" * 16, "01" * 32):
            with self.subTest(value=value), self.assertRaisesRegex(ValueError, "SHA-256"):
                replay.stage_archive(self.source, self.output, value)
            self.assertFalse(self.output.exists())

    def test_refuses_unreviewed_entry_types(self):
        member = zipfile.ZipInfo("benchmark/metadata")
        member.create_system = 3
        member.external_attr = (stat.S_IFLNK | 0o600) << 16
        with self.assertRaisesRegex(ValueError, "regular file"):
            replay.stage_archive(self.source, self.output, self.make_zip((member,)))
        self.assertFalse(self.output.exists())

    def test_refuses_ambiguous_names(self):
        for entries in (("benchmark/readme", "benchmark/README"),
                        ("benchmark/note", "benchmark/note/details")):
            with self.subTest(entries=entries), self.assertRaisesRegex(ValueError, "duplicate|colliding"):
                replay.stage_archive(self.source, self.output, self.make_zip(entries))
            self.assertFalse(self.output.exists())

    def test_budgets_apply_before_extracting(self):
        digest = self.make_zip()
        for limits in ({"_MAX_FILES": 1}, {"_MAX_DIRECTORY": 1},
                       {"_MAX_ARCHIVE": 32}, {"_MAX_EXPANDED": 8}):
            with self.subTest(limits=limits), patch.multiple(replay, **limits):
                with self.assertRaises(ValueError):
                    replay.stage_archive(self.source, self.output, digest)
            self.assertFalse(self.output.exists())

    def test_existing_target_is_preserved(self):
        self.output.mkdir()
        marker = self.output / "keep.txt"
        marker.write_text("existing")
        with self.assertRaises(FileExistsError):
            replay.stage_archive(self.source, self.output, self.make_zip())
        self.assertEqual(marker.read_text(), "existing")


if __name__ == "__main__":
    unittest.main()
