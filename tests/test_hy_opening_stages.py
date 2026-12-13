"""Synthetic controls for the optional private A01 image witness."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from PIL import Image, ImageOps

TOOL = Path(__file__).resolve().parents[1] / "tools" / "check_hy_opening_stages.py"


class OpeningWitness(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name)
        gradient = Image.linear_gradient("L").resize((640, 480))
        for entry in ("launcher", "standalone"):
            folder = self.base / entry
            folder.mkdir()
            rows = [{}] * 4
            for tick in range(242):
                label = f"a01.start-return.t{tick:04d}"
                rows.append({"id": label, "pixels": label + ".rgba.png", "state": label + ".json"})
                state = {"app_state": "AVG", "scene": "a01", "waiting_click": tick == 241,
                         "pc": 64 if tick < 150 else 86 if tick < 240 else 132 if tick == 240 else 134,
                         "wait_ms": max(0, (5000 if tick < 150 else 8000) - tick * 1000 // 30)}
                (folder / rows[-1]["state"]).write_text(json.dumps(state))
                path = folder / rows[-1]["pixels"]
                if tick in (149, 239, 241):
                    art = gradient if tick == 149 else ImageOps.invert(gradient)
                    art.convert("RGBA").save(path)
                else:
                    # Only the three witness frames are decoded by this gate.
                    path.write_bytes(b"sample")
            (folder / "manifest.json").write_text(json.dumps({"checkpoints": rows}))

    def invoke(self, expected):
        result = subprocess.run([sys.executable, str(TOOL), str(self.base)], text=True, capture_output=True)
        self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
        return json.loads(result.stdout)["launcher"]["failures"]

    def test_flat_frame_and_unchanged_background(self):
        self.assertEqual(self.invoke(0), [])
        first = self.base / "launcher/a01.start-return.t0149.rgba.png"
        letter = self.base / "launcher/a01.start-return.t0239.rgba.png"
        letter.write_bytes(first.read_bytes())
        self.assertEqual(self.invoke(1), ["stage_change"])
        image = Image.new("RGBA", (640, 480), "black")
        image.paste("white", (50, 230, 600, 250))  # dialogue alone is not a stage
        image.save(letter)
        self.assertIn("letter", self.invoke(1))

    def test_missing_frame_or_wrong_pc_is_not_accepted(self):
        path = self.base / "launcher/a01.start-return.t0150.json"
        state = json.loads(path.read_text())
        path.write_text(json.dumps(dict(state, pc=132)))
        self.assertIn("150", self.invoke(1)[0])
        path.write_text(json.dumps(state))
        (self.base / "launcher/a01.start-return.t0001.rgba.png").unlink()
        self.assertIn("t0001", self.invoke(1)[0])


if __name__ == "__main__":
    unittest.main()
