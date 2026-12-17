"""Generated counterexamples for the passive first-L terminal aperture.

No workflow, protected role, authored pixels, or recorder bypass. These cases
exercise identifiability, not the native phase or note lifetime.
"""
from math import ceil
import unittest

from PIL import Image

from opening_free_play_first_hit import NOTE_PCM, PCM_PER_PIXEL
from opening_free_play_passive_l import (
    MAX_ADVANCE, MAX_STEP_MS, PIXELS_PER_SEC, SHEET_CLIP_LEFT, SHEET_RIGHT,
    SHEET_Y,
)

# Independent source-backed next row, not a live cursor witness.
NEXT_K_PCM = 888294
FULL_WIDTH = 27
Y = SHEET_Y + 62
STAFF = (130, 150, 170)
CLEF_INK = (7, 11, 14)
NOTE_INK = ((31, 204, 251), (242, 162, 211))


def quantize(rgb, is565):
    if not is565:
        return rgb
    r, g, b = rgb
    return ((r & 248) | (r >> 5), (g & 252) | (g >> 6), (b & 248) | (b >> 5))


def fixture(origins, clef, is565, *, foreign=False):
    """Independent synthetic pixels, with the keyed clef composited last."""
    image = Image.new("RGB", (640, 480), quantize(STAFF, is565))
    ink = ((0, 0, 0), (6, 8, 0), (12, 16, 0), (20, 0, 1), (21, 1, 1), (26, 2, 1))
    for x in origins:
        for dx, dy, phase in ink:
            if SHEET_CLIP_LEFT <= x + dx < SHEET_RIGHT:
                image.putpixel((x + dx, Y + dy), quantize(NOTE_INK[phase], is565))
    for p in clef:
        image.putpixel(p, quantize(CLEF_INK, is565))
    if foreign:
        image.putpixel((166, Y + 10), quantize((246, 0, 6), is565))
    return image


class TerminalIdentifiability(unittest.TestCase):
    def test_full_occlusion_is_byte_identical_to_absent_even_with_known_phase(self):
        x = 166
        # Same actual opaque layer, same background; two distinct scene states.
        clef = {(u, v) for u in range(x, x + FULL_WIDTH)
                for v in range(Y, Y + 17)}
        for is565 in (False, True):
            with self.subTest(is565=is565):
                absent = fixture((), clef, is565)
                self.assertEqual(fixture((x,), clef, is565).tobytes(), absent.tobytes())
                # A smaller actual phase creates visible ink; a union of the
                # two possible covers would erase the evidence in both cases.
                smaller = {(u, v) for u, v in clef if u < x + 18}
                self.assertNotEqual(fixture((x,), smaller, is565).tobytes(),
                                    fixture((), smaller, is565).tobytes())

    def test_same_ink_is_not_first_chart_row_without_independent_identity(self):
        x = 166
        for is565 in (False, True):
            first_l = {0: x}
            same_looking_neighbor_only = {4: x}
            self.assertNotEqual(first_l, same_looking_neighbor_only)
            self.assertEqual(fixture(first_l.values(), set(), is565).tobytes(),
                             fixture(same_looking_neighbor_only.values(), set(), is565).tobytes())
            # A staff-like test that ignores a foreign pixel in a claimed
            # clear region would also accept contaminated evidence.
            self.assertNotEqual(fixture((), set(), is565, foreign=True).tobytes(),
                                fixture((), set(), is565).tobytes())

    def test_chart_clock_bound_has_real_one_column_contrast(self):
        # Independently identify the exact companion row first. Only then
        # subtraction of separately floored authored coordinates cancels
        # the same frame's rendered clock.
        dx = NEXT_K_PCM // PCM_PER_PIXEL - NOTE_PCM // PCM_PER_PIXEL
        self.assertEqual(dx, 43)
        fully_left = SHEET_CLIP_LEFT - FULL_WIDTH
        self.assertEqual(fully_left, 136)
        for is565 in (False, True):
            absent = fixture((), set(), is565)
            self.assertEqual(fixture((179 - dx,), set(), is565).tobytes(), absent.tobytes())
            self.assertNotEqual(fixture((180 - dx,), set(), is565).tobytes(), absent.tobytes())
        # An x=179..180 censored/partially supported companion cannot certify
        # the latest permissible first-note origin was fully outside.
        self.assertGreater(180 - dx + FULL_WIDTH, SHEET_CLIP_LEFT)

    def test_missed_capture_cannot_join_same_l_to_complete_clip(self):
        x_later = SHEET_CLIP_LEFT - FULL_WIDTH
        last_seen = 205
        self.assertGreater(last_seen - x_later, MAX_ADVANCE)
        nominal_ms = ceil((last_seen - x_later) * 1000 / PIXELS_PER_SEC)
        self.assertEqual(nominal_ms, 345)
        self.assertGreater(nominal_ms, MAX_STEP_MS)
        # This is not a demand to see each game frame; it proves that filling
        # the gap with wall-clock extrapolation violates existing admission.


if __name__ == "__main__":
    unittest.main()
