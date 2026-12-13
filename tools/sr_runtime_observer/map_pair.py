#!/usr/bin/env python3
"""Prepared map → menu cancellation → observed branch. See MAP_PAIR.md."""
import argparse
import json
from pathlib import Path
import subprocess

from PIL import Image, ImageChops, ImageStat

import gesture_pair
import modal_pair
from option_pair import ROLES, Window, digest, distance, grid, private, read_image, require


def vector(value, size):
    require(type(value) is list and len(value) == size and all(type(x) is int for x in value),
            "invalid_coordinates")
    return tuple(value)


def point(value):
    x, y = vector(value, 2)
    require(14 <= x <= 626 and 14 <= y <= 466, "outside_map")
    return x, y


def box(value):
    x, y, w, h = vector(value, 4)
    require(x >= 0 and y >= 0 and w >= 24 and h >= 24 and x + w <= 640 and y + h <= 480
            and w * h <= 128000, "outside_roi")
    return x, y, x + w, y + h


class Layout:
    """Only bounded numeric geometry enters the fixed input protocol."""
    def __init__(self, doc):
        require(type(doc) is dict and set(doc) == {"pins", "neutral", "target", "previews", "menu", "branch"},
                "invalid_layout")
        require(type(doc["pins"]) is list and len(doc["pins"]) == 10 and
                type(doc["previews"]) is list and 1 <= len(doc["previews"]) <= 10, "invalid_pin_list")
        self.pins = [point(v) for v in doc["pins"]]
        self.neutral = point(doc["neutral"])
        for i, (x, y) in enumerate(self.pins):
            require(all(max(abs(x - u), abs(y - v)) >= 16 for u, v in self.pins[:i]) and
                    max(abs(x - self.neutral[0]), abs(y - self.neutral[1])) >= 38, "overlapping_points")
        self.preview = {}
        for entry in doc["previews"]:
            i, *_ = vector(entry, 5)
            require(0 <= i < 10 and i not in self.preview, "invalid_preview")
            roi = self.preview[i] = box(entry[1:])
            x, y = self.pins[i]
            require(x + 32 < roi[0] or x - 32 > roi[2] or y + 40 < roi[1] or y - 40 > roi[3],
                    "cursor_in_preview")
        self.target = doc["target"]
        require(type(self.target) is int and self.target in self.preview, "invalid_target")
        self.menu = box(doc["menu"])
        self.branch = box(doc["branch"])
        self.id = digest(json.dumps(doc, sort_keys=True, separators=(",", ":")).encode())
        self.stages = ["map", "menu", "branch"] + [f"hover{i}" for i in self.preview]

    def protocol(self):
        steps = [("begin", "none", (), "map")]
        polls = ["menu", "cancel", "branch", "rehover", "reset", "select_hover"]
        for i in self.preview:
            steps += [(f"hover{i}", "move", self.pins[i], f"hover{i}"),
                      (f"leave{i}", "move", self.neutral, "map")]
            polls += [f"hover{i}", f"leave{i}"]
        pin, hover = self.pins[self.target], f"hover{self.target}"
        steps += [("rehover", "move", pin, hover),
                  ("arm", "down", pin, "held"),
                  ("menu", "key", ("Escape",), "menu"),
                  ("cancel", "key", ("Escape",), "restored"),
                  ("late_release", "up", pin, "restored"),
                  ("idle", "none", (), "restored"),
                  ("reset", "move", self.neutral, "map"),
                  ("select_hover", "move", pin, hover),
                  ("branch", "click", pin, "branch")]
        return gesture_pair.Protocol("prepared_map", tuple(steps), tuple(polls), ("begin",))


def changed(a, b, threshold=35):
    r, g, blue = ImageChops.difference(a, b).split()
    return sum(ImageChops.lighter(ImageChops.lighter(r, g), blue).histogram()[threshold + 1:])


class References:
    def __init__(self, layout, images):
        self.layout = layout
        self.protocol = layout.protocol()
        self.ids = [layout.id] + [digest(images[s].tobytes()) for s in layout.stages]
        self.pages = {s: grid(im) for s, im in images.items()}
        # Pins pasted on a blank backing are not a usable map landmark.
        mask = Image.new("L", images["map"].size, 255)
        for x, y in layout.pins:
            mask.paste(0, (x - 18, y - 18, x + 18, y + 18))
        require(max(ImageStat.Stat(images["map"], mask).stddev) > 12, "flat_map")
        self.rois = {"menu": layout.menu, "branch": layout.branch}
        self.rois.update({f"hover{i}": r for i, r in layout.preview.items()})
        self.images = images
        self.limit = {}
        for s, roi in self.rois.items():
            crop = images[s].crop(roi)
            require(max(ImageStat.Stat(crop).stddev) > 10, "flat_landmark")
            # A branch must differ from every other possible endpoint. Two
            # different pins can legitimately use the very same preview.
            peers = layout.stages if s in ("branch", "menu") else ["map"]
            separation = min(changed(crop, images[p].crop(roi), 55) for p in peers if p != s)
            require(separation >= max(128, crop.width * crop.height * .08), "indistinct_landmark")
            self.limit[s] = .35 * separation
        for i in layout.preview:
            x, y = layout.pins[i]
            require(max(ImageStat.Stat(images["map"].crop((x - 12, y - 12, x + 12, y + 12))).stddev) > 10,
                    "flat_pin")
        for stage in layout.stages:
            self.observe(images[stage], stage)

    def matches(self, image, stage):
        sample = grid(image)
        if sum(distance(a, b) > 30 for a, b in zip(sample, self.pages[stage])) > .08 * len(sample):
            return False
        if stage not in ("menu", "branch"):
            # A narrow menu may occupy well below 8% of the whole frame.
            # A visible preview alone cannot prove Escape dismissed the rows.
            roi = self.layout.menu
            if changed(image.crop(roi), self.images[stage].crop(roi)) > self.limit["menu"]:
                return False
        if stage == "map":
            # Detect a retained preview even when it fits under global tolerance.
            return all(changed(image.crop(roi), self.images["map"].crop(roi)) <= self.limit[f"hover{i}"]
                       for i, roi in self.layout.preview.items())
        roi = self.rois[stage]
        return changed(image.crop(roi), self.images[stage].crop(roi)) <= self.limit[stage]

    def observe(self, image, stage):
        if stage == "held" and self.matches(image, "branch"):
            # Stop before sending Escape into a possibly different scene.
            raise ValueError("branch_visible_on_press")
        hover = f"hover{self.layout.target}"
        choices = ("map", hover) if stage in ("held", "restored") else (stage,)
        require(any(self.matches(image, s) for s in choices), "wrong_" + stage)
        if stage == "map":
            for x, y in self.layout.pins:
                rect = (x - 12, y - 12, x + 12, y + 12)
                require(changed(image.crop(rect), self.images["map"].crop(rect)) <= 50,
                        "pin_list_changed")


def prepared(root, folder):
    if folder is None:
        return None
    folder = private(folder)
    require(not folder.is_relative_to(private(root)), "independent_references_required")
    path = folder / "layout.json"
    if not path.is_file():
        return None
    require(not path.is_symlink() and path.stat().st_size <= 4096, "invalid_layout")
    layout = Layout(json.loads(path.read_bytes()))
    files = {s: folder / (s + ".png") for s in layout.stages}
    if not all(p.is_file() for p in files.values()):
        return None
    return References(layout, {s: read_image(p) for s, p in files.items()})


def inspect(path, role, refs):
    return gesture_pair.inspect(refs.protocol, path, role, refs)


def control(root, refs):
    src = root / "original"
    if not (src / "manifest.json").is_file():
        return dict(status="NOT_RUN", first="missing_native_route")
    require(not src.is_symlink(), "invalid_control")
    try:
        inspect(src, "original", refs)
    except gesture_pair.Divergence as exc:
        # The sampled press may already show the branch. This is NOT proof
        # that the original uses the proposed cancel/release gesture order.
        return dict(status="NOT_RUN", first=str(exc), side="original")
    return None


def scoped(result):
    return dict(result, scope="prepared_map_interaction", story_origin="NOT_RUN")


def compare_prepared(root, native_refs=None):
    try:
        root = private(root)
        refs = prepared(root, native_refs)
        if refs is None:
            return scoped(dict(status="NOT_RUN", first="map_references_required"))
        require(not (root / "port").is_symlink(), "invalid_port")
        return scoped(control(root, refs) or gesture_pair.compare(root, refs, inspect))
    except (ValueError, RuntimeError, OSError, TypeError, KeyError, IndexError, RecursionError) as exc:
        return scoped(dict(status="ENVIRONMENT_BLOCKED", first=modal_pair.reason(exc)))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, required=True)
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
        root = private(args.root)
        refs = prepared(root, args.native_refs)
        blocked = (dict(status="NOT_RUN", first="map_references_required") if refs is None else
                   control(root, refs) if args.role == "port" else None)
        if blocked:
            print(json.dumps(scoped(blocked)))
            return 2
        host = Window(args.display, args.window, args.depth, args.role)
        gesture_pair.capture(refs.protocol, host, args.role, refs, root / args.role, args.project)
        print(json.dumps(scoped(dict(status="RECORDED", role=args.role))))
        return 0
    except (ValueError, RuntimeError, OSError, ImportError, subprocess.SubprocessError,
            TypeError, KeyError, IndexError, RecursionError) as exc:
        reason = modal_pair.reason(exc)
        status = "NOT_RUN" if getattr(args, "role", None) == "original" and reason == "branch_visible_on_press" else "ENVIRONMENT_BLOCKED"
        print(json.dumps(scoped(dict(status=status, first=reason))))
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
