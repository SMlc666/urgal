#!/usr/bin/env python3
"""Private Start → visible first wait. See OPENING_PAIR.md for scope and fixtures."""
import argparse
import json
from pathlib import Path
import re
import secrets
import subprocess
import time

from PIL import ImageChops, ImageStat

import port_preflight
from option_pair import ROLES, Window, digest, distance, grid, private, read_image, require

START = (80, 48)
STEP_NS = 100_000_000
SAMPLES = 220
PREPARE_MAX_NS = 5_000_000_000
# Avoid the software cursor (80,48), HUD, lettering and book.
ART = [40 * y + x for y in range(6, 26) if y not in (14, 15, 16) for x in range(40)]
TILES = [(x, y, x + 140, y + 100) for y in (90, 190, 290) for x in (40, 180, 320, 460)]
STAGES = ("rain", "letter", "pause")
TEXT_BOOK_RULES = (((100, 234, 300, 263), 75), ((300, 234, 518, 263), 75),
                   ((520, 238, 540, 262), 40))
HUD_BOXES = ((0, 0, 76, 42), (555, 0, 640, 42))


def bright(im, rect):
    return sum(im.crop(rect).histogram()[220:])


def text_and_book(im):
    return all(bright(im, rect) >= minimum for rect, minimum in TEXT_BOOK_RULES)


class References:
    def __init__(self, title, pause):
        self.ids = [digest(x.tobytes()) for x in (title, pause)]
        self.title = grid(title)
        self.pause = grid(pause)
        require(ImageStat.Stat(title.convert("L")).stddev[0] > 12, "flat_title")
        require(text_and_book(pause.convert("L")) and
                sum(self.pause[i][0] - self.pause[i][2] > 30 for i in ART) > len(ART) // 3
                and ImageStat.Stat(pause.convert("L")).stddev[0] > 10, "invalid_pause_reference")

    def check_title(self, im):
        require(sum(distance(a, b) <= 30 for a, b in zip(self.title, grid(im))) >= 1140,
                "not_title")

    def observe(self, image):
        pix = grid(image)
        lum = image.convert("L")
        hud = tuple(bright(lum, rect) for rect in HUD_BOXES)
        if sum(max(pix[i]) - min(pix[i]) <= 12 for i in ART) > .95 * len(ART):
            if ImageStat.Stat(lum.crop((40, 90, 600, 390))).stddev[0] > 10 and min(hud) > 60:
                return "rain", pix, lum
        # Undimmed letter precedes the half-brightness novel overlay. Allow
        # RGB565 rounding, but not a flat/fabricated brown panel.
        for scale in (2, 1):
            matches = sum(distance(pix[i], tuple(scale * c for c in self.pause[i])) <= 20
                          for i in ART)
            if matches >= .92 * len(ART):
                require(max(hud) < 35, "letter.calendar")
                if scale == 2:
                    return "letter", pix, lum
                if text_and_book(lum):
                    return "pause", pix, lum
                return "reveal", pix, lum
        return "transition", pix, lum


def rain_moves(a, b):
    delta = ImageChops.difference(a, b)
    # Reject both sparse cursor changes and whole-field fades/noise.
    counts = [sum(delta.crop(tile).histogram()[16:]) for tile in TILES]
    return sum(12 <= n <= 1800 for n in counts) >= 4 and sum(counts) < 18000


def stable_span(stamps):
    return len(stamps) >= 4 and stamps[-1] - stamps[0] >= 500_000_000


def measure(samples, refs, *, first_wait_only=False):
    times = {}
    pages = {}
    bounds = {}
    last = None
    previous = None
    previous_ns = 0
    motion = 0
    order = ("rain", "letter", "reveal", "pause")
    first_wait_complete = False
    for ns, image in samples:
        # Keep consuming the stream: inspect() authenticates every frame
        # against its manifest, even after scoring the requested prefix.
        if first_wait_complete:
            continue
        stage, pix, lum = refs.observe(image)
        if stage in STAGES and stage not in bounds:
            bounds[stage] = [round(previous_ns / 1e6, 1), round(ns / 1e6, 1)]
        previous_ns = ns
        if stage == "transition":
            require(last != "pause", "pause.lost")
            previous = None
            continue
        if last:
            require(order.index(stage) >= order.index(last), "wrong_order")
        if stage == "rain" and previous is not None:
            motion += int(rain_moves(previous, lum))
        if stage in STAGES:
            times.setdefault(stage, []).append(ns)
            pages[stage] = pix
        previous, last = lum, stage
        if first_wait_only and stage == "pause" and stable_span(times["pause"]):
            first_wait_complete = True
    for stage in STAGES:
        require(stage in times, stage + ".missing")
        stamps = times[stage]
        require(stable_span(stamps), stage + ".too_short")
    require(motion >= 3, "rain.static")
    return dict(ms={k: round(v[0] / STEP_NS) * 100 for k, v in times.items()},
                bounds_ms=bounds, motion=motion, pages=pages,
                spans_ns={stage: (stamps[0], stamps[-1]) for stage, stamps in times.items()})


def capture(host, role, refs, out, escape=False, project=None, seal_guard=None,
            title_guard=None, prepare_press=None, acquire_title=None):
    ready = port_preflight.check(project) if role == "port" else None
    out = private(out)
    out.mkdir(mode=0o700, exist_ok=False)
    doc = dict(version=2 if prepare_press is not None else 1,
               run=secrets.token_hex(12), driver=host.driver, role=role,
               references=refs.ids, events=[], complete=False, preflight=ready)
    # On a 2-vCPU Xvfb host, synchronous PNG encoding can take longer than
    # one sample period. Keep at most 222 RGB buffers (~196 MiB) and encode
    # only after input and observation have completed, including failed runs.
    pending = {}
    start = time.monotonic_ns()

    def clock():
        return time.monotonic_ns() - start

    def bind_frame(image, stamp):
        raw = image.tobytes()
        key = digest(raw)
        pending.setdefault(key, raw)
        return dict(ns=stamp, sha256=key)

    def read_frame(stamp):
        host.check()
        image = host.grab().convert("RGB")
        return image, stamp()

    def frame():
        image, ns = read_frame(clock)
        doc["events"].append(bind_frame(image, ns))
        return image

    try:
        if acquire_title is None:
            title = frame()
        else:
            title, start = acquire_title(lambda: read_frame(time.monotonic_ns), refs.check_title)
            # Express all evidence in the accepted fresh frame's clock domain.
            # Earlier failed observations were neither bound nor acted upon.
            doc["events"].append(bind_frame(title, 0))
        refs.check_title(title)
        if title_guard is not None:
            title_guard(title)
        if prepare_press is not None:
            image, stamp = prepare_press(clock)
            neutral = doc["events"][0]["ns"]
            require(type(stamp) is int and 0 < stamp - neutral <= PREPARE_MAX_NS,
                    "prepare_press_clock")
            require(image.size == (640, 480), "prepare_press_invalid")
            doc["pre_press"] = bind_frame(image.convert("RGB"), stamp)
        host.click(START)
        release = time.monotonic_ns()
        doc["events"].append(dict(ns=release - start, release=list(START)))
        for i in range(SAMPLES):
            time.sleep(max(0, (release + i * STEP_NS - time.monotonic_ns()) / 1e9))
            frame()
        host.check()
        if seal_guard is not None:
            seal_guard()
        doc["complete"] = True
    finally:
        from PIL import Image
        for name, raw in pending.items():
            path = out / (name + ".png")
            with path.open("xb") as f:
                Image.frombytes("RGB", (640, 480), raw).save(f, format="PNG", compress_level=1)
            path.chmod(0o400)
        file = out / "manifest.json"
        with file.open("x") as f:
            json.dump(doc, f)
        file.chmod(0o400)
    if escape:
        from opening_escape import capture_escape
        capture_escape(host, out, refs, doc["run"])


def inspect(path, role, refs, analyze=measure, *, manifest_version=1):
    path = private(path)
    file = path / "manifest.json"
    require(not file.is_symlink() and file.stat().st_size <= 65536, "bad_manifest")
    doc = json.loads(file.read_bytes())
    require(manifest_version in (1, 2) and type(doc["version"]) is int
            and doc["version"] == manifest_version and doc["driver"] == "x11" and doc["role"] == role
            and doc["references"] == refs.ids and re.fullmatch("[a-f0-9]{24}", doc["run"])
            and doc["complete"] is True, "bad_run")
    if role == "port":
        require(doc.get("preflight") == {"cp932": port_preflight.CP932, "fontconfig_ja": True},
                "port.unverified_environment")
    rows = doc["events"]
    require(isinstance(rows, list) and len(rows) == SAMPLES + 2, "bad_length")
    pre_press = None
    if manifest_version == 2:
        require(set(doc) == {"version", "run", "driver", "role", "references", "events",
                             "complete", "preflight", "pre_press"}, "bad_run")
        pre_press = doc["pre_press"]
        require(type(pre_press) is dict and set(pre_press) == {"ns", "sha256"}, "prepare_press_invalid")
    else:
        require("pre_press" not in doc, "bad_run")
    previous = -1
    for idx, row in enumerate(rows):
        if idx == 1 and pre_press is not None:
            sample = pre_press["ns"]
            require(type(sample) is int and 0 < sample - previous <= PREPARE_MAX_NS, "prepare_press_clock")
            previous = sample
        ns = row["ns"]
        require(type(ns) is int and ns > previous and ns - previous <= 500_000_000, "clock_gap")
        previous = ns
    require(rows[1] == dict(ns=rows[1]["ns"], release=list(START)), "wrong_input")
    release = rows[1]["ns"]
    require(abs(rows[-1]["ns"] - release - (SAMPLES - 1) * STEP_NS) <= 500_000_000,
            "clock_duration")

    def frame(row):
        name = row["sha256"]
        require(set(row) == {"sha256", "ns"} and re.fullmatch("[a-f0-9]{64}", name), "bad_frame")
        image = read_image(path / (name + ".png"))
        require(digest(image.tobytes()) == name, "changed_frame")
        return image

    title = frame(rows[0])
    refs.check_title(title)
    if pre_press is not None:
        pressed = frame(pre_press)
        if role == "original":
            import sr_accept
            require(sr_accept.classify(title)[0] == "neutral", "prepare_press_title")
            require(sr_accept.classify(pressed)[0] == "hover", "original.start_hover_unverified")
    result = analyze(((r["ns"] - release, frame(r)) for r in rows[2:]), refs)
    return doc["run"], result


def compare(root, refs, escape=False, *, manifest_version=1, first_wait_only=False):
    def score(samples, refs):
        return measure(samples, refs, first_wait_only=first_wait_only)

    runs = []
    for role in ROLES:
        if not (root / role).exists():
            return dict(status="NOT_RUN", side=role)
        try:
            runs.append(inspect(root / role, role, refs, analyze=score, manifest_version=manifest_version))
        except (ValueError, TypeError, KeyError, IndexError, OSError, RecursionError) as exc:
            why = str(exc) if type(exc) is ValueError and re.fullmatch("[a-z_.]+", str(exc)) else "bad_run"
            semantic = why.startswith(("rain.", "letter.", "pause.")) or why == "wrong_order"
            return dict(status="FAIL" if role == "port" and semantic else "ENVIRONMENT_BLOCKED",
                        side=role, first=why)
    if runs[0][0] == runs[1][0]:
        return dict(status="ENVIRONMENT_BLOCKED", first="same_run")
    left, right = (r[1] for r in runs)
    failures = []
    delta_bounds = {}
    for stage in STAGES:
        a, b = (r["pages"][stage] for r in (left, right))
        if sum(distance(a[i], b[i]) > 24 for i in ART) > .05 * len(ART):
            failures.append(stage + ".art")
        if stage == "rain":
            for y in (0, 28):
                band = [40 * row + x for row in (y, y + 1) for x in range(7, 33)]
                if sum(distance(a[i], b[i]) > 24 for i in band) > .10 * len(band):
                    failures.append("rain." + ("top" if not y else "bottom"))
        if abs(left["ms"][stage] - right["ms"][stage]) > 500:
            failures.append(stage + ".timing")
        lo, hi = left["bounds_ms"][stage]
        other_lo, other_hi = right["bounds_ms"][stage]
        delta_bounds[stage] = [round(other_lo - hi, 1), round(other_hi - lo, 1)]
    extra = {}
    if escape:
        from opening_escape import inspect_escape
        scores = []
        for role, (run, _) in zip(ROLES, runs):
            try:
                scores.append(inspect_escape(private(root / role), refs, run))
            except (ValueError, TypeError, KeyError, IndexError, OSError, RecursionError) as exc:
                if role == "port" and type(exc) is ValueError and str(exc) == "missing_slide":
                    return dict(status="FAIL", side=role, first="escape.missing_slide")
                return dict(status="ENVIRONMENT_BLOCKED", side=role, first="escape.invalid")
        if abs(scores[0]["background_ratio"] - scores[1]["background_ratio"]) > .08:
            failures.append("escape.shade")
        extra["escape"] = scores
    return dict(status="FAIL" if failures else "PASS", differences=failures, **extra,
                observed_ms=[left["ms"], right["ms"]], motion_pairs=[left["motion"], right["motion"]],
                sample_bounds_ms=[left["bounds_ms"], right["bounds_ms"]], delta_bounds_ms=delta_bounds)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--title", type=Path, required=True)
    parser.add_argument("--pause", type=Path, required=True)
    parser.add_argument("--escape", action="store_true")
    sub = parser.add_subparsers(dest="command", required=True)
    live = sub.add_parser("capture")
    live.add_argument("role", choices=ROLES)
    live.add_argument("--display", required=True)
    live.add_argument("--window", type=lambda s: int(s, 0), required=True)
    live.add_argument("--depth", choices=[16, 24], type=int, required=True)
    live.add_argument("--project", type=Path, help="actual unpacked Godot project for port capture")
    live.add_argument("--out", type=Path, required=True)
    sub.add_parser("compare").add_argument("root", type=Path)
    args = parser.parse_args()
    try:
        refs = References(*(read_image(private(p)) for p in (args.title, args.pause)))
        if args.command == "capture":
            host = Window(args.display, args.window, args.depth, args.role)
            capture(host, args.role, refs, args.out, args.escape, args.project)
            print(json.dumps(dict(status="RECORDED")))
            return 0
        result = compare(args.root, refs, args.escape)
        print(json.dumps(result))
        return {"PASS": 0, "FAIL": 1}.get(result["status"], 2)
    except (ValueError, OSError, RuntimeError, ImportError, subprocess.SubprocessError) as exc:
        why = str(exc) if type(exc) is ValueError and re.fullmatch("port[.][a-z0-9_]+", str(exc)) else "capture_environment"
        print(json.dumps(dict(status="ENVIRONMENT_BLOCKED", first=why)))
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
