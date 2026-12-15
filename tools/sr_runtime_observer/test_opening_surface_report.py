import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from hosted_opening import published_surface, set_diagnostic_windowed


class SurfaceReportTests(unittest.TestCase):
    def test_only_bounded_diagnostic_outcomes_cross_report_boundary(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.json"
            def read(value, rc=2, status="NOT_RUN", first="surface_observed",
                     frames=20, black=3, stable=True):
                path.write_text(json.dumps(dict(status=status, first=first, surface=value,
                                                exact_frames=frames, exact_black=black,
                                                stable_valid=stable)))
                return published_surface(rc, path)

            valid = {"exact_wait": {"both_flat_uncovered": 3},
                     "other": {"root_changed": 1}}
            self.assertEqual(read(valid), ("surface_observed",
                             "exact_wait:both_flat_uncovered:3,other:root_changed:1",
                             "exact=20 black=3 stable=1"))
            self.assertIsNone(read(valid, rc=0))
            self.assertIsNone(read(valid, status="OBSERVED_VISUAL_PASS"))
            self.assertIsNone(read(valid, first="surface_no_black_observed"))
            self.assertIsNone(read({"exact_wait": {"unknown": 4, "root_changed": 5}, "other": {}}))
            self.assertIsNone(read({"exact_wait": {"private_path": 1}, "other": {}}))
            self.assertIsNone(read({"exact_wait": {}, "other": {"unknown": True}}))
            self.assertEqual(read({"exact_wait": {}, "other": {}},
                                  first="surface_partial"), ("surface_partial", "none",
                                                               "exact=20 black=3 stable=1"))
            self.assertIsNone(read(valid, black=2))
            self.assertIsNone(read(valid, frames=2, black=0))
            self.assertIsNone(read(valid, frames=241))
            self.assertEqual(read({"exact_wait": {}, "other": {}}, first="surface_no_black_observed",
                                  frames=0, black=0, stable=False),
                             ("surface_no_black_observed", "none", "exact=0 black=0 stable=0"))

    def test_windowed_control_only_edits_reviewed_windowmode_field(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root / "SR.ini"
            raw = b"[SR]\r\nWindowMode=OFF\r\nOther=exact\r\n"
            path.write_bytes(raw)
            with self.assertRaises(ValueError):
                set_diagnostic_windowed(root)
            self.assertEqual(path.read_bytes(), raw)
            with patch("hosted_opening.ORIGINAL_WINDOW_INI", hashlib.sha256(raw).hexdigest()):
                set_diagnostic_windowed(root)
                self.assertEqual(path.read_bytes(), raw.replace(b"OFF", b"ON"))
                with self.assertRaises(ValueError):
                    set_diagnostic_windowed(root)
            self.assertEqual(list(root.iterdir()), [path])
