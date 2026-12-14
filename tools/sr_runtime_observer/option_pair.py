#!/usr/bin/env python3
"""Private, non-invasive Title → Option → Title roundtrip. See README.md."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import time

from PIL import Image, ImageGrab

# A private remote capture host may hold only a copy of these tools.
HERE = Path(__file__).resolve().parent
ROOT = next((p for p in HERE.parents if ((p / ".git").is_file() or (p / ".git/HEAD").is_file()) or
             (p / "project.godot").is_file()), HERE)
SIZE = (640, 480)
LIMIT = 360
ROUTE = (("open", (72, 322)), ("close", (599, 438)))
ROLES = ("original", "port")


def require(ok, why):
    if not ok:
        raise ValueError(why)


def digest(blob):
    return hashlib.sha256(blob).hexdigest()


def private(path):
    path = Path(path).resolve()
    require(not path.is_relative_to(ROOT) and not any(((p / ".git").is_file() or (p / ".git/HEAD").is_file())
            for p in (path, *path.parents)), "private_files_only")
    return path


def read_image(path):
    require(not path.is_symlink() and path.is_file() and path.stat().st_size <= 2_000_000,
            "invalid_image_file")
    data = path.read_bytes()
    with Image.open(io.BytesIO(data)) as image:
        require(image.format == "PNG" and image.size == SIZE and image.mode in ("RGB", "RGBA")
                and not getattr(image, "is_animated", False), "invalid_image_format")
        if image.mode == "RGBA":
            require(image.getextrema()[3] == (255, 255), "transparent_reference")
        return image.convert("RGB")


def grid(image):
    require(image.size == SIZE, "wrong_geometry")
    sample = image.convert("RGB").resize((40, 30), Image.Resampling.BOX)
    return list(zip(*[iter(sample.tobytes())] * 3))


def distance(a, b):
    return max(abs(i - j) for i, j in zip(a, b))


class References:
    """Exclude low-contrast cells. Mixed pixels alone cannot certify a wipe."""
    def __init__(self, title, config):
        self.assets = [read_image(private(p)) for p in (title, config)]
        self.ids = [digest(im.tobytes()) for im in self.assets]
        left, right = map(grid, self.assets)
        self.cells = [(i, a, b) for i, (a, b) in enumerate(zip(left, right))
                      if distance(a, b) >= 80]
        require(len(self.cells) >= 200, "indistinct_reference_pages")

    def observe(self, image, reverse):
        pix = grid(image)
        # 0 = source, 1 = destination, ? = neither, including edge blending.
        mask = []
        for i, a, b in self.cells:
            src, dst = (b, a) if reverse else (a, b)
            mask.append("0" if distance(pix[i], src) <= 36 else
                        "1" if distance(pix[i], dst) <= 36 else "?")
        n = len(mask)
        before, after = mask.count("0") / n, mask.count("1") / n
        if before >= .93:
            stage = "source"
        elif after >= .93:
            stage = "target"
        elif min(before, after) >= .08 and before + after >= .72:
            stage = "wipe"
        else:
            stage = "unknown"
        return stage, after, "".join(mask)


def take(host, refs, role, out, timeout=4.0):
    """Drive real inputs from observed pages; never signal VM completion."""
    require(role in ROLES and 0 < timeout <= 10, "bad_capture_settings")
    out = private(out)
    out.mkdir(mode=0o700, parents=False, exist_ok=False)
    doc = dict(version=1, role=role, driver=host.driver, run=secrets.token_hex(12),
               references=refs.ids, events=[])
    rows = doc["events"]
    start = time.monotonic_ns()
    # Encoding high-entropy real pages inline can consume multiple ticks per
    # sample. Bound raw unique RGB frames (~113 MiB), encode after both inputs.
    pending = {}

    def record(kind, **fields):
        rows.append(dict(kind=kind, ns=time.monotonic_ns() - start, **fields))

    def capture(reverse, kind="frame"):
        require(len(rows) < LIMIT, "capture_limit")
        image = host.grab().convert("RGB")
        raw = image.tobytes()
        name = digest(raw)
        require(name in pending or len(pending) < 128, "unique_frame_limit")
        pending.setdefault(name, raw)
        record(kind, sha256=name)
        return refs.observe(image, reverse)[0]

    # Saving a partial run makes a lost focus, timeout or direct jump auditable.
    try:
        for idx, (action, point) in enumerate(ROUTE):
            host.check()
            require(capture(idx) == "source", "unverified_source_" + action)
            host.click(point)
            record("release", action=action, xy=list(point))
            stop = time.monotonic() + timeout
            stable = 0
            while time.monotonic() < stop:
                stage = capture(idx)
                stable = stable + 1 if stage == "target" else 0
                if stable >= 2:
                    break
                time.sleep(.005)
            host.check()
            require(stable >= 2, "target_timeout_" + action)
            if not idx and isinstance(host, Window):
                # The visual mask saturates before the transition releases
                # input. Keep observing Config instead of clicking through it.
                # The subsequent successful return proves Exit was accepted;
                # this guard is not a measurement of the first interactive tick.
                until = time.monotonic() + .7
                while time.monotonic() < until:
                    time.sleep(.025)
                    require(capture(idx, "hold") == "target", "config_lost_during_hold")
        doc["complete"] = True
    finally:
        doc.setdefault("complete", False)
        for name, raw in pending.items():
            file = out / (name + ".png")
            with file.open("xb") as f:
                Image.frombytes("RGB", SIZE, raw).save(f, format="PNG", compress_level=1)
            file.chmod(0o400)
        with (out / "manifest.json").open("x") as f:
            json.dump(doc, f, separators=(",", ":"))
        (out / "manifest.json").chmod(0o400)
    return doc["run"]


class Window:
    """A dedicated local Xvfb only. Never focus another window or type text."""
    driver = "x11"

    def __init__(self, display, xid, depth, role):
        require(re.fullmatch(r":[1-9][0-9]{0,4}", display) and xid > 1, "bad_target")
        self.display, self.xid, self.depth, self.role = display, xid, depth, role
        self.env = dict(os.environ, DISPLAY=display, LC_ALL="C")
        pid = int(Path("/tmp/.X" + display[1:] + "-lock").read_text())
        require(Path(f"/proc/{pid}/exe").resolve().name == "Xvfb", "not_test_xvfb")
        require(self.command("getdisplaygeometry") == "640 480", "not_test_geometry")
        self.check()

    def command(self, *args):
        return subprocess.check_output(["xdotool", *args], env=self.env,
                                       stderr=subprocess.DEVNULL, timeout=2).decode("ascii").strip()

    def check(self):
        focus = self.command("getwindowfocus", "-f")
        if self.role == "original" and focus == "1":
            from sr_accept import fullscreen_window
            require(fullscreen_window(self.env) == self.xid, "wrong_fullscreen_target")
        else:
            require(focus == str(self.xid), "wrong_focus")
        pos = dict(line.split("=", 1) for line in
                   self.command("getwindowgeometry", "--shell", str(self.xid)).splitlines())
        require([pos[k] for k in ("X", "Y", "WIDTH", "HEIGHT")] == ["0", "0", "640", "480"],
                "window_moved")
        return focus == "1"  # Already verified original fullscreen fallback.

    def click(self, point, *, hold=.07):
        self.check()
        self.command("mousemove", *map(str, point))
        self.check()
        try:
            self.command("mousedown", "1")
            time.sleep(hold)
        finally:
            self.command("mouseup", "1")

    def grab(self):
        if self.depth == 16:
            from sr_accept import grab16
            return grab16(self.display, 0, 0, *SIZE)
        return ImageGrab.grab(xdisplay=self.display)


def inspect(src, refs, role):
    src = private(src)
    file = src / "manifest.json"
    require(not file.is_symlink() and file.stat().st_size <= 131072, "bad_manifest")
    doc = json.loads(file.read_bytes())
    require(isinstance(doc, dict) and doc.get("version") == 1 and doc.get("role") == role
            and doc.get("driver") == "x11" and doc.get("references") == refs.ids
            and re.fullmatch("[0-9a-f]{24}", doc.get("run", "")), "wrong_run")
    rows = doc["events"]
    require(isinstance(rows, list) and 0 < len(rows) <= LIMIT, "bad_events")
    last = -1
    for row in rows:
        require(type(row["ns"]) is int and row["ns"] > last, "timestamp_order")
        last = row["ns"]
    cursor = 0

    def frame(kind="frame"):
        nonlocal cursor
        require(cursor < len(rows) and rows[cursor]["kind"] == kind, "missing_frame")
        record = rows[cursor]
        cursor += 1
        name = record["sha256"]
        require(re.fullmatch("[0-9a-f]{64}", name), "invalid_frame_id")
        image = read_image(src / (name + ".png"))
        require(digest(image.tobytes()) == name, "changed_frame")
        return refs.observe(image, idx)

    phases = []
    for idx, (action, point) in enumerate(ROUTE):
        require(frame()[0] == "source", action + ".missing_source")
        require(cursor < len(rows) and rows[cursor]["kind"] == "release"
                and rows[cursor]["action"] == action and rows[cursor]["xy"] == list(point),
                action + ".missing_input")
        release = rows[cursor]["ns"]
        cursor += 1
        mixed, stable, previous, target = [], 0, 0, None
        while cursor < len(rows) and rows[cursor]["kind"] == "frame":
            row = rows[cursor]
            stage, progress, mask = frame()
            if stage == "target":
                if not mixed:
                    raise ValueError(action + ".missing_wipe")
                if stable == 0:
                    target = row["ns"]
                stable += 1
                if stable == 2:
                    break
            elif stage == "wipe":
                require(not stable and progress >= previous - .06, action + ".reordered_wipe")
                mixed.append((progress, mask, cursor - 1))
                previous = max(previous, progress)
            elif stage == "source":
                require(not mixed and not stable, action + ".reverted")
            else:
                require(not stable, action + ".unstable_target")
        require(stable == 2, action + ".missing_target")
        require(len(mixed) >= 2 and mixed[-1][0] - mixed[0][0] >= .15, action + ".insufficient_motion")
        if not idx:
            while cursor < len(rows) and rows[cursor]["kind"] == "hold":
                require(frame("hold")[0] == "target", "open.lost_target")
        phases.append((mixed, round((target - release) / 1e6, 2)))
    require(cursor == len(rows) and doc.get("complete") is True, "partial_or_trailing_run")
    return doc["run"], phases


def compare(original, port, refs):
    runs = []
    for role, path in zip(ROLES, (original, port)):
        try:
            runs.append(inspect(path, refs, role))
        except (OSError, ValueError, KeyError, TypeError, IndexError, RecursionError) as exc:
            code = str(exc) if type(exc) is ValueError and re.fullmatch("[a-z_.]+", str(exc)) else "bad_capture"
            return dict(status="BLOCKED" if role == "original" or code in
                        ("bad_capture", "changed_frame", "wrong_run", "timestamp_order") else "FAIL",
                        side=role, first=code)
    if runs[0][0] == runs[1][0]:
        return dict(status="BLOCKED", first="same_run")
    report = {}
    for idx, (action, _) in enumerate(ROUTE):
        left, right = (x[1][idx] for x in runs)
        report[action] = dict(observed_ms=[left[1], right[1]],
                              wipe_samples=[len(left[0]), len(right[0])])
        # Match by observed destination coverage, not absolute sample number.
        for fraction in (.25, .5, .75):
            a, b = (min(x[0], key=lambda m: abs(m[0] - fraction)) for x in (left, right))
            if abs(a[0] - fraction) > .16 or abs(b[0] - fraction) > .16:
                return dict(status="BLOCKED", first=action + ".sparse_samples", fraction=fraction)
            mismatch = sum(i != j for i, j in zip(a[1], b[1])) / len(a[1])
            if mismatch > .18:
                return dict(status="FAIL", first=action + ".shape", fraction=fraction,
                            frame_rows=[a[2], b[2]], mismatch=round(mismatch, 4))
    return dict(status="PHASES_MATCH", phases=report)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--title", type=Path, required=True)
    parser.add_argument("--config", type=Path, required=True)
    sub = parser.add_subparsers(dest="command", required=True)
    live = sub.add_parser("capture")
    live.add_argument("role", choices=ROLES)
    live.add_argument("--display", required=True)
    live.add_argument("--window", type=lambda s: int(s, 0), required=True)
    live.add_argument("--depth", choices=[16, 24], type=int, required=True)
    live.add_argument("--out", type=Path, required=True)
    check = sub.add_parser("compare")
    check.add_argument("original", type=Path)
    check.add_argument("port", type=Path)
    args = parser.parse_args()
    try:
        refs = References(args.title, args.config)
        if args.command == "capture":
            host = Window(args.display, args.window, args.depth, args.role)
            run = take(host, refs, args.role, args.out)
            print(json.dumps(dict(status="RECORDED", run=run)))
            return 0
        result = compare(args.original, args.port, refs)
        print(json.dumps(result))
        return {"PHASES_MATCH": 0, "FAIL": 1, "BLOCKED": 2}[result["status"]]
    except (OSError, ValueError, RuntimeError, ImportError, subprocess.SubprocessError) as exc:
        print(json.dumps(dict(status="BLOCKED", first=str(exc) if type(exc) is ValueError
                              and re.fullmatch("[a-z_.]+", str(exc)) else "capture_environment")))
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
