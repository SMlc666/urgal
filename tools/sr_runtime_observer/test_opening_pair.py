import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image, ImageDraw

import opening_pair as pair


def scene(tone, paper):
    im = Image.new("RGB", (640, 480), tone)
    ImageDraw.Draw(im).rectangle((180, 100, 405, 355), fill=paper)
    return im


def calendar(im):
    draw = ImageDraw.Draw(im)
    for x in (20, 580):
        draw.rectangle((x, 8, x + 20, 20), fill="white")
    return im


def rain(offset):
    im = calendar(scene("#666666", "#aaaaaa"))
    draw = ImageDraw.Draw(im)
    for x in range(50 + offset, 600, 70):
        draw.line((x, 95, x, 362), fill="#dddddd")
    return im


TITLE = scene("#002277", "#eeeeee")
LETTER = scene("#cc8810", "#eeeeee")
REVEAL = scene("#664408", "#777777")
PAUSE = REVEAL.copy()
pen = ImageDraw.Draw(PAUSE)
pen.line((100, 249, 515, 249), fill="white", width=2)
pen.rectangle((521, 241, 537, 256), fill="white")
REFS = pair.References(TITLE, PAUSE)
RAIN = [rain(i % 2 * 10) for i in range(8)]
VALID = RAIN + [LETTER] * 8 + [REVEAL] + [PAUSE] * 8


def measure(images):
    return pair.measure(((i * pair.STEP_NS, im) for i, im in enumerate(images)), REFS)


class Host:
    driver = "x11"

    def __init__(self, images):
        self.images = iter([TITLE] + images)
        self.clicks = []

    def check(self):
        pass

    def click(self, point):
        self.clicks.append(point)

    def grab(self):
        return next(self.images)


class Opening(unittest.TestCase):
    def test_skips(self):
        for cut, expected in ((8, "rain.missing"), (17, "rain.missing")):
            with self.assertRaisesRegex(ValueError, expected):
                measure(VALID[cut:])
        with self.assertRaisesRegex(ValueError, "letter.missing"):
            measure(RAIN + [PAUSE] * 8)
        with self.assertRaisesRegex(ValueError, "pause.missing"):
            measure(VALID[:-8])

    def test_static_noise_and_order(self):
        with self.assertRaisesRegex(ValueError, "rain.static"):
            measure([RAIN[0]] * 8 + VALID[8:])
        with self.assertRaisesRegex(ValueError, "wrong_order"):
            measure([LETTER] + VALID)
        changed = RAIN[0].copy()
        ImageDraw.Draw(changed).rectangle((70, 40, 130, 130), fill="white")
        self.assertFalse(pair.rain_moves(changed.convert("L"), RAIN[0].convert("L")))

    def test_calendar_black_and_book(self):
        with self.assertRaisesRegex(ValueError, "letter.calendar"):
            measure(VALID[:-1] + [calendar(PAUSE.copy())])
        with self.assertRaisesRegex(ValueError, "letter.missing"):
            measure(RAIN + [Image.new("RGB", (640, 480))] * 8 + [PAUSE] * 8)
        with self.assertRaisesRegex(ValueError, "pause.missing"):
            wrong = PAUSE.copy()
            wrong.paste(REVEAL.crop((520, 238, 540, 262)), (520, 238))
            ImageDraw.Draw(wrong).rectangle((559, 410, 577, 426), fill="white")
            measure(VALID[:-8] + [wrong] * 8)

    def test_no_unverified_click(self):
        host = Host([])
        host.images = iter([RAIN[0]])
        with tempfile.TemporaryDirectory() as tmp, self.assertRaisesRegex(ValueError, "not_title"):
            pair.capture(host, "port", REFS, Path(tmp) / "port")
        self.assertEqual(host.clicks, [])

    @patch.object(pair, "SAMPLES", len(VALID))
    def test_replay(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.assertEqual(pair.compare(root, REFS)["status"], "NOT_RUN")
            for role in pair.ROLES:
                host = Host(VALID)
                with patch.object(pair.time, "sleep"), patch.object(pair.time, "monotonic_ns",
                        side_effect=iter([0, 1, 2] + [t for i in range(len(VALID))
                                                    for t in (i * pair.STEP_NS + 2, i * pair.STEP_NS + 3)])):
                    pair.capture(host, role, REFS, root / role)
                self.assertEqual(host.clicks, [pair.START])
            self.assertEqual(pair.compare(root, REFS)["status"], "PASS")
            path = root / "port" / "manifest.json"
            doc = json.loads(path.read_bytes())
            for i in range(2, 10):
                doc["events"][i]["sha256"] = doc["events"][2]["sha256"]
            path.chmod(0o600)
            path.write_text(json.dumps(doc))
            self.assertEqual(pair.compare(root, REFS)["first"], "rain.static")
            doc["events"][3]["ns"] = doc["events"][2]["ns"]
            path.write_text(json.dumps(doc))
            self.assertEqual(pair.compare(root, REFS)["status"], "ENVIRONMENT_BLOCKED")

    def test_bands_and_timing(self):
        base = measure(VALID)
        self.assertEqual(base["ms"], {"rain": 0, "letter": 800, "pause": 1700})
        altered = measure(VALID)
        altered["ms"]["pause"] += 600
        altered["pages"]["rain"][:80] = [(0, 0, 0)] * 80
        with tempfile.TemporaryDirectory() as tmp, patch.object(pair, "inspect",
                side_effect=[("native", base), ("port", altered)]):
            root = Path(tmp)
            for role in pair.ROLES:
                (root / role).mkdir()
            self.assertEqual(pair.compare(root, REFS)["differences"], ["rain.top", "pause.timing"])


if __name__ == "__main__":
    unittest.main()
