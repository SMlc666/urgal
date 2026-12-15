"""Generated photos and audio only; these do not run either game."""
import json
from pathlib import Path
import subprocess
import sys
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
    def test_key_command_interval_is_not_a_delivery_timestamp(self):
        self.assertIsNone(r.command_span_ms({"key": [10., "l"]}))  # Legacy capture.
        self.assertIsNone(r.command_span_ms({"key": None, "key_command_done": None}))
        self.assertEqual(r.command_span_ms({"key": [10., "l"], "key_command_done": 10.115}), 115.)
        for record in ({"key": None, "key_command_done": 10.},
                       {"key": [10., "l"], "key_command_done": 9.99},
                       {"key": [10., "l"], "key_command_done": float("inf")}):
            with self.subTest(record=record), self.assertRaisesRegex(ValueError, "bad_key_command_interval"):
                r.command_span_ms(record)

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
        pcm = bytes(int(1.4*r.RATE)*4) + self.profile.intro
        pcm += bytes(14*r.RATE*4-len(pcm))
        def feed(pipe, chunks):
            for i in range(700):
                chunks.append(((i+1)*.02 - .5, pcm[3528*i:3528*(i+1)]))
        def advance(delta):
            now[0] += max(delta, .07)
        host = MagicMock(driver="x11", role="original")
        def command(*args):
            now[0] += .024
        host.command.side_effect = command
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
        observed = r.inspect(dest, "original", "hit", self.profile)
        self.assertEqual(observed["status"], "PASS")
        self.assertEqual(observed["key_command_ms"], 24)

    def visual_fixture(self):
        tile = Image.new("RGB", (27, 66), (110,)*3)
        tile.paste((244, 205, 30), (1, 2, 25, 21))
        tile.paste((244, 205, 30), (1, 21, 4, 65))
        tile.paste("black", (6, 3, 13, 19))
        tile.paste("black", (6, 13, 21, 19))
        tile.paste("white", (8, 5, 11, 17))
        tile.paste("white", (9, 15, 19, 17))
        frame = r.read_image(self.root / "ready.png")
        frame.paste(tile, (400, 345))
        frame.save(self.root / "l.png")
        (self.root / "l-x.txt").write_text("400")
        (self.root / "key.txt").write_text("l")
        return r.Profile(self.root, visual_l=True), tile

    def test_l_detection_and_suppression(self):
        profile, tile = self.visual_fixture()
        blank = r.read_image(self.root / "ready.png")
        def center(note, duplicate=False):
            frame = blank.copy()
            frame.paste(note, (242, 345))
            if duplicate:
                frame.paste(note, (310, 345))
            return profile.l.center(r.visual.strip(frame))
        self.assertEqual(center(tile), 255)
        self.assertIsNone(center(tile, True))
        for box, color in [((5, 3, 22, 20), (244, 205, 30)),
                           ((0, 23, 27, 66), (110,)*3),
                           ((8, 5, 18, 17), "black")]:
            wrong = tile.copy()
            wrong.paste(color, box)
            self.assertIsNone(center(wrong))
        for xs in (list(range(450, 250, -10)), [440,430,435,420], [450,440,430,245],
                   [450,440,435,435,435,435,435,435,260], [260], [290,280,277,261]):
            path = r.visual.Approach()
            fired = [path.step(i*.05, {"center": x, "chart": True, "score": "zero"})
                     for i, x in enumerate(xs)]
            self.assertEqual(sum(fired), int(len(xs) == 20))
        # 7363b39 pilot: the visible left edge held x341 at these real
        # timestamps, a stalled sample, not a timing hint to fire later.
        path = r.visual.Approach()
        for t, x in ((11.218, 432), (11.289, 432), (11.348, 432), (11.428, 432),
                     (11.611, 341), (11.674, 341), (11.874, 341), (12.084, 259)):
            self.assertFalse(path.step(t, dict(center=x+13, chart=True, score="zero")))
        self.assertEqual(path.failure, "stale_or_reversed_l")
        path = r.visual.Approach()
        row = dict(center=None, chart=True, score="zero")
        for value in (0, 150):
            self.assertFalse(path.step(.01*value, dict(row, staff=np.full((10, 70, 3), value))))
        self.assertEqual(path.failure, "motion_before_first_l")
        with self.assertRaisesRegex(ValueError, "key_not_on_approach"):
            r.visual.assess([], 1., "hit", {})

    def test_visual_capture_does_not_retime_audio(self):
        profile, tile = self.visual_fixture()
        raw = bytes(int(1.4*r.RATE)*4) + make_audio()
        raw += bytes(14*r.RATE*4-len(raw))
        def feed(pipe, chunks):
            for i in range(700):
                chunks.append(((i+1)*.02 - .5, raw[3528*i:3528*(i+1)]))
        images = {name: r.read_image(self.root / (name + ".png")) for name in self.frames}
        def capture(trial, mode):
            now = [0.]
            host = MagicMock(driver="x11", role="original")
            def command(*args):
                now[0] += .024
            host.command.side_effect = command
            def advance(delta):
                now[0] += .06
            def grab():
                if not host.click.called:
                    return images["select"]
                if now[0] < .4:
                    return images["wait" if now[0] < .2 else "dark"]
                image = images["score-35" if host.command.called and mode != "ignored" else "ready"].copy()
                if 9.4 < now[0] < 10.65:
                    x = int(round(251 + (10.55-now[0])*200)) - 13
                    if mode != "hidden":
                        image.paste(tile, (x, 345))
                return image
            host.grab.side_effect = grab
            def check():
                if mode == "late" and 10 < now[0] < 11:
                    now[0] += .055
            host.check.side_effect = check
            dest = self.root / (trial+mode)
            with patch.object(r, "monitor"), patch.object(r, "record", feed), \
                    patch.object(r, "clock", lambda: now[0]), patch.object(r.time, "sleep", advance):
                r.capture(host, profile, trial, dest, None)
            if trial == "hit" and mode not in ("hidden", "late"):
                host.command.assert_called_once_with("key", "--delay", "24", "l")
            else:
                host.command.assert_not_called()
            return r.inspect(dest, "original", trial, profile)
        ok = capture("hit", "normal")
        self.assertEqual(ok["visual"], "PASS")
        self.assertEqual(ok["strict"]["reason"], "key_timing")
        self.assertLess(ok["audio_offset_ms"], -150)
        self.assertEqual(ok["status"], "NOT_RUN")
        dest = self.root / "hitnormal"
        self.replace_audio(dest, self.dropout(raw))
        guarded = r.inspect(dest, "original", "hit", profile)
        self.assertEqual(guarded["visual"], "PASS")
        self.assertEqual(guarded["strict"]["status"], "ENVIRONMENT_BLOCKED")
        self.assertIsNone(guarded["audio_offset_ms"])
        self.assertIsNone(guarded["audio_start"])
        self.assertEqual(capture("control", "normal")["visual"], "PASS")
        self.assertEqual(capture("hit", "hidden")["visual"], "FAIL")
        self.assertEqual(capture("hit", "ignored")["visual"], "FAIL")
        self.assertIn("no_guarded_dispatch", capture("hit", "late")["visual_issues"])

    def write_trial(self, role, trial):
        dest = self.root / role / trial
        dest.mkdir(parents=True)
        sel = (self.root / "select.png").read_bytes()
        (dest / "select.png").write_bytes(sel)
        pcm = bytes(int(1.4*r.RATE)*4) + self.profile.intro
        pcm += bytes(14*r.RATE*4-len(pcm))
        (dest / "monitor.pcm").write_bytes(pcm)
        frames = []
        for i, (t, f) in enumerate(self.sequence(hit=trial == "hit")):
            raw = b"".join(a.astype("u1").tobytes() for a in f)
            (dest / ("%04d.bin" % i)).write_bytes(raw)
            frames.append([t, r.digest(raw)])
        m = dict(schema=r.SCHEMA, role=role, trial=trial, driver="x11", play=r.PLAY,
                 profile=self.profile.identity, select=r.digest(sel), key=[10.76, "d"] if trial == "hit" else None,
                 audio=r.digest(pcm), frames=frames, blocks=[(i+1)*.02-.5 for i in range(700)])
        (dest / "run.json").write_text(json.dumps(m))
        return dest

    @staticmethod
    def replace_audio(dest, pcm):
        (dest / "monitor.pcm").write_bytes(pcm)
        path = dest / "run.json"
        m = json.loads(path.read_text())
        m["audio"] = r.digest(pcm)
        path.write_text(json.dumps(m))

    @staticmethod
    def dropout(pcm, origin=1.4):
        start = 4*int((origin+9.8615)*r.RATE)
        length = 4*int(.055*r.RATE)
        return pcm[:start] + bytes(length) + pcm[start+length:]

    def cli(self):
        cmd = [sys.executable, "-B", str(Path(r.__file__)), "--root", str(self.root),
               "--profile", str(self.root), "compare"]
        run = subprocess.run(cmd, capture_output=True, text=True)
        self.assertIn(run.returncode, (0, 2), run.stderr)
        return run.returncode, json.loads(run.stdout)

    def test_cli_continuity(self):
        for role in r.ROLES:
            for trial in r.TRIALS:
                self.write_trial(role, trial)
        code, clean = self.cli()
        self.assertEqual((code, clean["status"]), (0, "PASS"))
        pcm = (self.root / "port/hit/monitor.pcm").read_bytes()
        i = 4*int((1.4+9.8615)*r.RATE)
        shifted = (pcm[:i] + b"\x02\0\x02\0"*(r.RATE//20) + pcm[i:])[:len(pcm)]
        for role, trial, damaged, reason in [
                ("port", "hit", self.dropout(pcm), "unmatched_stereo_silence"),
                ("original", "control", shifted, "audio_anchor_drift")]:
            with self.subTest(reason=reason):
                dest = self.root / role / trial
                self.replace_audio(dest, damaged)
                code, report = self.cli()
                self.replace_audio(dest, pcm)
                self.assertEqual((code, report["status"]), (2, "ENVIRONMENT_BLOCKED"))
                row = report["trials"][role][trial]
                self.assertEqual(row["status"], "ENVIRONMENT_BLOCKED")
                self.assertIn(reason, row["issues"])
                self.assertEqual(report["visible_motion_delta_ms"], {})

    def test_continuity_boundaries(self):
        intro = self.profile.intro
        stereo = np.frombuffer(intro, "<i2").reshape(-1, 2).copy()
        start = 9*r.RATE
        stereo[start:start+3000, 0] = 0
        self.assertEqual(r.continuity(stereo.tobytes(), intro, 0), [])
        stereo[start:start+r.RATE//200, 1] = 0
        self.assertEqual(r.continuity(stereo.tobytes(), intro, 0), [])
        stereo[start+r.RATE//200, 1] = 0
        self.assertEqual(r.continuity(stereo.tobytes(), intro, 0), ["unmatched_stereo_silence"])
        self.assertEqual(r.continuity(intro, intro, r.RATE//200), [])
        self.assertEqual(r.continuity(intro, intro, r.RATE//200+1), ["audio_anchor_drift"])
        stereo[7*r.RATE] = 0
        self.assertEqual(r.continuity(stereo.tobytes(), intro, 0),
                         ["missing_early_anchor", "unmatched_stereo_silence"])

    def test_reference_silence(self):
        with wave.open(str(self.root / "sr01.wav"), "wb") as f:
            f.setparams((2, 2, r.RATE, 0, "NONE", "not compressed"))
            f.writeframes(self.dropout(make_audio(), origin=0))
        self.profile = r.Profile(self.root)
        dest = self.write_trial("original", "hit")
        self.assertEqual(r.inspect(dest, "original", "hit", self.profile)["status"], "PASS")

    def test_reread_and_reject(self):
        dest = self.write_trial("original", "hit")
        self.assertEqual(r.inspect(dest, "original", "hit", self.profile)["status"], "PASS")
        with self.assertRaisesRegex(ValueError, "wrong_route"):
            r.inspect(dest, "port", "hit", self.profile)
        (dest / "0000.bin").write_bytes(bytes((dest / "0000.bin").stat().st_size))
        with self.assertRaisesRegex(ValueError, "frame_digest"):
            r.inspect(dest, "original", "hit", self.profile)
        self.assertEqual(r.compare(self.root, self.profile)["status"], "ENVIRONMENT_BLOCKED")


if __name__ == "__main__":
    unittest.main()
