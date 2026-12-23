"""Power the owned Siglus route with generated native files, not a mock core."""
from functools import partial
import os
from pathlib import Path
import unittest

from compare import Refused, explore, load_profile
from siglus_generated_frontier import _generated_port, _state, _window_rows, frontier_profile, walk_siglus_frontier
from title_channel import _stream


class Packet(unittest.TestCase):
    def test_closed_media_only(self):
        state = _state({"scene": "second_wait"})
        vision = {"status": "observed", "mixed_us": 10, "settled_us": 20}
        audio = {"status": "observed", "cue": True}
        self.assertEqual([row["event"] for row in _window_rows(state, vision, audio)],
                         ["frame.submitted", "audio.cue", "scene.ready"])
        self.assertEqual([row["event"] for row in _window_rows(state, vision, {**audio, "cue":False})],
                         ["frame.submitted", "scene.ready"])
        for var in ({}, {**vision, "mixed_us": 0}, {**vision, "mixed_us": True},
                    {**vision, "mixed_us": 20}, {**vision, "pixels": [1, 2]}):
            with self.subTest(var=var), self.assertRaises(Refused):
                _window_rows(state, var, audio)
        with self.assertRaises(Refused):
            _window_rows(state, vision, {"status": "incomplete", "reason": "capture_gap"})
        with self.assertRaises(Refused):
            _state({"scene": "foreign"})


@unittest.skipUnless(os.environ.get("URGAL_SIGLUS_EXPLORE_GODOT") and
                     os.environ.get("URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"), "needs built generated Siglus lane")
class NativeFrontier(unittest.TestCase):
    def run_mode(self, mode, *, prefer_once=None):
        return walk_siglus_frontier(Path(os.environ["URGAL_SIGLUS_EXPLORE_GODOT"]),
                                    Path(os.environ["URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"]),
                                    mode, prefer_once=prefer_once)

    def test_discovery_and_causal_media(self):
        full = self.run_mode("siglus_explore")
        self.assertEqual(full["states"], ["first_wait", "second_wait", "scope_end"])
        self.assertEqual(full["windows"], [
            {"action": "advance_key", "events": ["frame.submitted","audio.cue"]},
            {"action": "advance_pointer", "events": ["frame.submitted"]}])
        # No authored route supplied to the scheduler. A different native
        # successor removes the second offer and it stops on that frontier.
        short = self.run_mode("siglus_explore_short", prefer_once="advance_pointer")
        self.assertEqual(short["states"], ["first_wait", "scope_end"])
        self.assertEqual(short["windows"], [{"action": "advance_pointer", "events": ["frame.submitted"]}])

    def test_audio_negative_same_closed_route(self):
        silent = self.run_mode("siglus_explore_silent")
        self.assertEqual(silent["states"], ["first_wait", "second_wait", "scope_end"])
        self.assertEqual(silent["windows"], [
            {"action": "advance_key", "events": ["frame.submitted"]},
            {"action": "advance_pointer", "events": ["frame.submitted"]}])

    def test_shared_explorer_detects_missing_native_cue_at_same_successor(self):
        # This test's reference is a separate owned Siglus process with its
        # own generated files. The public port-only profile is unchanged.
        port_only = frontier_profile()
        profile = load_profile(_stream({**port_only, "id": "siglus_generated_two_ports_v1",
                                        "left": port_only["right"]}))
        godot = Path(os.environ["URGAL_SIGLUS_EXPLORE_GODOT"])
        generator = Path(os.environ["URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"])
        start = partial(_generated_port, godot, generator, profile)
        report = explore(profile, partial(start, "siglus_explore"), partial(start, "siglus_explore_silent"),
                         max_edges=3, max_depth=2, report_event_counts=True, report_extra_actions=True)
        self.assertEqual(report["status"], "diff")
        windows = {entry["path"]: entry for entry in report["results"]}
        self.assertEqual(windows[()]["first"]["kind"], "action_catalog_incomplete")
        for action in ("advance_key", "advance_pointer"):
            with self.subTest(action=action):
                window = windows[(action,)]
                self.assertEqual(window["status"], "diff")
                self.assertEqual(window["first"], {"kind": "missing_event", "step": 2, "event": "audio.cue",
                                                    "side": "right", "observed": "scene.ready"})
                self.assertEqual(window["event_count_diffs"], {
                    "entries": [{"event": "audio.cue", "left": 1, "right": 0}], "omitted_event_types": 0})
        # A closed mismatch at the same successor is not a traversal blocker.
        # The shared explorer repeats the real prefix and compares one next offer.
        deeper = [entry for entry in windows.values() if len(entry["path"]) == 2]
        self.assertEqual(len(deeper), 1)
        self.assertEqual(deeper[0]["action_window_status"], "pass")
        self.assertEqual(deeper[0]["status"], "not_run")
        self.assertEqual(deeper[0]["first"]["kind"], "action_catalog_incomplete")

    def test_disabled_offer_and_an_actual_missing_submission_refuse(self):
        profile = frontier_profile()
        godot = Path(os.environ["URGAL_SIGLUS_EXPLORE_GODOT"])
        generator = Path(os.environ["URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"])
        with _generated_port(godot, generator, profile, "siglus_explore_short") as port:
            with port.act("advance_key"):
                pass
            self.assertEqual(port.observe()["enabled"], [])
            # A duplicate command cannot cross the wire once the fresh
            # successor no longer offers it.
            with self.assertRaises(Refused), port.act("advance_key"):
                self.fail("duplicate action accepted outside its offer")
            self.assertEqual(port.history, ["advance_key"])
        first_wait_verified = False
        with self.assertRaises(Refused):
            with _generated_port(godot, generator, profile, "siglus_explore",
                                 negative_stale_canvas=True) as port:
                first_wait_verified = port.observe()["state"] == _state({"scene": "first_wait"})
                with port.act("advance_key"):
                    self.fail("actual release without a fresh submission was credited")
        self.assertTrue(first_wait_verified, "negative must reach the same authentic first offer")
