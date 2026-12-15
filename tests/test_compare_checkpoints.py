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

    def compare(self, rc, *options):
        result = subprocess.run([sys.executable, str(TOOL), *options, str(self.ref / "manifest.json"),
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

    def test_first_difference_reports_first_exact_pixel_box(self):
        labels = ["a01.fade.t0000", "a01.fade.t0001", "a01.fade.t0002"]
        for folder in (self.ref, self.port):
            self.write_manifest(folder, [{"id": x, "pixels": f"{i}.png"} for i,x in enumerate(labels)])
            for i in range(3):
                Image.new("RGB",(4,3),(132,130,255)).save(folder/f"{i}.png")
        with Image.open(self.port/"1.png") as img:
            changed=img.copy()
        changed.putpixel((2,1),(135,131,248))
        changed.save(self.port/"1.png")
        Image.new("RGB",(4,3),(255,0,0)).save(self.port/"2.png")
        result=subprocess.run([sys.executable,str(TOOL),"--first-difference","--diagnose-wine-rgb565",
                               str(self.ref/"manifest.json"),str(self.port/"manifest.json")],capture_output=True,text=True)
        self.assertEqual(result.returncode,1,result.stderr)
        report=json.loads(result.stdout)
        self.assertEqual(report["verified_prefix_count"],1)
        self.assertEqual(report["first_difference"]["id"],labels[1])
        self.assertEqual(report["first_difference"]["pixels"]["bbox_exclusive"],[2,1,3,2])
        self.assertTrue(report["first_difference"]["diagnostics"]["wine_rgb565"]["match"])
        self.assertEqual(len(report["checkpoints"]),1)

    def test_first_difference_stops_at_missing_logical_frame(self):
        missing=[dict(row) for row in self.rows]
        missing.insert(1,{"id":"a01.fade.t0001","pixels":"frame.png"})
        self.write_manifest(self.ref,missing)
        result=subprocess.run([sys.executable,str(TOOL),"--first-difference",
                               str(self.ref/"manifest.json"),str(self.port/"manifest.json")],capture_output=True,text=True)
        self.assertEqual(result.returncode,1,result.stderr)
        report=json.loads(result.stdout)
        self.assertEqual(report["verified_prefix_count"],1)
        self.assertEqual(report["first_difference"],dict(index=1,kind="checkpoint_order",
                         reference="a01.fade.t0001",candidate="music"))

    def test_no_resizing_or_alpha_deletion(self):
        for mode, size in (("RGBA", (3, 4)), ("RGB", (4, 3))):
            Image.new(mode, size).save(self.port / "frame.png")
            self.assertIn("shapes", self.compare(1)[0]["pixels"])

    def test_wine_rgb565_does_not_turn_a_raw_difference_into_a_pass(self):
        # 5/6/5 high bits are 16, 32, 31; replication yields 132, 130, 255.
        Image.new("RGB", (2, 1), (132, 130, 255)).save(self.ref / "frame.png")
        port = Image.new("RGB", (2, 1), (135, 131, 248))
        port.save(self.port / "frame.png")
        raw = self.compare(1)[0]
        self.assertNotIn("diagnostics", raw)
        row = self.compare(1, "--diagnose-wine-rgb565")[0]
        self.assertEqual(row["pixels"], raw["pixels"])
        self.assertFalse(row["match"])
        self.assertEqual(row["pixels"]["changed_pixels"], 2)
        self.assertTrue(row["diagnostics"]["wine_rgb565"]["match"])
        port.putpixel((1, 0), (135, 135, 248))
        port.save(self.port / "frame.png")
        diagnostic = self.compare(1, "--diagnose-wine-rgb565")[0]["diagnostics"]["wine_rgb565"]
        self.assertFalse(diagnostic["match"])
        self.assertEqual(diagnostic["bbox_exclusive"], [1, 0, 2, 1])
        self.assertEqual(diagnostic["max_abs"], 4)

    def test_wine_rgb565_does_not_coerce_alpha_size_or_reference(self):
        def check_skipped(rc):
            row = self.compare(rc, "--diagnose-wine-rgb565")[0]
            self.assertIn("skipped", row["diagnostics"]["wine_rgb565"])

        check_skipped(0)  # Even identical RGBA frames are ineligible.
        for folder in (self.ref, self.port):
            Image.new("RGB", (2, 1), (1, 2, 3)).save(folder / "frame.png")
        check_skipped(0)  # Exact raw match but invalid bit replication.
        Image.new("RGB", (1, 1)).save(self.ref / "frame.png")
        check_skipped(1)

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

    def prefix(self, rc):
        result = subprocess.run(
            [sys.executable, str(TOOL), "--first-difference",
             str(self.ref / "manifest.json"), str(self.port / "manifest.json")],
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, rc, result.stderr + result.stdout)
        if rc == 2:
            self.assertEqual(result.stdout, "")
            self.assertNotIn("Traceback", result.stderr)
            return None
        return json.loads(result.stdout)

    def test_first_difference_full_match(self):
        self.assertEqual(self.prefix(0), {
            "scope": "ordered_prefix", "verified_prefix_count": 2,
            "first_difference": None, "checkpoints": [], "match": True,
        })

    def test_first_difference_reports_audio_and_missing_state_at_same_checkpoint(self):
        rows = [{"id": "title", "pixels": "frame.png"},
                {"id": "music", "pcm": "clip.wav", "state": "vm.json"}]
        self.write_manifest(self.ref, rows)
        self.write_manifest(self.port, [rows[0], self.rows[1]])
        write_wav(self.port / "clip.wav", [0, 1, -32768, 32767])
        report = self.prefix(1)
        first = report["first_difference"]
        self.assertEqual(report["verified_prefix_count"], 1)
        self.assertEqual((first["kind"], first["id"]), ("observation", "music"))
        self.assertEqual(first["pcm"]["first_difference"], {"frame": 0, "channel": 1})
        self.assertEqual(first["state"], {"match": False, "missing": "candidate"})

    def test_first_difference_still_preflights_paths_but_not_suffix_content(self):
        Image.new("RGBA", (4, 3), (3, 4, 6, 0)).save(self.port / "frame.png")
        (self.port / "clip.wav").write_bytes(b"not a wav")
        self.assertEqual(self.prefix(1)["first_difference"]["id"], "title")
        self.compare(2)
        (self.port / "clip.wav").unlink()
        self.prefix(2)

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
