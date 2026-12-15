"""Asset-free strictly synthetic checks; no evidence for the live game."""
from contextlib import redirect_stdout
import hashlib
import io
import json
import struct
import unittest
from unittest.mock import patch
import zlib

import numpy as np
from PIL import Image, ImageDraw

import rhythm_score_readback as score

SEG = {"a": (2, 2, 9, 3), "b": (9, 3, 10, 9), "c": (9, 10, 10, 16),
       "d": (2, 16, 9, 17), "e": (1, 10, 2, 16), "f": (1, 3, 2, 9),
       "g": (2, 9, 9, 10)}
DIGITS = {"0": "abcdef", "3": "abcdg", "5": "acdfg", "6": "acdefg",
          "8": "abcdefg", "9": "abcdfg"}


def whole(n, seed=7):
    im = Image.new("RGB", (640, 480), (39, 41, 41))
    texture = np.random.default_rng(seed).integers(38, 45, score.SHAPE, dtype=np.uint8)
    im.paste(Image.fromarray(texture), score.SCORE_RECT[:2])
    draw = ImageDraw.Draw(im)
    for offset, digit in enumerate(str(n)[::-1]):
        x = 123 - offset * 13
        for seg in DIGITS[digit]:
            x0, y0, x1, y1 = SEG[seg]
            draw.rectangle((x+x0, 360+y0, x+x1, 360+y1), fill=(22, 209, 172))
    return im


def encoded(im):
    f = io.BytesIO()
    im.save(f, format="PNG")
    raw = f.getvalue()
    return raw, hashlib.sha256(raw).hexdigest()


def refs(*labels, seed=7):
    return {n: encoded(whole(n, seed)) for n in labels}


class Scores(unittest.TestCase):
    def test_old_aggregate_enrollment_red_good_8_shape_green(self):
        for seed in (7, 182):
            with self.subTest(seed=seed):
                old = [np.asarray(whole(n, seed).crop(score.SCORE_RECT), dtype=np.int16) for n in (0,8)]
                self.assertLess(np.abs(old[0] - old[1]).mean(), 4)
                reader = score.ScoreReader.from_pngs(refs(0, 8, 35, seed=seed))
                for n in (0, 8, 35):
                    self.assertEqual(reader.read_png(*encoded(whole(n, seed))), n)
                for n in (3, 5, 6, 9, 53, 80):
                    self.assertIsNone(reader.read_png(*encoded(whole(n, seed))))

    def test_optional_enrollment_unknown_does_not_mean_zero(self):
        for a, b in ((8, 35), (35, 8), (0, 35)):
            reader = score.ScoreReader.from_pngs(refs(*sorted({0,a})))
            self.assertIsNone(reader.read_png(*encoded(whole(b))))
            self.assertEqual(reader.read_png(*encoded(whole(0))), 0)

    def test_one_quantization_code_not_aggregate_slack(self):
        im = whole(8)
        a = np.asarray(im, dtype=np.int16) + [8, 4, 8]
        reader = score.ScoreReader.from_pngs(refs(0, 8))
        self.assertEqual(reader.read_png(*encoded(Image.fromarray(a.astype(np.uint8)))), 8)
        a[366:373, 122:128] = [250, 44, 203]
        self.assertIsNone(reader.read_png(*encoded(Image.fromarray(a.astype(np.uint8)))))

    def test_incorrect_refs_seam_partial_transparency_and_hash_rejected(self):
        observer = refs(0, 8)
        bad = whole(35)
        bad.paste((255, 255, 255), (122, 360, 123, 380))
        with self.assertRaisesRegex(ValueError, "changed_score_guard"):
            score.ScoreReader.from_pngs({**observer, 35: encoded(bad)})
        with self.assertRaisesRegex(ValueError, "missing_expected_digit_shape"):
            score.ScoreReader.from_pngs({**observer, 35: observer[8]})
        with self.assertRaisesRegex(ValueError, "need_whole"):
            score.ScoreReader.from_pngs({0: encoded(whole(0).crop(score.SCORE_RECT))})
        with self.assertRaisesRegex(ValueError, "nonopaque"):
            score.ScoreReader.from_pngs({0: encoded(Image.new("RGBA", (640,480), (1,2,3,254)))})
        with self.assertRaisesRegex(ValueError, "bad_png_digest"):
            score.ScoreReader.from_pngs({0: (observer[0][0], "0"*64)})

    def test_bad_observed_seam_missing_digit_or_scanline_rejected(self):
        reader = score.ScoreReader.from_pngs(refs(0, 8, 35))
        for patch in ((122,360,123,380), (110,360,122,380), (123,369,135,370)):
            im = whole(35)
            im.paste(whole(0).crop(patch) if patch[0] != 122 else (250, 54, 7), patch)
            self.assertIsNone(reader.read_png(*encoded(im)))

    @staticmethod
    def invoke(args):
        out = io.StringIO()
        with redirect_stdout(out):
            code = score.main(args)
        return code, json.loads(out.getvalue())

    @staticmethod
    def cli(args, sample, enrollment=(0, 8)):
        reader = score.ScoreReader.from_pngs(refs(*enrollment))
        raw, sha = sample
        with patch("option_pair.private", lambda x: x), \
             patch.object(score, "parse_manifest", return_value=(reader, "1"*64)), \
             patch.object(score, "limited", return_value=raw):
            return Scores.invoke([*args, "--sha256", sha])

    def test_oversized_valid_png_header_rejected_before_pillow(self):
        # A real 14,000x14,000 1-bit image, independently valid CRCs and rows.
        # Compression keeps the input far below the byte cap.
        def chunk(tag, body):
            return struct.pack(">I", len(body)) + tag + body + struct.pack(">I", zlib.crc32(tag + body))
        dim = 14000
        hdr = struct.pack(">IIBBBBB", dim, dim, 1, 0, 0, 0, 0)
        compressed = zlib.compress(bytes(dim * (1 + dim//8)), level=1)
        raw = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", hdr) + chunk(b"IDAT", compressed) + chunk(b"IEND", b"")
        self.assertLess(len(raw), score.MAX_PNG)
        with patch.object(score.Image, "open", side_effect=AssertionError("must reject before Pillow")):
            with self.assertRaisesRegex(ValueError, "need_whole"):
                score.original_png(raw, hashlib.sha256(raw).hexdigest())
        rc, got = self.cli(["--profile", "profile.json", "--frame", "frame.png"],
                           (raw, hashlib.sha256(raw).hexdigest()))
        self.assertEqual(rc, 2)
        self.assertEqual(got["status"], "NOT_RUN")

    def test_decoder_failure_and_partial_png_are_stable_not_run(self):
        raw, _ = encoded(whole(0))
        partial = raw[:40]
        rc, got = self.cli(["--profile", "profile.json", "--frame", "frame.png"],
                           (partial, hashlib.sha256(partial).hexdigest()))
        self.assertEqual(rc, 2)
        self.assertEqual(got["status"], "NOT_RUN")
        reader = score.ScoreReader.from_pngs(refs(0, 8))
        with patch("option_pair.private", lambda x: x), \
             patch.object(score, "parse_manifest", return_value=(reader, "1"*64)), \
             patch.object(score, "limited", return_value=raw), \
             patch.object(score.Image, "open",
                          side_effect=Image.DecompressionBombError("unexpected Pillow guard")):
            rc, got = self.invoke(["--profile", "profile.json", "--frame", "frame.png",
                                   "--sha256", hashlib.sha256(raw).hexdigest()])
        self.assertEqual(rc, 2)
        self.assertEqual(got["status"], "NOT_RUN")

    def test_removed_timeline_never_reads_or_affirms_a_sequence(self):
        with patch.object(score, "limited", side_effect=AssertionError("no timeline read")):
            rc, got = self.invoke(["--profile", "profile.json", "--timeline", "reused_frames.json"])
        self.assertEqual(rc, 2)
        self.assertEqual(got["status"], "NOT_RUN")
        self.assertEqual(got["timing"], "NOT_RUN")

    def test_cli_readback_only_and_unknown_without_positive_enrollment(self):
        args = ["--profile", "profile.json", "--frame", "f0924.png"]
        sample = encoded(whole(8))
        rc, got = self.cli(args, sample)
        self.assertEqual(rc, 0)
        self.assertEqual(got["status"], "SCORE_CROP_READBACK")
        self.assertEqual(got["score_crop"], 8)
        self.assertTrue(all(got[k] == "NOT_RUN" for k in ("timing", "audio_or_receipt", "strict_matrix")))
        rc, got = self.cli(args, sample, enrollment=(0,))
        self.assertEqual(rc, 2)
        self.assertEqual(got["status"], "NOT_RUN")
        self.assertIsNone(got["score_crop"])


if __name__ == "__main__":
    unittest.main()
