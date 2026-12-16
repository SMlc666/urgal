import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import title_hover_profile as profiles


BASE = b"[SR]\r\nFPSMode=Full\r\nVolumeBGM=70\r\nVolumeSE=100\r\nOther=x\r\n"


class HoverProfiles(unittest.TestCase):
    def test_symlink_and_already_staged_roles_cannot_be_modified(self):
        parent = Path(self.enterContext(tempfile.TemporaryDirectory()))
        root = parent/"fresh"
        root.mkdir(mode=0o700)
        ini = root/"SR.ini"
        separate = parent/"original"
        separate.write_bytes(BASE)
        ini.symlink_to(separate)
        with self.assertRaises(ValueError):
            profiles.set_disposable(root, "enabled_hover")
        ini.unlink()
        ini.write_bytes(BASE)
        marker = root/".diagnostic-hover-profile"
        marker.write_bytes(b"already owned")
        with patch.object(profiles.opening, "ORIGINAL_WINDOW_INI", hashlib.sha256(BASE).hexdigest()):
            with self.assertRaises(ValueError):
                profiles.set_disposable(root, "enabled_hover")
            self.assertEqual(ini.read_bytes(), BASE)
            self.assertEqual(marker.read_bytes(), b"already owned")
            marker.unlink()
            profiles.set_disposable(root, "muted_hover")
        self.assertIn(b"VolumeSE=0\r\n", ini.read_bytes())
        self.assertEqual(separate.read_bytes(), BASE)

    def derived(self, raw, case="enabled_hover"):
        with patch.object(profiles.opening, "ORIGINAL_WINDOW_INI", hashlib.sha256(raw).hexdigest()):
            return profiles.derivation(raw, case)

    def test_only_disposable_fields_change_in_all_arms(self):
        common = BASE.replace(b"FPSMode=Full", b"FPSMode=NoSync").replace(b"VolumeBGM=70", b"VolumeBGM=0")
        self.assertEqual(self.derived(BASE), common)
        self.assertEqual(self.derived(BASE, "enabled_idle"), common)
        self.assertEqual(self.derived(BASE, "muted_hover"), common.replace(b"VolumeSE=100", b"VolumeSE=0"))
        with self.assertRaises(ValueError):
            self.derived(BASE, "clicked")

    def test_refuses_stale_or_ambiguous_volume_fields(self):
        for raw in (BASE+b"volumese=100\r\n", BASE+b"[OTHER]\r\nVolumeBGM=70\r\n",
                    BASE.replace(b"VolumeBGM", b"VolumeBgm"), BASE.replace(b"VolumeBGM=70", b"VolumeBGM= 70"),
                    BASE.replace(b"VolumeBGM=70", b"VolumeBGM=101"), BASE.replace(b"VolumeBGM=70\r\n", b""),
                    BASE.replace(b"VolumeBGM=70", b"VolumeBGM=070"),
                    BASE.replace(b"FPSMode=Full", b"FPSMode=NoSync"), BASE[:-2]):
            with self.assertRaises(ValueError):
                self.derived(raw)
        with patch.object(profiles.opening, "ORIGINAL_WINDOW_INI", "0"*64), self.assertRaises(ValueError):
            profiles.derivation(BASE, "enabled_hover")
