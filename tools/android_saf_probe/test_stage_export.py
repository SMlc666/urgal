import hashlib
import json
from pathlib import Path
import tempfile
import sys
import unittest
from zipfile import ZipFile

from stage_export import DEST, DIAGNOSTIC_MAIN, MAIN, PRESET, PROJECT, SOURCES, ethornell_preview_preset, restore, stage
from stage_fixture import ETHORNELL_MARKER, MARKER, PROBE, tile, write_witness

# Run the existing APK manifest audit, not a duplicate diagnostic policy.
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from check_urgal_apk import check_manifest


class DiagnosticStage(unittest.TestCase):
    def test_ethornell_playable_preview_is_only_a_distinct_stock_preset(self):
        root = Path(__file__).resolve().parents[2]
        stock = (root / PRESET).read_text(encoding="utf-8")
        preview = ethornell_preview_preset(stock)
        self.assertIn('custom_features="urgal_ethornell_saf_preview"', preview)
        self.assertIn('package/unique_name="org.urgal.player.preview.ethornell"', preview)
        self.assertIn('package/name="Urgal Ethornell Preview"', preview)
        self.assertNotIn('urgal_saf_probe', preview)
        self.assertEqual(preview.replace("urgal_ethornell_saf_preview", "")
            .replace("org.urgal.player.preview.ethornell", "org.urgal.player.preview")
            .replace("Urgal Ethornell Preview", "Urgal Preview"), stock)
        with self.assertRaises(ValueError):
            ethornell_preview_preset(preview)
        with self.assertRaises(ValueError):
            ethornell_preview_preset(stock.replace("Android ARM64", "wrong"))

    def test_stock_restores_and_fixture_is_separate(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            project = root / "repo"
            project.mkdir()
            project_bytes = (MAIN + "\n").encode()
            preset_bytes = ("""[preset.0]
name="Android ARM64"
custom_features=""
include_filter="existing.txt"
[preset.0.options]
package/unique_name="org.urgal.player.preview"
package/name="Urgal Preview"
""").encode()
            (project / PROJECT).write_bytes(project_bytes)
            (project / PRESET).write_bytes(preset_bytes)
            (project / "unrelated.txt").write_bytes(b"keep")
            files = {"urgal-saf-witness-v1.txt": MARKER, PROBE: b"PACK", "g00/red_tile.g00": tile((255, 0, 0))}
            archive, manifest = write_witness(files, root / "fixture")
            again, again_manifest = write_witness(files, root / "again")
            self.assertEqual(archive.read_bytes(), again.read_bytes())
            self.assertEqual(manifest.read_bytes(), again_manifest.read_bytes())
            with ZipFile(archive) as zf:
                self.assertIsNone(zf.testzip())
                self.assertIn("urgal-saf-witness/empty/", zf.namelist())
                self.assertEqual(zf.read("urgal-saf-witness/" + PROBE), b"PACK")
                self.assertNotIn("fixture_manifest.json", zf.namelist())
            for name, entry in json.loads(manifest.read_text())["files"].items():
                self.assertEqual(entry, {"size": len(files[name]), "sha256": hashlib.sha256(files[name]).hexdigest()})
            backup = root / "backup"
            stage(project, manifest, backup)
            self.assertIn(DIAGNOSTIC_MAIN, (project / PROJECT).read_text())
            modified = (project / PRESET).read_text()
            self.assertIn('custom_features="urgal_saf_probe"', modified)
            self.assertIn('package/unique_name="org.urgal.player.preview.saf"', modified)
            self.assertIn(DEST + "/fixture_manifest.json", modified)
            self.assertEqual(set(p.name for p in (project / DEST).iterdir()),
                             {*SOURCES, "fixture_manifest.json"})
            self.assertEqual((project / DEST / "fixture_manifest.json").read_bytes(), manifest.read_bytes())
            with self.assertRaises(FileExistsError):
                stage(project, manifest, root / "another-backup")
            restore(project, backup)
            self.assertFalse((project / DEST).exists())
            self.assertEqual((project / PROJECT).read_bytes(), project_bytes)
            self.assertEqual((project / PRESET).read_bytes(), preset_bytes)
            self.assertEqual((project / "unrelated.txt").read_bytes(), b"keep")
            self.assertFalse(backup.exists())

    def test_two_generated_roots_remain_separate(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            siglus = {"urgal-saf-witness-v1.txt": MARKER, PROBE: b"PACK"}
            ethornell = {"urgal-saf-ethornell-v1.txt": ETHORNELL_MARKER,
                         "system.arc": b"only generated packaging test bytes", "slot.txt": b"SOURCE"}
            archive, manifest = write_witness(siglus, root / "both", ethornell)
            again, again_manifest = write_witness(siglus, root / "again", ethornell)
            self.assertEqual(archive.read_bytes(), again.read_bytes())
            self.assertEqual(manifest.read_bytes(), again_manifest.read_bytes())
            with ZipFile(archive) as zf:
                self.assertIsNone(zf.testzip())
                self.assertEqual(zf.read("urgal-saf-witness/" + PROBE), b"PACK")
                self.assertEqual(zf.read("urgal-saf-ethornell/system.arc"), ethornell["system.arc"])
                self.assertNotIn("urgal-saf-ethornell/" + PROBE, zf.namelist())
                self.assertNotIn("urgal-saf-witness/system.arc", zf.namelist())
                self.assertNotIn("fixture_manifest.json", zf.namelist())
            parsed = json.loads(manifest.read_text())
            self.assertEqual(set(parsed), {"schema", "files", "ethornell_files"})
            self.assertEqual(parsed["ethornell_files"]["system.arc"],
                             {"size": len(ethornell["system.arc"]),
                              "sha256": hashlib.sha256(ethornell["system.arc"]).hexdigest()})

    def test_diagnostic_identity_and_permission_audit(self):
        with tempfile.TemporaryDirectory() as tmp:
            manifest = Path(tmp) / "manifest.xml"
            def write(package, authority, extra=""):
                manifest.write_text(f'<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="{package}">'
                    '<uses-permission android:name="android.permission.INTERNET"/>' + extra
                    + f'<application android:debuggable="true" android:allowBackup="false">'
                    f'<provider android:authorities="{authority}"/></application></manifest>')
            base = "org.urgal.player.preview"
            write(base + ".saf", base + ".saf.provider")
            check_manifest(manifest, saf=True)
            with self.assertRaises(ValueError):
                check_manifest(manifest)
            with self.assertRaises(ValueError):
                check_manifest(manifest, perf=True, saf=True)
            write(base, base + ".saf.provider")
            with self.assertRaises(ValueError):
                check_manifest(manifest)
            write(base + ".saf", base + ".provider")
            with self.assertRaises(ValueError):
                check_manifest(manifest, saf=True)
            write(base + ".saf", base + ".saf.provider",
                  '<uses-permission android:name="android.permission.MANAGE_EXTERNAL_STORAGE"/>')
            with self.assertRaises(ValueError):
                check_manifest(manifest, saf=True)
            write(base + ".perf", base + ".perf.provider")
            check_manifest(manifest, perf=True)
            write(base + ".ethornell", base + ".ethornell.provider")
            check_manifest(manifest, ethornell_preview=True)
            with self.assertRaises(ValueError):
                check_manifest(manifest)
            with self.assertRaises(ValueError):
                check_manifest(manifest, saf=True, ethornell_preview=True)
            write(base, base + ".ethornell.provider")
            with self.assertRaises(ValueError):
                check_manifest(manifest)
            write(base + ".ethornell", base + ".provider")
            with self.assertRaises(ValueError):
                check_manifest(manifest, ethornell_preview=True)
            write(base, base + ".provider")
            check_manifest(manifest)

    def test_wrong_preset_or_existing_scene_cannot_be_overwritten(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / PROJECT).write_text(MAIN)
            (root / PRESET).write_text("not the stock preset")
            _, manifest = write_witness({"tiny": b"generated"}, root / "fixture")
            with self.assertRaises(ValueError):
                stage(root, manifest, root / "backup")
            self.assertFalse((root / "backup").exists())
            (root / DEST).mkdir(parents=True)
            (root / DEST / "foreign").write_text("do not remove")
            with self.assertRaises(FileExistsError):
                stage(root, manifest, root / "backup")
            self.assertEqual((root / DEST / "foreign").read_text(), "do not remove")


if __name__ == "__main__":
    unittest.main()
