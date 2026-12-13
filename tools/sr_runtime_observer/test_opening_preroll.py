import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

from PIL import Image, ImageDraw

import opening_preroll as replay


def fixtures():
    black = Image.new("RGB", (640, 480))
    title = Image.new("RGB", (640, 480), "#becbd4")
    title.paste("#405768", (332, 108, 476, 350))
    wait = black.copy()
    draw = ImageDraw.Draw(wait)
    for x in range(386, 620, 19):
        draw.rectangle((x, 398, x + 9, 428), fill="#eadabb")
    rain = Image.new("RGB", (640, 480), "#799b82")
    return title, wait, black, rain


class Tests(unittest.TestCase):
    def setUp(self):
        self.title, self.wait, self.black, self.rain = fixtures()
        self.reader = replay.Preroll(self.title, self.wait)
        self.entry = [Image.blend(self.title, self.wait, x) for x in (.20, .34, .47, .60, .70)]
        self.exit = [Image.blend(self.wait, self.black, x) for x in (.26, .36, .46, .56, .66)]
        self.refs = Mock()
        self.refs.observe.side_effect = lambda image: ("rain" if image is self.rain else "transition", None, None)

    def analyze(self, frames):
        if frames and frames[-1] is self.rain:
            frames = [*frames, self.rain, self.rain]
        return self.reader.analyze(((i * 100_000_000, image) for i, image in enumerate(frames)), self.refs)

    def test_visibly_blends_in_both_directions(self):
        r = self.analyze(self.entry + [self.wait] * 4 + self.exit + [self.rain])
        self.assertEqual((r["enter_samples"], r["wait_samples"], r["exit_samples"]), (5, 4, 5))

    def test_title_flash_and_cut_to_rain_are_not_transitions(self):
        for prefixes, suffix, error in (
                ([], self.exit, "title_fade_missing"),
                (self.entry, [], "wait_exit_missing")):
            with self.subTest(error=error), self.assertRaisesRegex(ValueError, error):
                self.analyze(prefixes + [self.wait] * 4 + suffix + [self.rain])

    def test_only_darkening_the_title_cannot_substitute_for_wait(self):
        frames = [Image.blend(self.title, self.black, i / 10) for i in range(10)]
        with self.assertRaisesRegex(ValueError, "wait_missing"):
            self.analyze(frames + [self.black] * 3 + [self.rain])

    def test_header_over_the_title_is_not_a_black_wait(self):
        overlay = self.title.copy()
        overlay.paste(self.wait.crop(replay.HEADER), replay.HEADER)
        with self.assertRaisesRegex(ValueError, "wait_missing"):
            self.analyze(self.entry + [overlay] * 4 + [self.rain])

    def test_one_frame_wait_does_not_pass(self):
        with self.assertRaisesRegex(ValueError, "wait_missing"):
            self.analyze(self.entry + [self.wait] + self.exit + [self.rain])

    def test_a_missing_rain_handoff_is_not_a_visual_pass(self):
        with self.assertRaisesRegex(ValueError, "rain_missing"):
            self.analyze(self.entry + [self.wait] * 4 + self.exit)

    def test_candidate_failure_does_not_promote_a_broken_original(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for role in replay.ROLES:
                (root / role).mkdir()
            missing = ValueError("preroll.wait_missing")
            with patch.object(replay.opening_pair, "inspect", side_effect=[("native", {}), missing]):
                self.assertEqual(replay.compare(root, self.refs, self.reader)["status"], "FAIL")
            with patch.object(replay.opening_pair, "inspect", side_effect=missing):
                self.assertEqual(replay.compare(root, self.refs, self.reader)["status"], "ENVIRONMENT_BLOCKED")
            with patch.object(replay.opening_pair, "inspect", return_value=("same", {})):
                self.assertEqual(replay.compare(root, self.refs, self.reader)["first"], "same_run")


if __name__ == "__main__":
    unittest.main()
