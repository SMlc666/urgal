"""Asset-free #51 exploration with one live generated Hy child per branch."""
from contextlib import contextmanager
from functools import partial
import unittest

from compare import Refused, explore, load_profile
from generated_explorer_pipe import GENERATED_GODOT, _audio_rows, _check, _visual_rows, generated_port
from title_channel import _stream, accepted_action


_SONGS = ("SR01", "SR02")


def _ready(scene, selection="none"):
    return {"event": "scene.ready", "t_us": 0, "fields": {"scene": scene, "selection": selection}}


def _parse_state(state):
    if state == {"scene": "title"}:
        return _ready("title")
    _check(type(state) is dict and set(state) == {"scene", "selection"}
           and state["scene"] == "song_select" and state["selection"] in _SONGS)
    return _ready("song_select", state["selection"])


def _view(state, enabled, *, complete):
    return {"state": _ready(*state), "enabled": list(enabled), "terminal": False,
            "catalog_complete": complete}


class _Reference:
    """Independent generated semantic model, never inspects the port or sends input."""
    def __init__(self, profile, layout, wrong_next, visual, audio):
        self.header = {"schema": 1, **profile["left"], "status": "ready"}
        self.index = None
        self.selector = ("back", "exit", "next", "play") if layout == 0 else ("next", "play")
        self.actions = {name: partial(self.act, name) for name in ("free_play", *self.selector)}
        self.wrong_next = wrong_next
        self.visual, self.audio = visual, audio

    def observe(self):
        if self.index is None:
            return _view(("title", "none"), ("free_play",), complete=True)
        return _view(("song_select", _SONGS[self.index]), self.selector, complete=True)

    @contextmanager
    def act(self, name):
        assert name in self.observe()["enabled"], "reference action must be actively offered"
        if name == "play":
            raise AssertionError("the unsupported port action must not be sent to the reference")
        if name == "free_play":
            self.index = 0
        elif name == "exit":
            self.index = None
        elif name != "next" or not self.wrong_next:
            self.index = (self.index + (1 if name == "next" else -1)) % len(_SONGS)
        settled = self.observe()["state"]
        interior = ()
        if self.visual and name == "free_play":
            # Independent generated reference: same destination alone is
            # insufficient; expect one intermediate visible transition.
            # These are model-local clocks; this profile compares event
            # presence/order, not software-render wall-clock parity.
            interior = ({"event": "visual.transition", "t_us": 350_000, "fields": {"phase": "mixed"}},)
            settled = {**settled, "t_us": 1_200_000}
        elif self.audio and name == "free_play":
            # The generated reference expects the brief activation cue;
            # do not read the port's asset, mixer result or current clock.
            interior = ({"event": "audio.cue", "t_us": 0,
                         "fields": {"cue": "activation", "layer": "godot_software_stereo_bus_mix"}},)
        yield _stream(self.header, accepted_action(name), *interior, settled, {"end": True})


@contextmanager
def _reference(profile, layout, wrong_next, visual=False, audio=False):
    yield _Reference(profile, layout, wrong_next, visual, audio)


class HyGeneratedVisualPacketTests(unittest.TestCase):
    def test_only_complete_bounded_media_window_is_an_observation(self):
        state = _ready("song_select", "SR01")
        with self.assertRaisesRegex(Refused, "adapter_unavailable"):
            _visual_rows(state, {"status": "incomplete"})
        complete = {"status": "observed", "settled_us": 120, "mixed_us": None}
        self.assertEqual(_visual_rows(state, complete), ({**state, "t_us": 120},))
        for malformed in ({}, {**complete, "mixed_us": -1}, {**complete, "mixed_us": 121},
                          {**complete, "mixed_us": True}, {**complete, "settled_us": 5_000_001},
                          {**complete, "samples": []}):
            with self.subTest(malformed=malformed), self.assertRaisesRegex(Refused, "explore_action_receipt"):
                _visual_rows(state, malformed)


class HyGeneratedAudioPacketTests(unittest.TestCase):
    def test_audio_reports_separate_complete_quiet_from_coverage_and_bad_packets(self):
        state = _ready("song_select", "SR01")
        self.assertEqual(_audio_rows(state, {"status": "observed", "cue": False}), (state,))
        event, ready = _audio_rows(state, {"status": "observed", "cue": True})
        self.assertEqual((event["event"], event["t_us"], ready), ("audio.cue", 0, state))
        for reason in ("capture_gap", "source_unavailable", "unverified"):
            with self.subTest(reason=reason), self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
                _audio_rows(state, {"status": "incomplete", "reason": reason})
        for packet in ({}, {"status": "observed", "cue": 1}, {"status": "observed", "cue": None},
                       {"status": "observed", "cue": False, "pcm": []},
                       {"status": "incomplete"}, {"status": "incomplete", "reason": "anything"},
                       {"status": "incomplete", "reason": "capture_gap", "cue": False}):
            with self.subTest(packet=packet), self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                _audio_rows(state, packet)


@unittest.skipUnless(GENERATED_GODOT, "requires the imported project and Godot")
class _GeneratedExplorerCase(unittest.TestCase):
    def run_layout(self, layout, *, wrong_next=False, visual=False, audio=False):
        events = {"scene.ready": {"fields": {"scene": "str", "selection": "str"}},
                  "action.accepted": {"fields": {"name": "str"}}}
        scope = "visual" if visual else ("audio" if audio else "owned")
        revision = f"{scope}-r1" if visual or audio else "r1"
        if visual:
            events["visual.transition"] = {"fields": {"phase": "str"}}
        if audio:
            events["audio.cue"] = {"fields": {"cue": "str", "layer": "str"}}
        profile = load_profile(_stream({
            "schema": 1, "id": f"hy_generated_{scope}_{layout}",
            "left": {"adapter": "hy_selector_generated_model", "fingerprint": f"model-{layout}-{revision}"},
            "right": {"adapter": "hy_selector_generated_child", "fingerprint": f"fixture-{layout}-{revision}"},
            "events": events,
            "route": [{"expect": "scene.ready"}],
        }))
        sessions = []
        media = visual or audio
        fixture = "hy_visual" if visual else ("hy_audio" if audio else "hy")
        # The media checks need one discovered successor, not every selector branch.
        result = explore(profile, partial(_reference, profile, 0 if media else layout, wrong_next, visual, audio),
                         partial(generated_port, fixture, _parse_state, profile, layout, sessions),
                         max_edges=2 if media else 5, max_depth=2,
                         report_extra_actions=True, report_event_counts=media)
        return result, [tuple(history) for _, history in sessions if len(history) == 2]

    def assert_semantic_successor(self, report, paired):
        self.assertEqual(len(paired), 1, report)
        path = paired[0]
        self.assertEqual(path[0], "free_play")
        self.assertIn(path[1], {"back", "exit", "next"})
        edge = next(row for row in report["results"] if row["path"] == path)
        # The selector action only attests its accepted input and settled state.
        self.assertEqual((edge.get("action_window_status"), edge["status"]), ("pass", "not_run"), report)
        self.assertEqual(edge["first"], {"kind": "action_catalog_incomplete", "side": "right"})
        self.assertNotIn("event_count_diffs", edge)


class HyGeneratedOwnedExplorerTests(_GeneratedExplorerCase):
    def test_discovers_multiple_consecutive_real_actions_in_each_layout(self):
        for layout, expected in ((0, {"back", "exit", "next"}), (1, {"next"})):
            with self.subTest(layout=layout):
                report, paired = self.run_layout(layout)
                self.assertEqual(report["status"], "not_run", report)
                self.assertEqual({tail for _, tail in paired}, expected)
                self.assertTrue(all(first == "free_play" for first, _ in paired))
                edges = {row["path"]: row for row in report["results"]}
                for path in [("free_play",), *paired]:
                    self.assertEqual(edges[path]["action_window_status"], "pass", report)
                    self.assertEqual(edges[path]["extra_action_check"]["first"],
                                     {"kind": "action_catalog_incomplete", "side": "right"})
                self.assertEqual(edges["free_play", "play"]["first"],
                                 {"kind": "unsupported_action", "side": "right"})
                self.assertEqual(edges["free_play", "play"]["status"], "not_run")

    def test_real_changed_selection_is_not_masked_by_partial_catalog(self):
        report, paired = self.run_layout(1, wrong_next=True)
        self.assertIn(("free_play", "next"), paired)
        target = next(edge for edge in report["results"] if edge["path"] == ("free_play", "next"))
        self.assertEqual((report["status"], target["first"]["kind"], target["first"]["fields"]),
                         ("diff", "wrong_payload", ["selection"]))

class HyGeneratedVisualExplorerTests(_GeneratedExplorerCase):
    def test_real_rendered_mix_and_cut_have_same_state_but_different_typed_windows(self):
        for layout in (0, 1):
            with self.subTest(wipe=layout == 0):
                report, paired = self.run_layout(layout, visual=True)
                self.assert_semantic_successor(report, paired)
                edge = next(row for row in report["results"] if row["path"] == ("free_play",))
                if layout == 0:
                    self.assertEqual(edge["action_window_status"], "pass", report)
                    self.assertNotIn("event_count_diffs", edge)
                else:
                    self.assertEqual((report["status"], edge["action_window_status"]), ("diff", "diff"), report)
                    self.assertEqual((edge["first"]["kind"], edge["first"]["event"]),
                                     ("missing_event", "visual.transition"))
                    self.assertEqual(edge["event_count_diffs"], {
                        "entries": [{"event": "visual.transition", "left": 1, "right": 0}],
                        "omitted_event_types": 0,
                    })

class HyGeneratedAudioExplorerTests(_GeneratedExplorerCase):
    def test_real_activation_cue_omission_and_unobserved_mix_are_not_equal(self):
        for layout in (0, 1, 2, 3):  # Present, omitted, real ring drop, unavailable tap.
            with self.subTest(layout=layout):
                report, paired = self.run_layout(layout, audio=True)
                edge = next(row for row in report["results"] if row["path"] == ("free_play",))
                if layout < 2:
                    self.assert_semantic_successor(report, paired)
                if layout == 0:
                    self.assertEqual(edge["action_window_status"], "pass", report)
                    self.assertNotIn("event_count_diffs", edge)
                elif layout == 1:
                    self.assertEqual((report["status"], edge["action_window_status"]), ("diff", "diff"), report)
                    self.assertEqual((edge["first"]["kind"], edge["first"]["event"]),
                                     ("missing_event", "audio.cue"))
                    self.assertEqual(edge["event_count_diffs"], {
                        "entries": [{"event": "audio.cue", "left": 1, "right": 0}],
                        "omitted_event_types": 0,
                    })
                else:
                    self.assertEqual(report["status"], "not_run", report)
                    self.assertFalse(paired, report)
                    self.assertIn({"at": ("free_play",), "kind": "blocked_branch"}, report["frontier"])
                    self.assertEqual(edge["first"], {"kind": "adapter_unavailable", "side": "right"})
                    self.assertNotIn("event_count_diffs", edge)
