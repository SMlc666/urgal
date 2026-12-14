"""Run the actual opening replay CLI on public, generated visual and audio inputs."""
import array
import contextlib
import hashlib
import io
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import patch
import wave

import opening_audio_replay as replay
import opening_first_route as first
import opening_pair as pair
import test_opening_first_route as fixture


class OpeningAudioReplay(unittest.TestCase):
    def setUp(self):
        self.source = fixture.StartRoute()
        self.source.setUp()
        self.addCleanup(self.source.doCleanups)
        self.root = self.source.root
        self.audio = self.root / "opening"
        fixed_sampling = patch.object(pair, "SAMPLES", 46)
        fixed_sampling.start()
        self.addCleanup(fixed_sampling.stop)
        self.source.record("original")
        self.source.record("port")
        # Deliberately shift the second role's first observed stage sample
        # and use unequal sample-zero offsets; same native route landmarks,
        # but raw WAV index or time since Start do not align the signals.
        path = self.audio / "port" / "manifest.json"
        data = json.loads(path.read_bytes())
        for item in data["events"][2:]:
            item["ns"] += 80 * replay.MS
        self.save(path, json.dumps(data).encode())
        self.refs = first.opening_refs(self.root)

    @staticmethod
    def save(path, data):
        if path.exists():
            path.chmod(0o600)
        path.write_bytes(data)
        path.chmod(0o600)

    def write_audio(self, role, mode="match", uncertainty_ms=5):
        folder = self.audio / role
        run, observation = pair.inspect(folder, role, self.refs)
        visual_start = observation["spans_ns"]
        origin_ms = -100 if role == "port" else -290
        count = (3500 if mode == "short" else 5000) * replay.RATE // 1000
        pcm = array.array("h", [0] * (count * replay.CHANNELS))
        frequency_step = 31 if role == "original" else 39
        amplitude = 1700 if role == "original" else 1375
        for name in pair.STAGES:
            if mode == "silent" or (name == "rain" and mode == "missing_rain"):
                continue
            stage_start = visual_start[name][0] // replay.MS
            # Stage-local active sound; all public/generated. Guard margins
            # allow the receipt's deliberately different uncertainty/origin.
            lo, hi = 75, 430
            if name == "rain" and mode == "uncertain_central_gap":
                ranges = ((lo, 135), (265, hi)) # 130 ms quiet, two full nominal bins
            elif mode == "benign_transient":
                ranges = ((78, 425),) # edges outside all allowed central windows
            elif name == "rain" and mode == "brief_rain_gap":
                ranges = ((lo, 190), (260, hi)) # only one calibrated block ambiguous
            elif name == "rain" and mode == "long_rain_gap":
                ranges = ((lo, 140), (315, hi))
            else:
                ranges = ((lo, hi),)
            for left, right in ranges:
                begin = (stage_start + left - origin_ms) * replay.RATE // 1000
                end = min(count, (stage_start + right - origin_ms) * replay.RATE // 1000)
                for i in range(begin, end):
                    sample = amplitude if (i // frequency_step) % 2 else -amplitude
                    pcm[2 * i:2 * i + 2] = array.array("h", [sample, -sample])
        if sys.byteorder != "little":
            pcm.byteswap()
        bitstream = io.BytesIO()
        with wave.open(bitstream, "wb") as handle:
            handle.setparams((replay.CHANNELS, 2, replay.RATE, count, "NONE", "not compressed"))
            handle.writeframes(pcm.tobytes())
        blob = bitstream.getvalue()
        self.save(folder / "audio.wav", blob)
        receipt = {"version": 1, "role": role, "visual_run": run, "clock": replay.CLOCK,
                   "audio_take": ("1" if role == "original" else "2") * 24,
                   "sample0_rel_ns": origin_ms * replay.MS, "uncertainty_ns": uncertainty_ms * replay.MS,
                   "wav_sha256": hashlib.sha256(blob).hexdigest()}
        self.save(folder / "audio.json", json.dumps(receipt).encode())
        return receipt, blob

    def cli(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = replay.main(["compare"], {"SR_PRIVATE_PAIR_ROOT": str(self.root)})
        raw = out.getvalue()
        self.assertNotIn(str(self.root), raw)
        for key in ("wav_sha256", "audio_take", "sample0_rel_ns", "visual_run", "native"):
            self.assertNotIn(key, raw)
        result = json.loads(raw)
        self.assertEqual(result["scope"], replay.SCOPE)
        self.assertEqual(result.pop("alignment"), "declared_unverified")
        return code, result

    def test_actual_route_replay_present_and_aligned(self):
        self.write_audio("original")
        self.write_audio("port")
        self.assertEqual(self.cli(), (0, {"scope": replay.SCOPE, "status": "REPLAY_AUDIO_PASS",
                                        "witnessed_stages": ["rain", "letter", "pause"]}))
        self.assertEqual(first.compare(self.root)["audio"], "NOT_RUN")

    def test_same_visual_endpoints_and_missing_rain_audio_report_first_difference(self):
        self.write_audio("original")
        self.write_audio("port", "missing_rain")
        self.assertEqual(first.compare(self.root)["status"], "OBSERVED_VISUAL_PASS")
        self.assertEqual(self.cli(), (1, {"scope": replay.SCOPE, "status": "REPLAY_AUDIO_DIFFERENCE",
                                        "first": "missing_or_near_silent_audio", "side": "port",
                                        "stage": "rain",
                                        "offset_after_stage_ms": 100, "span_ms": 150}))

    def test_sustained_interior_gap_with_identical_visual_endpoints(self):
        self.write_audio("original")
        self.write_audio("port", "long_rain_gap")
        code, result = self.cli()
        self.assertEqual((code, result["first"], result["stage"], result["offset_after_stage_ms"]),
                         (1, "missing_or_near_silent_audio", "rain", 150))

    def test_uncertainty_cannot_mask_two_silent_nominal_bins(self):
        self.write_audio("original", uncertainty_ms=20)
        self.write_audio("port", "uncertain_central_gap", uncertainty_ms=20)
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"], result["stage"]),
                         (2, "NOT_RUN", "inconclusive_audio_level", "rain"))

    def test_benign_transient_and_full_declared_uncertainty_can_pass(self):
        self.write_audio("original", uncertainty_ms=20)
        self.write_audio("port", "benign_transient", uncertainty_ms=20)
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["witnessed_stages"]),
                         (0, "REPLAY_AUDIO_PASS", ["rain", "letter", "pause"]))

    def test_brief_gap_or_no_original_signal_is_not_pass(self):
        self.write_audio("original")
        self.write_audio("port", "brief_rain_gap")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]),
                         (2, "NOT_RUN", "inconclusive_audio_level"))
        self.write_audio("original", "silent")
        self.write_audio("port")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]),
                         (2, "NOT_RUN", "no_sustained_original_audio"))

    def test_missing_and_incomplete_collection_cannot_be_called_silence(self):
        self.write_audio("original")
        code, result = self.cli()
        self.assertEqual((code, result["first"], result["side"]), (2, "missing_role_audio", "port"))
        self.write_audio("port", "short")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]),
                         (2, "NOT_RUN", "audio_window_outside_clip"))

    def test_valid_looking_wrong_origin_remains_declared_unverified(self):
        self.write_audio("original")
        receipt, _ = self.write_audio("port")
        receipt["sample0_rel_ns"] = -340 * replay.MS
        self.save(self.audio / "port" / "audio.json", json.dumps(receipt).encode())
        # The PCM is unchanged. A valid-looking lie about its origin can
        # still manufacture a mismatch; the CLI always labels the clock
        # as declared/unverified, rather than promising native alignment.
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["stage"], result["offset_after_stage_ms"]),
                         (1, "REPLAY_AUDIO_DIFFERENCE", "rain", 200))

    def test_misbound_receipt_and_copied_audio_cannot_pass(self):
        receipt, _ = self.write_audio("original")
        rp, _ = self.write_audio("port")
        folder = self.audio / "port"
        path = folder / "audio.json"
        bad = {**rp, "visual_run": receipt["visual_run"]}
        self.save(path, json.dumps(bad).encode())
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]),
                         (2, "ENVIRONMENT_BLOCKED", "unbound_audio_receipt"))
        copy = bytearray((self.audio / "original" / "audio.wav").read_bytes())
        # A new valid RIFF container size and chunk do not make the PCM
        # independent, even with a fresh take token and updated WAV hash.
        copy.extend(b"JUNK\x04\0\0\0demo")
        copy[4:8] = (len(copy) - 8).to_bytes(4, "little")
        self.save(folder / "audio.wav", copy)
        forged = {**rp, "wav_sha256": hashlib.sha256(copy).hexdigest()}
        self.save(path, json.dumps(forged).encode())
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]),
                         (2, "ENVIRONMENT_BLOCKED", "reused_audio_evidence"))


if __name__ == "__main__":
    unittest.main()
