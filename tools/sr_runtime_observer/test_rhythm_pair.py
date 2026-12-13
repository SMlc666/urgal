"""Generated photos and audio only; these do not run either game."""
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import MagicMock, patch
import wave

import numpy as np
from PIL import Image

import rhythm_pair as r


def make_audio(seed=123):
    data = np.random.default_rng(seed).integers(-6000, 6000, (12*r.RATE, 2), dtype="<i2")
    return data.tobytes()


class Rhythm(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.frames = {}
        for name, color in [("select", 180), ("wait", 72), ("dark", 0), ("ready", 110), ("score-35", 110)]:
            image = Image.new("RGB", (640, 480), (color,)*3)
            if name in ("wait", "dark"):
                image.paste("white", (384, 392, 444, 436))
            if name == "score-35":
                image.paste("green", (110, 360, 135, 380))
            image.save(self.root / (name + ".png"))
            self.frames[name] = r.features(image)
        (self.root / "key.txt").write_text("d")
        with wave.open(str(self.root / "sr01.wav"), "wb") as f:
            f.setparams((2, 2, r.RATE, 0, "NONE", "not compressed"))
            f.writeframes(make_audio())
        self.profile = r.Profile(self.root)

    def sequence(self, hit=True, wait=True, early=False):
        for i in range(116):
            if i < 3:
                name = ("wait" if i < 2 else "dark") if wait else "select"
            else:
                name = "score-35" if hit and i >= 109 else "ready"
            frame = [a.copy() for a in self.frames[name]]
            if early or i > 80:
                frame[3][15:25, 145-i:155-i, :] = 255
            yield i*.1, frame

    def run_trial(self, trial="hit", start=.9, **args):
        rows = [(t, self.profile.observe(f)) for t, f in self.sequence(**args)]
        return r.judge(rows, start, 10.76 if trial == "hit" else None, trial)

    def test_negative_controls(self):
        self.assertEqual(self.run_trial()["status"], "PASS")
        self.assertEqual(self.run_trial("control", hit=False)["status"], "PASS")
        self.assertIn("missing_loading_before_chart", self.run_trial(wait=False)["issues"])
        fixed = [(t, self.profile.observe(self.frames["wait"] if t < .3 else f))
                 for t, f in self.sequence()]
        self.assertEqual(r.judge(fixed, .9, 10.76, "hit")["issues"], ["missing_loading_fade_to_black"])
        self.assertIn("staff_motion_before_track", self.run_trial(early=True)["issues"])
        self.assertIn("first_key_not_accepted", self.run_trial(hit=False)["issues"])
        self.assertIn("control_score_changed", self.run_trial("control")["issues"])
        self.assertEqual(self.run_trial(start=None)["status"], "NOT_RUN")
        self.assertEqual(self.run_trial(start=1.3)["status"], "NOT_RUN")
        self.assertEqual(r.compare(self.root, self.profile)["status"], "NOT_RUN")

    def test_no_false_audio_identity(self):
        intro = make_audio()
        self.assertIsNone(r.locate(make_audio(66), intro))
        self.assertIsNone(r.predict(intro*2, intro))
        self.assertEqual(r.predict(bytes(8000) + intro, intro), 2000)
        self.assertIsNone(r.predict(bytes(len(intro)), bytes(len(intro))))
        self.assertIsNone(r.locate(intro*2, intro))
        self.assertIsNone(r.locate(intro[:44*r.RATE] + make_audio(33)[44*r.RATE:], intro))
        gained = (np.frombuffer(intro, "<i2")//3).astype("<i2").tobytes()
        self.assertEqual(r.locate(bytes(4*2703) + gained, intro), 2703)

    def test_quiet_intro_is_a_hint_not_evidence(self):
        data = np.frombuffer(make_audio(), "<i2").copy()
        data[:19*r.RATE] = np.sign(data[:19*r.RATE])*16
        intro = data.tobytes()
        # No usable loud signal yet: the early prediction cannot pass compare.
        self.assertEqual(r.predict(intro[:32*r.RATE], intro), 0)
        self.assertIsNone(r.locate(intro[:32*r.RATE], intro))
        self.assertEqual(r.locate(intro, intro), 0)
        late = intro[:40*r.RATE] + bytes(4*4410) + intro[40*r.RATE:]
        self.assertEqual(r.predict(late, intro), 0)
        self.assertEqual(r.locate(late, intro), 4410)
        self.assertEqual(self.run_trial(start=1.0)["reason"], "key_timing")

    def test_synthetic_capture_adapter(self):
        now = [0.]
        pcm = bytes(int(1.4*r.RATE)*4) + make_audio()
        pcm += bytes(14*r.RATE*4-len(pcm))
        def feed(pipe, chunks):
            for i in range(700):
                chunks.append(((i+1)*.02 - .5, pcm[3528*i:3528*(i+1)]))
        def advance(delta):
            now[0] += max(delta, .07)
        host = MagicMock(driver="x11", role="original")
        images = {name: r.read_image(self.root / (name + ".png")) for name in self.frames}
        def grab():
            if not host.click.called:
                return images["select"]
            if now[0] < .4:
                return images["wait" if now[0] < .2 else "dark"]
            frame = images["score-35" if host.command.called else "ready"].copy()
            if now[0] > 7:
                x = 580 - int((now[0]-7)*50)
                frame.paste("white", (x, 340, x+20, 370))
            return frame
        host.grab.side_effect = grab
        dest = self.root / "original" / "hit"
        with patch.object(r, "monitor"), patch.object(r, "record", feed), \
                patch.object(r, "clock", lambda: now[0]), patch.object(r.time, "sleep", advance):
            r.capture(host, self.profile, "hit", dest, None)
        host.click.assert_called_once_with(r.PLAY)
        host.command.assert_called_once_with("key", "--delay", "24", "d")
        self.assertEqual(r.inspect(dest, "original", "hit", self.profile)["status"], "PASS")

    def test_reread_and_reject(self):
        dest = self.root / "original" / "hit"
        dest.mkdir(parents=True)
        sel = (self.root / "select.png").read_bytes()
        (dest / "select.png").write_bytes(sel)
        pcm = bytes(int(1.4*r.RATE)*4) + make_audio()
        pcm += bytes(14*r.RATE*4-len(pcm))
        (dest / "monitor.pcm").write_bytes(pcm)
        frames = []
        for i, (t, f) in enumerate(self.sequence()):
            raw = b"".join(a.astype("u1").tobytes() for a in f)
            (dest / ("%04d.bin" % i)).write_bytes(raw)
            frames.append([t, r.digest(raw)])
        m = dict(schema=r.SCHEMA, role="original", trial="hit", driver="x11", play=r.PLAY,
                 profile=self.profile.identity, select=r.digest(sel), key=[10.76, "d"],
                 audio=r.digest(pcm), frames=frames, blocks=[(i+1)*.02-.5 for i in range(700)])
        (dest / "run.json").write_text(json.dumps(m))
        self.assertEqual(r.inspect(dest, "original", "hit", self.profile)["status"], "PASS")
        with self.assertRaisesRegex(ValueError, "wrong_route"):
            r.inspect(dest, "port", "hit", self.profile)
        (dest / "0000.bin").write_bytes(bytes(len(raw)))
        with self.assertRaisesRegex(ValueError, "frame_digest"):
            r.inspect(dest, "original", "hit", self.profile)
        self.assertEqual(r.compare(self.root, self.profile)["status"], "ENVIRONMENT_BLOCKED")


if __name__ == "__main__":
    unittest.main()
