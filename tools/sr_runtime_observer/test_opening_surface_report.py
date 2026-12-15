import json
from pathlib import Path
import tempfile
import unittest

from hosted_opening import published_surface


class SurfaceReportTests(unittest.TestCase):
    def test_only_bounded_diagnostic_outcomes_cross_report_boundary(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.json"
            def read(value, rc=2, status="NOT_RUN", first="surface_observed"):
                path.write_text(json.dumps(dict(status=status, first=first, surface=value)))
                return published_surface(rc, path)

            valid = {"exact_wait": {"both_flat_uncovered": 3},
                     "other": {"root_changed": 1}}
            self.assertEqual(read(valid), ("surface_observed",
                             "exact_wait:both_flat_uncovered:3,other:root_changed:1"))
            self.assertIsNone(read(valid, rc=0))
            self.assertIsNone(read(valid, status="OBSERVED_VISUAL_PASS"))
            self.assertIsNone(read(valid, first="surface_no_black_observed"))
            self.assertIsNone(read({"exact_wait": {"unknown": 4, "root_changed": 5}, "other": {}}))
            self.assertIsNone(read({"exact_wait": {"private_path": 1}, "other": {}}))
            self.assertIsNone(read({"exact_wait": {}, "other": {"unknown": True}}))
            self.assertEqual(read({"exact_wait": {}, "other": {}},
                                  first="surface_partial"), ("surface_partial", "none"))
