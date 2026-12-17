import unittest

from PIL import Image, ImageDraw

import opening_c10_phase as subject
from test_opening_pair import LETTER, PAUSE, RAIN, REFS, REVEAL, measure


def paint(im, rect):
    out = im.copy()
    ImageDraw.Draw(out).rectangle(rect, fill="white")
    return out


CELL = (104, 238, 124, 248)
# Draw an isolated first cell and a later cell from the settled page mask.
SETTLED = paint(PAUSE, (104, 241, 112, 245))
FIRST = paint(REVEAL, (104, 241, 112, 245))
LATER = paint(FIRST, (160, 249, 178, 250))
NOISE = paint(REVEAL, (140, 230, 155, 234))
BLACK = Image.new("RGB", (640, 480))
INK = subject.Ink(REVEAL, SETTLED, CELL, REFS)


def before_calendar(im):
    out = im.copy()
    ImageDraw.Draw(out).rectangle((0, 0, 76, 42), fill="#666666")
    return out


def scene(*, rain=True, early=True):
    pred = [before_calendar(im) if rain else BLACK for im in RAIN[:3]]
    return ([BLACK] + pred + RAIN + [LETTER] * 8 + [REVEAL]
            + ([FIRST]*4 if early else [REVEAL]*2 + [FIRST]*2)
            + [SETTLED]*8)


def shots(images):
    return [subject.Shot((i*100+1)*subject.MS, (i*100+11)*subject.MS, f)
            for i, f in enumerate(images)]


class C10(unittest.TestCase):
    def test_legacy_blind_spots_and_timed_optical_witness(self):
        early = scene()
        delayed = scene(rain=False, early=False)
        self.assertEqual(measure(early), measure(delayed))
        a = subject.observe(shots(early), REFS, ink=INK)
        b = subject.observe(shots(delayed), REFS, ink=INK)
        self.assertEqual(a, dict(rain_body=(1,111), rain_hud=(301,411), letter_bright=(1101,1211),
                                 first_ink_cell=(2001,2111), visible_pause=(2401,2511)))
        self.assertEqual(b, {**a, "rain_body": (301,411), "first_ink_cell": (2201,2311)})
        self.assertEqual(subject.paired_delta(a["first_ink_cell"], b["first_ink_cell"]), (90,310))
        self.assertEqual(subject.phase_duration(a["letter_bright"], a["first_ink_cell"]), (790,1010))
        self.assertEqual(subject.phase_duration(a["first_ink_cell"], a["visible_pause"]), (290,510))

    def test_no_first_cell_credit_for_tone_light_book_noise_later_cells_or_single(self):
        row = scene()
        for replacement in (REVEAL, LATER, NOISE, LETTER):
            with self.subTest(replacement=replacement is LETTER):
                copied = row[:]
                copied[21:25] = [replacement] * 4
                self.assertIsNone(subject.observe(shots(copied), REFS, ink=INK)["first_ink_cell"])
        copied = row[:]
        copied[22:25] = [REVEAL]*3
        self.assertIsNone(subject.observe(shots(copied), REFS, ink=INK)["first_ink_cell"])
        copied = row[:]
        copied[20:22] = [FIRST]*2
        self.assertIsNone(subject.observe(shots(copied), REFS, ink=INK)["first_ink_cell"])
        self.assertIsNone(subject.observe(shots(row), REFS)["first_ink_cell"])
        unrelated_pause = paint(SETTLED, (175, 243, 190, 247))
        self.assertNotEqual(unrelated_pause.tobytes(), SETTLED.tobytes())
        other_reference = subject.Ink(REVEAL, unrelated_pause, CELL, REFS)
        self.assertIsNone(subject.observe(shots(row), REFS, ink=other_reference)["first_ink_cell"])
        with self.assertRaisesRegex(ValueError, "unverified_first_cell"):
            subject.Ink(REVEAL, SETTLED, (540,238,560,258), REFS)
        with self.assertRaisesRegex(ValueError, "unverified_first_cell"):
            subject.Ink(LETTER, SETTLED, CELL, REFS)

    def test_rain_requires_stable_visible_art_motion_and_a_negative_bracket(self):
        row = scene()
        for i in range(1, 4):
            row[i] = row[1]
        self.assertIsNone(subject.observe(shots(row), REFS, ink=INK)["rain_body"])
        a = scene()
        a[0] = Image.new("RGB", (640,480), (76,43,34))
        self.assertIsNone(subject.observe(shots(a), REFS, ink=INK)["rain_body"])
        self.assertIsNone(subject.observe(shots(scene()[1:]), REFS, ink=INK)["rain_body"])

    def test_gap_overlap_and_missing_pause_do_not_manufacture_bounds(self):
        row = shots(scene())
        corrupted = row[:]
        target = corrupted[21]
        corrupted[21] = subject.Shot(target.begin+25*subject.MS, target.end+25*subject.MS, target.rgb)
        self.assertIsNone(subject.observe(corrupted, REFS, ink=INK)["first_ink_cell"])
        target = row[21]
        corruptions = (
            [*row[:21], subject.Shot(target.begin, target.begin+36*subject.MS, target.rgb), *row[22:]],
            [*row[:21], subject.Shot(row[20].end, target.end, target.rgb), *row[22:]],
            row[:-7],
        )
        for malformed in corruptions:
            self.assertEqual(set(subject.observe(malformed, REFS, ink=INK).values()), {None})
        self.assertIsNone(subject.phase_duration((1,111),(100,200)))
        self.assertIsNone(subject.paired_delta(None,(100,200)))


if __name__ == "__main__":
    unittest.main()
