"""Generated native selector frontier. No stock game or original adapter."""
from contextlib import contextmanager
from functools import partial
from hashlib import sha256
import os
import subprocess
import tempfile
import sys
from pathlib import Path
import unittest

from compare import Refused, _discovery_view, _event, explore, load_profile, _stream
from adapters.siglus_port import (
    SIGLUS_AUTHORED_ADAPTER, SIGLUS_NATIVE_EVENTS, SIGLUS_SEMANTIC_EVENTS, SiglusAuthoredPort,
    SiglusSemanticPort, _state, _verify_saves, start_siglus_authored_port,
)
from owned_explorer_pipe import OwnedPortFailure
from siglus_generated_frontier import (
    SELBTN_CODES, SiglusSelbtnPort, _generated_port, _selection_allowed, _selection_state,
    native_frontier_profile, selbtn_frontier_profile, walk_siglus_selbtn_frontier,
)


class SelectionPacket(unittest.TestCase):
    def test_sparse_original_slot_catalog_is_typed(self):
        offered = {"scene": "native_selbtn", "wait_sequence": 37, "offer_mask": 0, "choice_mask": 0b101}
        self.assertEqual(_selection_allowed(offered), {"select_choice_0", "select_choice_2"})
        self.assertEqual(_selection_allowed({**offered, "choice_mask": 0}), set())
        self.assertEqual(_selection_allowed({**offered, "choice_mask": 1 << 15}), {"select_choice_15"})
        for bad in ({}, {**offered, "choice_mask": -1}, {**offered, "choice_mask": 1 << 16},
                    {**offered, "choice_mask": True}, {**offered, "choice_mask": 5.0},
                    {**offered, "choice_mask": "0,2"}, {**offered, "choice_mask": ""},
                    {**offered, "choice_mask": [0, 2]}, {**offered, "wait_sequence": False},
                    {**offered, "offer_mask": 1}, {**offered, "scene": "hard_decide"},
                    {**offered, "scene": "scope_unobserved"}, {**offered, "pixels": "foreign"}):
            with self.subTest(bad=bad), self.assertRaises(Refused):
                _selection_state(bad)
        self.assertNotEqual(selbtn_frontier_profile()["right"], native_frontier_profile()["right"])
        for profile, mode in ((selbtn_frontier_profile(), "siglus_observe_inputs"),
                              (native_frontier_profile(), "siglus_selbtn")):
            with self.assertRaises(Refused):
                with _generated_port(Path("/not-a-godot"), Path("/not-a-generator"), profile, mode):
                    self.fail("foreign profile launched")

    def test_selector_state_uses_shared_event_and_discovery_validator(self):
        profile = selbtn_frontier_profile()
        # Exercise the actual shared entry point which previously refused
        # comma-separated slot strings and the empty no-offer string.
        fields = (
            {"scene": "native_selbtn", "wait_sequence": 37, "offer_mask": 0, "choice_mask": 0b101},
            {"scene": "native_selbtn", "wait_sequence": 38, "offer_mask": 0, "choice_mask": 0},
            {"scene": "native_selbtn", "wait_sequence": 39, "offer_mask": 0, "choice_mask": 0xffff},
            {"scene": "hard_decide", "wait_sequence": 37, "offer_mask": 2, "choice_mask": 0},
            {"scene": "scope_unobserved", "wait_sequence": 0, "offer_mask": 0, "choice_mask": 0},
        )

        class View:
            def __init__(self, state):
                self.state = state

            def observe(self):
                return {"state": _selection_state(self.state), "enabled": sorted(_selection_allowed(self.state)),
                        "terminal": False, "catalog_complete": False}

        for state in fields:
            with self.subTest(state=state):
                row = _selection_state(state)
                self.assertEqual(_event(profile, row, None), row)
                observed = _discovery_view(profile, View(state), include_catalog=True)
                self.assertEqual(dict(observed[0][1]), state)
                self.assertEqual(set(observed[1]), _selection_allowed(state))
                self.assertEqual(observed[2:], (False, False))
        for malformed in ("0,2", "", True, 5.0, [0, 2]):
            packet = {"event": "scene.ready", "t_us": 0, "fields": {**fields[0], "choice_mask": malformed}}
            with self.subTest(malformed=malformed), self.assertRaisesRegex(Refused, "event_fields"):
                _event(profile, packet, None)
        old_profile = native_frontier_profile()
        old_row = {"event": "scene.ready", "t_us": 0, "fields":
                   {"scene": "hard_decide", "wait_sequence": 37, "offer_mask": 2}}
        self.assertEqual(_event(old_profile, old_row, None), old_row)
        with self.assertRaisesRegex(Refused, "event_fields"):
            _event(profile, old_row, None)
        with self.assertRaisesRegex(Refused, "event_fields"):
            _event(old_profile, _selection_state(fields[3]), None)

    def test_authored_dynamic_catalog_rejects_unbound_slots(self):
        port = SiglusAuthoredPort.__new__(SiglusAuthoredPort)
        selector = _state({"scene": "native_selbtn"})
        hard = _state({"scene": "hard_decide"})
        message = _state({"scene": "message_key_wait"})
        self.assertEqual(port._admit_codes(message, ["advance_key"]), {"advance_key": b"@00"})
        self.assertEqual(port._admit_codes(selector, ["select_choice_127", "select_choice_2"]),
                         {"select_choice_127": b"@00", "select_choice_2": b"@01"})
        self.assertEqual(port._admit_codes(hard, ["advance_pointer"]), {"advance_pointer": b"@00"})
        for state, bad in ((selector, ["select_choice_128"]), (selector, ["select_choice_02"]),
                           (selector, ["advance_key"]), (hard, ["select_choice_1"]), (message, ["advance_pointer"]),
                           (message, ["select_choice_1"]), (selector, ["select_choice_2", "select_choice_1"]),
                           (selector, ["select_choice_2"] * 2),
                           (selector, sorted(f"select_choice_{slot}" for slot in range(97)))):
            with self.subTest(bad=bad), self.assertRaises(Refused):
                port._admit_codes(state, bad)
        for bad in ({}, {"scene": "title"}, {"scene": "hard_decide", "wait_sequence": 1}):
            with self.assertRaises(Refused):
                _state(bad)

    def test_blocking_group_numbers_require_independent_opt_in(self):
        port = SiglusAuthoredPort.__new__(SiglusAuthoredPort)
        with self.assertRaises(Refused):
            _state({"scene": "native_group_wait"})
        group = _state({"scene": "native_group_wait"}, enable_group=True)
        self.assertEqual(port._admit_codes(group, ["select_group_button_43", "select_group_button_7"]),
                         {"select_group_button_43": b"@00", "select_group_button_7": b"@01"})
        for cross in ["select_choice_7", "advance_key", "select_group_button_07", "select_group_button_2147483648"]:
            with self.subTest(cross=cross), self.assertRaises(Refused):
                port._admit_codes(group, [cross])

    def test_blocking_mwnd_slots_require_independent_opt_in(self):
        port = SiglusAuthoredPort.__new__(SiglusAuthoredPort)
        for options in ({}, {"enable_group": True}):
            with self.assertRaises(Refused):
                _state({"scene": "native_mwnd_wait"}, **options)
        mwnd = _state({"scene": "native_mwnd_wait"}, enable_mwnd=True)
        self.assertEqual(port._admit_codes(mwnd, ["select_mwnd_choice_0", "select_mwnd_choice_2"]),
                         {"select_mwnd_choice_0": b"@00", "select_mwnd_choice_2": b"@01"})
        for cross in ["select_choice_2", "select_group_button_2", "advance_key",
                      "select_mwnd_choice_02", "select_mwnd_choice_128"]:
            with self.subTest(cross=cross), self.assertRaises(Refused):
                port._admit_codes(mwnd, [cross])

    def test_semantic_only_projection_still_requires_local_frame_receipt(self):
        port = SiglusSemanticPort.__new__(SiglusSemanticPort)
        state = _state({"scene": "message_key_wait"})
        port._window(state, {}, None, set())
        receipt = {"frame_us": 3, "settled_us": 5, "native_steps": 1, "width": 320, "height": 240}
        self.assertEqual(port._window(state, {"post_action": receipt}, "advance_key", set()),
                         ({**state, "t_us": 5},))
        self.assertEqual(port.frame_evidence, [receipt])
        for bad in ({**receipt, "native_steps": 0}, {**receipt, "frame_us": 10},
                    {**receipt, "width": 0}, {}):
            with self.assertRaises(Refused):
                port._window(state, {"post_action": bad}, "advance_key", set())

    def test_authored_save_scope_metadata_only(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            with self.assertRaisesRegex(Refused, "owned_save_scope"):
                _verify_saves(root)
            install = root / ("siglus_title-" + "0" * 32)
            install.mkdir()
            (install / "read.sav").write_bytes(b"generated")
            _verify_saves(root)
            (install / "foreign-directory").mkdir()
            with self.assertRaisesRegex(Refused, "owned_save_scope"):
                _verify_saves(root)
            (install / "foreign-directory").rmdir()
            (root / "unrelated").mkdir()
            with self.assertRaisesRegex(Refused, "owned_save_scope"):
                _verify_saves(root)

    def test_choice_callback_is_leased_to_native_occurrence(self):
        # Pure protocol/control test: no process or real input is claimed.
        # Exercise the actual binding points after successful typed replies.
        port = SiglusSelbtnPort.__new__(SiglusSelbtnPort)
        port.history = []
        port.codes = SELBTN_CODES

        @contextmanager
        def dispatch(name):
            self.assertIn(name, port.enabled)
            port.history.append(name)
            yield

        port.act = dispatch
        port.actions = {name: partial(port.act, name) for name in SELBTN_CODES}
        hard = port.actions["advance_pointer"]

        def offer(scene, seq, mask, choices, action=None):
            fields = {"scene": scene, "wait_sequence": seq, "offer_mask": mask, "choice_mask": choices}
            port.state = _selection_state(fields)
            port.enabled = tuple(sorted(_selection_allowed(fields)))
            port._window(port.state, {"visual": {"status": "observed", "mixed_us": 1, "settled_us": 2},
                                      "audio": {"status": "observed", "cue": False}}, action, set())

        offer("native_selbtn", 7, 0, 0b1010)
        old = port.actions["select_choice_3"]
        original_state = port.state
        # Isolate both lease fields from the history guard. These synthetic
        # Python states test refusal only, not a native transition.
        for scene, seq, mask, choices in (("native_selbtn", 8, 0, 0b1010),
                                         ("hard_decide", 7, 2, 0)):
            port.state = _selection_state({"scene": scene, "wait_sequence": seq,
                                           "offer_mask": mask, "choice_mask": choices})
            with self.assertRaises(Refused), old():
                self.fail("wrong typed generation accepted at the same action step")
            self.assertEqual(port.history, [])
        port.state = original_state
        with old():
            pass
        offer("hard_decide", 7, 2, 0, "select_choice_3")
        # A numerically equal ID in the other domain is not a selector.
        self.assertIs(port.actions["advance_pointer"], hard)
        with self.assertRaises(Refused), old():
            self.fail("prior selector callback accepted at hard wait")
        with hard():
            pass
        offer("native_selbtn", 8, 0, 0b1001, "advance_pointer")
        before = port.history.copy()
        with self.assertRaises(Refused), old():
            self.fail("same raw slot accepted a prior occurrence callback")
        self.assertEqual(port.history, before)
        fresh = port.actions["select_choice_3"]
        with fresh():
            pass
        self.assertEqual(port.history, before + ["select_choice_3"])
        # Even before the next reply binds callbacks, the action step changed.
        with self.assertRaises(Refused), fresh():
            self.fail("same-step callback used twice")


@unittest.skipUnless(os.environ.get("URGAL_SIGLUS_EXPLORE_GODOT") and
                     os.environ.get("URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"),
                     "requires hosted production fixture lane")
class OwnedNativeSelection(unittest.TestCase):
    def setUp(self):
        self.godot = Path(os.environ["URGAL_SIGLUS_EXPLORE_GODOT"])
        self.generator = Path(os.environ["URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"])

    def test_both_real_results_discovered_and_walked(self):
        for slot, mask in ((0, 3), (2, 2)):
            with self.subTest(slot=slot):
                report = walk_siglus_selbtn_frontier(
                    self.godot, self.generator, prefer_once=f"select_choice_{slot}")
                first, next_state, last = report["states"]
                self.assertEqual(first["choice_mask"], 0b101)
                self.assertEqual((next_state["scene"], next_state["offer_mask"], next_state["choice_mask"]),
                                 ("hard_decide", mask, 0))
                self.assertEqual(last, {"scene": "scope_unobserved", "wait_sequence": 0,
                                        "offer_mask": 0, "choice_mask": 0})
                self.assertEqual(report["frontier"], "actions_unverified")
                self.assertEqual(report["windows"][0]["action"], f"select_choice_{slot}")

    def test_pending_or_missing_successor_or_media_not_an_acceptance(self):
        profile = selbtn_frontier_profile()
        cases = [
            ("siglus_selbtn_late", {}),
            ("siglus_selbtn_wrong_index", {}),
            ("siglus_selbtn", {"negative_stale_canvas": True}),
            ("siglus_selbtn", {"negative_muted_source": True}),
        ]
        for mode, options in cases:
            reached = False
            with self.subTest(mode=mode, options=options), self.assertRaises(Refused):
                with _generated_port(self.godot, self.generator, profile, mode, **options) as port:
                    reached = set(port.observe()["enabled"]) == {"select_choice_0", "select_choice_2"}
                    with port.act("select_choice_2"):
                        self.fail("pending or unqualified successor accepted")
            self.assertTrue(reached)

    def test_disabled_hole_is_not_an_offer(self):
        with _generated_port(self.godot, self.generator, selbtn_frontier_profile(), "siglus_selbtn") as port:
            self.assertEqual(set(port.observe()["enabled"]), {"select_choice_0", "select_choice_2"})
            with self.assertRaises(Refused), port.act("select_choice_1"):
                self.fail("hidden hole accepted")
            with self.assertRaises(Refused), port.act("select_choice_3"):
                self.fail("visible but disabled choice accepted")

    def test_two_owned_processes_find_both_branches_not_terminal(self):
        one = selbtn_frontier_profile()
        profile = load_profile(_stream({**one, "id": "siglus_selbtn_two_owned_v1",
                                        "left": one["right"]}))
        start = partial(_generated_port, self.godot, self.generator, profile, "siglus_selbtn")
        report = explore(profile, start, start, max_edges=2, max_depth=1, report_extra_actions=True)
        self.assertEqual(report["status"], "not_run")
        paths = {tuple(entry["path"]): entry for entry in report["results"]}
        self.assertEqual(paths[()]["first"]["kind"], "action_catalog_incomplete")
        for name in ("select_choice_0", "select_choice_2"):
            self.assertEqual(paths[(name,)]["action_window_status"], "pass")


@unittest.skipUnless(os.environ.get("URGAL_SIGLUS_EXPLORE_GODOT") and
                     os.environ.get("URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"),
                     "requires hosted production fixture lane")
class ContinuousOwnedSelection(unittest.TestCase):
    def setUp(self):
        self.godot = Path(os.environ["URGAL_SIGLUS_EXPLORE_GODOT"])
        self.generator = Path(os.environ["URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"])

    def test_live_selector_to_selector_and_hard_to_selector(self):
        report = walk_siglus_selbtn_frontier(self.godot, self.generator,
                                            mode="siglus_selbtn_continuous")
        states = report["states"]
        self.assertEqual([state["scene"] for state in states],
                         ["native_selbtn", "native_selbtn", "hard_decide",
                          "native_selbtn", "hard_decide", "scope_unobserved"])
        selectors = [state for state in states if state["scene"] == "native_selbtn"]
        self.assertEqual([state["choice_mask"] for state in selectors], [0b101, 0b1010, 0b1001])
        self.assertTrue(all(state["choice_mask"] == 0 for state in states if state["scene"] != "native_selbtn"))
        generations = [state["wait_sequence"] for state in selectors]
        self.assertEqual(generations, sorted(set(generations)))
        hard = [state["wait_sequence"] for state in states if state["scene"] == "hard_decide"]
        self.assertEqual(hard, sorted(set(hard)))
        self.assertEqual(len(report["windows"]), 5)
        for offered, window in zip(states, report["windows"]):
            self.assertIn(window["action"], _selection_allowed(offered))
            self.assertEqual(window["events"], ["frame.submitted"])
        self.assertEqual(report["frontier"], "actions_unverified")

    def test_old_offer_and_unknown_scope_cannot_submit(self):
        profile = selbtn_frontier_profile()
        with _generated_port(self.godot, self.generator, profile, "siglus_selbtn_continuous") as port:
            old = port.observe()
            first = old["enabled"][0]
            with port.act(first):
                pass
            second = port.observe()
            self.assertGreater(second["state"]["fields"]["wait_sequence"],
                               old["state"]["fields"]["wait_sequence"])
            self.assertEqual(set(second["enabled"]), {"select_choice_1", "select_choice_3"})
            for stale in old["enabled"]:
                with self.assertRaises(Refused), port.act(stale):
                    self.fail("prior selector slot accepted by new owner")
            self.assertEqual(port.observe(), second)
            # Keep an actual B-slot-3 binding, through the hard wait to C,
            # where the same raw slot is offered by the new native generation.
            self.assertFalse(second["terminal"] or second["catalog_complete"])
            self.assertIn("select_choice_3", second["enabled"])
            stale_same_slot = port.actions["select_choice_3"]
            with stale_same_slot():
                pass
            hard = port.observe()
            self.assertFalse(hard["terminal"] or hard["catalog_complete"])
            self.assertEqual(hard["state"]["fields"]["scene"], "hard_decide")
            with port.actions[hard["enabled"][0]]():
                pass
            third = port.observe()
            self.assertFalse(third["terminal"] or third["catalog_complete"])
            self.assertIn("select_choice_3", third["enabled"])
            self.assertGreater(third["state"]["fields"]["wait_sequence"],
                               second["state"]["fields"]["wait_sequence"])
            history = port.history.copy()
            with self.assertRaises(Refused), stale_same_slot():
                self.fail("old same-slot binding acted on the new native selector")
            self.assertEqual(port.observe(), third)
            self.assertEqual(port.history, history)
            with port.actions["select_choice_3"]():
                pass
            hard = port.observe()
            self.assertFalse(hard["terminal"] or hard["catalog_complete"])
            self.assertEqual(hard["state"]["fields"]["scene"], "hard_decide")
            with port.actions[hard["enabled"][0]]():
                pass
            last = port.observe()
            self.assertEqual(last["state"]["fields"]["scene"], "scope_unobserved")
            self.assertFalse(last["terminal"] or last["catalog_complete"])
            self.assertFalse(last["enabled"])
            with self.assertRaises(Refused), port.act(first):
                self.fail("unknown scope accepted a stale action")

    def test_new_native_wait_precedes_repeating_an_already_seen_selector_context(self):
        one = selbtn_frontier_profile()
        profile = load_profile(_stream({**one, "id": "siglus_native_coverage_priority",
                                        "left": one["right"]}))
        children = []

        @contextmanager
        def start():
            with _generated_port(self.godot, self.generator, profile, "siglus_selbtn_continuous") as port:
                children.append(port)
                yield port

        report = explore(profile, start, start, max_edges=6, max_depth=3,
                         fair_branches=True, continuous=True, report_extra_actions=True)
        last = report["results"][-1]
        self.assertEqual(last["path"][:2], ("select_choice_0", "select_choice_1"), report)
        self.assertIn(last["path"][-1], ("advance_key", "advance_pointer"), report)
        self.assertEqual(last["action_window_status"], "pass", report)
        self.assertIn({"path": ("select_choice_2", "select_choice_3"), "kind": "edge_limit"}, report["frontier"])
        self.assertEqual(report["status"], "not_run", report)
        for port in children[-2:]:
            self.assertEqual(port.history, list(last["path"]))
            port.verify_retained_close()

    def test_shared_left_led_pair_continues_one_real_offer_per_wait(self):
        one = selbtn_frontier_profile()
        profile = load_profile(_stream({**one, "id": "siglus_selbtn_continuous_pair_v1",
                                        "left": one["right"]}))
        starts = {"left": 0, "right": 0}
        children = {"left": [], "right": []}

        @contextmanager
        def start(side):
            starts[side] += 1
            with _generated_port(self.godot, self.generator, profile,
                                 "siglus_selbtn_continuous_single") as port:
                children[side].append(port)
                yield port

        report = explore(profile, partial(start, "left"), partial(start, "right"),
                         max_edges=5, max_depth=5, continuous=True, report_extra_actions=True)
        # The fixture declares exactly one live offer at each native wait.
        # The *shared explorer* discovers it from the left; this is only
        # an assertion on the resulting trace, not an input sequence.
        expected = ("select_choice_2", "select_choice_1", "advance_pointer",
                    "select_choice_3", "advance_pointer")
        results = {tuple(entry["path"]): entry for entry in report["results"]}
        self.assertEqual(set(results), {expected[:n] for n in range(6)})
        self.assertEqual(results[()]["first"]["kind"], "action_catalog_incomplete")
        for n in range(1, 6):
            self.assertEqual(results[expected[:n]]["action_window_status"], "pass")
        self.assertEqual(report["status"], "not_run")
        # A successful replay per edge is not one contiguous execution.
        # Count actual factory entries and inspect the owned sessions after
        # teardown; the histories must cover all five actions on two PIDs.
        self.assertEqual(starts, {"left": 1, "right": 1}, report)
        for side in starts:
            with self.subTest(side=side):
                self.assertEqual(len(children[side]), 1, report)
                (port,) = children[side]
                self.assertEqual(tuple(port.history), expected, report)
                self.assertTrue(port._closed, report)
                self.assertEqual(port.proc.returncode, 0, report)
        self.assertNotEqual(children["left"][0].proc.pid, children["right"][0].proc.pid)


@unittest.skipUnless(os.environ.get("URGAL_SIGLUS_EXPLORE_GODOT") and
                     os.environ.get("URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"),
                     "requires hosted production fixture lane")
class AuthoredOwnedSelection(unittest.TestCase):
    def setUp(self):
        self.godot = Path(os.environ["URGAL_SIGLUS_EXPLORE_GODOT"])
        self.generator = Path(os.environ["URGAL_SIGLUS_EXPLORE_FIXTURE_GEN"])
        identity = {"adapter": SIGLUS_AUTHORED_ADAPTER, "fingerprint": "c" * 40}
        self.profile = load_profile(_stream({
            "schema": 1, "id": "siglus_authored_generated_fixture",
            "left": identity, "right": identity, "events": SIGLUS_NATIVE_EVENTS,
            "route": [{"expect": "scene.ready"}],
        }))
        self.ports = []

    @contextmanager
    def start(self, mode, *, profile=None, defer_ready=False, enable_group=False, enable_mwnd=False):
        with tempfile.TemporaryDirectory() as directory:
            game = Path(directory) / "game"
            if mode == "message_key":
                fixture = Path(__file__).with_name("siglus_mwnd_next_fixture.py")
                subprocess.run([sys.executable, "-B", str(fixture), str(game),
                                "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", "--message-key"],
                               check=True, stdout=subprocess.DEVNULL)
            else:
                subprocess.run([self.generator, "--engine", mode, "--width", "320", "--height", "240",
                                "--out", game], check=True, stdout=subprocess.DEVNULL)
            def fixture_contents():
                # Only our generated source fixture, never actual game assets.
                return {path.relative_to(game).as_posix(): sha256(path.read_bytes()).hexdigest()
                        for path in game.rglob("*") if path.is_file()}
            before = fixture_contents()
            with start_siglus_authored_port(self.godot, profile or self.profile, game,
                                            port_tree="c" * 40, defer_ready=defer_ready,
                                            timeout=150 if defer_ready else 30, enable_group=enable_group, enable_mwnd=enable_mwnd) as port:
                self.ports.append(port)
                yield port
            self.assertEqual(fixture_contents(), before, "ordinary launcher changed its game data")

    def test_deferred_real_player_owns_process_before_independent_ready(self):
        with self.start("siglus_selbtn_authored_single", defer_ready=True) as port:
            self.assertTrue(port.owned_live())
            self.assertTrue(port._ready_pending)
            self.assertEqual(port.history, [])
            with self.assertRaises(Refused), port.act("select_choice_2"):
                self.fail("deferred child accepted input before native readiness")
            port.prepare_ready()
            self.assertFalse(port._ready_pending)
            initial = port.observe()
            port.prepare_ready()  # A second call never consumes a stale or next offer.
            self.assertEqual(port.observe(), initial)
            self.assertIn("select_choice_2", initial["enabled"])
            with port.actions["select_choice_2"]():
                pass
            self.assertEqual(port.history, ["select_choice_2"])
        self.assertTrue(port._closed and port.proc.returncode == 0)

    def test_real_startup_rediscovery_after_native_cpu_omission(self):
        # This fixture renders ordinary frames, then generated E-mote with
        # unsupported stateful alpha hit readback (truthfully marked omitted),
        # then frees it and enters a real
        # hard key wait. Old initial _settle returned at the first frame gap.
        with self.start("siglus_emote_startup_gap") as port:
            initial = port.observe()
            self.assertEqual(initial["state"]["fields"]["scene"], "hard_decide")
            self.assertIn("advance_key", initial["enabled"])
            # No action was invented or sent during the unobserved interval.
            self.assertEqual(port.history, [])
        self.assertTrue(port._closed and port.proc.returncode == 0)

    def test_real_ordinary_unobserved_initial_scope_has_finite_reason(self):
        # The same authored timed wait has a real CPU-omitted
        # E-mote frame. Positive closed VM state still explains the refusal;
        # neither missing visuals nor the wait can admit a scene or action.
        with self.assertRaisesRegex(OwnedPortFailure, "^port_offer_runtime_time_wait$"):
            with self.start("siglus_activity_omitted_wait"):
                self.fail("timed wait or missing visuals became a ready native input scope")

    def test_normal_authored_time_and_resolution_in_retained_independent_pair(self):
        start = partial(self.start, "siglus_selbtn_authored_single")
        report = explore(self.profile, start, start, max_edges=4, max_depth=4,
                         continuous=True, report_extra_actions=True)
        expected = ("select_choice_2", "select_choice_1", "advance_pointer", "select_choice_3")
        results = {tuple(entry["path"]): entry for entry in report["results"]}
        self.assertEqual(set(results), {expected[:n] for n in range(5)})
        self.assertEqual(report["status"], "not_run")  # Not full, not original/port parity.
        self.assertEqual(results[()]["first"]["kind"], "action_catalog_incomplete")
        for n in range(1, 5):
            self.assertEqual(results[expected[:n]]["action_window_status"], "pass")
        self.assertEqual(len(self.ports), 2)
        self.assertNotEqual(self.ports[0].proc.pid, self.ports[1].proc.pid)
        for port in self.ports:
            self.assertEqual(tuple(port.history), expected)
            self.assertTrue(port._closed)
            self.assertEqual(port.proc.returncode, 0)
            self.assertEqual(len(port.frame_evidence), 4)
            self.assertTrue(all((row["width"], row["height"]) == (320, 240)
                                for row in port.frame_evidence))
            self.assertGreater(port.frame_evidence[0]["native_steps"], 1)

    def test_missing_live_catalog_action_is_not_silently_equal(self):
        report = explore(self.profile, partial(self.start, "siglus_selbtn_authored"),
                         partial(self.start, "siglus_selbtn_authored_single"),
                         max_edges=2, max_depth=1, report_extra_actions=True)
        results = {tuple(entry["path"]): entry for entry in report["results"]}
        self.assertEqual(results[("select_choice_0",)]["first"],
                         {"kind": "unsupported_action", "side": "right"})
        self.assertEqual(results[("select_choice_2",)]["action_window_status"], "pass")
        self.assertEqual(report["status"], "not_run")
        self.assertTrue(all(port._closed and port.proc.returncode == 0 for port in self.ports))

    def test_same_slot_lease_and_real_key_receipt(self):
        with self.start("siglus_selbtn_authored") as port:
            self.assertEqual(port.observe()["enabled"], ["select_choice_0", "select_choice_2"])
            with port.actions["select_choice_0"]():
                pass
            self.assertEqual(port.observe()["enabled"], ["select_choice_1", "select_choice_3"])
            stale = port.actions["select_choice_3"]
            with stale():
                pass
            self.assertIn("advance_key", port.observe()["enabled"])
            with port.actions["advance_key"]():
                pass
            self.assertEqual(port.observe()["enabled"], ["select_choice_0", "select_choice_3"])
            before = list(port.history)
            with self.assertRaises(Refused), stale():
                self.fail("old same-slot occurrence accepted")
            self.assertEqual(port.history, before)
            with port.actions["select_choice_3"]():
                pass
            self.assertEqual(port.observe()["state"]["fields"], {"scene": "hard_decide"})
        self.assertTrue(port._closed)
        self.assertEqual(port.proc.returncode, 0)

    def test_two_live_production_message_waits_share_retained_explorer(self):
        @contextmanager
        def start():
            with self.start("message_key") as port:
                initial = port.observe()
                self.assertEqual(initial["state"]["fields"], {"scene": "message_key_wait"})
                self.assertEqual(initial["enabled"], ["advance_key"])
                yield port
        report = explore(self.profile, start, start, max_edges=2, max_depth=2,
                         continuous=True, report_extra_actions=True)
        paths = {tuple(entry["path"]): entry for entry in report["results"]}
        self.assertEqual(set(paths), {(), ("advance_key",), ("advance_key", "advance_key")})
        self.assertEqual(report["status"], "not_run")
        self.assertEqual(paths[("advance_key",)]["action_window_status"], "pass")
        self.assertEqual(paths[("advance_key", "advance_key")]["action_window_status"], "pass")
        self.assertEqual(len(self.ports), 2)
        self.assertNotEqual(self.ports[0].proc.pid, self.ports[1].proc.pid)
        for port in self.ports:
            self.assertTrue(port._closed and port.proc.returncode == 0)
            self.assertEqual(port.history, ["advance_key", "advance_key"])
            self.assertEqual(port.state["fields"], {"scene": "hard_decide"})
            self.assertEqual(len(port.frame_evidence), 2)
            self.assertGreater(port.frame_evidence[0]["native_steps"], 1)
            self.assertTrue(all((row["width"], row["height"]) == (800, 600)
                                for row in port.frame_evidence))

    def test_semantic_only_pair_retains_fresh_native_frames_without_claiming_visual_parity(self):
        identity = {"adapter": SIGLUS_AUTHORED_ADAPTER, "fingerprint": "c" * 40}
        profile = load_profile(_stream({
            "schema": 1, "id": "siglus_semantic_generated_fixture",
            "left": identity, "right": identity, "events": SIGLUS_SEMANTIC_EVENTS,
            "route": [{"expect": "scene.ready"}],
        }))
        start = partial(self.start, "message_key", profile=profile)
        report = explore(profile, start, start, max_edges=2, max_depth=2,
                         continuous=True, report_extra_actions=True)
        paths = {tuple(entry["path"]): entry for entry in report["results"]}
        self.assertEqual(report["status"], "not_run")
        self.assertEqual(paths[("advance_key",)]["action_window_status"], "pass")
        self.assertEqual(paths[("advance_key", "advance_key")]["action_window_status"], "pass")
        self.assertEqual(len(self.ports), 2)
        self.assertNotEqual(self.ports[0].proc.pid, self.ports[1].proc.pid)
        for port in self.ports:
            self.assertEqual(len(port.frame_evidence), 2)
            self.assertEqual([row["event"] for row in port.window_rows], ["scene.ready"])
            self.assertTrue(port._closed and port.proc.returncode == 0)

    def test_message_occurrence_not_the_next_same_name_or_hard_wait(self):
        with self.start("message_key") as port:
            first = port.actions["advance_key"]
            with first():
                pass
            self.assertEqual(port.observe()["state"]["fields"], {"scene": "message_key_wait"})
            with self.assertRaises(Refused), first():
                self.fail("old message occurrence accepted at successor")
            with port.actions["advance_key"]():
                pass
            self.assertEqual(port.observe()["state"]["fields"], {"scene": "hard_decide"})
        self.assertTrue(port._closed and port.proc.returncode == 0)

    def test_normal_group_raw_numbers_reach_distinct_actual_successors(self):
        for action, offers in (("select_group_button_7", ["advance_key"]),
                               ("select_group_button_43", [])):
            with self.subTest(action=action):
                with self.start("siglus_group_startup", enable_group=True) as port:
                    first = port.observe()
                    self.assertEqual(first["state"]["fields"], {"scene": "native_group_wait"})
                    self.assertEqual(first["enabled"], ["select_group_button_43", "select_group_button_7"])
                    self.assertFalse(first["terminal"] or first["catalog_complete"])
                    with port.actions[action]():
                        pass
                    self.assertEqual(port.observe()["state"]["fields"], {"scene": "hard_decide"})
                    self.assertEqual(port.observe()["enabled"], offers)
                    self.assertEqual(len(port.frame_evidence), 1)
                    self.assertEqual((port.frame_evidence[0]["width"], port.frame_evidence[0]["height"]), (320, 240))
                self.assertTrue(port._closed and port.proc.returncode == 0)

    def test_same_shared_explorer_finds_real_missing_group_choice(self):
        start_left = partial(self.start, "siglus_group_startup", enable_group=True)
        start_right = partial(self.start, "siglus_group_startup_single", enable_group=True)
        report = explore(self.profile, start_left, start_right, max_edges=2, max_depth=1, report_extra_actions=True)
        paths = {tuple(entry["path"]): entry for entry in report["results"]}
        self.assertEqual(paths[("select_group_button_43",)]["first"],
                         {"kind": "unsupported_action", "side": "right"})
        self.assertEqual(paths[("select_group_button_7",)]["action_window_status"], "pass")
        self.assertEqual(report["status"], "not_run")
        self.assertTrue(all(port._closed and port.proc.returncode == 0 for port in self.ports))

    def test_normal_mwnd_raw_choices_reach_distinct_actual_successors(self):
        for slot, enter in ((0, True), (2, False)):
            with self.subTest(slot=slot):
                with self.start("siglus_mwnd_choice", enable_mwnd=True) as port:
                    first = port.observe()
                    self.assertEqual(first["state"]["fields"], {"scene": "native_mwnd_wait"})
                    self.assertEqual(first["enabled"], ["select_mwnd_choice_0", "select_mwnd_choice_2"])
                    self.assertFalse(first["terminal"] or first["catalog_complete"])
                    action = f"select_mwnd_choice_{slot}"
                    with port.actions[action]():
                        pass
                    self.assertEqual(port.observe()["state"]["fields"], {"scene": "hard_decide"})
                    self.assertEqual("advance_key" in port.observe()["enabled"], enter)
                    self.assertEqual(len(port.frame_evidence), 1)
                self.assertTrue(port._closed and port.proc.returncode == 0)

    def test_same_shared_explorer_finds_real_missing_mwnd_choice(self):
        start_left = partial(self.start, "siglus_mwnd_choice", enable_mwnd=True)
        start_right = partial(self.start, "siglus_mwnd_choice_single", enable_mwnd=True)
        report = explore(self.profile, start_left, start_right, max_edges=2, max_depth=1, report_extra_actions=True)
        paths = {tuple(entry["path"]): entry for entry in report["results"]}
        self.assertEqual(paths[("select_mwnd_choice_2",)]["first"],
                         {"kind": "unsupported_action", "side": "right"})
        self.assertEqual(paths[("select_mwnd_choice_0",)]["action_window_status"], "pass")
        self.assertEqual(report["status"], "not_run")
        self.assertTrue(all(port._closed and port.proc.returncode == 0 for port in self.ports))

    def test_default_profile_sees_live_group_without_admitting_actions(self):
        with self.assertRaisesRegex(OwnedPortFailure, "^port_offer_group_unadmitted$"):
            with self.start("siglus_group_startup"):
                self.fail("default profile admitted another native scope's inputs")

    def test_normal_completed_start_reaches_authored_menu_wait(self):
        # The compiled START scene contains only EOF. Only the authored MENU
        # scene contains a hard wait; the product must enter it without input.
        with self.start("siglus_boot_menu") as port:
            ready = port.observe()
            self.assertEqual(ready["state"]["fields"], {"scene": "hard_decide"})
            self.assertEqual(ready["enabled"], ["advance_key"])
            self.assertFalse(ready["terminal"] or ready["catalog_complete"])
            self.assertEqual(port.history, [])
        self.assertTrue(port._closed and port.proc.returncode == 0)

    def test_normal_authored_returnmenu_reaches_menu_wait(self):
        # After RETURNMENU, the authored START has only a long timed wait.
        # A ready hard-decision scope can arise solely from the true MENU.
        with self.start("siglus_returnmenu_startup") as port:
            ready = port.observe()
            self.assertEqual(ready["state"]["fields"], {"scene": "hard_decide"})
            self.assertIn("advance_key", ready["enabled"])
            self.assertFalse(ready["terminal"] or ready["catalog_complete"])
            self.assertEqual(port.history, [])
        self.assertTrue(port._closed and port.proc.returncode == 0)

    def test_genuinely_halted_normal_vm_not_a_verified_offer_or_terminal(self):
        with self.assertRaisesRegex(OwnedPortFailure, "^port_offer_vm_halted$"):
            with self.start("siglus"):
                self.fail("halted VM was labeled ready")

    def test_late_delivery_never_becomes_vm_acceptance(self):
        with self.start("siglus_selbtn_late") as port:
            with self.assertRaises(OwnedPortFailure), port.actions["select_choice_0"]():
                self.fail("delayed native result falsely accepted")
            self.assertEqual(port.frame_evidence, [])
        self.assertFalse(port._closed)
        self.assertEqual(port.proc.returncode, 2)


if __name__ == "__main__":
    unittest.main()
