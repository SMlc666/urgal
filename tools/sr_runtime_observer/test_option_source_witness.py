"""Synthetic evidence only; actual captures remain private."""
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image

import option_source_witness as w


def fixture(onset="hover", preceding="hover", offset=0):
    manifest = dict(hover=0, before=[1, 2, 3], release_command_ms=[0, .2],
                    frames=[[f"f{i:03d}.png", t, t+1]
                            for i, t in enumerate([-100, -30, -20, -10, 1, 20])])
    colors = {"hover": 38, "pressed": 137, "other": 201}
    images = {}
    for i, mode in enumerate(("hover", "pressed", "pressed", "pressed", preceding, onset)):
        image = Image.new("RGB", (640, 480), (18 + offset, 12, 12))
        image.paste((colors[mode], 0, 0), w.ROI)
        if i == 5:
            image.paste("white", (0, 0, 100, 50))
        images[f"f{i:03d}.png"] = image
    return manifest, images


def result(*args, **kwargs):
    document, images = fixture(*args, **kwargs)
    return w.evaluate(document, images.__getitem__)


class SourceWitness(unittest.TestCase):
    def pair(self, left, right):
        with patch.object(w, "read_capture", side_effect=[left, right]):
            return w.compare("original", "port")

    def test_same_broad_change_catches_pressed_vs_hover(self):
        native = result()
        old = result("pressed", "pressed", 1)
        fixed = result(offset=1)
        self.assertEqual({5000}, {x["broad_pixels"] for x in (native, old, fixed)})
        self.assertEqual("PRESSED", old["first_broad_state"])
        self.assertEqual("FAIL", self.pair(native, old)["status"])
        self.assertEqual("PASS", self.pair(native, fixed)["status"])

    def test_other_or_stale_preceding_sample_fails(self):
        native = result()
        for kwargs in ({"onset": "other"}, {"preceding": "pressed"}):
            with self.subTest(kwargs=kwargs):
                self.assertEqual("FAIL", self.pair(native, result(offset=1, **kwargs))["status"])

    def test_original_must_prove_hover_and_roles_not_clones(self):
        native = result()
        for baseline, port, reason in (
            (result("pressed"), result(offset=1), "original_does_not_witness_hover_at_onset"),
            (native, native, "identical_role_evidence"),
        ):
            with self.subTest(reason=reason):
                self.assertEqual(dict(status="ENVIRONMENT_BLOCKED", reason=reason),
                                 self.pair(baseline, port))

    def test_first_post_release_sample_cannot_be_onset(self):
        doc, images = fixture()
        images["f004.png"] = images["f005.png"]
        with self.assertRaisesRegex(w.Blocked, "no_post_release_sample_before_onset"):
            w.evaluate(doc, images.__getitem__)

    def test_broad_threshold_is_strict_and_outside_button(self):
        doc, images = fixture()
        images["f005.png"] = images["f004.png"].copy()
        images["f005.png"].paste("white", (0, 0, 100, 20))
        with self.assertRaisesRegex(w.Blocked, "no_sampled_wipe_onset"):
            w.evaluate(doc, images.__getitem__)
        images["f005.png"].putpixel((0, 20), (255, 255, 255))
        self.assertEqual(2001, w.evaluate(doc, images.__getitem__)["broad_pixels"])

    def test_indistinct_and_unstable_controls_block(self):
        doc, images = fixture()
        images["f001.png"].paste("red", (565, 423, 566, 424))
        with self.assertRaisesRegex(w.Blocked, "unstable_pressed_control"):
            w.evaluate(doc, images.__getitem__)
        images["f000.png"].paste((125, 0, 0), w.ROI)  # delta exactly 12
        with self.assertRaisesRegex(w.Blocked, "indistinct_control"):
            w.evaluate(doc, images.__getitem__)

    def test_bad_clock_manifest_and_paths_block(self):
        original, _ = fixture()
        variations = (
            ("hover", False), ("before", [True, 2, 3]), ("release_command_ms", [0, float("nan")]),
            ("release_command_ms", [0, 100]), ("release_command_ms", [0, 1.5]),
            ("frames", [["../f000.png", -100, -99], *original["frames"][1:]]),
            ("frames", [original["frames"][0], *original["frames"][:-1]]),
        )
        for key, value in variations:
            with self.subTest(key=key, value=value), self.assertRaises(w.Blocked):
                w.parse(dict(original, **{key: value}))

    def test_capture_gap_blocks_and_threshold_cadence_passes(self):
        doc, images = fixture()
        doc["frames"][5][1:] = [77, 78]
        self.assertEqual(5, w.evaluate(doc, images.__getitem__)["first_broad_index"])
        doc["frames"][5][1:] = [77.01, 78]
        with self.assertRaisesRegex(w.Blocked, "onset_cadence_gap"):
            w.evaluate(doc, images.__getitem__)

    def test_real_file_guard_blocks_reuse_symlink_missing(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for role, offset in (("native", 0), ("port", 1)):
                directory = root / role
                directory.mkdir()
                doc, images = fixture(offset=offset)
                (directory / "frames.json").write_text(json.dumps(doc))
                for name, image in images.items():
                    image.save(directory / name)
            native, port = root / "native", root / "port"
            self.assertEqual("PASS", w.compare(native, port)["status"])
            self.assertEqual("ENVIRONMENT_BLOCKED", w.compare(native, native)["status"])
            current = port / "f005.png"
            current.unlink()
            self.assertEqual("ENVIRONMENT_BLOCKED", w.compare(native, port)["status"])
            current.symlink_to(native / current.name)
            self.assertEqual("ENVIRONMENT_BLOCKED", w.compare(native, port)["status"])
            current.unlink()
            current.hardlink_to(native / current.name)
            self.assertEqual("ENVIRONMENT_BLOCKED", w.compare(native, port)["status"])

    def test_duplicate_manifest_keys(self):
        with self.assertRaisesRegex(w.Blocked, "duplicate_manifest_key"):
            json.loads('{"hover":0,"hover":1}', object_pairs_hook=w.unique_keys)
