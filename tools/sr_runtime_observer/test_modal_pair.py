"""Synthetic endpoint controls. These are never native evidence."""
from itertools import count
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image

import modal_pair as pair


def title():
    frame = Image.new("RGB", (640, 480), "#1c3654")
    frame.paste("#974532", (530, 0, 640, 240))
    frame.paste("#dceefa", (0, 0, 110, 160))
    return frame


def album(n):
    frame = Image.new("RGB", (640, 480), "#eeeace")
    for i in range(n):
        x, y = 39 + i % 5 * 114, 73 + i // 5 * 88
        frame.paste("#be9090", (x, y, x + 1, y + 80))
    return frame


def load(occupied=False, selected=False):
    frame = Image.blend(title(), Image.new("RGB", (640, 480), (160, 172, 210)), .5)
    frame.paste("#eeeef4", (120, 62, 520, 362))
    frame.paste("#98a8d8" if selected else "#cccccc", (318, 333, 378, 347))
    if selected:
        frame.paste("#ffaabb", (170, 104, 447, 122))
    if occupied:
        frame.paste("#111111", (210, 108, 246, 116))
    return frame


class Host:
    driver = "x11"

    def __init__(self, route):
        self.current = title()
        self.actions = iter({
            "album": [((72, 122), album(20)), ((359, 55), album(16)),
                      ((275, 55), album(20)), ((499, 441), title())],
            "load_clean": [((72, 73), load()), ((300, 245), load()), ((418, 340), title())],
            "load_seeded": [((72, 73), load(True)), ((300, 113), load(True, True)),
                            ((418, 340), title())] * 2,
        }[route])

    def check(self):
        pass

    def click(self, point):
        expected, self.current = next(self.actions)
        if point != expected:
            raise AssertionError("wrong pointer target")

    def grab(self):
        return self.current


class ModalTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def record(self, route):
        folder = self.root / route
        folder.mkdir()
        with patch.object(pair.time, "sleep"), patch.object(
                pair.time, "monotonic_ns", side_effect=count(0, 400_000_000)):
            for role in pair.ROLES:
                pair.capture(Host(route), route, role, title(), folder / role)
        return folder

    def change(self, folder, index, mutation=None, role="port"):
        file = folder / role / "manifest.json"
        doc = json.loads(file.read_text())
        if mutation:
            row = doc["events"][index]
            image = pair.read_image(file.parent / (row["sha256"] + ".png"))
            mutation(image)
            row["sha256"] = pair.digest(image.tobytes())
            changed = file.parent / (row["sha256"] + ".png")
            if not changed.exists():
                image.save(changed)
        else:
            del doc["events"][index]
        file.chmod(0o600)
        file.write_text(json.dumps(doc))

    def result(self, folder):
        return pair.compare(self.root, title())[folder.name]

    def test_all_routes_and_absent_routes(self):
        self.assertEqual({r["status"] for r in pair.compare(self.root, title()).values()}, {"NOT_RUN"})
        for name in pair.ROUTES:
            self.record(name)
        self.assertEqual({r["status"] for r in pair.compare(self.root, title()).values()}, {"PASS"})

    def test_missing_state_and_native_gap(self):
        folder = self.record("album")
        self.change(folder, 5)
        self.assertEqual(self.result(folder)["status"], "FAIL")
        self.change(folder, 4, role="original")
        self.assertEqual(self.result(folder)["status"], "ENVIRONMENT_BLOCKED")

    def test_black_fill_inside_outline(self):
        folder = self.record("album")
        self.change(folder, 3, lambda im: im.paste("#141822", (40, 74, 144, 152)))
        self.assertEqual(self.result(folder)["first"], "open.opaque_slot_1")

    def test_page_did_not_change(self):
        folder = self.record("album")
        self.change(folder, 5, lambda im: im.paste(album(20)))
        self.assertEqual(self.result(folder)["first"], "next.outline_17")

    def test_empty_selection(self):
        folder = self.record("load_clean")
        self.change(folder, 5, lambda im: im.paste("#ffaabb", (170, 236, 447, 254)))
        self.assertEqual(self.result(folder)["first"], "row7.unexpected_selection_7")

    def test_flat_dim_layer(self):
        folder = self.record("load_clean")
        self.change(folder, 2, lambda im: im.paste("#777f92", (0, 0, 104, 480)))
        self.assertEqual(self.result(folder)["first"], "open.missing_dim_title")

    def test_seeded_selection_and_button(self):
        folder = self.record("load_seeded")
        self.change(folder, 6, lambda im: im.paste("#cccccc", (318, 333, 378, 347)))
        self.assertEqual(self.result(folder)["first"], "row1.load_enablement")
        self.change(folder, 5, lambda im: im.paste(load(True)))
        self.assertEqual(self.result(folder)["first"], "row1.missing_selection")

    def test_different_art_with_correct_grid(self):
        folder = self.record("album")
        def recolor(im):
            for x in (39, 153, 267, 381, 495):
                im.paste("#afd0f8", (x + 5, 80, x + 100, 150))
        self.change(folder, 2, recolor)
        self.assertEqual(self.result(folder)["first"], "open.page_difference")

    def test_stale_selection_on_reopen(self):
        folder = self.record("load_seeded")
        self.change(folder, 11, lambda im: im.paste(load(True, True)))
        self.assertEqual(self.result(folder)["first"], "reopen.unexpected_selection_1")

    def test_stale_close(self):
        folder = self.record("load_clean")
        self.change(folder, 9, lambda im: im.paste(load()))
        self.assertEqual(self.result(folder)["first"], "close.missing_title")
