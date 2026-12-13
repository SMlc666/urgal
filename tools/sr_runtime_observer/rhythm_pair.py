#!/usr/bin/env python3
"""External SR01 PLAY → wait → staff → first key witness; see RHYTHM_PAIR.md."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import threading
import time
import wave

import numpy as np
from PIL import Image
import rhythm_visual as visual
from option_pair import Window, digest, private, read_image, require, ROLES

RATE = 44100
TARGET = 869395 / 88200
PLAY = (310, 442)
TRIALS = ("control", "hit")
SCHEMA = "sr01-x11-v2"
clock = time.monotonic


def features(image):
    require(image.size == (640, 480), "wrong_geometry")
    def crop(box, size):
        return np.asarray(image.crop(box).convert("RGB").resize(size, Image.Resampling.BOX),
                          dtype=np.int16)
    return (crop((0, 0, 640, 480), (40, 30)), crop((384, 392, 624, 436), (120, 22)),
            crop((19, 360, 135, 380), (116, 20)), crop((270, 322, 632, 452), (181, 65)))


def mae(a, b):
    return float(np.abs(a - b).mean())


class Profile:
    def __init__(self, path, visual_l=False):
        self.key = (path / "key.txt").read_text().strip()
        require(re.fullmatch("[a-z]", self.key), "invalid_first_key")
        self.select, self.wait, self.ready = [
            features(read_image(path / (name + ".png"))) for name in ("select", "wait", "ready")]
        self.scores = [features(read_image(p))[2] for p in sorted(path.glob("score-*.png"))]
        require(self.scores and all(mae(s, self.ready[2]) > 4 for s in self.scores),
                "need_distinct_score_references")
        require(mae(self.select[0], self.wait[0]) > 30 and
                mae(self.wait[1], self.select[1]) > 20 and
                mae(self.ready[0], self.select[0]) > 20, "ambiguous_reference")
        with wave.open(str(path / "sr01.wav"), "rb") as wav:
            require((wav.getframerate(), wav.getnchannels(), wav.getsampwidth()) ==
                    (RATE, 2, 2), "need_44100_stereo_s16")
            self.intro = wav.readframes(12 * RATE)
        require(len(self.intro) == 48 * RATE, "short_intro")
        self.identity = digest(self.key.encode() + self.intro + b"".join(
            a.astype("u1").tobytes() for a in (*self.select, *self.wait, *self.ready, *self.scores)))

        self.l = visual.Reference(path, self.key) if visual_l else None
        self.schema = visual.SCHEMA if self.l else SCHEMA
        if self.l:
            self.identity = digest((self.identity + self.l.identity).encode())

    def sample(self, image):
        data = features(image)
        return (*data, visual.strip(image)) if self.l else data

    def observe(self, f):
        grid, header, score, staff = f[:4]
        zero = mae(score, self.ready[2])
        hit = min(mae(score, s) for s in self.scores)
        # Separate header shape from the background. A fixed dim layer can
        # have the exact header, but never pass the fade sequence.
        ink = header.min(axis=2) > 145
        reference = self.wait[1].min(axis=2) > 145
        waiting = np.count_nonzero(ink & reference) > .60 * max(1, np.count_nonzero(ink | reference))
        light = float(grid[:20].mean() / max(self.select[0][:20].mean(), 1.0))
        midpoint = mae(grid, self.wait[0]) < 9 and mae(header, self.wait[1]) < 13
        # Left score frame excluding the animated gauge, plus static music background.
        chart = mae(grid[19:24, :9], self.ready[0][19:24, :9]) < 12 and \
            mae(grid[:17], self.ready[0][:17]) < 16
        return {"center": self.l.center(f[4]) if self.l and chart and len(f) == 5 else None,
                "selected": mae(grid, self.select[0]) < 10,
                "wait": waiting, "light": light, "midpoint": midpoint, "chart": chart,
                "score": "zero" if zero < 6 and zero + 1 < hit else
                         "hit" if hit < 6 and hit + 1 < zero else "unknown",
                "staff": staff}


def mono(pcm):
    return np.frombuffer(pcm, "<i2").reshape(-1, 2).mean(axis=1)


def predict(pcm, intro):
    """Scheduling hint only: SR01's first several seconds are nearly silent.

    The low-level ADP1 residual survives linear gain. Require two unique
    identical sign segments, then confirm independently in the loud music.
    """
    signal = np.sign(np.frombuffer(pcm, "<i2")).astype("i1").tobytes()
    ref = np.sign(np.frombuffer(intro, "<i2")).astype("i1").tobytes()
    offsets = []
    for quarter in (28, 29):
        i = quarter * RATE // 2  # 7 and 7.25 seconds, stereo
        block = ref[i:i+11024]
        if len(block) != 11024 or len(set(block)) < 2:
            return None
        k = signal.find(block)
        if k < i or k % 2 or k != signal.rfind(block):
            return None
        offsets.append((k - i) // 2)
    return offsets[0] if offsets[0] == offsets[1] else None


def locate(pcm, intro):
    """Normalized correlation of two independent 0.5 s spans; never equate loudness with SR01."""
    x = mono(pcm)
    ref = mono(intro)
    width = RATE // 2
    if len(x) < 12 * RATE or len(ref) < 12 * RATE:
        return None
    energy = np.r_[0., np.cumsum(x*x)]
    norm = np.sqrt(np.maximum(energy[width:] - energy[:-width], 1.))
    n = 1 << (len(x) + width - 1).bit_length()
    spectrum = np.fft.rfft(x, n)
    starts = []
    for offset in (RATE * 21 // 2, RATE * 23 // 2):
        y = ref[offset:offset + width]
        scale = np.sqrt((y*y).sum())
        require(scale > 20 * np.sqrt(width), "silent_reference")
        corr = np.fft.irfft(spectrum * np.fft.rfft(y, n).conj(), n)[:len(norm)] / (scale * norm)
        i = int(corr.argmax())
        if corr[i] < .78:
            return None
        corr[max(0, i - RATE // 10):i + RATE // 10] = 0
        if corr.max() > .70:
            return None
        starts.append(i - offset)
    if min(starts) < 0 or abs(starts[1] - starts[0]) > RATE * .005:
        return None
    return int(sum(starts) / 2)


def continuity(pcm, intro, pos):
    """Veto an unreliable late origin; never choose a more convenient clock."""
    tolerance = RATE // 200  # same 5 ms bound as the late waveform anchors
    early = predict(pcm, intro)
    issues = []
    if early is None:
        issues.append("missing_early_anchor")
    elif abs(early - pos) > tolerance:
        issues.append("audio_anchor_drift")

    def silent_runs(data, origin):
        # Stereo frames, not a mono mix (opposite phases can sum to zero).
        stereo = np.frombuffer(data, "<i2").reshape(-1, 2)
        silent = (stereo[origin+7*RATE:origin+12*RATE] == 0).all(axis=1)
        edges = np.flatnonzero(np.diff(np.r_[False, silent, False]))
        return [(a, b) for a, b in edges.reshape(-1, 2) if b-a > tolerance]

    authored = silent_runs(intro, 0)
    for a, b in silent_runs(pcm, pos):
        # One contiguous reference interval must explain the whole dropout
        # under a single shift of at most 5 ms. Do not mask it sample by sample.
        if not any(max(-tolerance, x-a) <= min(tolerance, y-b) for x, y in authored):
            issues.append("unmatched_stereo_silence")
            break
    return issues


def _pactl(args, env):
    return subprocess.check_output(["pactl", *args], env=env, timeout=3,
                                   stderr=subprocess.DEVNULL).decode()


def _pipewire_null_sink(env, short_ids):
    """The private PulseAudio shim advertises PipeWire, not module-null-sink.c."""
    names = ("sr_probe", "sr_probe.monitor")
    endpoints = []
    for role, name, index in zip(("sinks", "sources"), names, short_ids):
        listing = json.loads(_pactl(("-f", "json", "list", role), env))
        require(type(listing) is list and len(listing) == 1 and type(listing[0]) is dict,
                "not_private_null_sink")
        row = listing[0]
        require(row.get("name") == name and row.get("driver") == "PipeWire" and
                type(row.get("index")) is int and str(row["index"]) == index and
                row.get("sample_specification") == "float32le 2ch 44100Hz",
                "not_private_null_sink")
        endpoints.append(row)
    sink, source = endpoints
    owner = sink.get("owner_module")
    require(type(owner) is int and 0 <= owner < 0xFFFFFFFF and
            type(source.get("owner_module")) is int and source["owner_module"] == owner and
            sink.get("monitor_source") == names[1] and source.get("monitor_source") == names[0],
            "not_private_null_sink")
    for i, row in enumerate(endpoints):
        props = row.get("properties")
        require(type(props) is dict and props.get("node.name") == names[0] and
                props.get("factory.name") == "support.null-audio-sink" and
                props.get("audio.rate") == "44100" and props.get("pulse.module.id") == str(owner)
                and (props.get("device.class") == "monitor") == (i == 1),
                "not_private_null_sink")
    # The PipeWire Pulse implementation can omit module ids from JSON. The
    # tab-delimited short table carries the exact owner id for attestation.
    modules = [line.split("\t") for line in _pactl(("list", "short", "modules"), env).splitlines()]
    owned = [row for row in modules if row[0] == str(owner)]
    require(len(owned) == 1 and owned[0][1:2] == ["module-null-sink"], "not_private_null_sink")


def monitor(sock):
    require(sock.is_socket() and sock.stat().st_uid == os.getuid() and
            sock.parent.stat().st_mode & 0o077 == 0, "need_private_socket")
    env = dict(os.environ, PULSE_SERVER="unix:" + str(sock), LC_ALL="C")
    endpoints = []
    for kind, name in (("sinks", "sr_probe"), ("sources", "sr_probe.monitor")):
        rows = _pactl(("list", "short", kind), env).splitlines()
        columns = rows[0].split() if len(rows) == 1 else []
        require(len(columns) >= 3 and columns[1] == name, "not_private_null_sink")
        endpoints.append(columns)
    drivers = [row[2] for row in endpoints]
    if drivers == ["PipeWire"] * 2:
        require(all(row[3:6] == ["float32le", "2ch", "44100Hz"] for row in endpoints),
                "not_private_null_sink")
        _pipewire_null_sink(env, [row[0] for row in endpoints])
    else:
        require(drivers == ["module-null-sink.c"] * 2, "not_private_null_sink")
    return subprocess.Popen(["parec", "--device=sr_probe.monitor", "--raw", "--format=s16le",
                             "--rate=44100", "--channels=2", "--latency-msec=20"],
                            env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)


def record(pipe, chunks):
    while len(chunks) < 1200:
        block = pipe.read(882 * 4)
        if len(block) != 882 * 4:
            return
        chunks.append((clock(), block))


def audio_start(chunks, intro):
    pos = predict(b"".join(block for _, block in chunks), intro)
    if pos is None:
        return None
    # Receipt-time estimate; high scheduling jitter invalidates the key test.
    stamps = np.array([t for t, _ in chunks]) - .020 * np.arange(1, len(chunks) + 1)
    return float(np.median(stamps) + pos / RATE)


def capture(host, profile, trial, dest, sock):
    require(host.driver == "x11" and host.role in ROLES and trial in TRIALS, "wrong_host")
    host.check()
    require(profile.observe(features(host.grab()))["selected"], "wrong_song_select")
    dest.mkdir(mode=0o700, parents=True, exist_ok=False)
    chunks, frames = [], []
    proc = monitor(sock)
    worker = threading.Thread(target=record, args=(proc.stdout, chunks), daemon=True)
    worker.start()
    try:
        deadline = clock() + 4
        while len(chunks) < 25 and clock() < deadline:
            time.sleep(.02)
        require(len(chunks) >= 25, "monitor_unavailable")
        first = host.grab()
        require(profile.observe(features(first))["selected"], "selection_changed")
        first.save(dest / "select.png")
        host.click(PLAY)
        release = clock()
        approach = visual.Approach()
        start, key, check_at = None, None, release + 7.25
        key_done = None
        while clock() < (start + 12.55 if start else release + 22):
            t = clock()
            if start is None and t >= check_at:
                start = audio_start(chunks[:], profile.intro)
                check_at = clock() + .20
                require(start is None or start >= release - .05, "track_already_playing")
            if (not profile.l and trial == "hit" and start is not None and key is None
                    and clock() >= start + TARGET - .02):
                host.check()
                require(profile.observe(features(host.grab()))["chart"], "key_target_not_chart")
                key = clock()
                require(abs(key - start - TARGET) <= .075, "key_deadline_missed")
                host.command("key", "--delay", "24", profile.key)
                key_done = clock()
            grab_start = clock()
            image = host.grab()
            stamp = clock() - release
            data = profile.sample(image)
            if profile.l and approach.step(stamp, profile.observe(data)) and trial == "hit":
                host.check()
                # Drop stale visual opportunities instead of firing on a timer.
                if clock() - grab_start <= .045:
                    key = clock()
                    host.command("key", "--delay", "24", "l")
                    key_done = clock()
            raw = b"".join(a.astype("u1").tobytes() for a in data)
            (dest / ("%04d.bin" % len(frames))).write_bytes(raw)
            frames.append([stamp, digest(raw)])
            require(len(frames) <= 900, "capture_limit")
            time.sleep(max(.001, .032 - (clock() - t)))
        host.check()
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
        worker.join(1)
    pcm = b"".join(block for _, block in chunks)
    (dest / "monitor.pcm").write_bytes(pcm)
    manifest = dict(schema=profile.schema, role=host.role, trial=trial, profile=profile.identity,
                    driver="x11", select=digest((dest / "select.png").read_bytes()), play=PLAY,
                    key=None if key is None else [key - release, profile.key],
                    key_command_done=None if key_done is None else key_done - release,
                    frames=frames, audio=digest(pcm), blocks=[t - release for t, _ in chunks])
    (dest / "run.json").write_text(json.dumps(manifest, allow_nan=False))


def judge(rows, start, key, trial):
    """Evidence only: visible staff motion, NOT the engine's hidden chart clock."""
    issues = []
    waits = [t for t, f in rows if f["wait"]]
    chart = [(t, f) for t, f in rows if f["chart"]]
    if not waits or (chart and waits[0] >= chart[0][0]):
        issues.append("missing_loading_before_chart")
    else:
        before_chart = [f for t, f in rows if f["wait"] and (not chart or t < chart[0][0])]
        mid = next((i for i, f in enumerate(before_chart)
                    if f["midpoint"] and .30 <= f["light"] <= .55), None)
        if mid is None or not any(f["light"] < .06 for f in before_chart[mid + 1:]):
            issues.append("missing_loading_fade_to_black")
    if not chart:
        issues.append("no_chart")
    if start is None:
        return dict(status="NOT_RUN", reason="unidentified_track", issues=issues)
    target = start + TARGET
    if rows[-1][0] < target + .4:
        return dict(status="NOT_RUN", reason="short_trace", issues=issues)
    if trial == "hit" and (key is None or abs(key - target) > .075):
        return dict(status="NOT_RUN", reason="key_timing", issues=issues)
    require(trial == "hit" or key is None, "input_in_control")
    moving = []
    for (t0, a), (t, b) in zip(chart, chart[1:]):
        delta = np.count_nonzero(np.abs(a["staff"] - b["staff"]).max(axis=2) > 32)
        if .005 < t - t0 < .15 and 14 < delta < 2500:
            moving.append(t)
    if len(moving) < 3:
        issues.append("no_visible_staff_motion")
    elif moving[2] < start - .10:
        issues.append("staff_motion_before_track")
    before = key if key is not None else target
    if not any(before - .3 <= t < before and f["score"] == "zero" for t, f in chart):
        issues.append("no_zero_score_before_target")
    if any(t < before and f["score"] == "hit" for t, f in chart):
        issues.append("premature_score")
    after = [f["score"] for t, f in chart if before + .08 < t < before + .45]
    expected = "hit" if trial == "hit" else "zero"
    if after.count(expected) < 2 or any(s not in (expected, "unknown") for s in after):
        issues.append("first_key_not_accepted" if trial == "hit" else "control_score_changed")
    return dict(status="FAIL" if issues else "PASS", issues=issues, wait_frames=len(waits),
                first_motion=moving[0] if moving else None, audio_start=start,
                post_key_score_samples={s: after.count(s) for s in ("zero", "hit", "unknown")},
                key_offset_ms=None if key is None else round((key-target)*1000, 2))


def command_span_ms(m):
    """Only the caller-side subprocess interval, never a game delivery time."""
    end = m.get("key_command_done")
    if end is None:
        return None
    key = m.get("key")
    require(key is not None and type(end) in (float, int) and np.isfinite(end)
            and 0 < end - key[0] <= 2.1, "bad_key_command_interval")
    return round((end - key[0]) * 1000, 2)


def inspect(src, role, trial, profile):
    manifest = src / "run.json"
    require(manifest.stat().st_size < 180000, "large_manifest")
    m = json.loads(manifest.read_text())
    require((m["schema"], m["role"], m["trial"], m["profile"], m["driver"], m["play"]) ==
            (profile.schema, role, trial, profile.identity, "x11", list(PLAY)), "wrong_route")
    sel = src / "select.png"
    require(profile.observe(features(read_image(sel)))["selected"] and
            digest(sel.read_bytes()) == m["select"], "invalid_selection")
    key = m["key"]
    if key is not None:
        require(len(key) == 2 and key[1] == profile.key and np.isfinite(key[0]), "wrong_key")
    times = m["blocks"]
    path = src / "monitor.pcm"
    require(25 <= len(times) <= 1200 and path.stat().st_size == len(times)*882*4 and
            np.all(np.diff(times) > 0) and times[0] < -.3, "invalid_pcm_clock")
    pcm = path.read_bytes()
    require(digest(pcm) == m["audio"], "pcm_digest")
    offsets = np.asarray(times) - .020 * np.arange(1, len(times)+1)
    require(np.max(np.abs(offsets - np.median(offsets))) < .075, "pcm_clock_jitter")
    pos = locate(pcm, profile.intro)
    start = None if pos is None else float(np.median(offsets) + pos/RATE)
    require(start is None or start >= -.05, "preexisting_track")
    require(2 <= len(m["frames"]) <= 900, "bad_frame_count")
    rows = []
    shapes = [a.shape for a in profile.select]
    if profile.l:
        shapes.append(visual.SHAPE)
    ends = np.cumsum([np.prod(s) for s in shapes])
    for i, (t, sha) in enumerate(m["frames"]):
        require(np.isfinite(t) and 0 <= t < 24 and
                (0 < t - rows[-1][0] < .35 if rows else t < .10), "frame_gap")
        frame = src / ("%04d.bin" % i)
        require(frame.stat().st_size == ends[-1], "frame_size")
        raw = frame.read_bytes()
        require(digest(raw) == sha, "frame_digest")
        parts = np.split(np.frombuffer(raw, dtype="u1").astype(np.int16), ends[:-1])
        rows.append((t, profile.observe([p.reshape(s) for p, s in zip(parts, shapes)])))
    require(times[-1] >= rows[-1][0] - .1, "truncated_monitor")
    dispatch = key[0] if key is not None else None
    issues = continuity(pcm, profile.intro, pos) if pos is not None else []
    if issues:
        start = None
        strict = dict(status="ENVIRONMENT_BLOCKED", reason="unreliable_audio_timeline",
                      issues=issues)
    else:
        strict = judge(rows, start, dispatch, trial)
    strict["key_command_ms"] = command_span_ms(m)
    if profile.l:
        report = visual.assess(rows, dispatch, trial, strict)
        report["status"] = strict["status"] if issues or report["visual"] == "PASS" else "FAIL"
        report["first_motion"] = strict.get("first_motion")
        report["audio_start"] = start
        report["audio_offset_ms"] = (round((dispatch-start-TARGET)*1000, 2)
                                     if start is not None and dispatch is not None else None)
        report["key_command_ms"] = strict["key_command_ms"]
        report["strict_post_key_score_samples"] = strict.get("post_key_score_samples")
        return report
    return strict


def compare(root, profile):
    results = {}
    for role in ROLES:
        results[role] = {}
        for trial in TRIALS:
            src = root / role / trial
            try:
                results[role][trial] = (inspect(src, role, trial, profile)
                                        if (src / "run.json").is_file() else {"status": "NOT_RUN"})
            except (OSError, ValueError, TypeError, KeyError, IndexError, OverflowError):
                results[role][trial] = {"status": "ENVIRONMENT_BLOCKED"}
    status = {role: {r["status"] for r in trials.values()} for role, trials in results.items()}
    motion_delta = {}
    if any("ENVIRONMENT_BLOCKED" in s for s in status.values()) or "FAIL" in status["original"]:
        outcome = "ENVIRONMENT_BLOCKED"
    elif status["original"] != {"PASS"}:
        outcome = "NOT_RUN"
    elif "FAIL" in status["port"]:
        outcome = "FAIL"
    elif status["port"] == {"PASS"}:
        for trial in TRIALS:
            a, b = (results[role][trial] for role in ROLES)
            motion_delta[trial] = round(1000*((b["first_motion"] - b["audio_start"]) -
                                             (a["first_motion"] - a["audio_start"])), 1)
        outcome = "FAIL" if any(abs(ms) > 250 for ms in motion_delta.values()) else "PASS"
    else:
        outcome = "NOT_RUN"
    report = dict(status=outcome, trials=results, visible_motion_delta_ms=motion_delta,
                  internal_clock="NOT_RUN", replay_in_same_process="NOT_RUN")
    if profile.l:
        evidence = {role: {r.get("visual", "NOT_RUN") for r in trials.values()}
                    for role, trials in results.items()}
        report["visual_pair"] = ("ENVIRONMENT_BLOCKED" if "FAIL" in evidence["original"] else
                                 "NOT_RUN" if evidence["original"] != {"PASS"} else
                                 "FAIL" if "FAIL" in evidence["port"] else
                                 "PASS" if evidence["port"] == {"PASS"} else "NOT_RUN")
    return report


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--profile", type=Path, required=True)
    parser.add_argument("--visual-l", action="store_true")
    commands = parser.add_subparsers(dest="operation", required=True)
    commands.add_parser("compare")
    c = commands.add_parser("capture")
    c.add_argument("role", choices=ROLES)
    c.add_argument("trial", choices=TRIALS)
    c.add_argument("--display", required=True)
    c.add_argument("--window", type=lambda s: int(s, 0), required=True)
    c.add_argument("--depth", type=int, choices=(16, 24), required=True)
    c.add_argument("--socket", type=Path, required=True)
    args = parser.parse_args()
    os.umask(0o077)
    try:
        root = private(args.root)
        profile = Profile(private(args.profile), args.visual_l)
        if args.operation == "capture":
            host = Window(args.display, args.window, args.depth, args.role)
            capture(host, profile, args.trial, root / args.role / args.trial, private(args.socket))
            report = {"status": "RECORDED"}
        else:
            report = compare(root, profile)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError, wave.Error, EOFError):
        report = {"status": "ENVIRONMENT_BLOCKED"}
    print(json.dumps(report, allow_nan=False))
    return {"PASS": 0, "RECORDED": 0, "FAIL": 1}.get(report["status"], 2)


if __name__ == "__main__":
    raise SystemExit(main())
