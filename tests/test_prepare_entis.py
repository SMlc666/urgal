#!/usr/bin/env python3
"""Asset-free regression checks for the two-project Urgal Core layout."""
import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path


class PrepareEntis(unittest.TestCase):
    _dependencies = (
        "platform/android_safe_area.gd",
        "platform/android_tree_grant.gd",
        "platform/android_java_value.gd",
        "save/save_sandbox.gd",
        "vfs/urgal_resource_path.gd",
        "audio/urgal_pcm_generator_sink.gd",
        "input/urgal_win32_keys.gd",
    )

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        base = self.root = Path(tmp.name) / "repo with spaces"
        self.script = base / "tools/prepare_entis.py"
        self.script.parent.mkdir(parents=True)
        shutil.copyfile(Path(__file__).resolve().parents[1] / "tools/prepare_entis.py", self.script)
        self.source = base / "addons/urgal_core"
        self.source.mkdir(parents=True)
        for name in self._dependencies:
            file = self.source / name
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text("v1")
        (self.source / "plugin.cfg").write_text("legacy")
        self.managed = self._dependencies[0]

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

    def test_archive_stages_the_same_exact_dependencies(self):
        def run(*args, cwd=self.root):
            return subprocess.run(args, cwd=cwd, check=True, capture_output=True, text=True)

        inventory = run(sys.executable, self.script, "--archive-inputs").stdout.splitlines()
        self.assertCountEqual(inventory, [
            "apps/entis/godot_port", "tools/prepare_entis.py", "assets/codepages/cp932.tbl",
            *(f"addons/urgal_core/{name}" for name in self._dependencies),
        ])
        run("git", "init", "--quiet")
        run("git", "add", ".")
        run("git", "-c", "user.email=fixture@example.invalid", "-c", "user.name=Fixture",
            "-c", "commit.gpgsign=false", "commit", "--quiet", "-m", "Fixture source")
        archive = self.root.parent / "standalone.zip"
        extracted = self.root.parent / "separate checkout"
        run("git", "archive", "--format=zip", f"--output={archive}", "HEAD", "--", *inventory)
        with zipfile.ZipFile(archive) as bundle:
            self.assertNotIn("addons/urgal_core/plugin.cfg", bundle.namelist())
            bundle.extractall(extracted)

        port = extracted / self.port.relative_to(self.root)
        generated = port / "addons/urgal_core"
        self.assertFalse(generated.exists())
        stage = extracted / self.script.relative_to(self.root)
        run(sys.executable, stage, cwd=extracted)
        run(sys.executable, stage, "--check", cwd=extracted)
        self.assertCountEqual((p.relative_to(generated).as_posix() for p in generated.rglob("*.gd")),
                              self._dependencies)
        self.assertEqual((port / "assets/codepages/cp932.tbl").read_bytes(), b"first")

    def test_refresh_and_prune(self):
        self.prepare("--check", success=False)
        self.assertFalse(self.target.exists())
        self.target.mkdir(parents=True)
        (self.target / "old.gd").write_text("removed")
        old_fingerprint = hashlib.sha256(b"removed").hexdigest()
        (self.target / ".urgal-generated.json").write_text(json.dumps({"old.gd": old_fingerprint}))
        (self.source / (self.managed + ".uid")).touch()
        self.prepare()
        self.assertFalse((self.target / "old.gd").exists())
        self.assertFalse((self.target / "plugin.cfg").exists())
        self.assertEqual(
            sorted(p.relative_to(self.target).as_posix() for p in self.target.rglob("*.gd")),
            sorted(self._dependencies),
        )
        sidecar = self.target / (self.managed + ".uid")
        self.assertFalse(sidecar.exists())
        sidecar.write_text("editor")
        self.prepare()
        self.assertEqual(sidecar.read_text(), "editor")
        (self.source / self.managed).write_text("v2")
        self.prepare("--check", success=False)
        self.prepare()
        self.assertEqual((self.target / self.managed).read_text(), "v2")
        self.prepare("--check")

    def test_preserve_unmanaged_and_edited_files(self):
        self.target.mkdir(parents=True)
        self.prepare(success=False)
        self.target.rmdir()
        self.prepare()
        (self.target / self.managed).write_text("edit")
        self.prepare(success=False)
        self.assertEqual((self.target / self.managed).read_text(), "edit")

    def test_table_refresh_and_transaction_rollback(self):
        self.prepare()
        self.assertEqual(self.copy.read_bytes(), b"first")
        self.table.write_bytes(b"second")
        self.prepare("--check", success=False)
        self.assertEqual(self.copy.read_bytes(), b"first")
        self.prepare()
        self.assertEqual(self.copy.read_bytes(), b"second")
        self.copy.write_bytes(b"local")
        (self.source / self.managed).write_text("v2")
        self.prepare(success=False)
        self.assertEqual(self.copy.read_bytes(), b"local")
        self.assertEqual((self.target / self.managed).read_text(), "v1")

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
        (self.source / self.managed).unlink()
        (self.source / self.managed).symlink_to(self.source / "plugin.cfg")
        self.prepare(success=False)
        self.assertFalse(self.target.exists())


if __name__ == "__main__":
    unittest.main()
