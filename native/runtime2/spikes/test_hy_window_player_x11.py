"""Generated controls for the exact external Hy pixel and receipt witness."""
import importlib.util
from pathlib import Path
import struct
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("hy_x11", HERE / "hy-window-player-x11.py")
hy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hy)


def capture(width, height, rgb, order, bpp):
    stride = width * (bpp // 8) + 4
    h = [0] * 25
    h[:8] = [104, 7, 2, 24, width, height, 0, order]
    h[11:17] = [bpp, stride, 4, 0xff0000, 0xff00, 0xff]
    h[19] = 1
    data = bytearray(struct.pack(">25I", *h) + b"win\0" + b"\x00" * 12)
    for y in range(height):
        row = rgb[y*width*3:(y+1)*width*3]
        for x in range(width):
            r, g, b = row[x*3:x*3+3]
            data += ((r << 16) | (g << 8) | b).to_bytes(bpp//8, "little" if order == 0 else "big")
        data += b"\xff" * 4
    return data


class HyExternalWitness(unittest.TestCase):
    def test_generated_full_rgb_both_endian_and_padding(self):
        for w, h in ((320, 240), (400, 240), (320, 300)):
            for scene in ("HELLO", "NEXT"):
                expected = hy.expected_pixels(w, h, scene)
                for order in (0, 1):
                    for bpp in (24, 32):
                        with self.subTest(w=w, h=h, scene=scene, order=order, bpp=bpp):
                            data = capture(w, h, expected, order, bpp)
                            self.assertTrue(hy.exact_xwd(data, w, h, scene))

    def test_raster_actor_and_glyph_and_letterbox_are_required(self):
        w, h = 400, 240
        expected = bytearray(hy.expected_pixels(w, h, "NEXT"))
        for point, rgb in (((0, 0), (0, 0, 0)), ((40, 0), (255, 0, 0)),
                           ((152, 35), (0, 255, 0)), ((80, 178), (0, 255, 0)),
                           ((84, 178), (255, 0, 0))):
            x, y = point
            at = (y*w+x)*3
            self.assertEqual(tuple(expected[at:at+3]), rgb)
            changed = expected[:]
            changed[at] ^= 128
            self.assertFalse(hy.exact_xwd(capture(w, h, changed, 0, 32), w, h, "NEXT"))

    def test_choice_rows_marker_and_distinct_branch_pixels(self):
        w, h = 400, 240
        choice0 = hy.expected_pixels(w, h, "CHOICE0")
        choice2 = hy.expected_pixels(w, h, "CHOICE2")
        self.assertTrue(hy.exact_xwd(capture(w, h, choice0, 0, 32), w, h, "CHOICE0"))
        self.assertFalse(hy.exact_xwd(capture(w, h, choice0, 0, 32), w, h, "CHOICE2"))
        self.assertTrue(hy.exact_xwd(capture(w, h, choice2, 1, 24), w, h, "CHOICE2"))
        def at(frame, x, y): return tuple(frame[(y*w+x)*3:(y*w+x)*3+3])
        # Both labels present; only genuine selected marker swaps.
        self.assertEqual(at(choice0, 60, 30), (0,255,0))
        self.assertEqual(at(choice2, 60, 30), (0,0,255))
        self.assertEqual(at(choice2, 60, 102), (0,255,0))
        self.assertEqual(at(choice0, 60, 102), (0,0,255))
        self.assertEqual(at(choice2, 80, 22), (0,255,0))
        self.assertEqual(at(choice2, 80, 94), (0,255,0))
        self.assertEqual(at(choice2, 80, 58), (0,0,255))
        self.assertEqual(at(choice2, 80, 130), (0,0,255))
        self.assertFalse(hy.exact_xwd(capture(w, h, hy.expected_pixels(w, h, "ONE"), 1, 32), w, h, "NEXT"))

    def test_invalid_geometry_mask_truncation_and_wrong_scene_refused(self):
        w, h = 320, 240
        data = capture(w, h, hy.expected_pixels(w, h, "HELLO"), 1, 32)
        self.assertFalse(hy.exact_xwd(data, 400, h, "HELLO"))
        self.assertFalse(hy.exact_xwd(data, w, h, "NEXT"))
        self.assertFalse(hy.exact_xwd(data[:-1], w, h, "HELLO"))
        data[14*4:15*4] = b"\x00\x00\x00\xff"
        self.assertFalse(hy.exact_xwd(data, w, h, "HELLO"))

    def test_receipts_reject_skip_replay_stale_input_and_partial_tail(self):
        with tempfile.TemporaryDirectory() as tmp:
            log = Path(tmp) / "log"
            log.write_text(hy.FIRST + "\n" + hy.ADVANCE[:20])
            self.assertTrue(hy.exact_prefix(log, hy.EXPECTED[:1]))
            self.assertFalse(hy.exact_prefix(log, hy.EXPECTED[:2]))
            log.write_text(hy.FIRST + "\n" + hy.ADVANCE + "\n")
            with self.assertRaises(RuntimeError):
                hy.exact_prefix(log, hy.EXPECTED[:1])
            log.write_text(hy.FIRST + "\n" + hy.ADVANCE.replace("Some(Click)", "Some(SkipClick)") + "\n")
            with self.assertRaises(RuntimeError):
                hy.exact_prefix(log, hy.EXPECTED)
            log.write_text("\n".join(hy.EXPECTED + [hy.FINAL])+"\n")
            with self.assertRaises(RuntimeError):
                hy.exact_prefix(log, hy.EXPECTED)


if __name__ == "__main__":
    unittest.main()
