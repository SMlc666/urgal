#!/usr/bin/env python3
"""Asset-free regression checks for the two-project Urgal Core layout."""
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


class PrepareEntis(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        base = Path(tmp.name) / "repo with spaces"
        self.script = base / "tools/prepare_entis.py"
        self.script.parent.mkdir(parents=True)
        shutil.copyfile(Path(__file__).resolve().parents[1] / "tools/prepare_entis.py", self.script)
        self.source = base / "addons/urgal_core"
        self.source.mkdir(parents=True)
        (self.source / "plugin.cfg").write_text("v1")
        self.port = base / "apps/entis/godot_port"
        self.port.mkdir(parents=True)
        (self.port / "project.godot").touch()
        self.table = base / "assets/codepages/cp932.tbl"
        self.table.parent.mkdir(parents=True)
        self.table.write_bytes(b"first")
        self.copy = self.port / "assets/codepages/cp932.tbl"
        self.target = self.port / "addons/urgal_core"

    def prepare(self, *args, success=True):
        p = subprocess.run([sys.executable, self.script, *args], capture_output=True, text=True)
        self.assertEqual(p.returncode == 0, success, p.stderr)

    def test_refresh_and_prune(self):
        self.prepare("--check", success=False)
        self.assertFalse(self.target.exists())
        (self.source / "old.gd").touch()
        (self.source / "old.gd.uid").touch()
        self.prepare()
        self.assertFalse((self.target / "old.gd.uid").exists())
        sidecar = self.target / "old.gd.uid"
        sidecar.write_text("editor")
        self.prepare()
        self.assertEqual(sidecar.read_text(), "editor")
        (self.source / "old.gd").unlink()
        (self.source / "plugin.cfg").write_text("v2")
        self.prepare("--check", success=False)
        self.prepare()
        self.assertFalse((self.target / "old.gd").exists())
        self.assertEqual((self.target / "plugin.cfg").read_text(), "v2")
        self.prepare("--check")

    def test_preserve_unmanaged_and_edited_files(self):
        self.target.mkdir(parents=True)
        self.prepare(success=False)
        self.target.rmdir()
        self.prepare()
        (self.target / "plugin.cfg").write_text("edit")
        self.prepare(success=False)
        self.assertEqual((self.target / "plugin.cfg").read_text(), "edit")

    def test_table_refresh_and_transaction_rollback(self):
        self.prepare()
        self.assertEqual(self.copy.read_bytes(), b"first")
        self.table.write_bytes(b"second")
        self.prepare("--check", success=False)
        self.assertEqual(self.copy.read_bytes(), b"first")
        self.prepare()
        self.assertEqual(self.copy.read_bytes(), b"second")
        self.copy.write_bytes(b"local")
        (self.source / "plugin.cfg").write_text("v2")
        self.prepare(success=False)
        self.assertEqual(self.copy.read_bytes(), b"local")
        self.assertEqual((self.target / "plugin.cfg").read_text(), "v1")

    def test_refuse_unexpected_codepages_and_links(self):
        extra = self.table.with_name("extra.bin")
        extra.touch()
        self.prepare(success=False)
        self.assertFalse(self.target.exists())
        extra.unlink()
        (self.port / "assets").symlink_to(self.table.parent.parent, target_is_directory=True)
        self.prepare(success=False)
        self.assertFalse(self.target.exists())
        self.assertEqual(self.table.read_bytes(), b"first")

    def test_refuse_symlinks(self):
        (self.port / "addons").symlink_to(self.source, target_is_directory=True)
        self.prepare(success=False)
        self.assertFalse((self.source / "urgal_core").exists())
        (self.port / "addons").unlink()
        (self.source / "alias.gd").symlink_to(self.source / "plugin.cfg")
        self.prepare(success=False)
        self.assertFalse(self.target.exists())


if __name__ == "__main__":
    unittest.main()
