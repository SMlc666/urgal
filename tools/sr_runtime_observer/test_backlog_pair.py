"""Synthetic external history fixtures, not X11 or natural-story evidence."""
import contextlib
import io
from itertools import count
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image

import backlog_pair as pair
from test_cold_load_pair import Host


def page(widths, top=False):
    im = Image.new("RGB", (640, 480), "#202534")
    im.paste("#476798", (584, 68, 604, 408))
    y = 68 if top else 390
    im.paste("#bce8ff", (585, y, 603, y + 18))
    for row, w in enumerate(widths):
        y = 64 + 46 * row
        im.paste("white", (64, y, 64 + 32 * w, y + 12))
    return im


def wait(width):
    im = Image.new("RGB", (640, 480), "#507298")
    im.paste("white", (64, 336, 64 + 32 * width, 348))
    im.paste("white", (615, 456, 631, 466))
    return im


LATEST = [10, 5, 12, 7, 3, 12, 6, 13]


class Backlog(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.images = dict(before=wait(6), after=wait(14), latest=page(LATEST),
                           oldest=page([3, 8, 7, 12, 9, 5, 12, 8], True),
                           updated=page(LATEST[1:] + [6]))
        self.refs = pair.References(self.images)

    def record(self, role):
        host = Host()
        host.images = iter([self.images[s] for _, _, _, s in pair.ROUTE for _ in range(2)])
        with patch.object(pair.gesture_pair.time, "sleep"), patch.object(
                pair.gesture_pair.time, "monotonic_ns", side_effect=count(0, 400_000_000)), patch(
                "port_preflight.subprocess.check_output", return_value="en|ja"):
            pair.gesture_pair.capture(pair.PROTOCOL, host, role, self.refs,
                                      self.root / role, Path(__file__).resolve().parents[2])
        return host

    def result(self):
        return pair.compare(self.root, self.refs)

    def edit(self, action, image, n=1, role="port"):
        directory = self.root / role
        manifest = directory / "manifest.json"
        doc = json.loads(manifest.read_bytes())
        rows = doc["events"]
        i = next(i for i, row in enumerate(rows) if row.get("action") == action)
        if image is None:
            rows[i], rows[i + 3] = rows[i + 3], rows[i]
        else:
            key = pair.digest(image.tobytes())
            file = directory / (key + ".png")
            if not file.exists():
                image.save(file)
            rows[i + n]["sha256"] = key
        manifest.chmod(0o600)
        manifest.write_text(json.dumps(doc))

    def test_no_natural_checkpoint_no_input(self):
        with patch("sys.argv", ["probe", "--root", str(self.root), "capture", "original",
                                "--window", "4", "--depth", "16", "--display", ":50"]), \
                patch.object(pair, "Window") as window, contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(pair.main(), 2)
            self.assertEqual(json.loads(out.getvalue())["status"], "NOT_RUN")
            window.assert_not_called()
        for bad in (dict(updated=self.images["latest"]), dict(after=self.images["before"]),
                    dict(oldest=page(LATEST)), dict(latest=page([0] * 8))):
            with self.assertRaises(ValueError):
                pair.References(self.images | bad)

    def test_prepared_scope_is_not_origin_evidence(self):
        directory = self.root / "reference"
        directory.mkdir()
        root = self.root / "records"
        root.mkdir()
        self.root = root
        self.record("original")
        self.record("port")
        self.assertEqual(pair.compare_prepared(root, directory)["status"], "NOT_RUN")
        for stage, im in self.images.items():
            im.save(directory / (stage + ".png"))
        result = pair.compare_prepared(root, directory)
        self.assertEqual(result, dict(status="PASS", history_generation="NOT_RUN",
                                      scope="prepared_backlog_interaction"))
        self.assertEqual(pair.compare_prepared(root, root)["status"], "ENVIRONMENT_BLOCKED")
        self.images["latest"].save(directory / "updated.png")
        self.assertEqual(pair.compare_prepared(root, directory)["status"], "ENVIRONMENT_BLOCKED")

    def test_order_and_holds(self):
        self.record("original")
        self.assertEqual(self.result()["status"], "NOT_RUN")
        host = self.record("port")
        self.assertEqual(host.calls, [
            ("key", "Up"), ("mousemove", "594", "403"), ("mousedown", "1"),
            ("mousemove", "488", "24"), ("mouseup", "1"),
            ("mousemove", "28", "242"), ("mousedown", "1"), ("mouseup", "1"),
            ("click", 28, 242), ("key", "Up")])
        self.assertEqual(self.result(), pair.scoped(dict(status="PASS")))
        self.edit("close", None)
        self.assertEqual(self.result()["first"], "wrong_input")

    def test_drop_through_and_lost_or_duplicate_confirmation(self):
        self.record("original")
        self.record("port")
        for action, wrong in (("open", "before"), ("drag", "latest"), ("drop", "after"),
                              ("close", "oldest"), ("close", "after"), ("late_release", "after"),
                              ("idle", "after"), ("confirm", "before"), ("reopen", "latest")):
            self.edit(action, self.images[wrong])
            result = self.result()
            self.assertEqual(result["status"], "FAIL")
            self.assertTrue(result["first"].startswith(action + "."), result)
            self.edit(action, self.images[next(s for a, _, _, s in pair.ROUTE if a == action)])
        self.assertEqual(self.result(), pair.scoped(dict(status="PASS")))

    def test_drift_without_input_and_native_control(self):
        self.record("original")
        self.record("port")
        altered = self.images["before"].copy()
        altered.paste("#507298", (70, 336, 80, 348))
        self.assertEqual(pair.marks(altered, "before"), self.refs.shapes["before"])
        self.edit("idle", altered, n=2)
        self.assertEqual(self.result()["first"], "idle.text_drift")
        self.edit("drag", self.images["latest"], role="original")
        self.assertEqual(self.result()["status"], "ENVIRONMENT_BLOCKED")

    def test_duplicate_visible_row_and_unmoved_thumb(self):
        self.record("original")
        self.record("port")
        # Duplicate the penultimate row instead of adding the newly read one.
        self.edit("reopen", page(LATEST[1:] + [LATEST[-1]]))
        self.assertEqual(self.result()["first"], "reopen.wrong_text_shape")
        altered = self.images["oldest"].copy()
        altered.paste(self.images["latest"].crop((584, 68, 604, 408)), (584, 68))
        self.edit("drag", altered)
        self.assertEqual(self.result()["first"], "drag.wrong_scroll_end")
        no_thumb = self.images["latest"].copy()
        no_thumb.paste("#476798", (584, 390, 604, 408))
        self.edit("open", no_thumb)
        self.assertEqual(self.result()["first"], "open.wrong_bottom_thumb")


if __name__ == "__main__":
    unittest.main()
