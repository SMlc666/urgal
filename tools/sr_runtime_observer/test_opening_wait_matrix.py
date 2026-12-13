"""Generated full-manifest controls; no original assets or X11 replay required."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image

import acceptance_matrix as matrix
import opening_pair as pair
from test_opening_pair import Host, TITLE, PAUSE, VALID, REFS
from test_opening_preroll import fixtures


class WaitMatrix(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.opening = self.root / "opening"
        self.opening.mkdir()
        self.refs = self.root / "refs"
        self.refs.mkdir()
        _, self.wait, self.black, _ = fixtures()
        atlas = Image.new("RGBA", (240, 352))
        atlas.paste(self.wait.crop((384, 392, 624, 464)), (0, 0))
        for name, frame in (("title", TITLE), ("pause", PAUSE), ("wait", self.wait), ("wait_atlas", atlas)):
            frame.save(self.refs / (name + ".png"))

    def record(self, role, missing=False, clone=False):
        initial = .20 if role == "original" or clone else .17
        intro = [Image.blend(TITLE, self.wait, x) for x in (initial, .34, .47, .60, .70)]
        tail = [Image.blend(self.wait, self.black, x) for x in (.26, .36, .46, .56, .66)]
        intro += [self.black] * 9 if missing else [self.wait] * 4 + tail
        frames = intro + VALID
        frames.extend([PAUSE] * (pair.SAMPLES - len(frames)))
        host = Host(frames)
        times = [0, 1, 2] + [t for i in range(pair.SAMPLES)
                             for t in (i * pair.STEP_NS + 2, i * pair.STEP_NS + 3)]
        with patch("port_preflight.subprocess.check_output", return_value="ja"), \
                patch.object(pair.time, "sleep"), patch.object(pair.time, "monotonic_ns", side_effect=times):
            pair.capture(host, role, REFS, self.opening / role, project=Path(__file__).resolve().parents[2])
        self.assertEqual(host.clicks, [pair.START])

    def replay(self):
        return matrix.summarize(matrix.Replays(self.root, None), {"opening_wait"})["cases"]["opening_wait"]

    def cli(self, *cases):
        args = [sys.executable, "-B", str(Path(matrix.__file__).resolve()), str(self.root)]
        for case in cases:
            args.extend(("--case", case))
        completed = subprocess.run(args, capture_output=True, text=True, timeout=60)
        return completed.returncode, json.loads(completed.stdout)

    def test_cli_independent_wait_without_escape(self):
        self.record("original")
        code, result = self.cli("opening_wait")
        self.assertEqual(code, 2)
        self.assertEqual(result["cases"]["opening_wait"], {"status": "NOT_RUN", "side": "port"})
        self.record("port")
        code, result = self.cli("opening_wait")
        self.assertEqual(code, 0, result)
        self.assertEqual(result["cases"]["opening_wait"]["scope"], "title_wait_visual")
        self.assertIn("opening_timing", result["unselected"])
        self.assertIn("escape_overlay", result["unselected"])

    def test_cli_no_wait_even_when_clock_passes(self):
        self.record("original")
        self.record("port", missing=True)
        code, result = self.cli("opening_wait", "opening_timing")
        self.assertEqual(code, 1, result)
        self.assertEqual(result["cases"]["opening_timing"]["status"], "PASS")
        self.assertEqual(result["cases"]["opening_wait"],
                         dict(status="FAIL", side="port", first="preroll.wait_missing"))

    def test_replayed_images_and_same_run(self):
        self.record("original")
        self.record("port", clone=True)
        self.assertEqual(self.replay()["first"], "replayed_opening")
        path = self.opening / "port/manifest.json"
        doc = json.loads(path.read_bytes())
        path.chmod(0o600)
        doc["events"][-1]["sha256"] = doc["events"][0]["sha256"]
        path.write_text(json.dumps(doc))
        self.assertEqual(self.replay()["first"], "replayed_opening")
        doc["run"] = json.loads((self.opening / "original/manifest.json").read_bytes())["run"]
        path.write_text(json.dumps(doc))
        self.assertEqual(self.replay()["first"], "same_run")

    def test_missing_and_inconsistent_controls(self):
        self.record("original")
        self.record("port")
        atlas = self.refs / "wait_atlas.png"
        backup = atlas.rename(self.refs / "saved.png")
        self.assertEqual(self.replay()["status"], "NOT_RUN")
        self.wait.save(atlas)
        self.assertEqual(self.replay()["first"], "invalid_wait_atlas")
        backup.replace(atlas)
        changed = self.wait.copy()
        changed.putpixel((100, 75), (1, 2, 3))  # Outside the Wait detector's header.
        changed.save(self.refs / "wait.png")
        self.assertEqual(self.replay()["first"], "unbound_wait")
        self.wait.save(self.refs / "wait.png")
        changed = TITLE.copy()
        changed.putpixel((100, 75), (1, 2, 3))
        changed.save(self.refs / "title.png")
        self.assertEqual(self.replay()["status"], "ENVIRONMENT_BLOCKED")


if __name__ == "__main__":
    unittest.main()
