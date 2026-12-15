#!/usr/bin/env python3
"""External backlog interaction gate from a prepared natural checkpoint (BACKLOG.md)."""
import argparse
import json
from pathlib import Path
import subprocess

from PIL import Image, ImageChops, ImageStat

import gesture_pair
import modal_pair
from option_pair import ROLES, Window, digest, distance, grid, private, read_image, require

# Bar bounds in TSubWinUnit. Drag outside horizontally too: motion must
# still belong to the captured scrollbar, not to the underlying scene.
DRAG = (488, 24)
BLANK = (28, 242)
ROUTE = (
    ("begin", "none", (), "before"),
    ("open", "key", ("Up",), "latest"),
    ("press", "down", (594, 403), "latest"),
    ("drag", "move", DRAG, "oldest"),
    ("drop", "up", DRAG, "oldest"),
    ("close", "down", BLANK, "before"),
    ("late_release", "up", BLANK, "before"),
    ("idle", "none", (), "before"),
    ("confirm", "click", BLANK, "after"),
    ("reopen", "key", ("Up",), "updated"),
)
PROTOCOL = gesture_pair.Protocol("natural_backlog", ROUTE, ("open", "confirm", "reopen"), ("begin",))
STAGES = ("before", "after", "latest", "oldest", "updated")
HISTORY = STAGES[2:]


def ink(im, stage):
    # Compare occupancy, not glyph bitmaps across different font engines.
    box = (60, 60, 580, 428) if stage in HISTORY else (60, 332, 568, 428)
    return im.crop(box).convert("L").point(lambda x: 255 if x >= 190 else 0)


def marks(im, stage):
    plane = ink(im, stage)
    rows = 16 if stage in HISTORY else 4
    scaled = plane.resize((16, rows), Image.Resampling.BOX)
    return {i for i, value in enumerate(scaled.tobytes()) if value >= 6}


def thumb(im, y=68):
    return im.crop((585, y, 603, y + 18)).convert("RGB")


def mae(a, b):
    return sum(ImageStat.Stat(ImageChops.difference(a, b)).mean) / 3


class References:
    """Five independent, previously witnessed native landmarks; no VM inference."""
    def __init__(self, images):
        self.ids = [digest(images[s].tobytes()) for s in STAGES]
        self.pages = {s: grid(images[s]) for s in STAGES}
        self.shapes = {s: marks(images[s], s) for s in STAGES}
        self.thumb = {s: thumb(images[s]) for s in HISTORY}
        self.bottom = {s: thumb(images[s], 390) for s in HISTORY}
        for s in STAGES:
            require(len(self.shapes[s]) >= (18 if s in HISTORY else 4), "empty_reference")
        for s in ("latest", "updated"):
            for endpoint in (self.thumb, self.bottom):
                require(mae(endpoint[s], endpoint["oldest"]) >= 18, "indistinct_scroll")
        for left, right, margin in (("before", "after", 6), ("latest", "updated", 12),
                                    ("oldest", "latest", 12), ("oldest", "updated", 12)):
            require(len(self.shapes[left] ^ self.shapes[right]) >= margin, "indistinct_pages")
        for s in STAGES:
            self.observe(images[s], s)

    def observe(self, im, stage):
        expected = self.pages[stage]
        require(sum(distance(x, y) > 30 for x, y in zip(grid(im), expected)) <= len(expected) * .08,
                "wrong_overlay_or_scene")
        if stage in HISTORY:
            other = "latest" if stage == "oldest" else "oldest"
            require(mae(thumb(im), self.thumb[stage]) < .45 * mae(self.thumb[stage], self.thumb[other]),
                    "wrong_scroll_end")
        else:
            require(sum(im.crop((612, 452, 632, 472)).convert("L").histogram()[208:]) >= 45,
                    "missing_wait")
        actual = marks(im, stage)
        err = actual ^ self.shapes[stage]
        # Enforce local coverage: a single duplicated or missing visible line
        # cannot be hidden by averaging the entire frame against the reference.
        require(len(err) <= (14 if stage in HISTORY else 3) and
                all(sum(i // 16 == row for i in err) <= 3 for row in range(16)), "wrong_text_shape")
        for other in HISTORY if stage in HISTORY else STAGES[:2]:
            if other != stage:
                require(len(err) + 2 < len(actual ^ self.shapes[other]), "ambiguous_page")


def inspect(src, role, refs):
    anchors = {}

    def stable(action, stage, im):
        # Compare high-resolution ink only within one process. Pointer,
        # animated book and thumb are all outside the text crops.
        # The pressed cursor may cover the bottom but not the top;
        # check both endpoints while unobstructed.
        if stage in HISTORY and action != "press":
            other = "latest" if stage == "oldest" else "oldest"
            if mae(thumb(im, 390), refs.bottom[stage]) >= .45 * mae(refs.bottom[stage], refs.bottom[other]):
                raise gesture_pair.Divergence(action + ".wrong_bottom_thumb")
        current = ink(im, stage)
        first = anchors.setdefault(stage, current)
        if ImageChops.difference(first, current).histogram()[255] > 64:
            raise gesture_pair.Divergence(action + ".text_drift")

    return gesture_pair.inspect(PROTOCOL, src, role, refs, stable)


def compare(root, refs):
    return scoped(gesture_pair.compare(root, refs, inspect))


def scoped(result):
    # Never promote a prepared checkpoint to a witnessed scene crossing.
    return dict(result, scope="prepared_backlog_interaction", history_generation="NOT_RUN")


def prepared(root, native_refs):
    if not native_refs:
        return None
    folder = private(native_refs)
    require(not folder.is_relative_to(private(root)), "independent_references_required")
    paths = {s: folder / (s + ".png") for s in STAGES}
    if not all(path.is_file() for path in paths.values()):
        return None
    return References({s: read_image(p) for s, p in paths.items()})


def compare_prepared(root, native_refs=None):
    try:
        refs = prepared(root, native_refs)
        if refs is None:
            return scoped(dict(status="NOT_RUN", first="prepared_checkpoint_required"))
        return compare(private(root), refs)
    except (ValueError, OSError, RuntimeError) as exc:
        return scoped(dict(status="ENVIRONMENT_BLOCKED", first=modal_pair.reason(exc)))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True, type=Path)
    parser.add_argument("--native-refs", type=Path)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("compare")
    live = sub.add_parser("capture")
    live.add_argument("role", choices=ROLES)
    live.add_argument("--display", required=True)
    live.add_argument("--window", type=lambda s: int(s, 0), required=True)
    live.add_argument("--depth", type=int, choices=(16, 24), required=True)
    live.add_argument("--project", type=Path)
    args = parser.parse_args()
    try:
        if args.command == "compare":
            result = compare_prepared(args.root, args.native_refs)
            print(json.dumps(result))
            return {"PASS": 0, "FAIL": 1}.get(result["status"], 2)
        refs = prepared(args.root, args.native_refs)
        if refs is None:
            print(json.dumps(scoped(dict(status="NOT_RUN", first="prepared_checkpoint_required"))))
            return 2
        host = Window(args.display, args.window, args.depth, args.role)
        gesture_pair.capture(PROTOCOL, host, args.role, refs, private(args.root) / args.role, args.project)
        print(json.dumps(scoped(dict(status="RECORDED", role=args.role))))
        return 0
    except (ValueError, RuntimeError, OSError, ImportError, subprocess.SubprocessError) as exc:
        print(json.dumps(scoped(dict(status="ENVIRONMENT_BLOCKED", first=modal_pair.reason(exc)))))
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
