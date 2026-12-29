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
from compare import Refused, explore, load_profile, _stream, accepted_action, read_trace
from generated_explorer_pipe import (GENERATED_GODOT, HY_RETURN_PHASE_WINDOW, _GeneratedHyReturnPort,
                                     _audio_rows, _check, _visual_rows, generated_port)
from hy_choice_generated import _ready as _choice_ready, choice_profile, replay_choice_recording, start_choice_port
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


    def test_idle_actor_mutation_is_not_admitted_as_reference(self):
        for variant in (1, 2, 3):
            with self.subTest(variant=variant), self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                with generated_port("hy_idle_actor", None, {}, variant, [], side="left"):
                    self.fail("an invalid reference must not open a child")

    def test_weather_phase_mutations_are_not_admitted_as_reference(self):
        for variant in (0, 1, 2, 3, 5, 6, 7):
            with self.subTest(variant=variant), self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                with generated_port("hy_idle_weather", None, {}, variant, [], side="left"):
                    self.fail("an invalid reference must not open a child")

    def test_logical_weather_mutations_are_not_admitted_as_reference(self):
        for variant in (4, 9, 10, 11, 12, 13):
            with self.subTest(variant=variant), self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                with generated_port("hy_idle_weather_timing", None, {}, variant, [], side="left"):
                    self.fail("an invalid reference must not open a child")

    def test_return_phase_mutations_are_not_admitted_as_reference(self):
        for variant in (0, 1, 3, 4, 5, 6):
            with self.subTest(variant=variant), self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                with generated_port("hy_return_phases", None, {}, variant, [], side="left"):
                    self.fail("an invalid reference must not open a child")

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
    def test_only_observed_audible_cue_can_be_the_authored_live_reference(self):
        for packet in ({"status": "observed", "cue": False},
                       {"status": "incomplete", "reason": "capture_gap"}):
            with self.subTest(packet=packet), self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
                _audio_rows(_ready("song_select", "SR01"), packet, require_cue=True)
        for variant in (1, 2, 3):
            with self.subTest(variant=variant), self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                with generated_port("hy_audio", None, {}, variant, [], side="left"):
                    self.fail("an invalid reference must not open a child")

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
            assert not audio, "live audio needs a separately observed reference"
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


@unittest.skipUnless(GENERATED_GODOT, "requires the imported project and Godot")
class HyGeneratedUnpairedPruningTests(unittest.TestCase):
    def test_real_selector_without_peer_play_handler_retains_only_supported_next(self):
        profile=load_profile(_stream({"schema":1,"id":"hy_generated_pruned_selector",
            "left":{"adapter":"hy_selector_generated_model","fingerprint":"pruning-model"},
            "right":{"adapter":"hy_selector_generated_child","fingerprint":"pruning-fixture"},
            "events":{"scene.ready":{"fields":{"scene":"str","selection":"str"}},
                      "action.accepted":{"fields":{"name":"str"}}},"route":[{"expect":"scene.ready"}]}))
        sessions=[]
        result=explore(profile,partial(_reference,profile,1,False),
            partial(generated_port,"hy",_parse_state,profile,1,sessions),
            continuous=True,report_extra_actions=True,prune_unpaired_actions=True,max_depth=2,max_edges=2)
        self.assertEqual(len(sessions),1,result)
        self.assertEqual(sessions[0][1],["free_play","next"])
        edges={r["path"]:r for r in result["results"]}
        self.assertEqual(edges[("free_play","next")]["action_window_status"],"pass",result)
        self.assertIn({"path":("free_play","play"),"kind":"unsupported_action","side":"right"},result["frontier"])
        self.assertNotIn(("free_play","play"),edges)
        self.assertEqual(result["status"],"not_run")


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
    def test_unoffered_callback_cannot_dispatch_in_a_later_native_offer(self):
        profile = load_profile(_stream({
            "schema": 1, "id": "hy_generated_offer_lease",
            "left": {"adapter": "hy_generated_reference", "fingerprint": "fixture-left"},
            "right": {"adapter": "hy_generated_owned", "fingerprint": "fixture-right"},
            "events": {"scene.ready": {"fields": {'scene': 'str', 'selection': 'str'}},
                       "action.accepted": {"fields": {"name": "str"}}},
            "route": [{"expect": "scene.ready"}],
        }))
        with generated_port("hy", _parse_state, profile, 0, []) as port:
            self.assertNotIn("next", port.observe()["enabled"])
            retired = port.actions["next"]
            delayed = retired()  # Even a context created before the offer must not acquire the later lease.
            with port.actions["free_play"]() as stream:
                self.assertEqual(read_trace(profile, "right", stream)[0], accepted_action("free_play"))
            current = port.observe()
            self.assertIn("next", current["enabled"])
            for revoked in (retired(), delayed):
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), revoked:
                    self.fail("retired callback reached the current offered native control")
                self.assertEqual(port.history, ["free_play"])
                self.assertEqual(port.observe(), current)
            with port.actions["next"]() as stream:
                self.assertEqual(read_trace(profile, "right", stream)[0], accepted_action("next"))
        self.assertEqual(port.history, ["free_play", "next"])
        self.assertTrue(port._closed and port.proc.returncode == 0)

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

    def test_actual_reference_discovers_both_slots_and_wrong_branch_without_an_action_table(self):
        # Retain the independent authored-model and recording tests above.
        # Here an independently launched healthy VM has a different pinned
        # program layout and panel geometry. Only its actual enabled actions
        # drive the shared explorer. The scoped site labels are code-bound
        # generated fixture facts, not cross-session object IDs.
        profile = load_profile(_stream({
            "schema": 1, "id": "hy_generated_choice_live_pair",
            "left": {"adapter": "hy_choice_relocated_fixture", "fingerprint": "choice-relocated-normal-v1"},
            "right": {"adapter": "hy_choice_generated_fixture", "fingerprint": "choice-normal-or-mutant-v1"},
            "events": choice_profile()["events"],
            "route": [{"expect": "scene.ready"}],
        }))
        prefix = ("start", "advance")
        for variant in (0, 1):
            with self.subTest(variant=variant):
                sessions = {"left": [], "right": []}
                left = partial(generated_port, "hy_choice", _choice_ready, profile, 3,
                               sessions["left"], side="left")
                right = partial(generated_port, "hy_choice", _choice_ready, profile, variant,
                                sessions["right"])
                report = explore(profile, left, right, max_edges=5, max_depth=4,
                                 continuous=True, report_extra_actions=True)
                rows = {row["path"]: row for row in report["results"]}
                paths = (prefix + ("choose_0",), prefix + ("choose_2",))
                self.assertEqual(rows[prefix]["action_window_status"], "pass", report)
                self.assertNotIn(prefix + ("choose_1",), rows, report)
                self.assertNotIn(prefix + ("choose_3",), rows, report)
                for histories in sessions.values():
                    observed = {tuple(history) for _, history in histories}
                    self.assertTrue(all(any(h[:len(p)] == p for h in observed) for p in paths), report)
                    self.assertTrue(all("choose_1" not in h and "choose_3" not in h for h in observed), report)
                if variant == 0:
                    for path in (*paths, prefix + ("choose_2", "choose_0")):
                        self.assertEqual(rows[path]["action_window_status"], "pass", report)
                    self.assertEqual(report["status"], "not_run", report) # Partial catalogs.
                else:
                    for path in paths:
                        self.assertEqual(rows[path]["first"]["kind"], "wrong_payload", report)
                        self.assertEqual(set(rows[path]["first"]["fields"]), {"scene", "site"}, report)
                    self.assertEqual(report["status"], "diff", report)

    def test_late_unmapped_live_successor_cannot_publish_an_unclosed_prefix(self):
        profile = load_profile(_stream({
            **choice_profile(), "id": "hy_generated_unclosed_successor",
            "left": {"adapter": "hy_choice_relocated_fixture", "fingerprint": "choice-relocated-normal-v1"},
        }))
        for refuse in (False, True):
            with self.subTest(refuse=refuse):
                reached = {"left": [], "right": []}
                children = {"left": [], "right": []}

                @contextmanager
                def start(side, layout):
                    def ready(fields):
                        row = _choice_ready(fields)  # A real, well-formed second VM reply.
                        reached[side].append(row["fields"])
                        if refuse and side == "right" and fields["scene"] == "choice_wait":
                            raise Refused("explore_settlement")  # Not admitted by this adapter.
                        return row

                    with generated_port("hy_choice", ready, profile, layout, [], side=side) as port:
                        children[side].append(port)
                        yield port

                report = explore(profile, partial(start, "left", 3), partial(start, "right", 0),
                                 max_edges=2, max_depth=2, continuous=True, report_extra_actions=True)
                left, = children["left"]
                right, = children["right"]
                self.assertNotEqual(left.proc.pid, right.proc.pid)
                for side, port in (("left", left), ("right", right)):
                    self.assertEqual(port.history, ["start", "advance"])
                    self.assertEqual(reached[side], [{"scene": "title", "site": "none"},
                                     {"scene": "story_wait", "site": "approach"},
                                     {"scene": "choice_wait", "site": "fork"}])
                    self.assertIsNotNone(port.proc.poll())
                    self.assertTrue(port.proc.stdin.closed and port.proc.stdout.closed)
                    self.assertFalse(port.receiver.is_alive())
                self.assertEqual(right._closed, not refuse)
                self.assertEqual(report["status"], "not_run", report)
                if refuse:
                    self.assertEqual(report["results"], [
                        {"path": (), "status": "not_run", "first": {"kind": "explore_action_receipt"}},
                        {"path": ("start", "advance"), "status": "not_run",
                         "first": {"kind": "explore_settlement", "side": "right"}},
                    ], report)
                    self.assertEqual(report["frontier"], [
                        {"at": (), "kind": "blocked_branch"},
                        {"at": ("start", "advance"), "kind": "blocked_branch"},
                    ], report)
                else:
                    self.assertTrue(left._closed)
                    self.assertEqual([row["action_window_status"] for row in report["results"][1:]],
                                     ["pass", "pass"], report)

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


class HyGeneratedVisualExplorerTests(_GeneratedExplorerCase):
    def test_discovered_story_advance_observes_independent_idle_actor_tracks(self):
        self._compare_live_idle_actor(0, None)

    def test_discovered_idle_actor_reports_frozen_eyes(self):
        self._compare_live_idle_actor(1, "eye")

    def test_discovered_idle_actor_reports_frozen_feathers(self):
        self._compare_live_idle_actor(2, "feather")

    def test_discovered_idle_actor_capture_gap_is_not_a_difference(self):
        self._compare_live_idle_actor(3, "gap")

    def test_discovered_story_advance_observes_independent_window_rain_and_colon(self):
        self._compare_live_idle_actor(4, None, weather=True)

    def test_discovered_idle_weather_reports_absent_window_rain(self):
        self._compare_live_idle_actor(5, "rain", weather=True)

    def test_discovered_idle_weather_reports_absent_clock_colon(self):
        self._compare_live_idle_actor(6, "colon", weather=True)

    def test_discovered_idle_weather_capture_gap_is_not_a_difference(self):
        self._compare_live_idle_actor(7, "gap", weather=True)

    def test_discovered_idle_weather_compares_qualified_logical_delivery(self):
        self._compare_live_idle_actor(8, None, weather=True, timing=True)

    def test_discovered_idle_weather_reports_logical_rain_delay_with_same_phases(self):
        self._compare_live_idle_actor(9, "rain_deliveries", weather=True, timing=True)

    def test_discovered_idle_weather_reports_logical_colon_delay_with_same_phases(self):
        self._compare_live_idle_actor(10, "colon_deliveries", weather=True, timing=True)

    def test_discovered_idle_weather_other_clock_origin_is_not_a_delay(self):
        self._compare_live_idle_actor(11, None, weather=True, timing=True, other_colon=True)

    def test_discovered_idle_weather_keeps_rain_delay_with_unverified_colon(self):
        self._compare_live_idle_actor(12, "rain_deliveries", weather=True, timing=True, other_colon=True)

    def test_discovered_idle_weather_logical_axis_still_refuses_stale_terminal(self):
        self._compare_live_idle_actor(13, "gap", weather=True, timing=True)

    def _compare_live_idle_actor(self, variant, changed, *, weather=False, timing=False, other_colon=False):
        from generated_explorer_pipe import HY_IDLE_ACTOR_WINDOW, HY_IDLE_WEATHER_WINDOW, HY_IDLE_WEATHER_TIMING

        fixture = "hy_idle_weather_timing" if timing else ("hy_idle_weather" if weather else "hy_idle_actor")
        phase_event = "hy.weather_idle" if weather else "hy.actor_idle"
        contract = HY_IDLE_WEATHER_TIMING if timing else (HY_IDLE_WEATHER_WINDOW if weather else HY_IDLE_ACTOR_WINDOW)
        healthy = {"eye": "open.half.shut.half.open.half.shut.half.open",
                   "feather": ".".join(("rest", *("first", "second", "first", "rest") * 3))}
        if weather:
            healthy.update(rain="dry.wet.dry.wet.dry", colon="on.off.on.off")
        expected_axes = {}
        if timing:
            expected_axes = {"delivery_basis": contract["logical_delivery"]["basis"],
                             "rain_deliveries": "d0.3.4.5.6", "colon_deliveries": "d0.0.0.0"}
        profile = load_profile(_stream({
            "schema": 1, "id": contract["scope"] + ("_logical" if timing else ""),
            "left": {"adapter": f"{fixture}_reference", "fingerprint": "r1"},
            "right": {"adapter": f"{fixture}_child", "fingerprint": "r1"},
            "events": {"scene.ready": {"fields": {"scene": "str", "selection": "str"}},
                       "action.accepted": {"fields": {"name": "str"}},
                       phase_event: {"fields": dict.fromkeys(healthy | expected_axes, "str")}},
            "route": [{"expect": "scene.ready"}],
        }))

        def mapped(state):
            return _ready("story_wait") if state == {"scene": "story_wait"} else _parse_state(state)

        def tracks(packet):
            self.assertEqual((packet["status"], packet["boundary"], packet["scope"]),
                             ("observed", contract["boundary"], contract["scope"]))
            samples = packet["samples"]
            self.assertEqual([r[0] for r in samples], list(range(len(samples))))
            start = ["open", "rest", "dry"] if weather else ["open", "rest"]
            self.assertEqual(samples[0][3][:len(start)], start)
            self.assertEqual(samples[-1][3], start + ["off"] if weather else start)
            return {channel: ".".join(name for name, _ in groupby(s[3][i] for s in samples))
                    for i, channel in enumerate(healthy)}

        # Assert all independent, normally discovered sibling actions; no
        # route, fake offer, or expected visual event is supplied to explore.
        sibling_paths = {("free_play", action) for action in ("back", "exit", "next")}
        story_path = ("start", "advance")
        packets = {"left": [], "right": []}
        sessions = {"left": [], "right": []}

        @contextmanager
        def start(side, layout):
            with generated_port(fixture, mapped, profile, layout, sessions[side],
                                side=side, visual_packets=packets[side]) as port:
                yield port
            self.assertTrue(port._closed)

        options = ({"aligned_payload_keys": {phase_event: ("delivery_basis",)},
                    "unverified_payload_fields": {phase_event: ("rain_deliveries", "colon_deliveries")}}
                   if timing else {})
        left = 8 if timing else (4 if weather else 0)
        report = explore(profile, partial(start, "left", left), partial(start, "right", variant),
                         max_edges=6, max_depth=2, report_event_counts=True, report_extra_actions=True, **options)
        # Keep the independent authored phase oracle in addition
        # to the real reference. A shared loss must still fail.
        self.assertEqual(len(packets["left"]), 1, report)
        self.assertEqual(tracks(packets["left"][0]), healthy, report)
        if timing:
            from canvas_phase_window import phase_action_tracks
            self.assertEqual(phase_action_tracks(packets["left"][0], **contract), (healthy | expected_axes, None),
                             report)
        for side, children in sessions.items():
            self.assertTrue(all(set(offers) == {"free_play", "start"} for offers, _ in children), side)
            self.assertEqual({tuple(h) for _, h in children if len(h) == 2},
                             sibling_paths | {story_path}, (side, report))
        outcomes = {edge["path"]: edge for edge in report["results"]}
        for path in sibling_paths | {("free_play",), ("start",)}:
            self.assertEqual(outcomes[path]["action_window_status"], "pass", report)
            self.assertEqual(outcomes[path]["first"], {"kind": "action_catalog_incomplete", "side": "left"},
                             report)
        match = outcomes[story_path]
        self.assertEqual(len(packets["right"]), 1, report)
        packet = packets["right"][0]
        self.assertEqual((packet["boundary"], packet["scope"]), (contract["boundary"], contract["scope"]))
        if changed == "gap":
            self.assertEqual((packet["status"], packet["reason"]), ("incomplete", "capture_gap"), report)
            self.assertEqual((report["status"], match["first"]),
                             ("not_run", {"kind": "adapter_unavailable", "side": "right"}), report)
            self.assertNotIn("action_window_status", match)
            return
        frozen = {"eye": "open", "feather": "rest", "rain": "dry", "colon": "off"}
        expected = healthy if changed not in frozen else {**healthy, changed: frozen[changed]}
        self.assertEqual(tracks(packet), expected, report)
        if timing:
            late = {"rain_deliveries": "d0.4.5.6.7", "colon_deliveries": "d0.1.1.1"}
            axes = expected_axes if changed is None else {**expected_axes, changed: late[changed]}
            if other_colon:
                self.assertTrue(packet["logical_delivery"]["origins"]["colon"].startswith("wait_6_phase_"), report)
                axes = {**axes, "colon_deliveries": "unverified"}
                self.assertEqual(match["payload_coverage"], {"status": "partial",
                    "entries": [{"step": 1, "event": phase_event, "left": [], "right": ["colon_deliveries"]}],
                    "omitted_occurrences": 0}, report)
            else:
                self.assertNotIn("payload_coverage", match)
            self.assertEqual(phase_action_tracks(packet, **contract), (expected | axes, None), report)
        if other_colon and changed is None:
            self.assertEqual((report["status"], match["action_window_status"], match["first"]),
                             ("not_run", "not_run", {"kind": "explore_media_coverage"}), report)
        elif changed is None:
            self.assertEqual((report["status"], match["action_window_status"]), ("not_run", "pass"), report)
            self.assertEqual(match["first"], {"kind": "action_catalog_incomplete", "side": "left"}, report)
        else:
            self.assertEqual((report["status"], match["first"]["kind"], match["first"]["event"],
                              match["first"]["fields"]), ("diff", "wrong_payload", phase_event, [changed]),
                             report)
            self.assertNotIn("event_count_diffs", match)

    def test_shared_exploration_compares_real_loading_and_ordered_title_erasure(self):
        self._compare_live_album_return(2, "loading", "erase_right")

    def test_discovered_album_return_reports_blank_loading(self):
        self._compare_live_album_return(3, "blank", "erase_right")

    def test_discovered_album_return_reports_uniform_instead_of_directional_erase(self):
        self._compare_live_album_return(4, "loading", "uniform")

    def test_discovered_album_return_reports_reversed_erase(self):
        self._compare_live_album_return(5, "loading", "erase_left")

    def test_discovered_album_return_capture_gap_is_not_a_difference(self):
        self._compare_live_album_return(6, None, None)

    def _compare_live_album_return(self, variant, wait, erase):
        profile = load_profile(_stream({
            "schema": 1, "id": "hy_generated_return_phases",
            "left": {"adapter": "hy_generated_return_reference", "fingerprint": "r1"},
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

        contract = HY_RETURN_PHASE_WINDOW
        next_packet = _GeneratedHyReturnPort._next
        sides = {profile[side]["adapter"]: side for side in ("left", "right")}
        sizes = {"left": [], "right": []}
        packets = {"left": [], "right": []}
        sessions = {"left": [], "right": []}

        def measure(port):
            raw = next_packet(port)
            if type(raw) is bytes and b'"post_action"' in raw:
                sizes[sides[port.header["adapter"]]].append(len(port.prefix) + len(raw))
            return raw

        @contextmanager
        def start(side, layout):
            with generated_port("hy_return_phases", mapped, profile, layout, sessions[side],
                                side=side, visual_packets=packets[side]) as port:
                self.assertEqual(port.action_limit, 2)
                yield port
            self.assertTrue(port._closed)

        # The explorer gets only the live offers; these expectations never
        # provide a route, a synthetic paint, or an action binding.
        with patch.object(_GeneratedHyReturnPort, "_next", measure):
            report = explore(profile, partial(start, "left", 2), partial(start, "right", variant),
                             max_edges=8, max_depth=2, report_extra_actions=True, report_event_counts=True)

        return_path = ("album", "album_exit")
        siblings = {("album",), ("album", "album_page_one"), ("album", "album_page_two"), ("free_play",),
                    *(("free_play", action) for action in ("back", "exit", "next"))}
        outcomes = {edge["path"]: edge for edge in report["results"]}
        self.assertEqual(set(outcomes), {(), return_path} | siblings, report)
        for side, children in sessions.items():
            self.assertEqual(len(children), len(outcomes), (side, report))
            self.assertTrue(all(set(offers) == {"album", "free_play"} for offers, _ in children), side)
            self.assertEqual({tuple(history) for _, history in children}, set(outcomes), (side, report))
        for path in siblings:
            edge = outcomes[path]
            self.assertEqual(edge["action_window_status"], "pass", report)
            self.assertEqual(edge["first"], {"kind": "action_catalog_incomplete", "side": "left"}, report)

        def phases(packet):
            self.assertEqual(packet["status"], "observed", report)
            samples = packet["samples"]
            self.assertLessEqual(len(samples), contract["max_samples"])
            self.assertEqual([sample[0] for sample in samples], list(range(len(samples))))
            return [name for name, _ in groupby(sample[3][0] for sample in samples)]

        for side in ("left", "right"):
            packet, = packets[side]
            size, = sizes[side]
            self.assertEqual((packet["boundary"], packet["scope"]), (contract["boundary"], contract["scope"]))
            self.assertLessEqual(size, 4096)
        left, = packets["left"]
        right, = packets["right"]
        # Only a complete, actual healthy reference also matching the known
        # authored phase order is admissible; equal regressions cannot pass.
        self.assertEqual(phases(left), ["album", "dim", "loading", "erase_right", "title"], report)
        returned = outcomes[return_path]
        if wait is None:
            self.assertEqual((right["status"], right["reason"]), ("incomplete", "capture_gap"))
            self.assertEqual((report["status"], returned["first"]),
                             ("not_run", {"kind": "adapter_unavailable", "side": "right"}), report)
            self.assertNotIn("action_window_status", returned)
            self.assertNotIn("event_count_diffs", returned)
            return
        self.assertEqual(phases(right), ["album", "dim", wait, erase, "title"], report)
        if variant == 2:
            self.assertEqual((report["status"], returned["action_window_status"]), ("not_run", "pass"), report)
            self.assertEqual(returned["first"], {"kind": "action_catalog_incomplete", "side": "left"}, report)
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
    def test_actual_reference_hears_the_retained_loop_activation(self):
        self._compare_live_activation(0)

    def test_actual_activation_omission_keeps_selector_siblings_explorable(self):
        self._compare_live_activation(1)

    def test_actual_activation_capture_gap_is_not_omission(self):
        self._compare_live_activation(2, "capture_gap")

    def test_unavailable_activation_tap_is_not_omission(self):
        self._compare_live_activation(3, "source_unavailable")

    def _compare_live_activation(self, layout, reason=None):
        profile = load_profile(_stream({
            "schema": 1, "id": "hy_generated_retained_loop_activation",
            "left": {"adapter": "hy_generated_audio_reference", "fingerprint": "r1"},
            "right": {"adapter": "hy_generated_audio_child", "fingerprint": "r1"},
            "events": {"scene.ready": {"fields": {"scene": "str", "selection": "str"}},
                       "action.accepted": {"fields": {"name": "str"}},
                       "audio.cue": {"fields": {"cue": "str", "layer": "str"}}},
            "route": [{"expect": "scene.ready"}],
        }))
        sessions = {"left": [], "right": []}
        packets = {"left": [], "right": []}

        @contextmanager
        def start(side, variant):
            with generated_port("hy_audio", _parse_state, profile, variant, sessions[side],
                                side=side, audio_packets=packets[side]) as port:
                yield port
            self.assertTrue(port._closed)

        # Offers on both sides come from ordinary fresh Title/selector
        # projections. No expected action list is handed to the explorer.
        report = explore(profile, partial(start, "left", 0), partial(start, "right", layout),
                         max_edges=4, max_depth=2, report_event_counts=True, report_extra_actions=True)
        entry = ("free_play",)
        siblings = {entry + (action,) for action in ("back", "exit", "next")}
        reached = {(), entry} if reason is not None else {(), entry} | siblings
        outcomes = {row["path"]: row for row in report["results"]}
        self.assertEqual(set(outcomes), reached, report)
        self.assertEqual({side: len(children) for side, children in sessions.items()},
                         {"left": len(reached), "right": len(reached)}, report)
        for side, children in sessions.items():
            self.assertTrue(all(offers == ("free_play",) for offers, _ in children), side)
            self.assertEqual({tuple(history) for _, history in children}, reached, (side, report))
        # Keep the authored source oracle as well as actual comparison. Both
        # sides becoming quiet does not make the generated reference valid.
        self.assertEqual(packets["left"], [{"status": "observed", "cue": True}] * (len(reached) - 1), report)
        edge = outcomes[entry]
        if reason is not None:
            self.assertEqual(packets["right"], [{"status": "incomplete", "reason": reason}], report)
            self.assertEqual((report["status"], edge["first"]),
                             ("not_run", {"kind": "adapter_unavailable", "side": "right"}), report)
            self.assertNotIn("action_window_status", edge)
            self.assertIn({"at": entry, "kind": "blocked_branch"}, report["frontier"])
            self.assertNotIn("event_count_diffs", edge)
            return
        self.assertEqual(packets["right"], [{"status": "observed", "cue": layout == 0}] * (len(reached) - 1), report)
        for path in siblings | ({entry} if layout == 0 else set()):
            self.assertEqual((outcomes[path]["action_window_status"], outcomes[path]["status"]),
                             ("pass", "not_run"), report)
            self.assertEqual(outcomes[path]["first"], {"kind": "action_catalog_incomplete", "side": "left"}, report)
            self.assertNotIn("event_count_diffs", outcomes[path], report)
        if layout == 1:
            self.assertEqual((report["status"], edge["action_window_status"]), ("diff", "diff"), report)
            self.assertEqual((edge["first"]["kind"], edge["first"]["event"]), ("missing_event", "audio.cue"), report)
            self.assertEqual(edge["event_count_diffs"], {
                "entries": [{"event": "audio.cue", "left": 1, "right": 0}],
                "omitted_event_types": 0,
            })
        else:
            self.assertEqual(report["status"], "not_run", report)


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
