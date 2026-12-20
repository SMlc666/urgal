"""Generated pixels, no original game assets used in the portable tests."""
import struct
import unittest
from unittest.mock import patch
from native.hy_first_l_optics import BgrBitmap, BPP, FIRST_PCM, FirstLOptics, ROI, X_AT_TARGET


KEY = (0, 255, 0)
LETTER = {(u, v): (232, 208, 176) for u in range(4, 15) for v in range(5, 19)
          if u < 8 or v >= 15}
STEM = {(u, v): (40, 176, 216) for u in range(17, 20) for v in range(2, 58)}
STEM.update({(u, v): (80, 152, 192) for u in range(10, 20) for v in range(57, 62)})


def staff(x, y):
    return (72 + (3*x + y) % 49, 96 + 11*(y % 7), 58 + (x + 11*y) % 65)


class Generated:
    def __init__(self, w, h, drawing):
        self.w, self.h, self.pixel = w, h, drawing


def models():
    alphabet = Generated(270, 69, lambda x,y: LETTER.get((x-162,y), KEY))
    notes = Generated(135, 132, lambda x,y: STEM.get((x-27,y-66), KEY))
    sheet = Generated(486, 180, staff)
    return FirstLOptics(alphabet, notes, sheet)


def sample(at_x):
    return (FIRST_PCM//441 + X_AT_TARGET - at_x) * 441 + 17


def packed(color, layout):
    r, g, b = color
    if layout == "rgb565le":
        return ((r>>3)<<11 | (g>>2)<<5 | b>>3).to_bytes(2,"little")
    if layout == "rgb555le":
        return ((r>>3)<<10 | (g>>3)<<5 | b>>3 | 0x8000).to_bytes(2,"little")
    return bytes((b,g,r,213))[:BPP[layout]]


def canvas(layout, poses, *, paint_staff=staff, changes=None):
    """Fixture compositor, not a screenshot or original runtime simulation."""
    rx, ry, rw, rh = ROI
    fields = {(x,y): paint_staff(x-154,y-300) for x in range(rx,rx+rw) for y in range(ry,ry+rh)}
    for px, dy, letter, stem in poses:
        for group in (stem, letter):
            for (u,v), color in group.items():
                coord = (px+u,345+dy+v)
                if coord in fields:
                    fields[coord] = color
    if changes:
        fields.update(changes)
    return b"".join(packed(fields[x,y],layout) for y in range(ry,ry+rh) for x in range(rx,rx+rw))


class AtlasOpticsTests(unittest.TestCase):
    def test_motion_is_from_pixels_in_all_four_directdraw_layouts(self):
        optics = models()
        for layout in BPP:
            wanted = [0,16,12,8,4,0]
            got = [optics.displacement(layout, canvas(layout, [(x,dy,LETTER,STEM)]), sample(x))
                   for x,dy in zip((242,239,236,233,230,227),wanted)]
            self.assertEqual(got,wanted,layout)
        # A non-profile-amplitude change in captured pixels remains measurable.
        self.assertEqual(optics.displacement("bgr24",canvas("bgr24",[(238,5,LETTER,STEM)]),sample(238)),5)

    def test_wrong_l_occurrence_stale_cropped_erased_and_missing_stem_stay_unknown(self):
        optics = models()
        variants = [
            ([(243, 0, LETTER, STEM)], 238),  # wrong horizontal occurrence for the chart cursor
            ([(238, 0, LETTER, STEM)], 234),  # held earlier pixels/advanced chart
            ([(230, 0, LETTER, STEM),(270, 0, LETTER, STEM)], 230),  # second real L is ambiguous
            ([(238, 0, LETTER,{})],238),     # same glyph, missing stem
            ([(238, 0, {}, STEM)],238),     # notes of same lane are not the letter L
            ([],238),                       # plain staff, no note
            ([(189, 0, LETTER, STEM)],189),  # would require a clipped cell
            ([(238,-1,LETTER,STEM)],238),    # negative top edge is outside this ROI
            ([(238,17,LETTER,STEM)],238),    # unsupported positive shift
        ]
        for desc, x in variants:
            data = canvas("rgb565le", desc)
            self.assertIsNone(optics.displacement("rgb565le", data, sample(x)))

    def test_partial_foreground_and_changed_background_do_not_get_score_or_flat_credit(self):
        optics=models()
        for position in ((242,350), (238,345), (257,364)):  # glyph, transparent staff, stem
            data = canvas("bgrx32",[(238,0,LETTER,STEM)],changes={position:(255,0,0)})
            self.assertIsNone(optics.displacement("bgrx32",data,sample(238)))
        data = canvas("bgr24",[(238,0,LETTER,STEM)],paint_staff=lambda _x,_y:(105,32,55))
        self.assertIsNone(optics.displacement("bgr24",data,sample(238)))
        data = canvas("bgr24",[(238,0,LETTER,STEM)])
        self.assertIsNone(optics.displacement("bgr24",data[:-3],sample(238)))
        self.assertIsNone(optics.displacement("rgba8",data,sample(238)))

    def test_late_in_bounds_overlap_is_not_the_left_crop_limit(self):
        optics = models()
        layout = "bgr24"

        # A generated pixel within the source-backed GClef rectangle, not
        # original clef art. It reaches a transparent staff cell as L moves
        # from x214 to x206, without replacing the L letter or stem.
        overlay = {(207, 345): (255, 0, 0)}
        early = [(214, 0, LETTER, STEM)]
        late = [(206, 0, LETTER, STEM)]
        self.assertEqual(optics.displacement(layout, canvas(layout, early, changes=overlay), sample(214)), 0)
        self.assertEqual(optics.displacement(layout, canvas(layout, late), 883507), 0)
        self.assertIsNone(optics.displacement(layout, canvas(layout, late, changes=overlay), 883507))

        last_left = canvas(layout, [(190, 0, LETTER, STEM)])
        first_right = canvas(layout, [(281, 0, LETTER, STEM)])
        self.assertEqual(optics.displacement(layout, last_left, 890819), 0)
        self.assertEqual(optics.displacement(layout, first_right, 850248), 0)
        with patch("native.hy_first_l_optics._rgb", side_effect=AssertionError("crop bound must precede matching")):
            self.assertIsNone(optics.displacement(layout, last_left, 890820))  # x189
            self.assertIsNone(optics.displacement(layout, first_right, 850247))  # x282

    def test_scored_bounce_flat_occlusion_crop_and_timing_remain_distinct(self):
        from compare_hy_first_l_frames import HEADER, analyze, validate
        from native.hy_sr_canvas import _frame_optics

        optics = models()
        layout = "bgr24"
        ticks = (0, 30_000, 60_000, 90_000, 120_000, 150_000, 180_000, 216_000)
        expected = (0, 16, 12, 8, 4, 0, 0, 0)
        xs = (242, 238, 234, 230, 226, 222, 218, 214)
        def run(kind):
            statuses, rows = [], []
            for seq, (at, x, dy) in enumerate(zip(ticks, xs, expected)):
                if kind == "flat":
                    dy = 0
                if kind == "crop" and seq >= 2:
                    x = 189
                elif kind == "timing" and seq >= 2:
                    at += 35_000  # Valid records, but a 65ms elapsed gap.
                # One synthetic overlay pixel changes a transparent hole.
                # Every opaque letter/stem pixel is unchanged.
                changes = {(x, 345 + dy): (255, 0, 0)} if kind == "clef_hole" and seq == 2 else None
                data = canvas(layout, [(x, dy, LETTER, STEM)], changes=changes)
                cursor = sample(x)
                matched = optics.displacement(layout, data, cursor)
                statuses.append(_frame_optics(data, cursor, matched))
                record = {"kind": "frame", "t_us": at, "seq": seq}
                if matched is not None:
                    record["note_dy"] = matched
                rows.append(record)
            def anchor(name, at, **extra):
                return {"kind": "anchor", "name": name, "t_us": at, "action_id": "first_l", **extra}
            rows[1:1] = [anchor("input_received", 20_000), anchor("judgment", 21_000, score_delta=35)]
            rows.append(anchor("window_end", rows[-1]["t_us"]))
            return analyze(validate({**HEADER, "source": "original"}, rows)), statuses

        for kind, motion, reason, second_post_status in (
                ("bounce", "observed_excursion_return", [], "matched_displaced"),
                ("flat", "observed_flat", [], "matched_zero"),
                ("clef_hole", "inconclusive", ["note_sample_unobserved"], "unmatched_clef_envelope"),
                ("crop", "inconclusive", ["note_sample_unobserved"], "left_of_aperture"),
                ("timing", "inconclusive", ["temporal_coverage_missing"], "matched_displaced")):
            with self.subTest(kind=kind):
                outcome, statuses = run(kind)
                self.assertEqual((outcome["native_outcome"], outcome["score_delta"]), ("keyed_score", 35))
                self.assertEqual((outcome["motion"], outcome["issues"]), (motion, reason))
                self.assertEqual(statuses[2], second_post_status)

    def test_failed_strict_pose_witness_distinguishes_scope_underlay_and_ambiguity(self):
        optics = models()
        x, dy = 233, 8
        good = (x, dy, LETTER, STEM)
        for layout in BPP:
            with self.subTest(layout=layout):
                exact = canvas(layout, [good])
                self.assertEqual(optics.displacement(layout, exact, sample(x)), dy)
                self.assertIsNone(optics.unmatched_witness(layout, exact, sample(x)))
                for poses, changes, expected in (
                        ([(x + 5, dy, LETTER, STEM)], None, "projected_x_mismatch"),
                        ([good], {(x, 345 + dy): (255, 0, 0)}, "transparent_underlay_changed"),
                        ([good], {(x + 4, 345 + dy + 5): (255, 0, 0)}, "opaque_unmatched_in_scope"),
                        ([(x, 17, LETTER, STEM)], None, "opaque_unmatched_in_scope"),
                        ([(x, -1, LETTER, STEM)], None, "opaque_unmatched_in_scope"),
                        ([good, (x + 35, dy, LETTER, STEM)], None, "ambiguous_pose")):
                    data = canvas(layout, poses, changes=changes)
                    self.assertIsNone(optics.displacement(layout, data, sample(x)))
                    self.assertEqual(optics.unmatched_witness(layout, data, sample(x)), expected)
                self.assertIsNone(optics.unmatched_witness(layout, exact, sample(189)))

    def test_bmp_bottom_up_bgr_stride_not_rgba(self):
        # Two 24-bit pixels per row plus nonzero padding, bottom row first.
        rgb = bytes([3,2,1,6,5,4,255,255,9,8,7,12,11,10,255,255])
        header = b"BM" + bytes(8) + struct.pack("<IIiiHHI",54,40,2,2,1,24,0) + bytes(20)
        bmp=BgrBitmap(header+rgb,(2,2))
        self.assertEqual(bmp.pixel(0,0),(7,8,9))
        self.assertEqual(bmp.pixel(1,1),(4,5,6))
        with self.assertRaises(ValueError):
            BgrBitmap(header+rgb[:-1],(2,2))


if __name__ == "__main__":
    unittest.main()
