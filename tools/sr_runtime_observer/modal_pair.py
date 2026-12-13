#!/usr/bin/env python3
"""Private X11 endpoint witnesses for #53. See MODAL_PAIR.md."""
import argparse
import json
from pathlib import Path
import re
import secrets
import subprocess
import time

from PIL import ImageStat

from option_pair import ROLES, Window, digest, distance, grid, private, read_image, require

# 640x480 SR profile only. A step names its expected post-release observation.
ROUTES = {
    "load_clean": (("open", (72, 73), "empty"), ("row7", (300, 245), "empty"),
                   ("close", (418, 340), "title")),
    "load_seeded": (("open", (72, 73), "occupied"), ("row1", (300, 113), "selected"),
                    ("close", (418, 340), "title"), ("reopen", (72, 73), "occupied"),
                    ("again", (300, 113), "selected"), ("return", (418, 340), "title")),
    "album": (("open", (72, 122), "page1"), ("next", (359, 55), "page2"),
              ("previous", (275, 55), "page1"), ("close", (499, 441), "title")),
}
HOLD_NS = 350_000_000


def album(image, count):
    pixels = image.load()
    for i in range(20):
        x, y = 39 + i % 5 * 114, 73 + i // 5 * 88
        # Check the whole interior too: a dark fill can leave the edge intact.
        inside = image.crop((x + 6, y + 6, x + 100, y + 74)).convert("L")
        require(ImageStat.Stat(inside).mean[0] >= 170, "opaque_slot_%d" % (i + 1))
        edge = sum(min(pixels[x - 1, j][1], pixels[x + 1, j][1]) - pixels[x, j][1] >= 17
                   for j in range(y + 1, y + 79))
        require(edge >= 50 if i < count else edge <= 12, "outline_%d" % (i + 1))


def load(image, reference, stage):
    # SaveLoadScreen outer tint is approximately 50% (160,172,210).
    # Check the retained title on BOTH sides, not just a gray surround.
    current = grid(image)
    for start in (0, 34):
        indices = [40 * y + x for y in range(30) for x in range(start, start + 6)]
        expected = [tuple((v + t) // 2 for v, t in zip(reference[i], (160, 172, 210)))
                    for i in indices]
        require(sum(distance(current[i], e) <= 15 for i, e in zip(indices, expected))
                >= .90 * len(indices), "missing_dim_title")
    require(ImageStat.Stat(image.crop((128, 72, 510, 350)).convert("L")).mean[0] > 185,
            "missing_dialog")
    for row in range(10):
        top = 104 + row * 22
        strip = image.crop((168, top, 450, top + 18))
        red = sum(r - g > 25 for r, g, b in strip.getdata())
        if row == 0 and stage == "selected":
            require(red > 1000, "missing_selection")
        else:
            require(red < 100, "unexpected_selection_%d" % (row + 1))
        # Exclude slot number and pointer; a seeded run must show file text.
        ink = sum(v < 110 for v in strip.crop((32, 0, 120, 18)).convert("L").getdata())
        require(ink >= 15 if row == 0 and stage != "empty" else ink < 15,
                "wrong_fixture_%d" % (row + 1))
    blue = sum(b - r > 18 for r, g, b in image.crop((318, 333, 378, 347)).getdata())
    require(blue > 400 if stage == "selected" else blue < 80, "load_enablement")


def title_grid(title):
    for x in (0, 544):
        margin = title.crop((x, 0, x + 96, 480)).convert("L")
        require(ImageStat.Stat(margin).stddev[0] > 10, "flat_title_reference")
    return grid(title)


def observe(image, reference, stage):
    if stage == "title":
        require(sum(distance(a, b) <= 30 for a, b in zip(grid(image), reference))
                >= .95 * len(reference), "missing_title")
    elif stage in ("page1", "page2"):
        album(image, 20 if stage == "page1" else 16)
    else:
        require(stage in ("empty", "occupied", "selected"), "unknown_stage")
        load(image, reference, stage)


def capture(host, route, role, title, out):
    """No VM calls, forced scene changes, retries of clicks or file operations in game."""
    out = private(out)
    out.mkdir(mode=0o700, exist_ok=False)
    doc = dict(version=1, role=role, route=route, run=secrets.token_hex(12),
               driver=host.driver, title=digest(title.tobytes()), events=[], complete=False)
    reference = title_grid(title)
    start = time.monotonic_ns()

    def record(action, stage):
        host.check()
        image = host.grab().convert("RGB")
        name = digest(image.tobytes())
        doc["events"].append(dict(action=action, stage=stage, ns=time.monotonic_ns() - start,
                                  sha256=name))
        file = out / (name + ".png")
        if not file.exists():
            with file.open("xb") as stream:
                image.save(stream, format="PNG", compress_level=1)
            file.chmod(0o400)
        observe(image, reference, stage)

    try:
        record("begin", "title")
        for action, point, stage in ROUTES[route]:
            host.click(point)
            doc["events"].append(dict(action=action, xy=list(point), ns=time.monotonic_ns() - start))
            # A fixed minimum delay prevents a stale pre-click frame from proving a no-op.
            # Poll transitions, but never retry the input or wait out a wrong selection.
            time.sleep(.40)
            if action not in ("row7", "row1", "again"):
                deadline = time.monotonic() + 4
                while time.monotonic() < deadline:
                    host.check()
                    try:
                        observe(host.grab().convert("RGB"), reference, stage)
                        break
                    except ValueError:
                        time.sleep(.06)
            record(action, stage)
            time.sleep(.40)
            record(action, stage)
        doc["complete"] = True
    finally:
        file = out / "manifest.json"
        with file.open("x") as stream:
            json.dump(doc, stream)
        file.chmod(0o400)


def inspect(src, route, role, title):
    src = private(src)
    file = src / "manifest.json"
    require(not file.is_symlink() and file.stat().st_size <= 32768, "invalid_manifest")
    doc = json.loads(file.read_bytes())
    require(doc["version"] == 1 and doc["driver"] == "x11" and doc["role"] == role
            and doc["route"] == route and doc["title"] == digest(title.tobytes())
            and re.fullmatch("[a-f0-9]{24}", doc["run"]), "wrong_capture")
    events = doc["events"]
    require(isinstance(events, list) and len(events) <= 1 + 3 * len(ROUTES[route]), "invalid_events")
    cursor, last = 0, -1
    witnesses = []
    reference = title_grid(title)

    def next_event(action, stage=None):
        nonlocal cursor, last
        require(cursor < len(events), action + ".missing_event")
        row = events[cursor]
        cursor += 1
        require(isinstance(row, dict) and row.get("action") == action
                and row.get("stage") == stage, action + ".wrong_event")
        ns = row["ns"]
        require(type(ns) is int and ns > last, "clock_order")
        if stage and last >= 0:
            require(ns - last >= HOLD_NS, action + ".early_frame")
        last = ns
        return row

    def frame(action, stage):
        name = next_event(action, stage)["sha256"]
        require(re.fullmatch("[a-f0-9]{64}", name), "invalid_frame")
        image = read_image(src / (name + ".png"))
        require(digest(image.tobytes()) == name, "changed_frame")
        try:
            observe(image, reference, stage)
        except ValueError as exc:
            raise ValueError(action + "." + str(exc)) from exc
        witnesses.append((action, grid(image)))

    frame("begin", "title")
    for action, point, stage in ROUTES[route]:
        require(next_event(action)["xy"] == list(point), action + ".wrong_input")
        frame(action, stage)
        frame(action, stage)
    require(doc["complete"] is True and cursor == len(events), "incomplete_or_extra")
    return doc["run"], witnesses


def paired(original, port):
    if original[0] == port[0]:
        return dict(status="ENVIRONMENT_BLOCKED", first="same_run")
    # Independent checks guard against shared errors; this also catches
    # different artwork that happens to satisfy the same state signatures.
    for (action, left), (_, right) in zip(original[1], port[1], strict=True):
        mismatch = sum(distance(a, b) > 30 for a, b in zip(left, right)) / len(left)
        if mismatch > .08:
            return dict(status="FAIL", side="port", first=action + ".page_difference",
                        mismatch=round(mismatch, 4))
    return dict(status="PASS")


def reason(exc):
    return str(exc) if type(exc) is ValueError and re.fullmatch("[a-z0-9_.]+", str(exc)) else "bad_capture"


def compare(root, title, routes=ROUTES):
    report = {}
    for route in routes:
        runs = []
        for role in ROLES:
            path = root / route / role
            if not path.exists():
                report[route] = dict(status="NOT_RUN", side=role)
                break
            try:
                runs.append(inspect(path, route, role, title))
            except (ValueError, OSError, KeyError, IndexError, TypeError, RecursionError) as exc:
                report[route] = dict(status="ENVIRONMENT_BLOCKED" if role == "original" else "FAIL",
                                     side=role, first=reason(exc))
                break
        else:
            report[route] = paired(*runs)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--title", type=Path, required=True)
    parser.add_argument("--root", type=Path, required=True)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("compare")
    live = sub.add_parser("capture")
    live.add_argument("route", choices=ROUTES)
    live.add_argument("role", choices=ROLES)
    live.add_argument("--display", required=True)
    live.add_argument("--window", type=lambda s: int(s, 0), required=True)
    live.add_argument("--depth", type=int, choices=[16, 24], required=True)
    args = parser.parse_args()
    try:
        title = read_image(private(args.title))
        root = private(args.root)
        if args.command == "capture":
            folder = root / args.route
            folder.mkdir(mode=0o700, exist_ok=True)
            host = Window(args.display, args.window, args.depth, args.role)
            capture(host, args.route, args.role, title, folder / args.role)
            print(json.dumps(dict(status="RECORDED", route=args.route, side=args.role)))
            return 0
        report = compare(root, title)
        print(json.dumps(report))
        statuses = {v["status"] for v in report.values()}
        return 1 if "FAIL" in statuses else 0 if statuses == {"PASS"} else 2
    except (ValueError, RuntimeError, OSError, ImportError, subprocess.SubprocessError) as exc:
        print(json.dumps(dict(status="ENVIRONMENT_BLOCKED", first=reason(exc))))
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
