#!/usr/bin/env python3
"""Private cold Title → actual LOAD → one AVG confirmation. See COLD_LOAD.md."""
import argparse
import json
from pathlib import Path
import re
import secrets
import subprocess
import time

from PIL import ImageChops, ImageStat

import modal_pair
import port_preflight
from option_pair import ROLES, Window, digest, distance, grid, private, read_image, require
from vm.save_view import MAX_NATIVE, inspect_slot

LOAD = (348, 340)
AWAY = (450, 295)
# Ordered gesture components, not semantic VM calls. Holding the last real
# press into the next visible wait gives the late release a chance to leak.
ROUTE = (
    ("begin", "none", (), "title"),
    ("open", "click", (72, 73), "occupied"),
    ("row", "click", (300, 113), "selected"),
    ("arm", "down", LOAD, "selected"),
    ("away", "move", AWAY, "selected"),
    ("cancel", "up", AWAY, "selected"),
    ("rearm", "down", LOAD, "selected"),
    ("load", "up", LOAD, "loaded"),
    ("confirm", "down", (240, 370), "following"),
    ("late_release", "up", (240, 370), "following"),
)
# Exclude both known pointer positions, dialogue, clock, book and borders.
SCENE = [40 * y + x for y in range(4, 19) for x in range(2, 38)]


def checked_slot(path):
    require(path is not None and not path.is_symlink(), "slot_missing")
    path = private(path)
    require(path.is_file() and 9 <= path.stat().st_size <= MAX_NATIVE, "slot_size")
    data = path.read_bytes()
    require(data.startswith(b"SR10"), "slot_header")
    return data


def fixture_digest(path, decoder):
    data = checked_slot(path)
    slot = inspect_slot(data, decoder)
    a = slot["a"]
    require(slot["container"] == "SR10" and a["kind"] == 1 and a["script_id"] == 2
            and a["halted"] == a["pending"] == 0, "wrong_fixture_kind")
    return digest(data)


def check_profile(slot, expected):
    require(slot.name.lower() == "sr00.sav" and digest(checked_slot(slot)) == expected,
            "wrong_profile_slot")
    require(not any(p != slot and re.fullmatch(r"sr[0-9]{2}\.sav(?:\.urgal)?", p.name, re.I)
                    for p in slot.parent.iterdir()), "extra_numbered_slot")


def dialogue(im):
    # Measure approximate line extent, not glyph identity. Skip the middle
    # two pointer bands (loaded at 348,340, confirmation at 240,370).
    lum = im.convert("L")
    require(sum(lum.crop((612, 452, 632, 472)).histogram()[208:]) >= 45, "missing_book")
    return tuple(sum(sum(lum.crop((x, y, x + 40, y + 24)).histogram()[190:]) >= 20
                     for x in (60, 100, 140, 180, 260, 300, 380, 420, 460, 500))
                 for y in (332, 356))


class References:
    """Native landmarks supplied independently; never derive a VM PC from a picture."""
    def __init__(self, title, loaded, following, slot_hash):
        self.ids = [digest(im.tobytes()) for im in (title, loaded, following)]
        self.slot_hash = slot_hash
        self.title = modal_pair.title_grid(title)
        self.pages = {}
        for stage, image in (("loaded", loaded), ("following", following)):
            require(ImageStat.Stat(image.crop((32, 64, 608, 304)).convert("L")).stddev[0] > 12,
                    "flat_reference")
            ink = dialogue(image)
            require(max(ink) >= 6, "missing_reference_text")
            self.pages[stage] = grid(image), ink
        (a, left), (b, right) = self.pages.values()
        self.changes = [i for i in SCENE if distance(a[i], b[i]) >= 60]
        require(len(self.changes) >= 25 and max(abs(x - y) for x, y in zip(left, right)) >= 5,
                "indistinct_waits")

    def observe(self, im, stage):
        if stage not in self.pages:
            modal_pair.observe(im, self.title, stage)
            return
        page, expected = self.pages[stage]
        seen = grid(im)
        require(sum(distance(seen[i], page[i]) > 30 for i in SCENE) <= .08 * len(SCENE),
                "wrong_scene")
        require(sum(distance(seen[i], page[i]) > 30 for i in self.changes) <= .15 * len(self.changes),
                "wrong_actor")
        require(all(abs(a - b) <= 2 for a, b in zip(dialogue(im), expected)), "wrong_lines")


def capture(host, role, refs, slot, out, project=None):
    ready = port_preflight.check(project) if role == "port" else None
    check_profile(slot, refs.slot_hash)
    out = private(out)
    out.mkdir(mode=0o700, exist_ok=False)
    doc = dict(version=1, role=role, route="cold_load", run=secrets.token_hex(12),
               driver=host.driver, references=refs.ids, slot=refs.slot_hash,
               preflight=ready, events=[], complete=False)
    start = time.monotonic_ns()
    held = False

    def record(image):
        key = digest(image.tobytes())
        doc["events"].append(dict(ns=time.monotonic_ns() - start, sha256=key))
        path = out / (key + ".png")
        if not path.exists():
            with path.open("xb") as stream:
                image.save(stream, format="PNG", compress_level=1)
            path.chmod(0o400)

    try:
        for action, op, xy, stage in ROUTE:
            host.check()
            if op == "click":
                host.click(xy)
            elif op in ("down", "move"):
                host.command("mousemove", *map(str, xy))
                host.check()
                if op == "down":
                    held = True
                    host.command("mousedown", "1")
            elif op == "up":
                host.command("mouseup", "1")
                held = False
            doc["events"].append(dict(action=action, op=op, xy=list(xy), ns=time.monotonic_ns() - start))
            for n in range(2):
                time.sleep(.40)
                # Transitions may take time. Never wait out a premature input,
                # a cancellation failure, a stale release, or an unstable wait.
                poll = n == 0 and action in ("open", "load", "confirm")
                deadline = time.monotonic() + 8
                while True:
                    host.check()
                    im = host.grab().convert("RGB")
                    try:
                        refs.observe(im, stage)
                    except ValueError:
                        if poll and time.monotonic() < deadline:
                            time.sleep(.10)
                            continue
                        record(im)
                        raise
                    record(im)
                    break
        check_profile(slot, refs.slot_hash)
        doc["complete"] = True
    finally:
        try:
            if held:
                host.command("mouseup", "1")
        finally:
            path = out / "manifest.json"
            with path.open("x") as f:
                json.dump(doc, f)
            path.chmod(0o400)


class Divergence(ValueError):
    pass


def inspect(src, role, refs):
    src = private(src)
    path = src / "manifest.json"
    require(not path.is_symlink() and path.stat().st_size <= 32768, "bad_manifest")
    doc = json.loads(path.read_bytes())
    require(doc["version"] == 1 and doc["driver"] == "x11" and doc["role"] == role
            and doc["route"] == "cold_load" and doc["references"] == refs.ids
            and doc["slot"] == refs.slot_hash and re.fullmatch("[a-f0-9]{24}", doc["run"]),
            "wrong_run")
    if role == "port":
        require(doc["preflight"] == {"cp932": port_preflight.CP932, "fontconfig_ja": True},
                "unverified_environment")
    rows = doc["events"]
    require(isinstance(rows, list) and len(rows) <= 3 * len(ROUTE), "bad_events")
    last = -1
    pages = []
    held_line = None
    for i, (action, op, xy, stage) in enumerate(ROUTE):
        event = rows[3 * i]
        ns = event["ns"]
        require(type(ns) is int and ns > last and event == dict(action=action, op=op, xy=list(xy), ns=ns),
                "wrong_input")
        last = ns
        for n in (1, 2):
            row = rows[3 * i + n]
            key, ns = row["sha256"], row["ns"]
            require(set(row) == {"ns", "sha256"} and type(ns) is int and
                    modal_pair.HOLD_NS <= ns - last <= 10_000_000_000 and
                    re.fullmatch("[a-f0-9]{64}", key), "bad_sample")
            last = ns
            image = read_image(src / (key + ".png"))
            require(digest(image.tobytes()) == key, "frame_changed")
            try:
                refs.observe(image, stage)
            except ValueError as exc:
                if action in ("begin", "open"):
                    raise
                raise Divergence(action + "." + str(exc)) from exc
            if stage == "following":
                # Within ONE process the text should not change when we
                # release. Mask the cursor; ignore the animated wait icon.
                ink = image.crop((60, 332, 568, 428)).convert("L").point(lambda v: 255 if v >= 190 else 0)
                ink.paste(0, (160, 12, 214, 88))
                if held_line is None:
                    held_line = ink
                elif ImageChops.difference(ink, held_line).histogram()[255] > 64:
                    raise Divergence(action + ".line_changed")
            pages.append((action, grid(image)))
    require(doc["complete"] is True, "incomplete")
    return doc["run"], pages


def compare(root, refs):
    runs = []
    for role in ROLES:
        path = root / role
        if not path.exists():
            return dict(status="NOT_RUN", side=role)
        try:
            runs.append(inspect(path, role, refs))
        except Divergence as exc:
            return dict(status="FAIL" if role == "port" else "ENVIRONMENT_BLOCKED",
                        side=role, first=str(exc))
        except (ValueError, OSError, KeyError, IndexError, TypeError, RecursionError) as exc:
            return dict(status="ENVIRONMENT_BLOCKED", side=role, first=modal_pair.reason(exc))
    return modal_pair.paired(*runs)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("title", "loaded", "following", "fixture", "root"):
        parser.add_argument("--" + arg, type=Path, required=True)
    parser.add_argument("--decoder", type=Path, default=Path(__file__).parent / "vm/sr_range")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("compare")
    live = sub.add_parser("capture")
    live.add_argument("role", choices=ROLES)
    live.add_argument("--display", required=True)
    live.add_argument("--window", type=lambda s: int(s, 0), required=True)
    live.add_argument("--depth", choices=[16, 24], type=int, required=True)
    live.add_argument("--slot", type=Path, required=True)
    live.add_argument("--project", type=Path)
    args = parser.parse_args()
    try:
        slot_hash = fixture_digest(args.fixture, args.decoder)
        refs = References(*(read_image(private(p)) for p in (args.title, args.loaded, args.following)),
                          slot_hash)
        root = private(args.root)
        if args.command == "capture":
            host = Window(args.display, args.window, args.depth, args.role)
            capture(host, args.role, refs, args.slot, root / args.role, args.project)
            print(json.dumps(dict(status="RECORDED", role=args.role)))
            return 0
        result = compare(root, refs)
        print(json.dumps(result))
        return {"PASS": 0, "FAIL": 1}.get(result["status"], 2)
    except (ValueError, RuntimeError, OSError, ImportError, subprocess.SubprocessError) as exc:
        print(json.dumps(dict(status="ENVIRONMENT_BLOCKED", first=modal_pair.reason(exc))))
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
