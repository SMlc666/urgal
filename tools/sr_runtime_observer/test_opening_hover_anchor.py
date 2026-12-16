import unittest

from PIL import Image, ImageDraw

import opening_hover_anchor as match


class PortReference(unittest.TestCase):
    def test_cursor_motion_is_not_an_observed_hover(self):
        neutral = Image.new("RGB", (640,480), "#345678")
        hover = neutral.copy()
        ImageDraw.Draw(hover).rectangle((37,35,184,53), fill="#ded7db")
        witness = match.PortHover(neutral, hover)
        for im, expected in ((neutral.copy(), match.BEFORE), (hover.copy(), match.AFTER)):
            ImageDraw.Draw(im).rectangle((80,48,111,79), fill="#21b12f")
            self.assertEqual(witness.observe(im), expected)
        spoof = hover.copy()
        ImageDraw.Draw(spoof).rectangle((230,24,280,75), fill="#ffffff")
        self.assertEqual(witness.observe(spoof), match.OTHER)
        ImageDraw.Draw(hover).rectangle((37,35,184,53), fill="#5d8279")
        self.assertEqual(witness.observe(hover), match.OTHER)

    def test_no_distinct_visible_reference_cannot_qualify(self):
        a = Image.new("RGB", (640,480))
        b = a.copy()
        ImageDraw.Draw(b).rectangle((80,48,111,79), fill="#ffffff")
        with self.assertRaises(ValueError):
            match.PortHover(a,b)
