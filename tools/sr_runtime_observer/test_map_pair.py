"""Generated controls only: no original window, save or story history."""
import contextlib
import io
from itertools import count
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image

import map_pair as pair
from test_cold_load_pair import Host


def layout():
    return dict(pins=[[64 + i * 48, 80] for i in range(10)],
                previews=[[0, 400, 200, 120, 84], [2, 400, 200, 120, 84]],
                target=2, neutral=[320, 415], menu=[220, 140, 80, 168], branch=[360, 100, 160, 140])


def images():
    page = Image.new("RGB", (640, 480), "#3a607a")
    page.paste("#245424", (0, 316, 640, 480))
    for x in (64, 160):
        page.paste("gold", (x - 9, 71, x + 9, 89))
    result = {"map": page}
    for i, color in ((0, "#cd3232"), (2, "#23cd46")):
        frame = page.copy()
        frame.paste(color, (400, 200, 520, 284))
        frame.paste("white", (420, 210, 460, 260))
        result[f"hover{i}"] = frame
    menu = result["hover2"].copy()
    menu.paste("#101526", (220, 140, 300, 308))
    for y in range(145, 302, 20):
        menu.paste("white", (230, y, 285, y + 7))
    result["menu"] = menu
    branch = Image.new("RGB", (640, 480), "#d49250")
    branch.paste("#301654", (385, 120, 510, 217))
    result["branch"] = branch
    return result


class MapTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name) / "runs"
        self.root.mkdir()
        self.folder = self.root.parent / "landmarks"
        self.folder.mkdir()
        self.images = images()
        self.metadata = self.folder / "layout.json"
        self.metadata.write_text(json.dumps(layout()))
        for s, image in self.images.items():
            image.save(self.folder / (s + ".png"))
        self.refs = pair.prepared(self.root, self.folder)

    def record(self, role, host=None, bad=None):
        host = host or Host()
        frames = []
        for action, _, _, state in self.refs.protocol.steps:
            s = "hover2" if state in ("held", "restored") else state
            frames.extend([self.images[(bad or {}).get(action, s)]] * 2)
        host.images = iter(frames)
        with patch.object(pair.gesture_pair.time, "sleep"), patch.object(
                pair.gesture_pair.time, "monotonic_ns", side_effect=count(0, 400_000_000)), patch(
                "port_preflight.subprocess.check_output", return_value="en|ja"):
            pair.gesture_pair.capture(self.refs.protocol, host, role, self.refs, self.root / role,
                                      Path(__file__).resolve().parents[2])
        return host

    def edit(self, action, image=None):
        dest = self.root / "port"
        path = dest / "manifest.json"
        doc = json.loads(path.read_bytes())
        events = doc["events"]
        i = next(i for i, row in enumerate(events) if row.get("action") == action)
        if image is None:
            events[i]["xy"][0] += 1
        else:
            key = pair.digest(image.tobytes())
            out = dest / (key + ".png")
            if not out.exists():
                image.save(out)
            events[i + 1]["sha256"] = key
        path.chmod(0o600)
        path.write_text(json.dumps(doc))

    def result(self):
        return pair.compare_prepared(self.root, self.folder)

    def test_verified_gestures(self):
        self.record("original")
        self.assertEqual(self.result()["status"], "NOT_RUN")
        host = self.record("port")
        self.assertEqual(host.calls, [
            ("mousemove", "64", "80"), ("mousemove", "320", "415"),
            ("mousemove", "160", "80"), ("mousemove", "320", "415"),
            ("mousemove", "160", "80"), ("mousemove", "160", "80"), ("mousedown", "1"),
            ("key", "Escape"), ("key", "Escape"), ("mouseup", "1"),
            ("mousemove", "320", "415"), ("mousemove", "160", "80"), ("click", 160, 80)])
        self.assertEqual(self.result(), dict(status="PASS", scope="prepared_map_interaction",
                                             story_origin="NOT_RUN"))
        self.edit("arm")
        self.assertEqual(self.result()["first"], "wrong_input")

    def test_no_native_positive_no_port_gestures(self):
        self.assertEqual(self.result()["first"], "missing_native_route")
        with patch("sys.argv", ["probe", "--root", str(self.root), "--native-refs", str(self.folder),
                                "capture", "port", "--window", "4", "--depth", "24", "--display", ":50"]), \
                patch.object(pair, "Window") as window, contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(pair.main(), 2)
            self.assertEqual(json.loads(out.getvalue())["status"], "NOT_RUN")
            window.assert_not_called()
        (self.folder / "branch.png").unlink()
        self.assertEqual(self.result()["first"], "map_references_required")

    def test_native_press_enters_branch_no_escape_or_port_failure(self):
        host = Host()
        with self.assertRaisesRegex(ValueError, "branch_visible_on_press"):
            self.record("original", host, {"arm": "branch"})
        self.assertNotIn(("key", "Escape"), host.calls)
        self.assertEqual(host.calls[-1], ("mouseup", "1"))
        self.assertEqual(self.result()["status"], "NOT_RUN")
        self.assertEqual(self.result()["first"], "arm.branch_visible_on_press")

    def test_matrix_integration_and_branch_landmark(self):
        import acceptance_matrix as matrix
        root = self.root.parent
        case = "map_prepared"
        (root / "refs").mkdir()
        self.folder = self.folder.rename(root / "refs" / "map")
        self.root = self.root.rename(root / case)
        replay = matrix.Replays(root, None)
        self.assertEqual(replay.compare(case)["status"], "NOT_RUN")
        self.record("original")
        self.record("port")
        self.assertEqual(matrix.summarize(replay, {case})["status"], "PASS")
        wrong = self.images["branch"].copy()
        wrong.paste("#d49250", (385, 120, 510, 217))
        self.edit("branch", wrong)
        self.assertEqual(replay.compare(case)["first"], "branch.wrong_branch")
        self.assertEqual(replay.compare(case)["story_origin"], "NOT_RUN")

    def test_bad_geometry_or_changed_reference_is_not_evidence(self):
        for update in ({"neutral": [-1, 4]}, {"pins": [[45, 55]] * 10}, {"target": True},
                       {"previews": [[2, 600, 400, 60, 60]]}, {"target": 6}, {"neutral": [64, 80]},
                       {"menu": [80, 80, 0, 100]}, {"command": "ignored"},
                       {"branch": ["42", 50, 80, 80]}, {"previews": [[2, 152, 70, 40, 60]]}):
            with self.assertRaises(ValueError):
                pair.Layout(layout() | update)
        blank = self.images["map"].copy()
        blank.paste("black", (0, 0, 640, 480))
        with self.assertRaisesRegex(ValueError, "flat_map"):
            pair.References(pair.Layout(layout()), self.images | {"map": blank})
        self.record("original")
        self.record("port")
        self.metadata.write_text(json.dumps(layout() | dict(neutral=[318, 415])))
        self.assertEqual(self.result()["first"], "wrong_run")
        self.images["map"].save(self.folder / "branch.png")
        self.assertEqual(self.result()["status"], "ENVIRONMENT_BLOCKED")

    def test_dropped_preview_pin_drift_menu_leak_or_wrong_branch(self):
        self.record("original")
        self.record("port")
        moved = self.images["map"].copy()
        moved.paste("#3a607a", (55, 71, 73, 89))
        for action, bad, good in (("hover0", self.images["hover2"], "hover0"),
                                  ("leave0", moved, "map"), ("arm", self.images["branch"], "hover2"),
                                  ("menu", self.images["hover2"], "menu"),
                                  ("cancel", self.images["menu"], "hover2"),
                                  ("late_release", self.images["branch"], "hover2"),
                                  ("idle", self.images["branch"], "hover2"),
                                  ("branch", self.images["map"], "branch")):
            self.edit(action, bad)
            result = self.result()
            self.assertEqual(result["status"], "FAIL", action)
            self.assertTrue(result["first"].startswith(action + "."), result)
            self.edit(action, self.images[good])
        self.assertEqual(self.result()["status"], "PASS")


if __name__ == "__main__":
    unittest.main()
