"""Scripted synthetic images only; no footage, game state or original assets."""
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from PIL import Image
import option_pair as pair


class SyntheticHost:
    # Mock X11 readout. This fixture must not be used as native evidence.
    driver = "x11"

    def __init__(self, pages, pattern="normal"):
        self.pages, self.pattern = pages, pattern
        self.current, self.queue = 0, [pages[0]]

    def check(self):
        pass

    def click(self, point):
        if point != pair.ROUTE[self.current][1]:
            raise AssertionError("wrong input")
        before, after = self.pages[self.current], self.pages[1 - self.current]
        self.queue = []
        steps = [160, 320, 480]
        if self.pattern == ("skip_close" if self.current else "skip_open"):
            steps = []
        elif self.pattern == "reversed_time":
            steps = [320, 160, 480]
        elif self.pattern == "oversample":
            steps = [160, 160, 224, 320, 416, 480]
        for step in steps:
            frame = before.copy()
            left = 640 - step if self.pattern == "other_direction" else 0
            frame.paste(after.crop((left, 0, left + step, 480)), (left, 0))
            self.queue.append(frame)
        self.queue.extend([after] * 3)
        self.current += 1

    def grab(self):
        return self.queue.pop(0)


class RoundTrip(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.base = Path(folder.name)
        self.pages = [Image.new("RGB", pair.SIZE, color) for color in ("#223344", "#eeeedd")]
        paths = [self.base / page for page in ("title.png", "option.png")]
        for image, path in zip(self.pages, paths):
            image.save(path)
        self.refs = pair.References(*paths)
        self.left = self.record("original", "normal")

    def record(self, role, pattern):
        out = self.base / (role + pattern)
        with patch.object(pair.time, "sleep"):
            pair.take(SyntheticHost(self.pages, pattern), self.refs, role, out)
        return out

    def result(self, pattern):
        return pair.compare(self.left, self.record("port", pattern), self.refs)

    def test_different_sample_counts(self):
        result = self.result("oversample")
        self.assertEqual(result["status"], "PHASES_MATCH")
        self.assertEqual(result["phases"]["close"]["wipe_samples"], [3, 6])

    def test_jumping_to_endpoint_never_passes(self):
        for phase in ("open", "close"):
            self.assertEqual(self.result("skip_" + phase), dict(
                status="FAIL", side="port", first=phase + ".missing_wipe"))

    def test_reference_with_no_wipe_cannot_bless_port(self):
        self.left = self.record("original", "skip_open")
        self.assertEqual(self.result("skip_open")["status"], "BLOCKED")

    def test_reverse_motion_and_wrong_shape(self):
        self.assertEqual(self.result("reversed_time")["first"], "open.reordered_wipe")
        result = self.result("other_direction")
        self.assertEqual(result["first"], "open.shape")
        self.assertEqual(result["frame_rows"], [2, 2])

    def test_missing_reordered_wrong_target_and_role(self):
        for mode, expected in (("missing", "close.missing_input"),
                               ("reorder", "open.missing_input"),
                               ("wrong_xy", "open.missing_input"), ("wrong_role", "wrong_run"),
                               ("trailing", "partial_or_trailing_run"), ("time", "timestamp_order")):
            out = self.record("port", mode)
            file = out / "manifest.json"
            doc = json.loads(file.read_bytes())
            events = doc["events"]
            releases = [i for i, e in enumerate(events) if e["kind"] == "release"]
            if mode == "missing":
                events.pop(releases[1])
            elif mode == "reorder":
                events[releases[0]]["action"] = "close"
            elif mode == "wrong_xy":
                events[releases[0]]["xy"][1] += 1
            elif mode == "wrong_role":
                doc["role"] = "original"
            elif mode == "trailing":
                events.append(dict(events[-1], ns=events[-1]["ns"] + 1))
            else:
                events[1]["ns"] = events[0]["ns"]
            file.chmod(0o600)
            file.write_text(json.dumps(doc))
            self.assertEqual(pair.compare(self.left, out, self.refs)["first"], expected)

    def test_immutable_output_changed_pixels_and_outside_checkout(self):
        out = self.record("port", "normal")
        with self.assertRaises(FileExistsError):
            pair.take(SyntheticHost(self.pages), self.refs, "port", out)
        with self.assertRaises(ValueError):
            pair.private(pair.ROOT / "captures")
        path = out / (self.refs.ids[0] + ".png")
        path.chmod(0o600)
        self.pages[1].save(path)
        result = pair.compare(self.left, out, self.refs)
        self.assertEqual(result["status"], "BLOCKED")
        self.assertEqual(result["first"], "changed_frame")

    def test_motion_must_not_revert_while_waiting_for_exit(self):
        out = self.record("port", "hold")
        file = out / "manifest.json"
        doc = json.loads(file.read_bytes())
        rows = doc["events"]
        cursor = next(i for i, row in enumerate(rows) if row.get("action") == "close") - 1
        when = (rows[cursor - 1]["ns"] + rows[cursor]["ns"]) // 2
        rows.insert(cursor, dict(kind="hold", ns=when, sha256=self.refs.ids[1]))
        file.chmod(0o600)
        file.write_text(json.dumps(doc))
        self.assertEqual(pair.compare(self.left, out, self.refs)["status"], "PHASES_MATCH")
        rows[cursor]["sha256"] = self.refs.ids[0]
        file.write_text(json.dumps(doc))
        self.assertEqual(pair.compare(self.left, out, self.refs)["first"], "open.lost_target")

    def test_no_input_on_wrong_source(self):
        host = SyntheticHost(self.pages)
        host.queue = [self.pages[1]]
        with self.assertRaisesRegex(ValueError, "unverified_source_open"):
            pair.take(host, self.refs, "port", self.base / "wrong_source")
        self.assertEqual(host.current, 0)


if __name__ == "__main__":
    unittest.main()
