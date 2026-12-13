import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image, ImageDraw

import opening_pair as pair
from opening_escape import measure_escape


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
            pair.capture(host, "original", REFS, Path(tmp) / "original")
        self.assertEqual(host.clicks, [])

    def test_preflight(self):
        from port_preflight import check, CP932
        project = Path(__file__).resolve().parents[2]
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "project.godot").touch()
            host = Host(VALID)
            with self.assertRaisesRegex(ValueError, "cp932_missing"):
                pair.capture(host, "port", REFS, root / "port", project=root)
            self.assertEqual(host.clicks, [])
            self.assertFalse((root / "port").exists())
        with patch("port_preflight.subprocess.check_output", return_value="en|zh-cn"):
            with self.assertRaisesRegex(ValueError, "japanese_font_missing"):
                check(project)
        with patch("port_preflight.subprocess.check_output", return_value="en|ja|zh-cn"):
            self.assertEqual(check(project)["cp932"], CP932)

    @patch.object(pair, "SAMPLES", len(VALID))
    def test_replay(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.assertEqual(pair.compare(root, REFS)["status"], "NOT_RUN")
            for role in pair.ROLES:
                host = Host(VALID)
                with patch("port_preflight.subprocess.check_output", return_value="ja"), patch.object(pair.time, "sleep"), patch.object(pair.time, "monotonic_ns",
                        side_effect=iter([0, 1, 2] + [t for i in range(len(VALID))
                                                    for t in (i * pair.STEP_NS + 2, i * pair.STEP_NS + 3)])):
                    pair.capture(host, role, REFS, root / role, project=Path(__file__).resolve().parents[2])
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

    def test_escape_progress_and_shade(self):
        base = PAUSE.convert("L")
        for ratio in (1.0, .65):
            dim = base.point(lambda x: int(x * ratio))
            partial = dim.copy()
            ImageDraw.Draw(partial).rectangle((0, 100, 69, 123), fill=190)
            end = dim.copy()
            for i in range(9):
                x, y = 190 + 10 * i, 100 + 32 * i
                ImageDraw.Draw(end).rectangle((x, y, x + 179, y + 23), fill=190)
            frames = [(25_000_000, dim), (55_000_000, dim),
                      (65_000_000, partial), (430_000_000, partial),
                      (450_000_000, end), (520_000_000, end)]
            metrics = measure_escape(base, frames)
            self.assertEqual(metrics["first_row_ms"], 65)
            self.assertEqual(metrics["first_and_last_in_place_ms"], 450)
            self.assertEqual(metrics["first_row_sample_bounds_ms"], [55, 65])
            self.assertEqual(metrics["final_rows_sample_bounds_ms"], [430, 450])
            self.assertEqual(metrics["observed_slide_changes"], 2)
            self.assertEqual(metrics["observed_longest_change_gap_ms"], 385)
            if ratio == 1:
                self.assertEqual(metrics["background_mae"], 0)
            self.assertEqual(metrics["shade_ms"], None if ratio == 1 else 25)
            with self.assertRaisesRegex(ValueError, "missing_slide"):
                measure_escape(base, [frames[0], frames[-1]])

    def test_escape_capture_replay(self):
        from opening_escape import capture_escape, inspect_escape
        from itertools import count

        class EscapeHost(Host):
            def command(self, *args):
                self.clicks.append(args)

        partial = PAUSE.copy()
        ImageDraw.Draw(partial).rectangle((0, 100, 69, 123), fill="white")
        final = PAUSE.copy()
        for i in range(9):
            x, y = 190 + 10 * i, 100 + 32 * i
            ImageDraw.Draw(final).rectangle((x, y, x + 179, y + 23), fill="white")
        host = EscapeHost([])
        host.images = iter([PAUSE, partial] + [final] * 100)
        with tempfile.TemporaryDirectory() as tmp, patch.object(pair.time, "sleep"), \
                patch.object(pair.time, "monotonic_ns", side_effect=count(0, 10_000_000)):
            out = Path(tmp)
            capture_escape(host, out, REFS, "fixture")
            self.assertEqual(host.clicks, [("keydown", "Escape"), ("keyup", "Escape")])
            self.assertIsNone(inspect_escape(out, REFS, "fixture")["shade_ms"])
            with self.assertRaisesRegex(ValueError, "escape_input"):
                inspect_escape(out, REFS, "wrong_run")

    def test_bands_and_timing(self):
        base = measure(VALID)
        self.assertEqual(base["ms"], {"rain": 0, "letter": 800, "pause": 1700})
        self.assertEqual(base["bounds_ms"], {"rain": [0, 0], "letter": [700, 800], "pause": [1600, 1700]})
        altered = measure(VALID)
        altered["ms"]["pause"] += 600
        altered["pages"]["rain"][:80] = [(0, 0, 0)] * 80
        with tempfile.TemporaryDirectory() as tmp, patch.object(pair, "inspect",
                side_effect=[("native", base), ("port", altered)]):
            root = Path(tmp)
            for role in pair.ROLES:
                (root / role).mkdir()
            self.assertEqual(pair.compare(root, REFS)["differences"], ["rain.top", "pause.timing"])

    def test_sampling_uncertainty_does_not_change_the_opening_gate(self):
        native = measure(VALID)
        shifted = pair.measure(((i * pair.STEP_NS + 500_000_000, im)
                                for i, im in enumerate(VALID)), REFS)
        with tempfile.TemporaryDirectory() as tmp, patch.object(
                pair, "inspect", side_effect=[("native", native), ("port", shifted)]):
            root = Path(tmp)
            for role in pair.ROLES:
                (root / role).mkdir()
            result = pair.compare(root, REFS)
        self.assertEqual(result["status"], "PASS")
        self.assertEqual(result["delta_bounds_ms"]["pause"], [400, 600])
        self.assertEqual(result["observed_ms"][1]["pause"] - result["observed_ms"][0]["pause"], 500)


if __name__ == "__main__":
    unittest.main()
