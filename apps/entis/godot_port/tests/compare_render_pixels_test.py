#!/usr/bin/env python3
"""Synthetic controls without game assets."""

import hashlib
from pathlib import Path
import sys
import tempfile
import unittest

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from compare_render_pixels import evaluate  # noqa: E402


class CaptureComparison(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        original = Image.new("RGB", (4, 3), (50, 100, 200))
        original.putpixel((1, 1), (60, 101, 199))
        candidate = Image.new("RGB", (2, 2), (50, 100, 200))
        candidate.putpixel((0, 0), (60, 101, 199))
        self.case = {
            "cue": "synthetic",
            "original": self.capture("a.png", original, [1, 1]),
            "candidate": self.capture("b.png", candidate, [0, 0]),
            "size": [2, 2],
            "max_channel_error": 0,
            "allowed_bad_pixels": 0,
        }

    def capture(self, name, image, xy):
        path = self.base / name
        image.save(path)
        return {"png": name, "xy": xy, "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}

    def evaluate(self):
        return evaluate(self.base, {"schema": 1, "cases": [self.case]})

    def test_registered_match(self):
        result = self.evaluate()
        self.assertTrue(result["pass"])
        self.assertEqual(result["cases"][0]["exact_pixels"], 4)

    def test_does_not_auto_align(self):
        self.case["original"]["xy"] = [0, 1]
        result = self.evaluate()
        self.assertFalse(result["pass"])
        self.assertEqual(result["cases"][0]["bad_pixels"], 2)
        self.assertEqual(result["cases"][0]["p95_max_channel_error"], 10)
        self.case["max_channel_error"] = 10
        self.assertTrue(self.evaluate()["pass"])

    def test_rejects_out_of_bounds_crop_or_stale_sha(self):
        self.case["original"]["xy"] = [3, 2]
        with self.assertRaisesRegex(ValueError, "escapes"):
            self.evaluate()
        self.case["original"]["xy"] = [0, 0]
        self.case["original"]["sha256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            self.evaluate()

    def test_rejects_transparent_layer(self):
        self.case["candidate"] = self.capture("c.png", Image.new("RGBA", (2, 2)), [0, 0])
        with self.assertRaisesRegex(ValueError, "uncomposited"):
            self.evaluate()


if __name__ == "__main__":
    unittest.main()
