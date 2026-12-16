import unittest

from PIL import Image, ImageDraw

import opening_escape_stable as esc


def time(ms):
    return ms * esc.NS_MS


def bounds(a, b):
    return esc.Interval(time(a), time(b))


def frame(x, *, tail=False, shade=120):
    im = Image.new("L", (640, 480), shade)
    if x is not None:
        pen = ImageDraw.Draw(im)
        pen.rectangle((x, 106, x+76, 121), fill=235)
        if tail:
            pen.rectangle((306, 360, 404, 379), fill=235)
    return im


BASE = frame(None, shade=180)
FIRST, MIDDLE, PRE_SETTLED, SETTLED = frame(30), frame(75), frame(136), frame(206, tail=True)
PENDING = [BASE]*7 + [FIRST]*4 + [MIDDLE]*4 + [PRE_SETTLED]*4
BASELINE = esc.Acquired(bounds(1, 2), BASE)


def run(frames, *, down=bounds(20, 23), release=bounds(75, 78)):
    t = [esc.Acquired(bounds(35+i*10, 36+i*10), image) for i, image in enumerate(frames)]
    return esc.measure(BASELINE, down, release, t)


class StableEscape(unittest.TestCase):
    def test_witness_bounds_press_to_first_and_last_settled_rows(self):
        data = run(PENDING + [SETTLED]*(160-len(PENDING)))
        self.assertEqual(data["first_row_ms"], [72, 86])
        self.assertEqual(data["settled_rows_ms"], [192, 206])
        self.assertEqual(data["background_ratio_permille"], 667)
        self.assertEqual(data["settled_samples"], 141)
        self.assertEqual(data["distinct_motion"], 4)

    def test_one_frame_tail_and_instant_endpoints_do_not_qualify(self):
        with self.assertRaisesRegex(esc.Unobserved, "no_stable_panel"):
            run(PENDING + [PRE_SETTLED]*(159-len(PENDING)) + [SETTLED])
        with self.assertRaisesRegex(esc.Unobserved, "no_stable_panel"):
            run([BASE]*7 + [SETTLED]*153)
        with self.assertRaisesRegex(esc.Unobserved, "first_row_unobserved"):
            run([BASE]*160)

    def test_wrong_clock_and_unbracketed_release_are_unobserved(self):
        with self.assertRaisesRegex(esc.Unobserved, "input_or_baseline"):
            run([BASE]*160, release=bounds(160, 165))
        with self.assertRaisesRegex(esc.Unobserved, "input_or_baseline"):
            run([BASE]*160, release=bounds(15, 22))
        with self.assertRaisesRegex(esc.Unobserved, "capture_clock"):
            run([BASE]*120)
