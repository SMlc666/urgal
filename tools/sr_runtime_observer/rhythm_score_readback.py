"""Compare one pinned SR01 screenshot crop with caller-enrolled score templates."""
import argparse
import hashlib
import io
import json
import re
import stat
import struct
from pathlib import Path

import numpy as np
from PIL import Image

SCORE_RECT = (19, 360, 135, 380)
# SR.exe TMusicUnit DFM Score00 and Score01, relative to SCORE_RECT.
UNITS, TENS = slice(104, 116), slice(91, 103)
SHAPE = (20, 116, 3)
ALLOWED = {0, 8, 35}
DEVIATION = 1  # RGB565 code/channel, not a global mean-error budget.
MIN_SHAPE_PIXELS = 8
MAX_PNG = 2_000_000
SHA = re.compile("[a-f0-9]{64}")


def validate(condition, reason):
    if not condition:
        raise ValueError(reason)


def original_png(raw, expected):
    validate(isinstance(expected, str) and SHA.fullmatch(expected) is not None
             and len(raw) <= MAX_PNG and hashlib.sha256(raw).hexdigest() == expected,
             "bad_png_digest_or_size")
    # PNG signatures and IHDR dimensions are available without decoding an image.
    # Reject oversized real headers before handing anything to Pillow.
    validate(len(raw) >= 33 and raw[:16] == b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR"
             and struct.unpack(">II", raw[16:24]) == (640, 480),
             "need_whole_opaque_640x480_png")
    try:
        with Image.open(io.BytesIO(raw)) as im:
            validate(im.format == "PNG" and im.size == (640, 480) and im.mode in ("RGB", "RGBA")
                     and not getattr(im, "is_animated", False), "need_whole_opaque_640x480_png")
            im.load()
            if im.mode == "RGBA":
                validate(im.getextrema()[3] == (255, 255), "nonopaque_frame")
            return im.convert("RGB")
    except (OSError, SyntaxError, Image.DecompressionBombError) as error:
        raise ValueError("invalid_png_decode") from error


def code_crop(im):
    validate(im.size == (640, 480), "need_whole_640x480_frame")
    a = np.asarray(im.crop(SCORE_RECT).convert("RGB"), dtype=np.int16)
    return a >> np.array([3, 2, 3], dtype=np.int16)


def distance(a, b):
    return np.abs(a - b).max(axis=2)


class ScoreReader:
    @classmethod
    def from_pngs(cls, frames):
        """frames maps caller-specified labels to (whole PNG bytes, SHA256)."""
        return cls({n: code_crop(original_png(raw, sha)) for n, (raw, sha) in frames.items()})

    def __init__(self, codes):
        validate(0 in codes and set(codes) <= ALLOWED
                 and all(type(n) is int for n in codes), "bad_enrollment_labels")
        self._codes = {}
        for n, a in codes.items():
            validate(a.shape == SHAPE and a.dtype == np.int16, "invalid_code_crop")
            a = a.copy()
            a.setflags(write=False)
            self._codes[n] = a
        zero = self._codes[0]
        for n, a in self._codes.items():
            if n == 0:
                continue
            d = distance(a, zero)
            guard = np.ones(SHAPE[:2], dtype=bool)
            for cell in (UNITS,) if n == 8 else (UNITS, TENS):
                guard[:, cell] = False
                validate(np.count_nonzero(d[:, cell] > 2 * DEVIATION) >= MIN_SHAPE_PIXELS,
                         "missing_expected_digit_shape")
            validate(not (d[guard] > DEVIATION).any(), "changed_score_guard")
        if 8 in self._codes and 35 in self._codes:
            validate(np.count_nonzero(distance(self._codes[8], self._codes[35])
                                      > 2 * DEVIATION) >= MIN_SHAPE_PIXELS,
                     "ambiguous_positive_shapes")

    @property
    def labels(self):
        return tuple(sorted(self._codes))

    def read_png(self, raw, sha):
        sample = code_crop(original_png(raw, sha))
        possible = [n for n, t in self._codes.items() if (distance(sample, t) <= DEVIATION).all()]
        return possible[0] if len(possible) == 1 else None


def limited(path, maximum):
    validate(not path.is_symlink() and path.is_file() and stat.S_ISREG(path.stat().st_mode)
             and path.stat().st_size <= maximum, "bad_private_input")
    with path.open("rb") as f:
        data = f.read(maximum + 1)
    validate(len(data) <= maximum, "large_private_input")
    return data


def member(directory, name):
    validate(isinstance(name, str) and re.fullmatch(r"[A-Za-z0-9_-]+\.png", name) is not None,
             "invalid_private_frame_name")
    return directory / name


def parse_manifest(path):
    raw = limited(path, 16384)
    record = json.loads(raw)
    validate(isinstance(record, dict) and set(record) == {"kind", "refs"}
             and record["kind"] == "sr01-score-crop-templates-v1"
             and isinstance(record["refs"], dict) and set(record["refs"]) <= {"0","8","35"},
             "invalid_enrollment_manifest")
    frames = {int(n): (limited(member(path.parent, q["file"]), MAX_PNG), q["sha256"])
              for n, q in record["refs"].items()}
    return ScoreReader.from_pngs(frames), hashlib.sha256(raw).hexdigest()


class ReadbackParser(argparse.ArgumentParser):
    def error(self, _message):
        raise ValueError("invalid_readback_arguments")


def main(argv=None):
    # Reuse #51's private path guard; do not accept times, sequences or anchors.
    from option_pair import private
    evidence = {"status": "NOT_RUN", "score_crop": None, "timing": "NOT_RUN",
                "strict_matrix": "NOT_RUN", "audio_or_receipt": "NOT_RUN"}
    parser = ReadbackParser(description=__doc__)
    parser.add_argument("--profile", type=Path, required=True)
    parser.add_argument("--frame", type=Path, required=True)
    parser.add_argument("--sha256", required=True)
    try:
        a = parser.parse_args(argv)
        reader, profile_sha = parse_manifest(private(a.profile))
        n = reader.read_png(limited(private(a.frame), MAX_PNG), a.sha256)
        evidence.update({"enrollment": reader.labels, "profile_sha256": profile_sha})
        if n is None:
            evidence["reason"] = "unrecognized_score_crop"
        else:
            evidence.update({"status": "SCORE_CROP_READBACK", "score_crop": n})
    except (OSError, ValueError, KeyError, TypeError, AttributeError, Image.DecompressionBombError):
        evidence["reason"] = "invalid_or_missing_private_evidence"
    print(json.dumps(evidence, allow_nan=False, sort_keys=True))
    return 0 if evidence["status"] == "SCORE_CROP_READBACK" else 2


if __name__ == "__main__":
    raise SystemExit(main())
