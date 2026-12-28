"""Power the owned Siglus route with generated native files, not a mock core."""
from contextlib import contextmanager
from functools import partial
import hashlib
import os
import re
from pathlib import Path
import unittest

from canvas_phase_window import phase_events
from compare import Refused, explore, load_profile, _stream
from siglus_generated_frontier import _generated_port, _state, _window_rows, frontier_profile, walk_siglus_frontier
from owned_explorer_pipe import _IncompleteMedia


class Packet(unittest.TestCase):
    def test_independent_complete_scene_wipe_palette(self):
        # Generated fixture dimensions/rectangle endpoints, not sampled
        # output from either renderer. All channel differences are even,
        # so progress k/6 has no half-byte tie; exact rational nearest-byte
        # math independently predicts the real WIPE0 scene mixture.
        driver = Path(__file__).with_name("drivers") / "siglus_generated_frontier.gd"
        declared = re.search(r"const WIPE_RASTERS := \[([^\]]+)\]", driver.read_text()).group(1)
        declared = re.findall(r'"([a-f0-9]{64})"', declared)
        black, red, green, blue = (0, 0, 0, 255), (224, 32, 64, 255), (48, 208, 96, 255), (64, 112, 224, 255)
        old = bytearray()
        new = bytearray()
        terminal = bytearray()
        for y in range(120):
            for x in range(160):
                old.extend(red if x < 64 and y < 64 else black)
                new.extend(green if 16 <= x < 64 and 8 <= y < 64 else black)
                terminal.extend(blue if x < 64 and y < 64 else black)
        expected = [hashlib.sha256(bytes((a * (6 - k) + b * k + 3) // 6
                                 for a, b in zip(old, new))).hexdigest() for k in range(7)]
        expected.append(hashlib.sha256(terminal).hexdigest())
        self.assertEqual(declared, expected)
        self.assertEqual(len(set(expected)), 8)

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


    def test_phase_and_level_profiles_cannot_be_mixed(self):
        unused = Path("unused")
        level = frontier_profile(level_bands=True)
        plain = frontier_profile()
        for profile, mode, kwargs in (
                (level, "siglus_explore_wipe", {"level_bands": True}),
                (level, "siglus_explore_wipe", {}),
                (plain, "siglus_explore_cut", {"phase_gap": True}),
                (plain, "siglus_explore", {"level_bands": True})):
            with self.subTest(mode=mode, kwargs=kwargs), self.assertRaises(Refused):
                with _generated_port(unused, unused, profile, mode, **kwargs):
                    self.fail("incompatible generated media profile was launched")

    def test_level_profile_is_explicit_and_closed(self):
        state = _state({"scene": "second_wait"})
        vision = {"status": "observed", "mixed_us": 10, "settled_us": 20}
        old = {"status": "observed", "cue": True}
        band = {**old, "level_band": "louder"}
        with self.assertRaises(Refused):
            _window_rows(state, vision, band)  # Legacy bit schema does not admit it.
        with self.assertRaises(Refused):
            _window_rows(state, vision, old, level_bands=True)
        rows = _window_rows(state, vision, band, level_bands=True)
        self.assertEqual(rows[1]["fields"]["cue"], "wait_exit")
        self.assertEqual(rows[1]["fields"]["level_band"], "louder")
        silent = {"status": "observed", "cue": False, "level_band": "quiet"}
        self.assertEqual([row["event"] for row in _window_rows(state, vision, silent, level_bands=True)],
                         ["frame.submitted", "scene.ready"])
        for bad in ({**band, "level_band": "quiet"}, {**silent, "level_band": "nominal"},
                    {**band, "level_band": "foreign"}, {**band, "peak": [0.6, 0.6]}):
            with self.subTest(bad=bad), self.assertRaises(Refused):
                _window_rows(state, vision, bad, level_bands=True)
        for reason in ("capture_gap", "source_unavailable", "unverified"):
            with self.subTest(reason=reason), self.assertRaises(_IncompleteMedia):
                _window_rows(state, vision, {"status": "incomplete", "reason": reason}, level_bands=True)
        legacy = frontier_profile()
        typed = frontier_profile(level_bands=True)
        self.assertNotIn("level_band", legacy["events"]["audio.cue"]["fields"])
        self.assertEqual(typed["events"]["audio.cue"]["fields"]["level_band"], "str")
        self.assertNotEqual(legacy["right"], typed["right"])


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

    def test_shared_explorer_level_difference_keeps_cue_and_successor(self):
        port_only = frontier_profile(level_bands=True)
        profile = load_profile(_stream({**port_only, "id": "siglus_generated_two_level_ports_v1",
                                        "left": port_only["right"]}))
        godot = Path(os.environ["URGAL_SIGLUS_EXPLORE_GODOT"])
        generator = Path(os.environ["URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"])
        start = partial(_generated_port, godot, generator, profile, "siglus_explore", level_bands=True)
        report = explore(profile, start, partial(start, tone_gain=2.0),
                         max_edges=2, max_depth=1, report_event_counts=True, report_extra_actions=True)
        self.assertEqual(report["status"], "diff")
        windows = {entry["path"]: entry for entry in report["results"]}
        for action in ("advance_key", "advance_pointer"):
            with self.subTest(action=action):
                window = windows[(action,)]
                self.assertEqual(window["status"], "diff")
                self.assertEqual(window["first"], {"kind": "wrong_payload", "step": 2,
                                                    "event": "audio.cue", "fields": ["level_band"]})
                self.assertNotIn("event_count_diffs", window)  # Same cue count; only its level differs.
        same = explore(profile, start, start, max_edges=1, max_depth=1, report_extra_actions=True)
        self.assertEqual(same["status"], "not_run")  # Incomplete catalog is still not a game-wide pass.
        self.assertEqual(same["results"][1]["action_window_status"], "pass")

    def test_unclassified_level_and_muted_source_close_without_trace(self):
        profile = frontier_profile(level_bands=True)
        godot = Path(os.environ["URGAL_SIGLUS_EXPLORE_GODOT"])
        generator = Path(os.environ["URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"])
        with _generated_port(godot, generator, profile, "siglus_explore_silent", level_bands=True) as port:
            with port.act("advance_pointer"):
                self.assertEqual([row["event"] for row in port.window_rows], ["frame.submitted", "scene.ready"])
        self.assertTrue(port._closed)  # Real measured quiet must still close.
        for variant in ({"tone_gain": 1.5}, {"negative_muted_source": True}):
            with self.subTest(variant=variant):
                with _generated_port(godot, generator, profile, "siglus_explore", level_bands=True,
                                     **variant) as port:
                    self.assertEqual(port.observe()["state"], _state({"scene": "first_wait"}))
                    with self.assertRaises(_IncompleteMedia), port.act("advance_key"):
                        self.fail("unverified mixer level was credited as a closed observation")
                self.assertTrue(port._closed)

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


    def _transition_walk(self, mode, *, gap=False):
        old = frontier_profile()
        identity = {"adapter": "siglus_generated_owned_port", "fingerprint": "siglus-owned-cpu-wipe-v1"}
        profile = load_profile(_stream({**old, "id": "siglus_generated_wipe_pair",
                                        "left": identity, "right": identity,
                                        "events": {**old["events"], **phase_events()}}))
        godot = Path(os.environ["URGAL_SIGLUS_EXPLORE_GODOT"])
        generator = Path(os.environ["URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"])
        ports = {"left": [], "right": []}

        @contextmanager
        def start(side, mode, phase_gap=False):
            with _generated_port(godot, generator, profile, mode, phase_gap=phase_gap) as port:
                ports[side].append(port)
                yield port

        report = explore(profile, partial(start, "left", "siglus_explore_wipe"),
                         partial(start, "right", mode, gap),
                         max_edges=3, max_depth=2, report_extra_actions=True, report_event_counts=True)
        self.assertTrue(all(port._closed for group in ports.values() for port in group), report)
        return {edge["path"]: edge for edge in report["results"]}, ports

    def test_real_wipe_and_cut_same_cpu_successor(self):
        windows, ports = self._transition_walk("siglus_explore_cut")
        self.assertEqual(windows[()]["first"]["kind"], "action_catalog_incomplete")
        for action in ("advance_key", "advance_pointer"):
            with self.subTest(action=action):
                row = windows[(action,)]
                self.assertEqual(row["status"], "diff", row)
                self.assertEqual(row["first"], {"kind": "missing_event", "event": "visual.phase",
                                               "step": 1, "side": "right", "observed": "frame.submitted"}, row)
                self.assertEqual(row["event_count_diffs"]["entries"],
                                 [{"event": "visual.phase", "left": 5, "right": 0}], row)
        # Nothing is scripted by the Python scheduler. Both real successors
        # still offer a later action, which the same explorer compares.
        deeper = [edge for path, edge in windows.items() if len(path) == 2]
        self.assertEqual(len(deeper), 1, windows)
        self.assertEqual(deeper[0]["action_window_status"], "pass", deeper)
        for side, group in ports.items():
            receipts = [receipt for port in group for receipt in port.phase_receipts]
            self.assertTrue(any(row[2]["fields"] == {"scene": "scope_end"} for row in receipts), windows)
            for rows, reason, state in receipts:
                self.assertIsNone(reason, windows)
                if state["fields"] == {"scene": "second_wait"}:
                    names = [row["fields"]["phase"] for row in rows[1:-2]]
                    self.assertEqual(names, [f"ramp_{i}" for i in range(1, 6)] if side == "left" else [])

    def test_real_wipe_pair_and_a_missing_observer_sample(self):
        windows, _ = self._transition_walk("siglus_explore_wipe")
        for action in ("advance_key", "advance_pointer"):
            self.assertEqual(windows[(action,)]["action_window_status"], "pass", windows)
        windows, ports = self._transition_walk("siglus_explore_wipe", gap=True)
        for action in ("advance_key", "advance_pointer"):
            edge = windows[(action,)]
            self.assertEqual(edge["status"], "not_run", edge)
            self.assertEqual(edge["first"], {"kind": "adapter_unavailable", "side": "right"}, edge)
            self.assertNotIn("event_count_diffs", edge)
        receipts = [receipt for port in ports["right"] for receipt in port.phase_receipts]
        self.assertTrue(receipts, windows)
        for rows, reason, state in receipts:
            self.assertIsNone(rows)
            self.assertEqual((reason, state["fields"]), ("capture_gap", {"scene": "second_wait"}), windows)


class NativePacket(unittest.TestCase):
    def test_native_scope_and_catalog_are_typed(self):
        from siglus_generated_frontier import _native_state, _native_allowed, native_frontier_profile
        valid = {"scene": "hard_decide", "wait_sequence": 17, "offer_mask": 2}
        self.assertEqual(_native_allowed(valid), {"advance_pointer"})
        self.assertEqual(_native_allowed({**valid, "offer_mask": 0}), set())
        self.assertEqual(_native_allowed({"scene": "scope_unobserved", "wait_sequence": 0, "offer_mask": 0}), set())
        for bad in ({}, {**valid, "offer_mask": True}, {**valid, "offer_mask": 4},
                    {**valid, "wait_sequence": False}, {**valid, "wait_sequence": 0},
                    {**valid, "wait_sequence": 2**53}, {**valid, "scene": "scope_unobserved"},
                    {**valid, "pixels": "foreign"}):
            with self.subTest(bad=bad), self.assertRaises(Refused):
                _native_state(bad)
        self.assertNotEqual(native_frontier_profile()["right"], frontier_profile()["right"])
        for profile, mode in ((frontier_profile(), "siglus_observe_inputs"),
                              (native_frontier_profile(), "siglus_explore")):
            with self.subTest(mode=mode), self.assertRaises(Refused):
                with _generated_port(Path("/not-a-godot"), Path("/not-a-generator"), profile, mode):
                    self.fail("foreign profile launched")


@unittest.skipUnless(os.environ.get("URGAL_SIGLUS_EXPLORE_GODOT") and
                     os.environ.get("URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"),
                     "needs built generated Siglus lane")
class NativeOwnedWaits(unittest.TestCase):
    def setUp(self):
        self.godot = Path(os.environ["URGAL_SIGLUS_EXPLORE_GODOT"])
        self.generator = Path(os.environ["URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"])

    def test_native_discovery_without_color_phase(self):
        from siglus_generated_frontier import walk_siglus_native_frontier
        for first in ("advance_key", "advance_pointer"):
            with self.subTest(first=first):
                report = walk_siglus_native_frontier(self.godot, self.generator, "siglus_observe_inputs", prefer_once=first)
                first_state, second, last = report["states"]
                self.assertEqual(first_state["offer_mask"], 3)
                self.assertEqual(second["offer_mask"], 2)
                self.assertGreater(second["wait_sequence"], first_state["wait_sequence"])
                self.assertEqual(last, {"scene": "scope_unobserved", "wait_sequence": 0, "offer_mask": 0})
                self.assertEqual(report["frontier"], "actions_unverified")
                self.assertEqual([w["action"] for w in report["windows"]], [first, "advance_pointer"])
                self.assertTrue(all(w["events"] == ["frame.submitted"] for w in report["windows"]))
                short = walk_siglus_native_frontier(self.godot, self.generator, "siglus_observe_inputs_short", prefer_once=first)
                self.assertEqual(len(short["states"]), 2)
                self.assertEqual(short["states"][-1], last)
                self.assertEqual(short["frontier"], "actions_unverified")

    def test_native_missing_submission_and_disabled_offer(self):
        from siglus_generated_frontier import native_frontier_profile
        profile = native_frontier_profile()
        with _generated_port(self.godot, self.generator, profile, "siglus_observe_inputs") as port:
            with port.act("advance_key"):
                pass
            self.assertEqual(port.observe()["enabled"], ["advance_pointer"])
            with self.assertRaises(Refused), port.act("advance_key"):
                self.fail("native disabled action escaped the offer")
        for refusal in ({"negative_stale_canvas": True}, {"negative_muted_source": True}):
            reached = False
            with self.subTest(refusal=refusal), self.assertRaises(Refused):
                with _generated_port(self.godot, self.generator, profile, "siglus_observe_inputs",
                                     **refusal) as port:
                    reached = port.observe()["state"]["fields"]["offer_mask"] == 3
                    with port.act("advance_key"):
                        self.fail("native receipt without qualified media was credited")
            self.assertTrue(reached)


    def test_native_two_owned_reference_processes_use_shared_explore(self):
        from siglus_generated_frontier import native_frontier_profile
        port_only = native_frontier_profile()
        profile = load_profile(_stream({**port_only, "id": "siglus_native_two_ports_v1",
                                        "left": port_only["right"]}))
        start = partial(_generated_port, self.godot, self.generator, profile, "siglus_observe_inputs")
        report = explore(profile, start, start, max_edges=3, max_depth=2, report_extra_actions=True)
        self.assertEqual(report["status"], "not_run")
        entries = {entry["path"]: entry for entry in report["results"]}
        self.assertEqual(entries[()]["first"]["kind"], "action_catalog_incomplete")
        for action in ("advance_key", "advance_pointer"):
            self.assertEqual(entries[(action,)]["action_window_status"], "pass")
        deeper = [path for path in entries if len(path) == 2]
        self.assertEqual(len(deeper), 1)
        self.assertEqual(deeper[0][-1], "advance_pointer")
        self.assertEqual(entries[deeper[0]]["action_window_status"], "pass")
