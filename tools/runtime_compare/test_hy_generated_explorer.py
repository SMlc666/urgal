"""Asset-free #51 exploration with one live generated Hy child per branch."""
from contextlib import contextmanager
from functools import partial
from hashlib import sha256
from io import BytesIO
from itertools import groupby
import json
import unittest
from unittest.mock import patch

from canvas_phase_window import phase_action_rows, phase_events
from compare import Refused, explore, load_profile
from generated_explorer_pipe import (GENERATED_GODOT, HY_RETURN_PHASE_WINDOW, _GeneratedHyReturnPort,
                                     _audio_rows, _check, _visual_rows, generated_port)
from hy_choice_generated import choice_profile, replay_choice_recording, start_choice_port
from title_channel import _stream, accepted_action
from reference_replay import replay_recorded_reference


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


    def test_long_return_phase_profile_has_strict_sample_and_packet_budgets(self):
        from queue import Queue
        from types import SimpleNamespace

        from owned_explorer_pipe import OwnedPort

        contract = HY_RETURN_PHASE_WINDOW
        samples = {"status": "observed", "boundary": contract["boundary"], "scope": contract["scope"],
                   "channels": [contract["channel"]], "settled_us": 3_200_000,
                   "samples": [[i, i * 33_000, 33_000 if i < 95 else None, ["album"]] for i in range(96)]}
        rows, reason = phase_action_rows(samples, **contract)
        self.assertIsNone(reason)
        self.assertEqual([r["event"] for r in rows], ["visual.begin", "visual.end"])
        self.assertEqual(phase_action_rows(samples, **dict(contract, max_samples=48)), (None, "invalid"))
        samples["samples"][-1][2] = 33_000
        samples["samples"].append([96, 96 * 33_000, None, ["album"]])
        self.assertEqual(phase_action_rows(samples, **contract), (None, "invalid"))
        self.assertEqual(phase_action_rows(samples, **dict(contract, max_samples=97)), (None, "invalid"))

        for kind, limit in ((OwnedPort, 2048), (_GeneratedHyReturnPort, 4096)):
            for size in (limit, limit + 1):
                with self.subTest(kind=kind.__name__, size=size):
                    offer = {"kind": "offer", "nonce": "a" * 32, "step": 0, "state": {}, "enabled": []}
                    prefix = b"GENERATED "
                    raw = (prefix + json.dumps(offer).encode()).ljust(size - 1) + b"\n"
                    port = object.__new__(kind)
                    port.prefix, port.nonce = prefix, offer["nonce"]
                    port.history, port.action_limit, port.records = [], 2, Queue()
                    port.proc = SimpleNamespace(stdout=BytesIO(raw))
                    port.closed_refusals, port._next = None, port.records.get_nowait
                    port._read_pipe()
                    if size == limit:
                        self.assertEqual(port._reply("offer", {"state", "enabled"}), offer)
                    else:
                        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                            port._reply("offer", {"state", "enabled"})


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
    def run_layout(self, layout, *, wrong_next=False, visual=False, audio=False, recorded=None):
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
        start_right = partial(generated_port, fixture, _parse_state, profile, layout, sessions)
        if recorded is None:
            result = explore(profile, partial(_reference, profile, 0 if media else layout, wrong_next, visual, audio),
                             start_right, max_edges=2 if media else 5, max_depth=2,
                             report_extra_actions=True, report_event_counts=media)
        else:
            assert media
            # Independently authored fixture, not a recording of the tested port.
            model = _Reference(profile, 0, False, visual and recorded, audio and recorded)
            doc = {"schema": 1, "header": model.header, "initial": model.observe(),
                   "steps": [], "end": True}
            for action in ("free_play", "back"):
                with model.act(action) as stream:
                    window = [json.loads(line) for line in stream]
                packet = None
                if action == "free_play":
                    packet = ({"status": "observed", "cue": recorded} if audio else
                              {"status": "observed", "settled_us": 1_200_000 if recorded else 0,
                               "mixed_us": 350_000 if recorded else None})
                doc["steps"].append({"action": action, "window": window, "ready": model.observe(),
                                     "media": packet})
            raw = json.dumps(doc).encode("ascii")
            def admit_media(before, action, target, rows, packet):
                if action == "back" and before["state"]["fields"] == {"scene": "song_select", "selection": "SR01"}:
                    return () if packet is None else None
                if action == "free_play" and before["state"]["fields"] == {"scene": "title", "selection": "none"}:
                    return (("audio", "godot_software_stereo_bus_mix", "activation") if audio else
                            ("visual", "hy_selector_cpu_submit", "mixed"))
                return None

            result = replay_recorded_reference(
                profile, BytesIO(raw), start_right, source="generated_fixture",
                expected_sha256=sha256(raw).hexdigest(),
                admit_state=lambda row: row["fields"] in (_ready("title")["fields"],
                    _ready("song_select", "SR01")["fields"], _ready("song_select", "SR02")["fields"]),
                mode=scope, admit_media=admit_media)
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


class _ChoiceReference:
    """Authored reference behavior, independent of port IDs, code, captions and coordinates."""
    _edges = {
        "none": {"start": ("story_wait", "approach")},
        "approach": {"advance": ("choice_wait", "fork")},
        "fork": {"choose_0": ("story_wait", "shelter"), "choose_2": ("choice_wait", "crossing")},
        "crossing": {"choose_0": ("story_wait", "bridge")},
    }

    def __init__(self, profile, false_hole=False):
        self.header = {"schema": 1, **profile["left"], "status": "ready"}
        self.scene, self.site = "title", "none"
        self.false_hole = false_hole
        self.actions = {name: partial(self.act, name)
                        for name in ("start", "advance", "choose_0", "choose_1", "choose_2", "choose_3")}

    def observe(self):
        offered = list(self._edges.get(self.site, ()))
        if self.false_hole and self.site == "fork":
            offered.append("choose_1")
        return {"state": {"event": "scene.ready", "t_us": 0, "fields": {"scene": self.scene, "site": self.site}},
                "enabled": offered, "terminal": False, "catalog_complete": False}

    @contextmanager
    def act(self, name):
        # A forged claimed offer can't be used as a verb, even on this side.
        assert name in self._edges.get(self.site, ()), name
        self.scene, self.site = self._edges[self.site][name]
        yield _stream(self.header, accepted_action(name), self.observe()["state"], {"end": True})


@contextmanager
def _choice_reference(profile, false_hole=False):
    yield _ChoiceReference(profile, false_hole)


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

    def test_discovered_authored_slots_and_consecutive_choice_with_fresh_port_sessions(self):
        profile = choice_profile()
        sessions = []
        report = explore(profile, partial(_choice_reference, profile, True),
                         partial(start_choice_port, profile, sessions), max_edges=6, max_depth=4,
                         report_extra_actions=True)
        edges = {row["path"]: row for row in report["results"]}
        prefix = ("start", "advance")
        for path in [("start",), prefix, prefix + ("choose_0",),
                     prefix + ("choose_2",), prefix + ("choose_2", "choose_0")]:
            self.assertEqual(edges[path]["action_window_status"], "pass", report)
            self.assertEqual(edges[path]["status"], "not_run", report)  # Unverified catalog, closed action window.
        bad = edges[prefix + ("choose_1",)]
        self.assertEqual(bad["first"], {"kind": "action_catalog_incomplete", "side": "right"}, report)
        self.assertEqual(report["status"], "not_run", report)
        histories = [tuple(history) for _, history in sessions]
        self.assertIn(prefix + ("choose_0",), histories)
        self.assertIn(prefix + ("choose_2", "choose_0"), histories)
        self.assertNotEqual(id(sessions[-1][1]), id(sessions[-2][1]))
        self.assertTrue(all("choose_1" not in path and "choose_3" not in path for path in histories))

    def test_wrong_authored_jump_is_diff_even_with_correct_slot_receipt(self):
        profile = choice_profile()
        for continuous in (False, True):
            with self.subTest(continuous=continuous):
                sessions = []
                report = explore(profile, partial(_choice_reference, profile),
                                 partial(start_choice_port, profile, sessions, fixture_case=1),
                                 max_edges=3, max_depth=3, report_extra_actions=True, continuous=continuous)
                path = ("start", "advance", "choose_0")
                edge = next(row for row in report["results"] if row["path"] == path)
                self.assertEqual((report["status"], edge["status"], edge["first"]["kind"]),
                                 ("diff", "diff", "wrong_payload"), report)
                self.assertEqual(set(edge["first"]["fields"]), {"scene", "site"}, report)
                self.assertIn(path, [tuple(history) for _, history in sessions])


    def test_stale_projection_and_disabled_slot_do_not_consume(self):
        profile = choice_profile()
        # This generated child reaches its first choice, re-presents the same
        # list, verifies the old snapshot cannot submit, and tries the disabled
        # hole via its local adapter. It exposes a wire only after neither
        # attempt consumed a VM operand and the same wait is still active.
        with start_choice_port(profile, [], fixture_case=2) as port:
            self.assertEqual(port.observe()["enabled"], ["choose_0", "choose_2"])
            with self.assertRaises(Refused), port.act("choose_1"):
                self.fail("disabled ordinal sent to Godot")
            self.assertEqual(port.history, [])
            with port.act("choose_2"):
                self.assertEqual(port.observe()["state"]["fields"],
                                 {"scene": "choice_wait", "site": "crossing"})

    def test_pinned_recording_replays_one_branch_only_and_refuses_unknown_site(self):
        profile = choice_profile()
        model = _ChoiceReference(profile)
        record = {"schema": 1, "header": model.header, "initial": model.observe(), "steps": [], "end": True}
        actions = ("start", "advance", "choose_2", "choose_0")
        for name in actions:
            with model.act(name) as stream:
                record["steps"].append({"action": name, "window": [json.loads(line) for line in stream],
                                        "ready": model.observe()})
        raw = json.dumps(record, separators=(",", ":")).encode("ascii")
        sessions = []
        outcome = replay_choice_recording(BytesIO(raw), expected_sha256=sha256(raw).hexdigest(), sessions=sessions)
        self.assertEqual((outcome["recorded_path_status"], outcome["status"], outcome["original_live"]),
                         ("pass", "not_run", False), outcome)
        self.assertIn(actions, [tuple(history) for _, history in sessions])
        self.assertIn("recorded_offer_without_window", [item["kind"] for item in outcome["frontier"]])
        self.assertFalse(any(tuple(history) == ("start", "advance", "choose_0") for _, history in sessions))

        self.assertEqual((len(sessions), sum(len(history) for _, history in sessions)), (5, 10))
        sessions.clear()
        retained = replay_choice_recording(BytesIO(raw), expected_sha256=sha256(raw).hexdigest(),
                                           sessions=sessions, continuous=True)
        self.assertEqual(retained, outcome)  # Includes the uncovered alternate authored slot.
        self.assertEqual([tuple(history) for _, history in sessions], [actions])

        @contextmanager
        def missing_close_proof(profile, starts):
            with start_choice_port(profile, starts) as port:
                yield port
            port._closed = False  # Fault injection: no usable X/EOF close evidence.

        sessions.clear()
        with patch("hy_choice_generated.start_choice_port", missing_close_proof):
            unsealed = replay_choice_recording(BytesIO(raw), expected_sha256=sha256(raw).hexdigest(),
                                               sessions=sessions, continuous=True)
        self.assertEqual([tuple(history) for _, history in sessions], [actions])
        self.assertNotIn("recorded_path_status", unsealed)
        self.assertEqual(unsealed["results"], [{"path": (), "status": "not_run",
                                               "first": {"kind": "explore_action_receipt"}}])

        record["steps"][1]["ready"]["state"]["fields"]["site"] = "forged_site"
        raw = json.dumps(record, separators=(",", ":")).encode("ascii")
        sessions.clear()
        outcome = replay_choice_recording(BytesIO(raw), expected_sha256=sha256(raw).hexdigest(), sessions=sessions)
        self.assertEqual(outcome["first"], {"kind": "recording_scope", "side": "left"}, outcome)
        self.assertFalse(sessions)  # Refused before any owned child opens.


class _ReturnPhaseReference:
    # A reference owns only semantic offers/expected paints, never the
    # right's input geometry, atlas, mask, clock, or phase packet.
    _edges = {
        ("title", "none"): {"album": ("album", "page_1"), "free_play": ("song_select", "SR01")},
        ("album", "page_1"): {"album_exit": ("title", "none"), "album_page_two": ("album", "page_2")},
        ("album", "page_2"): {"album_exit": ("title", "none"), "album_page_one": ("album", "page_1")},
        ("song_select", "SR01"): {"next": ("song_select", "SR02")},
        ("song_select", "SR02"): {"back": ("song_select", "SR01")},
    }

    def __init__(self, profile):
        self.header = {"schema": 1, **profile["left"], "status": "ready"}
        self.state = ("title", "none")
        self.actions = {name: partial(self.act, name) for choices in self._edges.values() for name in choices}

    def observe(self):
        return _view(self.state, self._edges[self.state], complete=False)

    @contextmanager
    def act(self, name):
        self.state = self._edges[self.state][name]
        expected = (("begin", "album"), ("phase", "dim"), ("phase", "loading"),
                    ("phase", "erase_right"), ("phase", "title"), ("end", "title"))
        rows = tuple({"event": "visual." + event, "t_us": i, "fields": {"phase": phase}}
                     for i, (event, phase) in enumerate(expected)) if name == "album_exit" else ()
        yield _stream(self.header, accepted_action(name), *rows,
                      {**self.observe()["state"], "t_us": len(rows)}, {"end": True})


class HyGeneratedVisualExplorerTests(_GeneratedExplorerCase):
    def test_discovered_story_advance_observes_independent_idle_actor_tracks(self):
        from generated_explorer_pipe import HY_IDLE_ACTOR_WINDOW

        phase_event = "hy.actor_idle"
        eye = "open.half.shut.half.open.half.shut.half.open"
        feather = ".".join(("rest", *("first", "second", "first", "rest") * 3))
        contract = HY_IDLE_ACTOR_WINDOW
        profile = load_profile(_stream({
            "schema": 1, "id": "hy_generated_idle_actor",
            "left": {"adapter": "hy_idle_story_model", "fingerprint": "r1"},
            "right": {"adapter": "hy_idle_story_child", "fingerprint": "r1"},
            "events": {"scene.ready": {"fields": {"scene": "str", "selection": "str"}},
                       "action.accepted": {"fields": {"name": "str"}},
                       phase_event: {"fields": {"eye": "str", "feather": "str"}}},
            "route": [{"expect": "scene.ready"}],
        }))

        class Reference:
            # Independent order of each generated pose track. No right
            # script offset, pixel coordinates, interleaving, or clock.
            edges = {
                ("title", "none"): {"start": ("story_wait", "none"), "free_play": ("song_select", "SR01")},
                ("song_select", "SR01"): {"next": ("song_select", "SR02")},
                ("song_select", "SR02"): {"back": ("song_select", "SR01")},
                ("story_wait", "none"): {"advance": ("story_wait", "none")},
            }
            header = {"schema": 1, **profile["left"], "status": "ready"}

            def __init__(self):
                self.state = ("title", "none")
                self.actions = {a: partial(self.act, a) for offers in self.edges.values() for a in offers}

            def observe(self):
                return _view(self.state, self.edges[self.state], complete=False)

            @contextmanager
            def act(self, action):
                self.state = self.edges[self.state][action]
                passive = ({"event": phase_event, "t_us": 0, "fields": {"eye": eye, "feather": feather}},) \
                    if action == "advance" else ()
                yield _stream(self.header, accepted_action(action), *passive, self.observe()["state"], {"end": True})

        @contextmanager
        def reference():
            yield Reference()

        def mapped(state):
            return _ready("story_wait") if state == {"scene": "story_wait"} else _parse_state(state)

        expected = (("open", "rest"), ("open", "rest"))
        for variant, changed in ((0, None), (1, "eye"), (2, "feather"), (3, "gap")):
            with self.subTest(variant=variant):
                packets, sessions = [], []
                factory = partial(generated_port, "hy_idle_actor", mapped, profile, variant, sessions,
                                  visual_packets=packets)
                report = explore(profile, reference, factory, max_edges=4, max_depth=2,
                                 report_event_counts=True, report_extra_actions=True)
                self.assertEqual({tuple(h) for _, h in sessions if len(h) == 2},
                                 {("start", "advance"), ("free_play", "next")}, report)
                outcomes = {edge["path"]: edge for edge in report["results"]}
                self.assertTrue(all(outcomes[p]["action_window_status"] == "pass"
                                    for p in (("free_play",), ("free_play", "next"), ("start",))), report)
                match = outcomes["start", "advance"]
                packet, = packets  # Only the actual fresh WAIT chosen by Advance has a passive scope.
                self.assertEqual((packet["boundary"], packet["scope"]), (contract["boundary"], contract["scope"]))
                if changed == "gap":
                    self.assertEqual((packet["status"], packet["reason"]), ("incomplete", "capture_gap"), report)
                    self.assertEqual((report["status"], match["first"]),
                                     ("not_run", {"kind": "adapter_unavailable", "side": "right"}), report)
                    self.assertNotIn("action_window_status", match)
                    continue
                samples = packet["samples"]
                self.assertEqual([r[0] for r in samples], list(range(len(samples))))
                self.assertEqual((tuple(samples[0][3]), tuple(samples[-1][3])), expected)
                tracks = [".".join(name for name, _ in groupby(s[3][i] for s in samples)) for i in range(2)]
                self.assertEqual(tracks, ["open" if changed == "eye" else eye,
                                          "rest" if changed == "feather" else feather], report)
                if changed is None:
                    self.assertEqual((report["status"], match["action_window_status"]), ("not_run", "pass"), report)
                else:
                    self.assertEqual((report["status"], match["first"]["kind"], match["first"]["event"],
                                      match["first"]["fields"]), ("diff", "wrong_payload", phase_event, [changed]),
                                     report)
                    self.assertNotIn("event_count_diffs", match)

    def test_shared_exploration_compares_real_loading_and_ordered_title_erasure(self):
        profile = load_profile(_stream({
            "schema": 1, "id": "hy_generated_return_phases",
            "left": {"adapter": "hy_generated_return_model", "fingerprint": "r1"},
            "right": {"adapter": "hy_generated_return_child", "fingerprint": "r1"},
            "events": {"scene.ready": {"fields": {"scene": "str", "selection": "str"}},
                       "action.accepted": {"fields": {"name": "str"}}, **phase_events()},
            "route": [{"expect": "scene.ready"}],
        }))

        def mapped(state):
            if (type(state) is dict and set(state) == {"scene", "selection"}
                    and state["scene"] == "album" and state["selection"] in ("page_1", "page_2")):
                return _ready("album", state["selection"])
            return _parse_state(state)

        @contextmanager
        def reference():
            yield _ReturnPhaseReference(profile)

        next_packet = _GeneratedHyReturnPort._next
        for variant, wait, erase in ((2, "loading", "erase_right"), (3, "blank", "erase_right"),
                                     (4, "loading", "uniform"), (5, "loading", "erase_left"), (6, None, None)):
            with self.subTest(variant=variant):
                sizes, packets, sessions = [], [], []

                def measure(port):
                    raw = next_packet(port)
                    if type(raw) is bytes and b'"post_action"' in raw:
                        sizes.append(len(port.prefix) + len(raw))
                    return raw

                factory = partial(generated_port, "hy_return_phases", mapped, profile, variant, sessions,
                                  visual_packets=packets)
                with patch.object(_GeneratedHyReturnPort, "_next", measure):
                    report = explore(profile, reference, factory, max_edges=5, max_depth=2,
                                     report_extra_actions=True, report_event_counts=True)
                self.assertEqual({tuple(h) for _, h in sessions if len(h) == 2},
                                 {("album", "album_exit"), ("album", "album_page_two"), ("free_play", "next")}, report)
                outcomes = {edge["path"]: edge for edge in report["results"]}
                for path in (("album",), ("album", "album_page_two"), ("free_play",), ("free_play", "next")):
                    self.assertEqual(outcomes[path]["action_window_status"], "pass", report)
                packet, = packets
                self.assertEqual(packet["boundary"], "cpu_canvas_submit")
                size, = sizes
                self.assertLessEqual(size, 4096)
                returned = outcomes["album", "album_exit"]
                if wait is None:
                    self.assertEqual((packet["status"], packet["reason"]), ("incomplete", "capture_gap"))
                    self.assertEqual((report["status"], returned["first"]),
                                     ("not_run", {"kind": "adapter_unavailable", "side": "right"}), report)
                    self.assertNotIn("action_window_status", returned)
                    self.assertNotIn("event_count_diffs", returned)
                    continue
                seqs = [sample[0] for sample in packet["samples"]]
                self.assertEqual(seqs, list(range(len(seqs))))
                self.assertLessEqual(len(seqs), 96)
                stages = [name for name, _ in groupby(sample[3][0] for sample in packet["samples"])]
                self.assertEqual(stages, ["album", "dim", wait, erase, "title"], report)
                if variant == 2:
                    self.assertEqual((report["status"], returned["action_window_status"]), ("not_run", "pass"), report)
                else:
                    self.assertEqual((report["status"], returned["first"]["kind"], returned["first"]["event"]),
                                     ("diff", "wrong_payload", "visual.phase"), report)
                    self.assertEqual(returned["first"]["fields"], ["phase"])
                    self.assertNotIn("event_count_diffs", returned)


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


class HyRecordedMediaExplorerTests(_GeneratedExplorerCase):
    def assert_recorded_successor(self, report, paired):
        self.assertEqual(paired, [("free_play", "back")], report)
        edge = next(row for row in report["results"] if row["path"] == paired[0])
        self.assertEqual((edge["action_window_status"], edge["status"]), ("pass", "not_run"), report)
        self.assertEqual(edge["first"], {"kind": "action_catalog_unsupported", "side": "left"})
        self.assertNotIn("event_count_diffs", edge)
        self.assertTrue(any(item["kind"] == "recorded_offer_without_window" for item in report["frontier"]))

    def test_recorded_visual_cut_and_mix(self):
        for expected, layout, verdict in ((True, 0, "pass"), (True, 1, "diff"),
                                          (False, 0, "diff"), (False, 1, "pass")):
            with self.subTest(expected=expected, layout=layout):
                report, paired = self.run_layout(layout, visual=True, recorded=expected)
                edge = next(row for row in report["results"] if row["path"] == ("free_play",))
                self.assertEqual(report["comparison_scope"], "recorded_visual_path")
                self.assertEqual(edge.get("action_window_status", edge["status"]), verdict, report)
                self.assert_recorded_successor(report, paired)
                if verdict == "diff":
                    self.assertEqual(edge["event_count_diffs"]["entries"],
                                     [{"event": "visual.transition", "left": int(expected),
                                       "right": int(not expected)}])

    def test_recorded_audio_presence_quiet_and_unobserved(self):
        for expected, layout, verdict in ((True, 0, "pass"), (True, 1, "diff"),
                                          (False, 0, "diff"), (False, 1, "pass"),
                                          (True, 2, "not_run"), (True, 3, "not_run")):
            with self.subTest(expected=expected, layout=layout):
                report, paired = self.run_layout(layout, audio=True, recorded=expected)
                edge = next(row for row in report["results"] if row["path"] == ("free_play",))
                self.assertEqual(report["comparison_scope"], "recorded_audio_path")
                self.assertEqual(edge.get("action_window_status", edge["status"]), verdict, report)
                if verdict == "diff":
                    self.assertEqual(edge["event_count_diffs"]["entries"],
                                     [{"event": "audio.cue", "left": int(expected),
                                       "right": int(not expected)}])
                    self.assert_recorded_successor(report, paired)
                elif verdict == "not_run":
                    self.assertFalse(paired)
                    self.assertNotIn("event_count_diffs", edge)
                else:
                    self.assert_recorded_successor(report, paired)
