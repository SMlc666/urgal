import unittest
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from PIL import Image, ImageDraw
from native_story_trigger import PREFIX_WAITS
from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved
from opening_letter_route import (Bracket, INTERLUDE_ACTIONS, INTERLUDE_CLOSE,
                                  INTERLUDE_TEXT, State)
from hosted_opening import read_report
import opening_story_prefix as prefix
from opening_story_prefix import _run


def frame(pc, label=True):
    if pc == 174:
        image = Image.new("RGB", (640, 480))
        draw = ImageDraw.Draw(image)
        for area in (INTERLUDE_CLOSE, INTERLUDE_ACTIONS):
            draw.rectangle(area, fill=(5, 55, 100))
            draw.rectangle((area[0], area[1], area[0]+4, area[1]+4), fill=(255, 255, 255))
        draw.rectangle(INTERLUDE_TEXT, fill=(255, 255, 255))
        return State(pc, "interlude"), image if label else Image.new("RGB", image.size)
    book = (520, 72)
    image = Image.new("L", (640, 480))
    if label:
        ImageDraw.Draw(image).rectangle((520, 72, 539, 91), fill=255)
    return State(pc, "wait", book), image


class Route:
    def __init__(self, behavior=None):
        self.now = 1_000 * NS_MS
        self.cursor = 0
        self.approved = 0
        self.behavior = behavior
        self.during_approval = False
        self.images = {pc: frame(pc, behavior != "dark") for pc in PREFIX_WAITS}

    def sleep(self, seconds):
        self.now += round(seconds * 1000) * NS_MS

    def sample(self):
        state, image = self.images[PREFIX_WAITS[self.cursor]]
        start = self.now
        self.sleep(.001)
        if self.during_approval and self.behavior == "ownership":
            raise Unobserved("input_scope")
        after = None if (self.behavior == "torn" and self.cursor == 2) else state
        return Bracket(Acquired(Interval(start, self.now), image), state, after)

    def click(self, approve):
        self.during_approval = True
        try:
            prior = approve()
        finally:
            self.during_approval = False
        self.approved += 1
        base = self.now + (121 if self.behavior == "stale" else 1)*NS_MS
        self.now = base + 62*NS_MS
        if self.behavior == "skip":
            self.cursor += 2
        elif self.behavior != "stuck":
            self.cursor += 1
        return prior, (Interval(base, base+NS_MS), Interval(base+61*NS_MS, self.now)), ()

    def run(self):
        return _run(self.sample, self.click, lambda: None,
                    clock=lambda: self.now, sleep=self.sleep)


class StoryPrefixTests(unittest.TestCase):
    def test_eight_waits_seven_paired_clicks_no_terminal_click(self):
        route = Route()
        self.assertEqual(route.run(), "a01_prefix_through_342")
        self.assertEqual(route.approved, 7)

    def test_refusals_never_actuate_again(self):
        for behavior, stage, approved, pc in (
            ("dark", "story_prefix_wait_unobserved", 0, 134),
            ("skip", "story_prefix_skipped_wait", 1, 174),
            ("torn", "story_prefix_wait_unobserved", 2, 210),
            ("stuck", "story_prefix_wait_unobserved", 1, 174),
            ("stale", "story_prefix_input_clock", 1, 134),
            ("ownership", "story_prefix_ownership", 0, 134),
        ):
            with self.subTest(behavior=behavior):
                route = Route(behavior)
                with self.assertRaisesRegex(prefix.PrefixRefusal, "^"+stage+"$") as caught:
                    route.run()
                self.assertEqual(caught.exception.expected_pc, pc)
                self.assertEqual(route.approved, approved)


    def test_callback_never_reads_memory_or_inputs_on_invalid_opening_archive(self):
        with patch.object(prefix, "opening_refs", return_value=object()), \
             patch.object(prefix.opening_pair, "inspect", side_effect=ValueError), \
             patch.object(prefix, "VirtualOpeningWindow") as window, \
             patch.object(prefix, "owned_wait") as owned:
            self.assertEqual(prefix.receipt(None, Path("/private"), None, None, None),
                             {"status": "NOT_RUN", "stage": "story_prefix_opening"})
            window.assert_not_called()
            owned.assert_not_called()


    def test_publisher_rejects_non_fixed_or_extra_fields(self):
        with TemporaryDirectory() as root:
            path = Path(root)/"report.json"
            for row, expected in (
                (prefix.OBSERVED, prefix.OBSERVED),
                ({"status": "NOT_RUN", "stage": "story_prefix_input_clock", "expected_pc": 174},
                 {"status": "NOT_RUN", "stage": "story_prefix_input_clock", "expected_pc": 174}),
                ({"status": "NOT_RUN", "stage": "story_prefix_input_clock"}, None),
                ({"status": "NOT_RUN", "stage": "story_prefix_input_clock", "expected_pc": 372}, None),
                ({"status": "NOT_RUN", "stage": "story_prefix_input_clock", "expected_pc": "174"}, None),
                ({"status": "NOT_RUN", "stage": "story_prefix_input_clock", "expected_pc": True}, None),
                ({"status": "NOT_RUN", "stage": "story_prefix_opening", "expected_pc": 134}, None),
                ({"status": "OBSERVED", "stage": "a01_prefix_through_342", "private": "/tmp/media"}, None),
                ({"status": "NOT_RUN", "stage": "/tmp/media"}, None),
                ({"status": "PASS", "stage": "full_game"}, None),
            ):
                path.write_text(json.dumps(row))
                self.assertEqual(prefix.published(2, path, read_report), expected)
                self.assertIsNone(prefix.published(0, path, read_report))


    def test_callback_publishes_only_expected_pc_on_first_stale_input(self):
        from contextlib import nullcontext
        from unittest.mock import Mock

        def stale(*_):
            return Route("stale").run()

        with patch.object(prefix, "opening_refs"), patch.object(prefix.opening_pair, "inspect"), \
             patch.dict("os.environ", {"DISPLAY": ":99"}), patch.object(prefix, "VirtualOpeningWindow"), \
             patch.object(prefix, "record_scope"), patch.object(prefix, "owned_wait", return_value=nullcontext(object())), \
             patch.object(prefix, "observe_a01_prefix", side_effect=stale):
            self.assertEqual(prefix.receipt(Mock(), Path("/private"), Path("/private/game"), Mock(pid=42), 31),
                             {"status": "NOT_RUN", "stage": "story_prefix_input_clock", "expected_pc": 134})
