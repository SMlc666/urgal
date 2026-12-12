import json
import struct
import subprocess
import sys
import tempfile
import unittest
import wave
from pathlib import Path

from PIL import Image

TOOL = Path(__file__).resolve().parents[1] / "tools" / "compare_checkpoints.py"


def write_wav(path, samples, channels=2, rate=44100, width=2):
    with wave.open(str(path), "wb") as out:
        out.setparams((channels, width, rate, 0, "NONE", ""))
        out.writeframes(struct.pack(f"<{len(samples)}h", *samples))


class Checkpoints(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.ref, self.port = (Path(temp.name) / p for p in ("ref", "port"))
        self.rows = [{"id": "title", "pixels": "frame.png", "state": "vm.json"},
                     {"id": "music", "pcm": "clip.wav"}]
        for folder in (self.ref, self.port):
            folder.mkdir()
            self.write_manifest(folder, self.rows)
            Image.new("RGBA", (4, 3), (3, 4, 5, 0)).save(folder / "frame.png")
            write_wav(folder / "clip.wav", [0, 0, -32768, 32767])
            (folder / "vm.json").write_text('{"pc":22,"stack":[0,3],"wait":true}')

    def write_manifest(self, folder, rows):
        (folder / "manifest.json").write_text(json.dumps({"version": 1, "checkpoints": rows}))

    def compare(self, rc):
        result = subprocess.run([sys.executable, str(TOOL), str(self.ref / "manifest.json"),
                                 str(self.port / "manifest.json")], capture_output=True, text=True)
        self.assertEqual(result.returncode, rc, result.stderr + result.stdout)
        if rc == 2:
            self.assertEqual(result.stdout, "")
            self.assertNotIn("Traceback", result.stderr)
            return
        doc = json.loads(result.stdout)
        self.assertEqual(doc["match"], rc == 0)
        return doc["checkpoints"]

    def test_key_order_ignored_but_not_array_order_or_value_types(self):
        vm = self.port / "vm.json"
        vm.write_text('{"wait":true, "stack":[0,3], "pc":22}')
        rows = self.compare(0)
        self.assertEqual(rows[0]["pixels"]["changed_pixels"], 0)
        self.assertEqual(rows[1]["pcm"]["rmse"], 0)
        vm.write_text('{"wait":1, "stack":[3,0], "pc":22, "extra":"private text"}')
        state = self.compare(1)[0]["state"]
        self.assertEqual(state["first_paths"], ["/extra", "/stack/0", "/stack/1", "/wait"])
        self.assertNotIn("private text", json.dumps(state))

    def test_rgb_under_transparent_alpha_and_alpha_itself(self):
        frame = self.port / "frame.png"
        with Image.open(frame) as src:
            img = src.copy()
        img.putpixel((2, 1), (253, 4, 5, 0))
        img.putpixel((3, 2), (3, 4, 5, 1))
        img.save(frame)
        delta = self.compare(1)[0]["pixels"]
        self.assertEqual(delta["changed_pixels"], 2)
        self.assertEqual(delta["bbox_exclusive"], [2, 1, 4, 3])
        self.assertEqual(delta["max_abs"], 250)
        self.assertAlmostEqual(delta["mae"], 251 / 48)

    def test_no_resizing_or_alpha_deletion(self):
        for mode, size in (("RGBA", (3, 4)), ("RGB", (4, 3))):
            Image.new(mode, size).save(self.port / "frame.png")
            self.assertIn("shapes", self.compare(1)[0]["pixels"])

    def test_exact_24_bit_bmp(self):
        for folder in (self.ref, self.port):
            Image.new("RGB", (3, 2), "green").save(folder / "frame.bmp")
            self.write_manifest(folder, [{"id": "title", "pixels": "frame.bmp"}])
        self.assertEqual(self.compare(0)[0]["pixels"]["total_pixels"], 6)

    def test_pcm_boundary_and_extremes(self):
        data = [1, 2] * 8192 + [0, -32768]
        write_wav(self.ref / "clip.wav", data)
        data[-1] = 32767
        write_wav(self.port / "clip.wav", data)
        delta = self.compare(1)[1]["pcm"]
        self.assertEqual(delta["max_abs"], 65535)
        self.assertEqual(delta["changed_samples"], 1)
        self.assertEqual(delta["first_difference"], {"frame": 8192, "channel": 1})

    def test_no_rate_channel_or_length_adjustment(self):
        for samples, channels, rate in (([0] * 4, 2, 48000), ([0] * 2, 1, 44100), ([0] * 6, 2, 44100)):
            write_wav(self.port / "clip.wav", samples, channels, rate)
            self.assertIn("formats", self.compare(1)[1]["pcm"])

    def test_truncation_and_unsupported_payload(self):
        clip = self.port / "clip.wav"
        clip.write_bytes(clip.read_bytes()[:-1])
        self.compare(2)
        write_wav(clip, [0, 0], width=1)
        self.compare(2)

    def test_order_and_observation_coverage(self):
        self.write_manifest(self.port, self.rows[::-1])
        self.compare(1)
        self.write_manifest(self.port, [{"id": "title", "pixels": "frame.png"}])
        rows = self.compare(1)
        self.assertEqual(rows[0]["state"]["missing"], "candidate")
        self.assertEqual(rows[1]["pcm"]["missing"], "candidate")

    def test_invalid_manifest_or_state(self):
        for state in ("{}", '{"pc":1,"pc":2}', '{"pc":NaN}', '{"pc":1e500}'):
            (self.port / "vm.json").write_text(state)
            self.compare(2)
        (self.port / "vm.json").write_text('{"pc":22}')
        for rows in ([], [{"id": "x"}], self.rows * 2, [{"id": "x", "state": "../ref/vm.json"}],
                     [{"id": "x", "state": "missing.json"}]):
            self.write_manifest(self.port, rows)
            self.compare(2)


if __name__ == "__main__":
    unittest.main()
