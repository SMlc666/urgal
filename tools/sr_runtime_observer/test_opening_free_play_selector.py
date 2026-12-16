import unittest

from PIL import Image, ImageDraw

from opening_free_play_selector import CONTEXT, INFO, OTHER, PLAY, READY, TITLE, FreePlaySelector


def paint(image, box, color):
    x1, y1, x2, y2 = box
    ImageDraw.Draw(image).rectangle((x1, y1, x2 - 1, y2 - 1), fill=color)


def references():
    """Procedural test doubles; never accepted as evidence of the original."""
    empty = Image.new("RGB", (640, 480), (52, 66, 81))
    for x1, y1, x2, y2 in CONTEXT:
        for x in range(x1, x2):
            paint(empty, (x, y1, x + 1, y2), (x % 128, 111, 59))
    paint(empty, PLAY, (132, 158, 88))
    sr01, sr02 = empty.copy(), empty.copy()
    for box in (TITLE, INFO):
        paint(sr01, box, (231, 225, 216))
        paint(sr02, box, (158, 100, 111))
    disabled = sr01.copy()
    paint(disabled, PLAY, (72, 88, 162))
    return sr01, sr02, empty, disabled


class FreePlaySelectorTests(unittest.TestCase):
    def setUp(self):
        self.sr01, self.wrong, self.empty, self.disabled = references()
        self.anchor = FreePlaySelector(*references())

    def test_correct_role_tolerates_small_rgb_shifts_outside_cursor(self):
        shifted = self.sr01.point(lambda n: min(255, n + 7))
        paint(shifted, (0, 0, 35, 35), (21, 177, 121))
        self.assertEqual(self.anchor.observe(shifted), READY)

    def test_rejects_wrong_empty_disabled_and_wrong_dimensions(self):
        for img in (self.wrong, self.empty, self.disabled, self.sr01.crop((0, 0, 639, 480)), None):
            self.assertEqual(self.anchor.observe(img), OTHER)

    def test_rejects_half_correct_card_and_unrelated_context(self):
        for x1, y1, x2, y2 in (TITLE, INFO, PLAY):
            img = self.sr01.copy()
            img.paste(self.wrong.crop((x1, y1, x2, y2)) if (x1, y1, x2, y2) != PLAY else
                      self.disabled.crop(PLAY), (x1, y1))
            self.assertEqual(self.anchor.observe(img), OTHER)
        title = Image.new("RGB", self.sr01.size)
        for box in (TITLE, INFO, PLAY):
            title.paste(self.sr01.crop(box), box[:2])
        self.assertEqual(self.anchor.observe(title), OTHER)

    def test_default_reference_fails_closed(self):
        black = Image.new("RGB", (640, 480))
        self.assertRaises(ValueError, FreePlaySelector, black, black, black, black)
        self.assertRaises(ValueError, FreePlaySelector, self.sr01, self.wrong, self.empty, self.sr01)
        solid = references()
        for image in solid:
            for box in CONTEXT:
                paint(image, box, (51, 91, 101))
        self.assertRaises(ValueError, FreePlaySelector, *solid)
