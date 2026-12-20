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


def run(frames, *, down=bounds(20, 23), release=bounds(75, 78), omit=()):
    t = [esc.Acquired(bounds(35+i*10, 36+i*10), image)
         for i, image in enumerate(frames) if i not in omit]
    return esc.measure(BASELINE, down, release, t)


class StableEscape(unittest.TestCase):
    def test_witness_bounds_press_to_first_and_last_settled_rows(self):
        data = run(PENDING + [SETTLED]*(160-len(PENDING)))
        self.assertEqual(data["first_row_ms"], [72, 86])
        self.assertEqual(data["settled_rows_ms"], [192, 206])
        self.assertEqual(data["background_ratio_permille"], 667)
        self.assertEqual(data["settled_samples"], 141)
        self.assertEqual(data["distinct_motion"], 4)
        # Common repeated grabs and the long settled tail do not signal a hold.
        self.assertEqual(data["cadence"], {"status":"NO_LONG_REPEAT_OBSERVED", "blind_intervals":0,
                                          "max_sample_span_ms":11, "longest_repeat_ms":29})

    def test_intermediate_repeat_requires_dense_brackets_not_blind_gap(self):
        frames = [BASE]*7 + [FIRST]*4 + [MIDDLE]*12 + [PRE_SETTLED]*4 + [SETTLED]*133
        result = run(frames)
        self.assertEqual(result["cadence"], {"status":"LONG_REPEAT_OBSERVED", "blind_intervals":0,
                                            "max_sample_span_ms":11, "longest_repeat_ms":109})
        sparse = run(frames, omit=range(15, 19))
        self.assertEqual(sparse["cadence"], {"status":"COVERAGE_SPARSE", "blind_intervals":1,
                                            "max_sample_span_ms":51, "longest_repeat_ms":29})
        for key in ("first_row_ms", "settled_rows_ms", "distinct_motion"):
            self.assertEqual(result[key], sparse[key])

    def test_equal_outer_samples_do_not_bridge_visible_change(self):
        pending = [BASE]*7 + [FIRST]*4 + [MIDDLE]*5 + [PRE_SETTLED] + [MIDDLE]*5
        result = run(pending + [SETTLED]*(160-len(pending)))
        self.assertEqual(result["cadence"]["status"], "NO_LONG_REPEAT_OBSERVED")
        self.assertEqual(result["cadence"]["longest_repeat_ms"], 39)

    def test_large_capture_bracket_is_blind_even_with_no_inter_sample_gap(self):
        rows = [esc.Acquired(bounds(a,b), image) for a,b,image in (
            (10,22,FIRST), (22,35,FIRST), (35,47,MIDDLE), (47,60,PRE_SETTLED))]
        result = esc.sampled_cadence(rows)
        self.assertEqual(result["status"], "NO_LONG_REPEAT_OBSERVED")
        self.assertEqual(result["max_sample_span_ms"], 25)
        rows[-1] = esc.Acquired(bounds(47,61), PRE_SETTLED)
        result = esc.sampled_cadence(rows)
        self.assertEqual(result["status"], "COVERAGE_SPARSE")
        self.assertEqual(result["max_sample_span_ms"], 26)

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
