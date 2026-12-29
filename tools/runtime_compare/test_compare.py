from contextlib import contextmanager, nullcontext, suppress
from functools import partial
import io
import json
import os
from pathlib import Path
from queue import Empty
import subprocess
import sys
import tempfile
from time import monotonic
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from compare import (
    MAX_EVENT_COUNT_DIFFS, Refused, compare, explore, load_profile, read_trace, replay, accepted_action as
    _accepted_action, scene_state as _scene_state,
)
from demo import CASES, ROOT, demo_rows
from owned_explorer_pipe import MAX_ACCEPTANCE_DURATION_US, TIMEOUT as _CHANNEL_TIMEOUT
from adapters.entis_port import (ENTIS_AUTHORED_ADAPTER, ENTIS_INPUT_ADAPTER, _ENTIS_AUTHORED,
    _entis_input_state, start_entis_authored_input_port,
)
from adapters.hy_port import (HY_AUTHORED_ADAPTER, HY_CODES, HY_POINTER_ADAPTER, HY_PREFIX, HY_STATES,
    start_hy_authored_pointer_port, start_hy_authored_title_port,
)
from title_channel import TitleChannel, TitlePort, TitlePortFailure, start_title_port


def file_for(name):
    return ROOT / "profiles" / f"{name}.json"


def stream(*rows):
    return io.BytesIO("".join(json.dumps(r) + "\n" for r in rows).encode("utf-8"))


class ComparisonTests(unittest.TestCase):
    def fixture(self, name="hy_sr_generated"):
        with file_for(name).open("rb") as source:
            p = load_profile(source)
        return p, list(demo_rows(p, "left")), list(demo_rows(p, "right"))

    def test_cli_two_independent_profiles_use_one_comparator(self):
        with tempfile.TemporaryDirectory() as d:
            folder = Path(d)
            subprocess.run([sys.executable, str(ROOT / "demo.py"), d], check=True)
            for name in CASES:
                with self.subTest(name=name):
                    p, left, right = self.fixture(name)
                    files = [folder / f"{name}.{side}.jsonl" for side in ("left", "right")]
                    proc = subprocess.run([sys.executable, str(ROOT / "compare.py"),
                                           file_for(name), *files], capture_output=True, check=True)
                    row = json.loads(proc.stdout)
                    self.assertEqual(row, compare(p, stream(*left), stream(*right)))
                    self.assertEqual(row["counts"]["compared"], len(CASES[name]))
                    self.assertEqual(row["status"], "pass")
            proc = subprocess.run([sys.executable, str(ROOT / "compare.py"),
                                   file_for("hy_sr_generated"),
                                   folder / "entis_yosuga_generated.left.jsonl",
                                   folder / "entis_yosuga_generated.right.jsonl"], capture_output=True)
            self.assertEqual(proc.returncode, 2)
            self.assertEqual(json.loads(proc.stdout)["first"], {"side": "left", "kind": "unsupported_adapter"})
            name = "entis_yosuga_generated"
            _, _, right = self.fixture(name)
            broken = folder / "missing-entis-wait.jsonl"
            broken.write_bytes(stream(*right[:-2], right[-1]).getvalue())
            proc = subprocess.run([sys.executable, str(ROOT / "compare.py"), file_for(name),
                                   folder / f"{name}.left.jsonl", broken], capture_output=True)
            self.assertEqual(proc.returncode, 1)
            self.assertEqual(json.loads(proc.stdout)["first"],
                             {"event": "dialogue.waiting", "kind": "missing_event", "step": 2,
                              "side": "right"})


    def test_missing_completed_is_not_truncated_or_unavailable(self):
        p, left, right = self.fixture()
        for observed, status, kind in (
            ([*right[:2], right[-1]], "diff", "missing_event"),
            (right[:-1], "not_run", "trace_missing_end"),
            ([{**right[0], "status": "unavailable"}], "not_run", "adapter_unavailable"),
            ([{**right[0], "status": "unavailable"}, None], "not_run", "unavailable_has_records"),
            ([*right, None], "not_run", "trace_after_end"),
        ):
            with self.subTest(kind=kind):
                result = compare(p, stream(*left), stream(*observed))
                self.assertEqual((result["status"], result["first"]["kind"], result["first"]["side"]),
                                 (status, kind, "right"))

    def test_earliest_payload_difference_beats_lateness_and_does_not_expose_value(self):
        p, left, right = self.fixture()
        right[1]["fields"]["scene"] = "PRIVATE_TOKEN"
        right[2]["t_us"] += 300000
        r = compare(p, stream(*left), stream(*right))
        self.assertEqual(r["first"], {"kind": "wrong_payload", "step": 0,
                                     "event": "scene.ready", "side": "right", "fields": ["scene"]})
        self.assertNotIn("PRIVATE_TOKEN", json.dumps(r))

    def test_semantic_payload_mismatch_and_explicit_timing_threshold(self):
        p, left, right = self.fixture()
        del p["route"][1]["where"]
        right[2]["fields"]["style"] = "dialogue"
        result = compare(p, stream(*left), stream(*right))
        self.assertEqual(result["first"], {"kind": "wrong_payload", "step": 1,
                                          "event": "dialogue.waiting", "fields": ["style"]})
        right[2]["fields"]["style"] = "letter"
        right[2]["t_us"] = left[2]["t_us"] + 30000
        self.assertEqual(compare(p, stream(*left), stream(*right))["status"], "pass")
        right[2]["t_us"] += 1
        self.assertEqual(compare(p, stream(*left), stream(*right))["first"],
                         {"kind": "late_event", "step": 1, "event": "dialogue.waiting", "side": "right",
                          "delta_us": 30001, "max_delta_us": 30000})
        right[2]["t_us"] = left[2]["t_us"] - 30001
        self.assertEqual(compare(p, stream(*left), stream(*right))["first"]["side"], "left")
        p, left, right = self.fixture("entis_yosuga_generated")
        right[3]["t_us"] += 6000000
        self.assertEqual(compare(p, stream(*left), stream(*right))["status"], "pass")

    def test_order_and_extra_events_are_distinct(self):
        p, left, right = self.fixture("entis_yosuga_generated")
        right[2], right[3] = {**right[3], "t_us": 10}, {**right[2], "t_us": 11}
        result = compare(p, stream(*left), stream(*right))
        self.assertEqual(result["first"],
                         {"kind": "wrong_order", "step": 1, "event": "menu.selection",
                          "side": "right", "observed": "dialogue.waiting"})
        p, left, right = self.fixture()
        result = compare(p, stream(*left), stream(*right[:-1], right[2], right[-1]))
        self.assertEqual(result["first"]["kind"], "unexpected_event")
        self.assertEqual(result["counts"]["right"], 3)

    def test_rejects_unsupported_build_version_and_noncanonical_counter_or_payload(self):
        p, left, right = self.fixture()
        for index, extra, kind in (
            (0, {"fingerprint": "different"}, "unsupported_fingerprint"),
            (0, {"schema": True}, "unsupported_schema"),
            (1, {"t_us": False}, "trace_clock"),
            (1, {"t_us": 1}, "trace_clock"),
            (2, {"t_us": -1}, "trace_clock"),
            (2, {"t_us": 1.0}, "trace_clock"),
            (2, {"fields": {"style": "a copied dialogue"}}, "event_fields"),
            (2, {"fields": {}}, "event_fields"),
            (2, {"event": "something.unregistered"}, "unsupported_event"),
        ):
            with self.subTest(extra=extra):
                rows = list(right)
                rows[index] = {**rows[index], **extra}
                self.assertEqual(compare(p, stream(*left), stream(*rows))["first"]["kind"], kind)

    def test_trace_bounded_and_duplicate_bad_json_rejected(self):
        p, left, _ = self.fixture()
        for raw, kind in (
            (b'{"schema":1,"schema":2}\n', "duplicate_keys"),
            (b"x" * 9000 + b"\n", "trace_record_boundary"),
            (b"9" * 7000 + b"\n", "invalid_json"),
            (b'{}', "trace_record_boundary"),
        ):
            with self.subTest(kind=kind):
                self.assertEqual(compare(p, stream(*left), io.BytesIO(raw))["first"]["kind"], kind)

    def test_profile_disallows_process_io_locations_and_non_boolean_where(self):
        p, _, _ = self.fixture("entis_yosuga_generated")
        p["left"]["address"] = 4096
        with self.assertRaisesRegex(Refused, "profile_identity"):
            load_profile(stream(p))
        del p["left"]["address"]
        p["route"][2]["where"]["can_advance"] = 1
        with self.assertRaisesRegex(Refused, "route_fields"):
            load_profile(stream(p))

    def test_replay_gates_only_registered_actions_on_expected_typed_events(self):
        p, left, right = self.fixture("entis_yosuga_generated")
        calls = []
        actions = {"select_new_game": lambda: calls.append("select"),
                   "confirm": lambda: calls.append("confirm")}
        result = replay(p, "right", stream(*right), actions)
        self.assertEqual(result, right[1:-1])
        self.assertEqual(calls, ["select", "confirm"])
        calls.clear()
        wrong = [*right]
        wrong[2] = {**wrong[2], "fields": {"entry": "load"}}
        with self.assertRaisesRegex(Refused, "replay_wrong_event"):
            replay(p, "right", stream(*wrong), actions)
        self.assertEqual(calls, ["select"])
        calls.clear()
        with self.assertRaisesRegex(Refused, "unsupported_action"):
            replay(p, "right", stream(*right), {"select_new_game": actions["select_new_game"]})
        with self.assertRaisesRegex(Refused, "unsupported_adapter"):
            replay(p, "right", stream(*left), actions)
        self.assertFalse(calls)



class ExplorationTests(unittest.TestCase):
    def setUp(self):
        self.p = load_profile(stream({
            "schema": 1, "id": "generated.workshop",
            "left": {"adapter": "reference_fixture", "fingerprint": "A-build"},
            "right": {"adapter": "port_fixture", "fingerprint": "B-build"},
            "events": {"scene.ready": {"fields": {"place": "str"}},
                       "action.accepted": {"fields": {"name": "str"}},
                       "visual.begin": {"fields": {"active": "bool"}, "max_delta_us": 200},
                       "audio.on": {"fields": {"bus": "int"}},
                       "visual.end": {"fields": {"active": "bool"}}},
            # No authored order, no route steps specific to any discovered action.
            "route": [{"expect": "scene.ready"}],
        }))
        self.graph = {
            "shelf": {"enter_shop": "workshop", "enter_attic": "attic"},
            "attic": {},
            "workshop": {"show_film": "screen"},
            "screen": {},
        }
        self.calls, self.closed = [], []
        self.faults = set()
        self.extra_effects = {}
        self.extra_payloads = {}
        self.catalogs = {}

    @staticmethod
    def event(kind, t=0, **fields):
        return {"event": kind, "t_us": t, "fields": fields}

    def factory(self, side):
        t = self

        class Session:
            def __init__(self):
                self.place = "shelf"
                self.header = {"schema": 1, **t.p[side], "status": "ready"}
                if (side, "identity") in t.faults:
                    self.header["fingerprint"] = "unknown"
                self.actions = {name: (lambda n=name: self.run(n)) for edges in t.graph.values()
                                for name in edges if (side, "handler_" + name) not in t.faults}

            def ready_place(self):
                return ("elsewhere" if self.place == "workshop" and (
                        (side, "settled_elsewhere") in t.faults or
                        (side, "replayed_settled_elsewhere") in t.faults and
                        t.calls.count((side, "shelf", "enter_shop")) > 1) else self.place)

            def observe(self):
                if (side, "view_error") in t.faults:
                    raise Refused("opaque-observer-data")
                act = list(t.graph[self.place])
                terminal = not act
                if (side, "blank_frontier") in t.faults:
                    act.clear()
                    terminal = False
                if self.place == "attic" and (side, "blank_attic") in t.faults:
                    terminal = False
                if side == "right" and self.place == "shelf":
                    if (side, "duplicate") in t.faults:
                        act += ["enter_attic"]
                    if (side, "missing") in t.faults:
                        act.remove("enter_attic")
                if side == "left" and self.place == "shelf" and (side, "unknown") in t.faults:
                    act += ["copied.unmapped.opaque"]
                if self.place == "workshop":
                    if (side, "hide_port_only_branch") in t.faults:
                        act.remove("port_only_exit")
                    if (side, "duplicate_catalog") in t.faults:
                        act += [act[-1]]
                    if (side, "unknown_catalog") in t.faults:
                        act += ["forged.opaque.catalog.action"]
                    if (side, "ends_at_workshop") in t.faults:
                        act, terminal = [], True
                    if (side, "blank_workshop") in t.faults:
                        act, terminal = [], False
                    if (side, "hide_film") in t.faults:
                        act.remove("show_film")
                    if ((side, "peer_settlement_drift") in t.faults and
                            ("right", "shelf", "enter_shop") in t.calls):
                        act, terminal = [], True
                    if ((side, "replayed_offer_drift") in t.faults and
                            t.calls.count((side, "shelf", "enter_shop")) > 1):
                        act += ["unexpected_offer"]
                stamp = 22 if (side, "bad_clock") in t.faults else 0
                view = {"state": t.event("scene.ready", stamp, place=self.ready_place()),
                        "enabled": act, "terminal": terminal}
                key = side, self.place
                if key in t.catalogs:
                    view["catalog_complete"] = t.catalogs[key]
                return view

            def run(self, name):
                call = (side, self.place, name)
                t.calls.append(call)
                replayed = t.calls.count(call) > 1
                if (side, "error_" + name) in t.faults:
                    raise Refused("opaque-adapter-message")
                self.place = t.graph[self.place][name]
                identity = "another" if (side, "receipt_" + name) in t.faults else name
                rows = [self.header, t.event("action.accepted", name=identity)]
                if (side, "duplicate_receipt_" + name) in t.faults:
                    rows.append(rows[-1])
                if name == "enter_shop":
                    if replayed and (side, "replayed_catalog_binding_drift") in t.faults:
                        self.actions.pop("port_only_exit", None)
                    omit = (side, "omit_shop_visual") in t.faults
                    if replayed and (side, "replayed_visual_restored") in t.faults:
                        omit = False
                    delay = (330 if replayed else 300) if (side, "late_shop_visual") in t.faults else 0
                    if replayed and (side, "replayed_late_now_ontime") in t.faults:
                        delay = 0
                    if not omit:
                        rows.append(t.event("visual.begin", 100 + delay, active=True))
                    changed = replayed and (side, "replayed_payload_drift") in t.faults
                    later = -250 if (side, "early_shop_end") in t.faults else 0
                    if replayed and (side, "replayed_end_timing_drift") in t.faults:
                        later = 0
                    rows.append(t.event("visual.end", 900 + later, active=changed))
                if name == "show_film":
                    effects = []
                    delay = 300 if (side, "delay") in t.faults else 0
                    if (side, "omit_visual") not in t.faults:
                        effects.append(t.event("visual.begin", 100 + delay, active=True))
                    if (side, "omit_audio") not in t.faults:
                        bus = 2 if (side, "audio_payload") in t.faults else 1
                        effects.append(t.event("audio.on", 500, bus=bus))
                        if (side, "repeat_audio") in t.faults:
                            effects.append(t.event("audio.on", 650, bus=bus))
                    if (side, "reorder_effects") in t.faults:
                        first, second = effects[:2]
                        effects[:2] = [dict(second, t_us=first["t_us"]), dict(first, t_us=second["t_us"])]
                    rows.extend(effects)
                    extra_time = 700 if (side, "early_extra_effects") in t.faults else 800
                    rows.extend(t.event(event, extra_time) for event in t.extra_effects.get(side, ()))
                    rows.extend(t.event("effect.detail", extra_time, **fields)
                                for fields in t.extra_payloads.get(side, ()))
                    rows.append(t.event("visual.end", 900, active=False))
                if (side, "wrong_end_" + name) in t.faults:
                    rows.append(t.event("scene.ready", 1000, place="stale"))
                elif (side, "omit_end_" + name) not in t.faults:
                    rows.append(t.event("scene.ready", 1000, place=self.ready_place()))
                drop = name == "enter_shop" and replayed and (side, "replayed_truncated") in t.faults
                if not drop and (side, "truncated_" + name) not in t.faults:
                    rows.append({"end": True})
                return stream(*rows)

        @contextmanager
        def start():
            try:
                yield Session()
            finally:
                self.closed.append(side)

        return start

    def run_explorer(self, **limits):
        return explore(self.p, self.factory("left"), self.factory("right"), **limits)

    def test_fair_breadth_visits_independent_parents_before_second_siblings(self):
        self.graph = {
            "shelf": {"a_parent": "attic", "b_parent": "workshop", "c_parent": "screen"},
            "attic": {"a_one": "done", "a_two": "done", "a_three": "done"},
            "workshop": {"b_one": "done", "b_two": "done"},
            "screen": {"c_one": "done"}, "done": {},
        }
        plain = self.run_explorer(max_edges=6, max_depth=2)
        self.assertEqual([row["path"] for row in plain["results"]][-3:],
                         [("a_parent", "a_one"), ("a_parent", "a_three"), ("a_parent", "a_two")])
        self.calls.clear()
        self.closed.clear()
        fair = self.run_explorer(max_edges=6, max_depth=2, fair_branches=True, continuous=True)
        self.assertEqual(fair["status"], "not_run")
        self.assertEqual([row["path"] for row in fair["results"]][-3:],
                         [("a_parent", "a_one"), ("b_parent", "b_one"), ("c_parent", "c_one")])
        self.assertEqual({row["path"] for row in fair["frontier"] if row["kind"] == "edge_limit"},
                         {("a_parent", "a_two"), ("a_parent", "a_three"), ("b_parent", "b_two")})
        self.assertEqual(self.closed, ["right", "left"] * 7)
        # Every actual action is executed original first, including replay.
        self.assertEqual(self.calls[::2], [("left", place, act) for _, place, act in self.calls[1::2]])
        self.assertTrue(all(side == "right" for side, _, _ in self.calls[1::2]))

    def test_frontier_hints_only_prioritize_rediscovered_paths_and_replay(self):
        initial = self.run_explorer(max_edges=2, max_depth=2)
        hints = tuple(tuple(row["path"]) for row in initial["frontier"] if row["kind"] == "edge_limit")
        self.assertEqual(hints, (("enter_shop", "show_film"),))
        self.calls.clear()
        self.closed.clear()
        opts = {"max_edges": 2, "max_depth": 2, "fair_branches": True,
                "frontier_hints": (*hints, ("nonexistent", "unknown"))}
        healthy = self.run_explorer(**opts)
        self.assertEqual([row["path"] for row in healthy["results"]], [(), ("enter_shop",), hints[0]])
        self.assertEqual(healthy["frontier"], [{"path": ("enter_attic",), "kind": "edge_limit"}])
        self.assertEqual(healthy["status"], "not_run")
        self.assertEqual(self.calls.count(("left", "shelf", "enter_shop")), 2)
        self.assertEqual(self.calls.count(("left", "workshop", "show_film")), 1)
        self.calls.clear()
        self.faults.add(("left", "replayed_offer_drift"))
        changed = self.run_explorer(**opts)
        self.assertEqual(changed["results"][-1]["first"], {"kind": "replay_changed"})
        self.assertFalse(any(act in ("show_film", "unknown", "nonexistent") for _, _, act in self.calls))
        for bad in ([("enter_shop",)], ((),), (("bad uppercase",),), (("enter_shop",), ("enter_shop",)),
                    (("a", "b", "c"),)):
            with self.subTest(bad=bad), self.assertRaisesRegex(Refused, "^explore_budget$"):
                self.run_explorer(max_depth=2, frontier_hints=bad)

    def test_time_budget_finishes_closed_segment_and_preserves_unvisited_frontier(self):
        self.graph = {"shelf": {"go": "workshop"}, "workshop": {"next": "screen"}, "screen": {}}
        now = [0]
        source = self.factory("right")
        @contextmanager
        def right():
            with source() as session:
                go = session.actions["go"]
                @contextmanager
                def measured():
                    with go() as receipt:
                        yield receipt
                    now[0] = 2
                session.actions["go"] = measured
                yield session
        with patch("compare.monotonic", side_effect=lambda: now[0]):
            result = explore(self.p, self.factory("left"), right,
                             continuous=True, time_budget_seconds=2, fair_branches=True)
        self.assertEqual([row["path"] for row in result["results"]], [(), ("go",)])
        self.assertEqual(result["results"][-1]["status"], "pass")
        self.assertEqual(result["frontier"], [{"path": ("go", "next"), "kind": "time_limit"}])
        self.assertEqual(result["status"], "not_run")
        self.assertEqual(self.closed, ["right", "left"])
        self.assertFalse(any(act == "next" for _, _, act in self.calls))
        for bad in (False, 0, -1, 1.5, 3601):
            with self.subTest(bad=bad), self.assertRaisesRegex(Refused, "^explore_budget$"):
                self.run_explorer(time_budget_seconds=bad)
        with self.assertRaisesRegex(Refused, "^explore_budget$"):
            self.run_explorer(fair_branches=1)

    def test_time_budget_during_replay_preserves_frontier_and_closed_prefix(self):
        # Two real successors require a fresh pair, even with the film hint.
        self.graph["workshop"]["read_manual"] = "screen"
        now, acknowledged = [0], []
        source = self.factory("right")

        @contextmanager
        def right():
            with source() as peer:
                original = peer.actions["enter_shop"]

                @contextmanager
                def receipt():
                    with original() as window:
                        yield window
                    if self.calls.count(("right", "shelf", "enter_shop")) == 2:
                        now[0] = 2

                peer.actions["enter_shop"] = receipt
                peer.verify_retained_close = lambda: acknowledged.append(len(self.closed))
                yield peer

        with patch("compare.monotonic", side_effect=lambda: now[0]):
            result = explore(self.p, self.factory("left"), right, continuous=True,
                             time_budget_seconds=2, frontier_hints=(("enter_shop", "show_film"),))
        self.assertEqual([row["path"] for row in result["results"]], [(), ("enter_shop",)])
        self.assertEqual(result["results"][-1]["status"], "pass")
        self.assertEqual(result["status"], "not_run")
        self.assertEqual(set((row["path"], row["kind"]) for row in result["frontier"]),
                         {(("enter_attic",), "time_limit"), (("enter_shop", "show_film"), "time_limit"),
                          (("enter_shop", "read_manual"), "time_limit")})
        self.assertEqual(self.closed, ["right", "left"] * 3)
        self.assertEqual(acknowledged, [4, 6])
        self.assertFalse(any(act == "show_film" for _, _, act in self.calls))

    def test_generated_unseen_route_is_discovered_and_scoped(self):
        r = self.run_explorer()
        self.assertEqual(r["status"], "pass")
        self.assertEqual(r["frontier"], [])
        self.assertEqual([n["path"] for n in r["results"]],
                         [(), ("enter_attic",), ("enter_shop",), ("enter_shop", "show_film")])
        self.assertEqual(self.calls.count(("left", "shelf", "enter_shop")), 2)
        self.assertEqual(self.calls.count(("right", "workshop", "show_film")), 1)
        self.assertEqual(self.closed, ["right", "left"] * 4)

    def test_right_first_preparation_keeps_left_first_actions_and_reverses_cleanup(self):
        result = self.run_explorer(prepare_right_first=True)
        self.assertEqual(result["status"], "pass")
        self.assertEqual(self.calls[0:2], [("left", "shelf", "enter_attic"), ("right", "shelf", "enter_attic")])
        self.assertEqual(self.closed, ["left", "right"] * 4)

    def test_unavailable_prepared_right_refuses_before_starting_reference(self):
        @contextmanager
        def not_ready():
            raise Refused("adapter_unavailable")
            yield

        def should_not_open():
            self.fail("Right preparation failed: reference must not start")

        report = explore(self.p, should_not_open, not_ready, prepare_right_first=True, report_event_counts=True)
        self.assertEqual(report["results"], [{"path": (), "status": "not_run", "first": {
            "kind": "adapter_unavailable", "side": "right"}}])
        self.assertEqual(self.calls, [])

    def test_closed_missing_effect_and_late_effect_are_differences(self):
        for fault, kind, event in (("omit_audio", "missing_event", "audio.on"),
                                   ("omit_visual", "missing_event", "visual.begin"),
                                   ("delay", "late_event", "visual.begin")):
            with self.subTest(fault=fault):
                self.faults = {("right", fault)}
                r = self.run_explorer()
                d = r["results"][-1]
                self.assertEqual((r["status"], d["path"], d["first"]["kind"], d["first"]["event"]),
                                 ("diff", ("enter_shop", "show_film"), kind, event))

    def test_reference_discovered_action_reports_both_missing_effect_types(self):
        # The profile names neither this path nor its order. The right
        # advertises and could dispatch one extra action the left never offers.
        self.graph["workshop"]["port_only_exit"] = "attic"
        self.faults = {("left", "hide_port_only_branch"), ("right", "omit_visual"), ("right", "omit_audio")}
        standard = self.run_explorer()
        self.assertTrue(all("event_count_diffs" not in item for item in standard["results"]))
        before = self.calls[:]
        self.calls.clear()
        report = self.run_explorer(report_event_counts=True)
        self.assertEqual(self.calls, before)
        self.assertFalse(any(action == "port_only_exit" for _, _, action in self.calls))
        edge = report["results"][-1]
        self.assertEqual(edge["path"], ("enter_shop", "show_film"))
        self.assertEqual(edge["first"]["event"], "visual.begin")
        self.assertEqual(edge.pop("event_count_diffs"), {
            "entries": [{"event": "audio.on", "left": 1, "right": 0},
                        {"event": "visual.begin", "left": 1, "right": 0}],
            "omitted_event_types": 0})
        self.assertEqual(report, standard)

    def test_event_counts_do_not_replace_order_timing_or_payload_checks(self):
        for fault, kind in (("reorder_effects", "wrong_order"), ("delay", "late_event"),
                            ("audio_payload", "wrong_payload")):
            with self.subTest(fault=fault):
                self.calls.clear()
                # Repeated events on both sides do not make an order
                # difference evidence of any missing or extra occurrence.
                self.faults = {("left", "repeat_audio"), ("right", "repeat_audio"), ("right", fault)}
                report = self.run_explorer(report_event_counts=True)
                self.assertEqual(report["status"], "diff")
                self.assertEqual(report["results"][-1]["first"]["kind"], kind)
                self.assertTrue(all("event_count_diffs" not in item for item in report["results"]))

        self.calls.clear()
        self.faults = {("right", "repeat_audio")}
        report = self.run_explorer(report_event_counts=True)
        self.assertEqual(report["results"][-1]["event_count_diffs"], {
            "entries": [{"event": "audio.on", "left": 1, "right": 2}], "omitted_event_types": 0})

    def test_event_counts_are_local_to_the_edge_not_its_replayed_prefix(self):
        self.faults = {("right", "omit_shop_visual")}
        report = self.run_explorer(report_event_counts=True)
        self.assertEqual(report["results"][-2]["event_count_diffs"], {
            "entries": [{"event": "visual.begin", "left": 1, "right": 0}], "omitted_event_types": 0})
        self.assertEqual(report["results"][-1], {"path": ("enter_shop", "show_film"), "status": "pass", "first": None})

    def test_event_count_list_is_small_sorted_and_explicitly_bounded(self):
        names = [f"effect.{i:02}" for i in range(MAX_EVENT_COUNT_DIFFS + 3)]
        self.p["events"].update({name: {"fields": {}} for name in names})
        self.extra_effects = {"left": names[::-1]}
        report = self.run_explorer(report_event_counts=True)
        self.assertEqual(report["status"], "diff")
        self.assertEqual(report["results"][-1]["event_count_diffs"], {
            "entries": [{"event": name, "left": 1, "right": 0} for name in names[:MAX_EVENT_COUNT_DIFFS]],
            "omitted_event_types": 3})
        with self.assertRaisesRegex(Refused, "^explore_event_count_option$"):
            self.run_explorer(report_event_counts=1)

    def test_event_counts_require_admission_window_closure_and_fresh_equal_settlement(self):
        faults = (("right", "truncated_enter_shop", "trace_missing_end"),
                  ("right", "duplicate_receipt_enter_shop", "explore_action_receipt"),
                  ("right", "receipt_enter_shop", "explore_action_receipt"),
                  ("right", "wrong_end_enter_shop", "explore_settlement"),
                  ("right", "settled_elsewhere", "missing_event"),
                  ("left", "peer_settlement_drift", "missing_event"),
                  ("right", "handler_enter_shop", "unsupported_action"),
                  ("right", "duplicate", "ambiguous_action"))
        for side, fault, reason in faults:
            with self.subTest(fault=fault):
                self.calls.clear()
                self.faults = {(side, fault)}
                action = "enter_attic" if fault == "duplicate" else "enter_shop"
                if action == "enter_shop":
                    self.faults.add(("right", "omit_shop_visual"))
                report = self.run_explorer(report_event_counts=True)
                edge = next(item for item in report["results"] if item["path"] == (action,))
                self.assertEqual(edge["first"]["kind"], reason)
                self.assertNotIn("event_count_diffs", edge)

    def test_event_counts_are_not_published_after_owned_cleanup_failure(self):
        self.faults = {("right", "omit_audio"), ("right", "omit_visual")}
        right = self.factory("right")

        @contextmanager
        def fail_on_close(error):
            with right() as session:
                yield session
                if session.place == "screen":
                    raise error

        result = explore(self.p, self.factory("left"), partial(fail_on_close, OSError("private cleanup detail")),
                         report_event_counts=True)
        self.assertEqual(result["results"][-1], {"path": ("enter_shop", "show_film"), "status": "not_run",
                                                "first": {"kind": "adapter_error"}})
        self.calls.clear()
        with self.assertRaises(KeyboardInterrupt):
            explore(self.p, self.factory("left"), partial(fail_on_close, KeyboardInterrupt()),
                    report_event_counts=True)

    def extra_action_fixture(self):
        self.graph["workshop"]["port_only_exit"] = "attic"
        self.faults = {("left", "hide_port_only_branch")}
        self.catalogs = {(side, place): True for side in ("left", "right") for place in self.graph}

    def test_attested_port_only_offer_is_a_diff_without_dispatching_it(self):
        self.extra_action_fixture()
        default = self.run_explorer()
        expected_calls = self.calls[:]
        self.assertEqual(default["status"], "pass")
        self.assertEqual(default["frontier"], [])
        self.assertTrue(all("extra_action_check" not in row for row in default["results"]))
        self.calls.clear()

        report = self.run_explorer(report_extra_actions=True)
        self.assertEqual(report["status"], "diff")
        self.assertEqual(report["frontier"], [])
        self.assertEqual(self.calls, expected_calls)
        self.assertIn(("right", "workshop", "show_film"), self.calls)
        self.assertFalse(any(name == "port_only_exit" for _, _, name in self.calls))
        attic, shop, film = report["results"][1:]
        self.assertEqual(attic, default["results"][1])
        self.assertEqual(film, default["results"][3])
        first = {"kind": "extra_enabled_actions", "side": "right", "actions": ["port_only_exit"]}
        self.assertEqual(shop, {"path": ("enter_shop",), "status": "diff", "first": first,
                                "extra_action_check": {"status": "diff", "first": first}})

    def test_extra_offers_require_independent_complete_unambiguous_bound_catalogs(self):
        cases = ((None, "action_catalog_incomplete"), (False, "action_catalog_incomplete"),
                 (0, "explore_catalog_complete"), ("duplicate_catalog", "action_catalog_ambiguous"),
                 ("unknown_catalog", "action_catalog_unsupported"),
                 ("handler_port_only_exit", "action_catalog_unsupported"))
        for side in ("left", "right"):
            for fault, kind in cases:
                with self.subTest(side=side, fault=fault):
                    self.extra_action_fixture()
                    self.calls.clear()
                    key = side, "workshop"
                    if fault is None:
                        self.catalogs.pop(key)
                    elif type(fault) is str:
                        self.faults.add((side, fault))
                    else:
                        self.catalogs[key] = fault
                    report = self.run_explorer(report_extra_actions=True)
                    shop = report["results"][2]
                    self.assertEqual(report["status"], "not_run")
                    self.assertEqual(shop["first"], {"kind": kind, "side": side})
                    if fault == 0 and type(fault) is int:
                        self.assertNotIn("extra_action_check", shop)
                    else:
                        self.assertEqual(shop["extra_action_check"], {
                            "status": "not_run", "first": shop["first"]})
                    self.assertNotIn("forged.opaque.catalog.action", repr(report))
                    self.assertFalse(any(name == "port_only_exit" for _, _, name in self.calls))

    def test_unattested_catalogs_cannot_pass_even_when_observed_offers_match(self):
        report = self.run_explorer(report_extra_actions=True)
        self.assertEqual(report["status"], "not_run")
        self.assertEqual(report["results"][0]["first"], {
            "kind": "action_catalog_incomplete", "side": "left"})
        self.assertIn(("right", "workshop", "show_film"), self.calls)
        with self.assertRaisesRegex(Refused, "^explore_extra_action_option$"):
            self.run_explorer(report_extra_actions=1)

    def test_port_only_offer_does_not_replace_first_window_difference(self):
        self.extra_action_fixture()
        self.faults.add(("right", "omit_shop_visual"))
        report = self.run_explorer(report_extra_actions=True, report_event_counts=True)
        shop = report["results"][2]
        self.assertEqual(shop["first"]["event"], "visual.begin")
        self.assertEqual(shop["event_count_diffs"]["entries"], [
            {"event": "visual.begin", "left": 1, "right": 0}])
        self.assertEqual(shop["extra_action_check"]["first"]["actions"], ["port_only_exit"])
        self.assertEqual(report["results"][-1]["path"], ("enter_shop", "show_film"))

    def test_stale_or_unclosed_action_window_never_certifies_an_extra_offer(self):
        for fail, kind in ((("left", "peer_settlement_drift"), "action_view_changed"),
                           (("right", "truncated_enter_shop"), "trace_missing_end"),
                           (("right", "receipt_enter_shop"), "explore_action_receipt")):
            with self.subTest(fail=fail):
                self.extra_action_fixture()
                self.calls.clear()
                self.faults.add(fail)
                report = self.run_explorer(report_extra_actions=True)
                shop = report["results"][-1]
                self.assertEqual(shop["path"], ("enter_shop",))
                self.assertEqual(shop["first"], {"kind": kind, "side": fail[0]})
                self.assertNotIn("extra_action_check", shop)
                self.assertFalse(any(name in ("port_only_exit", "show_film") for _, _, name in self.calls))

    def test_catalog_only_diff_replay_rechecks_offers_and_binding_evidence(self):
        for fail in (("right", "replayed_offer_drift"), ("left", "replayed_catalog_binding_drift")):
            with self.subTest(fail=fail):
                self.extra_action_fixture()
                self.calls.clear()
                self.faults.add(fail)
                report = self.run_explorer(report_extra_actions=True)
                self.assertEqual(report["results"][2]["first"]["kind"], "extra_enabled_actions")
                self.assertEqual(report["results"][-1], {"path": ("enter_shop", "show_film"),
                                 "status": "not_run", "first": {"kind": "replay_changed"}})
                self.assertFalse(any(name in ("port_only_exit", "show_film") for _, _, name in self.calls))

    def test_extra_offer_is_not_published_if_owned_session_close_fails(self):
        self.extra_action_fixture()
        right = self.factory("right")

        @contextmanager
        def fail_on_close():
            with right() as session:
                yield session
                if session.place == "workshop":
                    raise OSError("private cleanup detail")

        report = explore(self.p, self.factory("left"), fail_on_close, report_extra_actions=True)
        self.assertEqual(report["results"][-1], {"path": ("enter_shop",), "status": "not_run",
                                                "first": {"kind": "adapter_error"}})
        self.assertNotIn("private cleanup detail", repr(report))

    def test_root_extra_offer_is_reported_without_consuming_an_edge(self):
        self.extra_action_fixture()
        # Add two known root actions in unsorted order. The reference has
        # bindings, but independently attests that they are not enabled.
        self.graph["shelf"].update({"z_only": "attic", "a_only": "attic"})
        left = self.factory("left")

        @contextmanager
        def root_without_extras():
            with left() as session:
                observe = session.observe

                def observe_without_extras():
                    view = observe()
                    if session.place == "shelf":
                        view["enabled"] = [a for a in view["enabled"] if a not in {"z_only", "a_only"}]
                    return view

                session.observe = observe_without_extras
                yield session

        report = explore(self.p, root_without_extras, self.factory("right"), max_edges=0,
                         report_extra_actions=True)
        self.assertEqual(report["status"], "diff")
        self.assertEqual(report["results"][0]["first"], {
            "kind": "extra_enabled_actions", "side": "right", "actions": ["a_only", "z_only"]})
        self.assertEqual(report["frontier"], [
            {"path": ("enter_attic",), "kind": "edge_limit"}, {"path": ("enter_shop",), "kind": "edge_limit"}])
        self.assertEqual(self.calls, [])

    def test_unproved_successor_terminal_is_not_a_closed_window_diff(self):
        fault = ("right", "ends_at_workshop")
        self.extra_action_fixture()
        self.faults.add(fault)
        self.catalogs.pop(("right", "workshop"))
        legacy = self.run_explorer()
        self.assertEqual(legacy["results"][2]["first"], {"kind": "state_mismatch"})

        for close, complete in (("ends_at_workshop", None), ("ends_at_workshop", False),
                                ("blank_workshop", False)):
            with self.subTest(close=close, complete=complete):
                self.extra_action_fixture()
                self.calls.clear()
                self.faults.add(("right", close))
                if complete is None:
                    self.catalogs.pop(("right", "workshop"))
                else:
                    self.catalogs["right", "workshop"] = complete
                report = self.run_explorer(report_extra_actions=True)
                self.assertEqual(report["status"], "not_run")
                shop, film = report["results"][2:]
                first = {"kind": "action_catalog_incomplete", "side": "right"}
                self.assertEqual(shop, {"path": ("enter_shop",), "status": "not_run",
                                        "first": first, "action_window_status": "pass",
                                        "extra_action_check": {"status": "not_run", "first": first}})
                self.assertEqual(film, {"path": ("enter_shop", "show_film"),
                                        "status": "not_run", "first": first})
                self.assertIn(("right", "shelf", "enter_attic"), self.calls)
                self.assertFalse(any(name in ("show_film", "port_only_exit") for _, _, name in self.calls))

    def test_only_genuinely_qualified_terminal_mismatch_is_a_difference(self):
        self.extra_action_fixture()
        self.faults.add(("right", "ends_at_workshop"))
        report = self.run_explorer(report_extra_actions=True)
        self.assertEqual(report["results"][2], {"path": ("enter_shop",), "status": "diff",
                                                "first": {"kind": "state_mismatch"}})
        self.assertIn({"at": ("enter_shop",), "kind": "blocked_branch"}, report["frontier"])
        self.assertFalse(any(name == "show_film" for _, _, name in self.calls))

    def test_empty_nonterminal_needs_opt_in_and_explicit_incompleteness(self):
        for option, complete in ((False, False), (True, True), (True, None)):
            with self.subTest(option=option, complete=complete):
                self.extra_action_fixture()
                self.calls.clear()
                self.faults.add(("right", "blank_workshop"))
                if complete is None:
                    self.catalogs.pop(("right", "workshop"))
                else:
                    self.catalogs["right", "workshop"] = complete
                report = self.run_explorer(report_extra_actions=option)
                self.assertEqual(report["results"][2], {"path": ("enter_shop",),
                                "status": "not_run", "first": {
                                    "kind": "explore_unobserved_frontier", "side": "right"}})
                self.assertFalse(any(name == "show_film" for _, _, name in self.calls))

    def test_closed_event_difference_survives_unobserved_nonterminal_successor(self):
        self.extra_action_fixture()
        self.faults.update({("right", "blank_workshop"), ("right", "omit_shop_visual")})
        self.catalogs["right", "workshop"] = False
        report = self.run_explorer(report_extra_actions=True, report_event_counts=True)
        shop = report["results"][2]
        self.assertEqual(report["status"], "diff")
        self.assertEqual(shop["first"]["event"], "visual.begin")
        self.assertEqual(shop["action_window_status"], "diff")
        self.assertEqual(shop["event_count_diffs"]["entries"], [
            {"event": "visual.begin", "left": 1, "right": 0}])
        self.assertEqual(shop["extra_action_check"], {"status": "not_run", "first": {
            "kind": "action_catalog_incomplete", "side": "right"}})
        self.assertFalse(any(name == "show_film" for _, _, name in self.calls))

    def test_partial_catalog_keeps_joint_positive_offer_but_does_not_infer_absence(self):
        self.graph["workshop"]["leave"] = "attic"
        for complete, expected, reason in ((False, "not_run", "action_catalog_incomplete"),
                                           (True, "diff", "action_missing")):
            with self.subTest(complete=complete):
                self.extra_action_fixture()
                self.calls.clear()
                self.faults.update({("right", "hide_film"), ("right", "hide_port_only_branch")})
                self.catalogs["right", "workshop"] = complete
                report = self.run_explorer(report_extra_actions=True)
                leave, film = report["results"][-2:]
                self.assertEqual(leave, {"path": ("enter_shop", "leave"), "status": "pass", "first": None})
                self.assertEqual(film, {"path": ("enter_shop", "show_film"), "status": expected, "first": {
                    "kind": reason, "side": "right"}})
                self.assertEqual(report["status"], expected)
                self.assertIn(("left", "workshop", "leave"), self.calls)
                self.assertIn(("right", "workshop", "leave"), self.calls)
                self.assertFalse(any(name in ("port_only_exit", "show_film") for _, _, name in self.calls))

    def test_closed_difference_keeps_searching_from_equivalent_settlement(self):
        for first_fault, first_kind in (("omit_shop_visual", "missing_event"),
                                        ("late_shop_visual", "late_event")):
            with self.subTest(first_fault=first_fault):
                self.calls.clear()
                self.faults = {("right", first_fault), ("right", "omit_audio")}
                r = self.run_explorer()
                self.assertEqual(r["status"], "diff")
                findings = [(row["path"], row["first"]["kind"], row["first"]["event"])
                            for row in r["results"] if row["status"] == "diff"]
                self.assertEqual(findings, [(("enter_shop",), first_kind, "visual.begin"),
                                            (("enter_shop", "show_film"), "missing_event", "audio.on")])
                self.assertEqual(r["frontier"], [])
                self.assertIn(("right", "workshop", "show_film"), self.calls)

    def test_no_continuation_without_both_closed_bound_and_equal_ready(self):
        for fault, status, reason in (("truncated_enter_shop", "not_run", "trace_missing_end"),
                                      ("receipt_enter_shop", "not_run", "explore_action_receipt"),
                                      ("wrong_end_enter_shop", "not_run", "explore_settlement"),
                                      ("error_enter_shop", "not_run", "adapter_error"),
                                      ("settled_elsewhere", "diff", "missing_event"),
                                      ("ends_at_workshop", "diff", "missing_event")):
            with self.subTest(fault=fault):
                self.calls.clear()
                self.faults = {("right", "omit_shop_visual"), ("right", fault)}
                r = self.run_explorer()
                d = r["results"][-1]
                self.assertEqual((d["path"], d["status"], d["first"]["kind"]), (("enter_shop",), status, reason))
                self.assertIn({"at": ("enter_shop",), "kind": "blocked_branch"}, r["frontier"])
                self.assertFalse(any(action == "show_film" for _, _, action in self.calls))

    def test_no_continuation_if_reference_drifts_while_port_settles(self):
        self.faults = {("right", "omit_shop_visual"), ("left", "peer_settlement_drift")}
        r = self.run_explorer()
        self.assertEqual(r["results"][-1]["first"]["event"], "visual.begin")
        self.assertIn({"at": ("enter_shop",), "kind": "blocked_branch"}, r["frontier"])
        self.assertFalse(any(action == "show_film" for _, _, action in self.calls))

    def test_replay_of_closed_difference_refuses_changed_evidence_or_offers(self):
        for fault in ("replayed_visual_restored", "replayed_payload_drift", "replayed_offer_drift",
                      "replayed_truncated", "replayed_late_now_ontime"):
            with self.subTest(fault=fault):
                self.calls.clear()
                first = "late_shop_visual" if fault == "replayed_late_now_ontime" else "omit_shop_visual"
                self.faults = {("right", first), ("right", fault), ("right", "omit_audio")}
                r = self.run_explorer(report_event_counts=True)
                self.assertEqual(r["status"], "diff")
                self.assertEqual(r["results"][-2]["first"]["event"], "visual.begin")
                expected = ({"kind": "trace_missing_end", "side": "right", "replay_at": ("enter_shop",)}
                            if fault == "replayed_truncated" else {"kind": "replay_changed"})
                self.assertEqual(r["results"][-1], {"path": ("enter_shop", "show_film"), "status": "not_run",
                                                    "first": expected})
                self.assertIn({"at": ("enter_shop", "show_film"), "kind": "blocked_branch"}, r["frontier"])
                self.assertFalse(any(action == "show_film" for _, _, action in self.calls))

    def test_replay_prefix_retains_actual_adapter_reason_and_side(self):
        for side in ("left", "right"):
            for error, kind in ((Refused("explore_view"), "explore_view"),
                                (Refused("explore_action_receipt"), "explore_action_receipt"),
                                (Refused("explore_media_coverage"), "explore_media_coverage"),
                                (OSError("private fixture failure"), "adapter_error")):
                with self.subTest(side=side, kind=kind):
                    self.calls.clear()
                    self.closed.clear()
                    source=self.factory(side)
                    @contextmanager
                    def scoped():
                        replay=(side,"shelf","enter_shop") in self.calls
                        with source() as session:
                            if replay:
                                def refuse(): raise error
                                session.actions["enter_shop"]=refuse
                            yield session
                    factories={"left":self.factory("left"),"right":self.factory("right"),side:scoped}
                    report=explore(self.p,factories["left"],factories["right"],report_extra_actions=True)
                    edge=report["results"][-1]
                    self.assertEqual(edge,{"path":("enter_shop","show_film"),"status":"not_run",
                        "first":{"kind":kind,"side":side,"replay_at":("enter_shop",)}},report)
                    # The public JSON report retains the actual prefix and
                    # side without revealing arbitrary exception text.
                    wire=json.loads(json.dumps(report))
                    self.assertEqual(wire["results"][-1]["first"]["replay_at"],["enter_shop"])
                    self.assertNotIn("private fixture failure",json.dumps(wire))
                    self.assertFalse(any(name=="show_film" for _,_,name in self.calls))
                    self.assertEqual(len(self.closed),8)

    def test_replay_root_refusal_keeps_side_instead_of_claiming_a_changed_view(self):
        for side in ("left", "right"):
            for at in (1,2):
                with self.subTest(side=side,read=at):
                    self.calls.clear()
                    source=self.factory(side)
                    @contextmanager
                    def scoped():
                        replay=(side,"shelf","enter_shop") in self.calls
                        with source() as session:
                            old=session.observe
                            reads=0
                            def observe():
                                nonlocal reads
                                reads += 1
                                if replay and reads==at: raise Refused("explore_view")
                                return old()
                            session.observe=observe
                            yield session
                    factories={"left":self.factory("left"),"right":self.factory("right"),side:scoped}
                    report=explore(self.p,factories["left"],factories["right"],report_extra_actions=True)
                    self.assertEqual(report["results"][-1],{"path":("enter_shop","show_film"),"status":"not_run",
                        "first":{"kind":"explore_view","side":side,"replay_at":()}},report)
                    self.assertFalse(any(name=="show_film" for _,_,name in self.calls))

    def test_observed_replay_prefix_difference_without_successor_remains_typed(self):
        self.faults={("right","replayed_settled_elsewhere")}
        report=self.run_explorer(report_extra_actions=True)
        edge=report["results"][-1]
        self.assertEqual(edge["path"],("enter_shop","show_film"))
        self.assertEqual(edge["status"],"diff",report)
        self.assertEqual(edge["first"]["kind"],"wrong_payload",report)
        self.assertEqual(edge["first"]["event"],"scene.ready")
        self.assertEqual(edge["first"]["replay_at"],("enter_shop",))
        self.assertIn({"at":edge["path"],"kind":"blocked_branch"},report["frontier"])
        self.assertFalse(any(name=="show_film" for _,_,name in self.calls))

    def test_owned_teardown_refusal_does_not_publish_provisional_replay_evidence(self):
        source=self.factory("right")
        @contextmanager
        def scoped():
            replay=("right","shelf","enter_shop") in self.calls
            with source() as session:
                if replay:
                    def refuse(): raise Refused("explore_view")
                    session.actions["enter_shop"]=refuse
                yield session
                if replay: raise Refused("explore_action_receipt")
        report=explore(self.p,self.factory("left"),scoped,report_extra_actions=True)
        self.assertEqual(report["results"][-1],{"path":("enter_shop","show_film"),"status":"not_run",
            "first":{"kind":"explore_action_receipt"}},report)
        self.assertFalse(any(name=="show_film" for _,_,name in self.calls))

    def test_replay_rejects_later_timing_drift_even_when_first_diff_is_unchanged(self):
        self.p["events"]["visual.end"]["max_delta_us"] = 200
        self.faults = {("right", "late_shop_visual"), ("right", "early_shop_end")}
        stable = self.run_explorer()
        self.assertEqual(stable["results"][-2]["first"]["event"], "visual.begin")
        self.assertEqual(stable["results"][-2]["timing_diffs"], {
            "entries": [{"step": 1, "event": "visual.begin", "side": "right"},
                        {"step": 2, "event": "visual.end", "side": "left"}],
            "omitted_occurrences": 0})
        self.assertEqual(stable["results"][-1]["status"], "pass")
        self.calls.clear()
        self.faults.add(("right", "replayed_end_timing_drift"))
        changed = self.run_explorer()
        self.assertEqual(changed["results"][-2], stable["results"][-2])
        self.assertEqual(changed["results"][-1], {
            "path": ("enter_shop", "show_film"), "status": "not_run",
            "first": {"kind": "replay_changed"}})
        self.assertFalse(any(name == "show_film" for _, _, name in self.calls))

    def test_timing_diff_list_is_bounded_and_requires_identical_typed_sequences(self):
        count = MAX_EVENT_COUNT_DIFFS + 3
        self.p["events"]["effect.phase"] = {"fields": {}, "max_delta_us": 50}
        self.extra_effects = {side: ["effect.phase"] * count for side in ("left", "right")}
        self.faults = {("right", "early_extra_effects")}
        report = self.run_explorer()
        self.assertEqual(report["results"][-1]["timing_diffs"], {
            "entries": [{"step": i, "event": "effect.phase", "side": "left"}
                        for i in range(3, 3 + MAX_EVENT_COUNT_DIFFS)],
            "omitted_occurrences": 3})
        self.calls.clear()
        self.faults.add(("right", "omit_audio"))
        report = self.run_explorer()
        self.assertEqual(report["results"][-1]["first"]["kind"], "missing_event")
        self.assertNotIn("timing_diffs", report["results"][-1])

    def payload_fixture(self, count=2):
        self.p["events"]["effect.detail"] = {"fields": {"identity": "str", "mode": "str"}}
        self.extra_payloads = {side: [
            {"identity": f"isolated-id-{i}", "mode": f"locally-held-{side}"} for i in range(count)
        ] for side in ("left", "right")}

    def test_bounded_payload_positions_leave_first_and_sibling_discovery_unchanged(self):
        count = MAX_EVENT_COUNT_DIFFS + 3
        self.payload_fixture(count)
        self.graph["workshop"]["view_catalog"] = "attic"  # Sorted after the differing show_film.
        self.graph["screen"]["finish"] = "attic"
        legacy = self.run_explorer(report_event_counts=True)
        calls = self.calls[:]
        self.calls.clear()
        report = self.run_explorer(report_event_counts=True,
                                  aligned_payload_keys={"effect.detail": ("identity",)})
        self.assertEqual(calls, self.calls)
        edge = next(row for row in report["results"] if row["path"] == ("enter_shop", "show_film"))
        self.assertEqual(edge.pop("aligned_payload_diffs"), {
            "entries": [{"step": i, "event": "effect.detail", "fields": ["mode"]}
                        for i in range(3, 3 + MAX_EVENT_COUNT_DIFFS)],
            "total_occurrences": count, "omitted_occurrences": 3,
        })
        self.assertEqual(legacy, report)
        self.assertNotIn("isolated-id-", repr(report))
        self.assertNotIn("locally-held-", repr(report))
        self.assertNotIn("event_count_diffs", edge)
        self.assertEqual(report["results"][1]["status"], "pass")  # Independent root sibling.
        self.assertEqual(report["results"][report["results"].index(edge) + 1], {
            "path": ("enter_shop", "view_catalog"), "status": "pass", "first": None})
        self.assertEqual(report["results"][-1], {
            "path": ("enter_shop", "show_film", "finish"), "status": "pass", "first": None})

    def test_earlier_timing_does_not_hide_a_later_independently_aligned_payload(self):
        self.faults = {("right", "delay"), ("right", "audio_payload")}
        edge = self.run_explorer(aligned_payload_keys={})["results"][-1]
        self.assertEqual((edge["first"]["kind"], edge["first"]["event"]), ("late_event", "visual.begin"))
        self.assertNotIn("timing_diffs", edge)  # No alignment of clocks across differing payloads.
        self.assertEqual(edge["aligned_payload_diffs"], {
            "entries": [{"step": 2, "event": "audio.on", "fields": ["bus"]}],
            "total_occurrences": 1, "omitted_occurrences": 0,
        })

    def test_alignment_refuses_repeats_without_identity_and_incomplete_or_reordered_windows(self):
        for fault, verdict in (("unbound", "diff"), ("swapped", "diff"), ("duplicate", "diff"),
                               ("missing_field", "not_run"), ("omit_audio", "diff"),
                               ("reorder_effects", "diff"), ("truncated_show_film", "not_run"),
                               ("error_show_film", "not_run"), ("wrong_end_show_film", "not_run")):
            with self.subTest(fault=fault):
                self.calls.clear()
                self.faults.clear()
                self.payload_fixture()
                keys = {"effect.detail": ("identity",)}
                if fault == "unbound":
                    keys = {}
                elif fault == "swapped":
                    self.extra_payloads["right"].reverse()
                elif fault == "duplicate":
                    for rows in self.extra_payloads.values():
                        rows[1]["identity"] = rows[0]["identity"]  # Equal by position, but not unique.
                elif fault == "missing_field":
                    self.extra_payloads["right"][1].pop("identity")
                else:
                    self.faults.add(("right", fault))
                report = self.run_explorer(aligned_payload_keys=keys)
                edge = report["results"][-1]
                self.assertEqual(edge["status"], verdict)
                self.assertNotIn("aligned_payload_diffs", edge)
                self.assertEqual(report["results"][1]["status"], "pass")

    def test_unverified_terminal_does_not_expand_a_closed_first_difference(self):
        self.payload_fixture()
        self.graph["workshop"]["show_film"] = "attic"
        self.faults = {("right", "blank_attic")}
        self.catalogs = {(side, place): (side, place) != ("right", "attic")
                         for side in ("left", "right") for place in self.graph}
        edge = self.run_explorer(report_extra_actions=True,
                                 aligned_payload_keys={"effect.detail": ("identity",)})["results"][-1]
        self.assertEqual(edge["first"]["kind"], "wrong_payload")
        self.assertEqual(edge["action_window_status"], "diff")
        self.assertEqual(edge["extra_action_check"]["first"]["kind"], "action_catalog_incomplete")
        self.assertNotIn("aligned_payload_diffs", edge)

    def test_unknown_payload_alignment_schema_is_refused_before_open(self):
        for invalid in (True, {"unknown_event": ("bus",)}, {"audio.on": ()},
                        {"audio.on": ("unknown_field",)}, {"audio.on": ("bus", "bus")},
                        {"audio.on": ["bus"]}, {"audio.on": ({},)}):
            with self.subTest(invalid=invalid), self.assertRaisesRegex(Refused, "^explore_payload_keys$"):
                self.run_explorer(aligned_payload_keys=invalid)
        self.assertEqual(self.calls, [])
        self.assertEqual(self.closed, [])

    def test_unverified_field_does_not_hide_independent_complete_payload(self):
        self.payload_fixture()
        self.p["events"]["effect.detail"]["fields"]["picture"] = "str"
        for rows in self.extra_payloads.values():
            for r in rows:
                r.update(mode="known", picture="unchanged")
        self.extra_payloads["right"][0]["mode"] = "unverified"
        self.extra_payloads["right"][1]["picture"] = "changed"
        opts = {"aligned_payload_keys": {"effect.detail": ("identity",)},
                "unverified_payload_fields": {"effect.detail": ("mode",)}}
        edge = self.run_explorer(**opts)["results"][-1]
        self.assertEqual(edge["first"], {"kind": "wrong_payload", "step": 4, "event": "effect.detail", "fields": ["picture"]})
        self.assertEqual(edge["payload_coverage"], {
            "status": "partial", "omitted_occurrences": 0,
            "entries": [{"step": 3, "event": "effect.detail", "left": [], "right": ["mode"]}],
        })
        old = self.run_explorer(aligned_payload_keys=opts["aligned_payload_keys"])["results"][-1]
        self.assertEqual(old["first"], {"kind": "wrong_payload", "step": 3, "event": "effect.detail", "fields": ["mode"]})
        self.assertNotIn("payload_coverage", old)
        self.extra_payloads["left"][0]["mode"] = "unverified"
        self.extra_payloads["right"][0]["mode"] = "known"
        swapped = self.run_explorer(**opts)["results"][-1]
        self.assertEqual(swapped["first"], edge["first"])
        self.assertEqual(swapped["payload_coverage"]["entries"][0]["left"], ["mode"])
        self.assertEqual(swapped["payload_coverage"]["entries"][0]["right"], [])
        self.extra_payloads["left"][0]["mode"] = "known"
        self.extra_payloads["right"][0]["mode"] = "unverified"
        self.extra_payloads["right"][1]["picture"] = "unchanged"
        for both in (False, True):
            if both:
                self.extra_payloads["left"][0]["mode"] = "unverified"
            edge = self.run_explorer(**opts)["results"][-1]
            self.assertEqual((edge["status"], edge["first"]), ("not_run", {"kind": "explore_media_coverage"}))
            self.assertEqual(edge["payload_coverage"]["entries"][0]["left"], ["mode"] if both else [])

    def test_independent_catalog_diff_survives_unverified_closed_window(self):
        self.payload_fixture()
        self.graph["screen"].update(finish="attic", port_only_exit="attic")
        self.catalogs = {(side, place): True for side in ("left", "right") for place in self.graph}
        for rows in self.extra_payloads.values():
            for row in rows:
                row["mode"] = "known"
        self.extra_payloads["right"][0]["mode"] = "unverified"
        source = self.factory("left")

        @contextmanager
        def left():
            with source() as session:
                observe = session.observe

                def without_port_only():
                    view = observe()
                    if session.place == "screen":
                        view["enabled"].remove("port_only_exit")
                    return view

                session.observe = without_port_only
                yield session

        first = {"kind": "extra_enabled_actions", "side": "right", "actions": ["port_only_exit"]}
        target = ("enter_shop", "show_film")
        options = {"continuous": True, "report_extra_actions": True,
                   "aligned_payload_keys": {"effect.detail": ("identity",)},
                   "unverified_payload_fields": {"effect.detail": ("mode",)}}

        for complete in (True, False):
            with self.subTest(complete=complete):
                self.catalogs["right", "screen"] = complete
                self.calls.clear()
                self.closed.clear()
                report = explore(self.p, left, self.factory("right"), **options)
                edge = next(row for row in report["results"] if row["path"] == target)
                self.assertEqual(report["status"], "diff" if complete else "not_run", report)
                self.assertEqual(edge["status"], "diff" if complete else "not_run", report)
                self.assertEqual(edge["first"], first if complete else {"kind": "explore_media_coverage"})
                self.assertEqual(edge["action_window_status"], "not_run")
                self.assertEqual(edge["payload_coverage"]["status"], "partial")
                self.assertEqual(edge["extra_action_check"]["status"], "diff" if complete else "not_run")
                if complete:
                    self.assertEqual(edge["extra_action_check"]["first"], first)
                self.assertEqual(report["results"][-1], {
                    "path": (*target, "finish"), "status": "pass", "first": None})
                self.assertFalse(any(name == "port_only_exit" for _, _, name in self.calls))
                # Last branch retained all three closed gestures with no replay.
                self.assertEqual(self.calls.count(("left", "shelf", "enter_shop")), 1)
                self.assertEqual(self.closed, ["right", "left"] * 3)
                self.assertEqual(report["frontier"], [])

    def test_coverage_does_not_align_wrong_ordinals_truncated_or_reordered_rows(self):
        for broken in ("identity", "duplicate", "reorder", "truncated", "unsettled"):
            with self.subTest(broken=broken):
                self.payload_fixture()
                self.faults = set()
                self.extra_payloads["right"][0]["mode"] = "unverified"
                if broken == "identity":
                    self.extra_payloads["right"][1]["identity"] = "other"
                elif broken == "duplicate":
                    for rows in self.extra_payloads.values():
                        rows[1]["identity"] = rows[0]["identity"]
                elif broken == "reorder":
                    self.extra_payloads["right"].reverse()
                elif broken == "truncated":
                    self.faults.add(("right", "truncated_show_film"))
                else:
                    self.faults.add(("right", "wrong_end_show_film"))
                report = self.run_explorer(aligned_payload_keys={"effect.detail": ("identity",)},
                                           unverified_payload_fields={"effect.detail": ("mode",)})
                edge = report["results"][-1]
                self.assertEqual(edge["status"], "not_run")
                if broken in ("identity", "duplicate", "reorder"):
                    self.assertEqual(edge["payload_coverage"], {
                        "status": "not_run", "reason": "unaligned_occurrences"})
                else:
                    self.assertNotIn("payload_coverage", edge)
                self.assertNotIn("aligned_payload_diffs", edge)

    def test_unaligned_optional_window_can_only_continue_from_fresh_closed_settlement(self):
        self.graph["screen"]["finish"] = "attic"
        self.catalogs = {(side, place): True for side in ("left", "right") for place in self.graph}
        self.payload_fixture()
        self.extra_payloads["right"][0]["mode"] = "unverified"
        self.extra_payloads["right"][1]["identity"] = "different-sampling-scope"
        source = self.factory("left")
        target = ("enter_shop", "show_film")

        @contextmanager
        def left():
            with source() as session:
                observe = session.observe

                def recheck():
                    view = observe()
                    if (fault == "stale" and session.place == "screen"
                            and ("right", "workshop", "show_film") in self.calls):
                        view["state"]["fields"]["place"] = "different"
                    return view

                session.observe = recheck
                yield session

        cases = ((None, None), ("stale", "action_view_changed"),
                 ("truncated_show_film", "trace_missing_end"),
                 ("wrong_end_show_film", "explore_settlement"),
                 ("receipt_show_film", "explore_action_receipt"))
        for fault, reason in cases:
            with self.subTest(fault=fault):
                self.calls.clear()
                self.closed.clear()
                self.faults = {("right", fault)} if fault and fault != "stale" else set()
                report = explore(self.p, left, self.factory("right"),
                                 continuous=True, report_extra_actions=True,
                                 aligned_payload_keys={"effect.detail": ("identity",)},
                                 unverified_payload_fields={"effect.detail": ("mode",)})
                rows = {row["path"]: row for row in report["results"]}
                edge = rows[target]
                self.assertEqual(report["status"], "not_run", report)
                self.assertEqual(edge["status"], "not_run", report)
                if reason is None:
                    self.assertEqual(edge["first"], {"kind": "explore_media_coverage"}, report)
                    self.assertEqual(edge["payload_coverage"], {
                        "status": "not_run", "reason": "unaligned_occurrences"})
                    self.assertEqual(rows[(*target, "finish")]["status"], "pass")
                    self.assertFalse(report["frontier"], report)
                    self.assertEqual(self.calls.count(("left", "shelf", "enter_shop")), 1)
                else:
                    self.assertEqual(edge["first"], {"kind": reason, "side": "left" if fault == "stale" else "right"})
                    self.assertNotIn("payload_coverage", edge)
                    self.assertNotIn((*target, "finish"), rows)
                    self.assertIn({"at": target, "kind": "blocked_branch"}, report["frontier"])
                    self.assertFalse(any(name == "finish" for _, _, name in self.calls))
                self.assertNotIn("aligned_payload_diffs", edge)
                self.assertNotIn("timing_diffs", edge)
                self.assertEqual(self.closed, ["right", "left"] * 3)

    def test_unaligned_optional_checkpoint_replays_exact_evidence_and_requires_cleanup(self):
        self.graph["screen"].update(finish="attic", leave="attic")
        self.payload_fixture()
        self.extra_payloads["right"][0]["mode"] = "unverified"
        self.extra_payloads["right"][1]["identity"] = "other-scope"
        source = self.factory("right")
        prefix = ("enter_shop", "show_film")

        @contextmanager
        def right():
            with source() as session:
                original = session.actions["show_film"]

                @contextmanager
                def replayed():
                    with original() as receipt:
                        rows = read_trace(self.p, "right", receipt)
                        if fault == "drift" and self.calls.count(("right", "workshop", "show_film")) > 1:
                            occurrence = next(row for row in rows if row["event"] == "effect.detail")
                            occurrence["fields"]["identity"] = "different-replay-scope"
                        yield stream(session.header, *rows, {"end": True})

                def close_ack():
                    if fault == "close" and session.place == "screen":
                        raise Refused("explore_action_receipt")

                session.actions["show_film"] = replayed
                session.verify_retained_close = close_ack
                yield session

        for fault in (None, "drift", "close"):
            with self.subTest(fault=fault):
                self.calls.clear()
                self.closed.clear()
                report = explore(self.p, self.factory("left"), right, continuous=True,
                                 aligned_payload_keys={"effect.detail": ("identity",)},
                                 unverified_payload_fields={"effect.detail": ("mode",)})
                rows = {row["path"]: row for row in report["results"]}
                self.assertEqual(report["status"], "not_run", report)
                if fault == "close":
                    self.assertEqual(rows[("enter_shop",)]["first"], {"kind": "explore_action_receipt"}, report)
                    self.assertNotIn(prefix, rows)
                    self.assertFalse(any(name in ("finish", "leave") for _, _, name in self.calls))
                    continue
                self.assertEqual(rows[prefix]["payload_coverage"], {
                    "status": "not_run", "reason": "unaligned_occurrences"})
                for name in ("finish", "leave"):
                    edge = rows[(*prefix, name)]
                    if fault == "drift":
                        self.assertEqual(edge["first"], {"kind": "replay_changed"}, report)
                    else:
                        self.assertEqual(edge["status"], "pass", report)
                if fault == "drift":
                    self.assertFalse(any(name in ("finish", "leave") for _, _, name in self.calls))
                self.assertEqual(self.closed, ["right", "left"] * 5)

    def test_only_independently_aligned_typed_group_differences_survive_unaligned_payload(self):
        self.p["events"]["config.value"] = {"fields": {"phase": "str", "name": "str", "value": "str"}}
        self.p["events"]["audio.start"] = {"fields": {"phase": "str", "channel": "str", "source": "str"}}
        self.graph["screen"]["finish"] = "attic"
        keys = {"config.value": ("phase", "name"), "audio.start": ("phase", "channel")}
        optional = {"audio.start": ("source",), "config.value": ("value",)}

        @contextmanager
        def factory(side):
            with self.factory(side)() as session:
                original = session.actions["show_film"]

                @contextmanager
                def measure():
                    with original() as receipt:
                        rows = read_trace(self.p, side, receipt)
                        right = side == "right"
                        config = [{"phase": "before", "name": "bgm_volume", "value": "5"},
                                  {"phase": "after", "name": "bgm_volume", "value": "7" if right else "5"}]
                        audio = {"phase": "after", "channel": "other" if right else "bgm",
                                 "source": "unverified" if right else "track15"}
                        if case == "inverse":
                            audio = {"phase": "after", "channel": "bgm", "source": "track15"}
                            config[1]["name"] = "other" if right else "bgm_volume"
                            config[1]["value"] = "unverified" if right else "5"
                        if case == "duplicate":
                            config[1]["phase"] = "before"
                        if case == "unverified_identity":
                            config[1]["name"] = "unverified"
                        if case in ("unverified_value", "missing") and right:
                            config[1]["value"] = "unverified"
                        observations = [self.event("audio.start", 950, **audio),
                                        *(self.event("config.value", 950, **row) for row in config)]
                        if case == "reordered" and right:
                            observations.reverse()
                        if case == "missing" and right:
                            observations.pop(0)
                        yield stream(session.header, *rows[:-1], *observations, rows[-1], {"end": True})

                session.actions["show_film"] = measure
                yield session

        expected = (("known_config", "diff", "wrong_payload"),
                    ("inverse", "not_run", "explore_media_coverage"),
                    ("duplicate", "not_run", "explore_media_coverage"),
                    ("unverified_identity", "not_run", "explore_media_coverage"),
                    ("unverified_value", "not_run", "explore_media_coverage"),
                    ("reordered", "diff", "wrong_order"), ("missing", "diff", "missing_event"))
        for case, status, kind in expected:
            with self.subTest(case=case):
                self.calls.clear()
                report = explore(self.p, partial(factory, "left"), partial(factory, "right"),
                                 continuous=True, report_event_counts=True,
                                 aligned_payload_keys=keys, unverified_payload_fields=optional)
                edge = next(row for row in report["results"] if row["path"] == ("enter_shop", "show_film"))
                self.assertEqual((report["status"], edge["status"], edge["first"]["kind"]), (status, status, kind), report)
                self.assertEqual(edge["payload_coverage"], {"status": "not_run", "reason": "unaligned_occurrences"})
                if case == "known_config":
                    self.assertEqual(edge["first"], {"kind": "wrong_payload", "step": 6,
                                                    "event": "config.value", "fields": ["value"]}, report)
                self.assertNotIn("aligned_payload_diffs", edge)
                self.assertNotIn("timing_diffs", edge)
                self.assertEqual(report["results"][-1], {
                    "path": ("enter_shop", "show_film", "finish"), "status": "pass", "first": None})
                self.assertEqual(self.calls.count(("left", "shelf", "enter_shop")), 1)

    def test_explicit_optional_domain_coverage_preserves_other_independent_differences(self):
        self.p["events"].update({
            "audio.coverage": {"fields": {"status": "str"}},
            "audio.start": {"fields": {"cue": "str"}},
            "config.coverage": {"fields": {"status": "str"}},
            "config.value": {"fields": {"value": "str"}},
        })
        self.graph["screen"]["finish"] = "attic"
        domains = {"audio.coverage": ("audio.start",), "config.coverage": ("config.value",)}

        @contextmanager
        def factory(side):
            with self.factory(side)() as session:
                @contextmanager
                def measure(name, original):
                    with original() as receipt:
                        rows = read_trace(self.p, side, receipt)
                        if name != "show_film":
                            # This authored model has no events in either
                            # scoped domain for these other closed actions.
                            observed = [self.event(marker, rows[-1]["t_us"], status="observed")
                                        for marker in domains]
                            yield stream(session.header, *rows[:-1], *observed, rows[-1], {"end": True})
                            return
                        right = side == "right"
                        unknown_audio = (case in ("unknown_audio", "config_diff", "invalid_rows") and right
                                         or case == "both_unknown")
                        unknown_config = case in ("unknown_config", "audio_diff") and right
                        observed = []
                        if (not unknown_audio and not (case == "missing_actual_audio" and right)
                                or case == "invalid_rows" and right):
                            cue = "other" if case == "audio_diff" and right else "activation"
                            observed.append(self.event("audio.start", 950, cue=cue))
                        marker = self.event("audio.coverage", 950, status="unverified" if unknown_audio else "observed")
                        if not (case == "missing_marker" and right):
                            observed.append(marker)
                        if case == "duplicate_marker" and right:
                            observed.append(marker)
                        if case == "after_marker" and right:
                            observed.append(self.event("audio.start", 950, cue="late"))
                        if case == "bad_marker" and right:
                            marker["fields"]["status"] = "unknown"
                        if not unknown_config:
                            observed.append(self.event("config.value", 950,
                                                       value="7" if case == "config_diff" and right else "5"))
                        observed.append(self.event("config.coverage", 950,
                                                   status="unverified" if unknown_config else "observed"))
                        yield stream(session.header, *rows[:-1], *observed, rows[-1], {"end": True})

                for name, callback in tuple(session.actions.items()):
                    session.actions[name] = partial(measure, name, callback)
                yield session

        target = ("enter_shop", "show_film")
        # Without the trusted declaration, the normal event comparison would
        # treat the absent right START as a missing event, not failed sampling.
        case = "unknown_audio"
        legacy = explore(self.p, partial(factory, "left"), partial(factory, "right"),
                         continuous=True, report_event_counts=True)
        self.assertEqual(next(row for row in legacy["results"] if row["path"] == target)["first"]["kind"],
                         "missing_event", legacy)

        cases = (("observed", "pass", None), ("missing_actual_audio", "diff", "missing_event"),
                 ("unknown_audio", "not_run", "explore_media_coverage"),
                 ("both_unknown", "not_run", "explore_media_coverage"),
                 ("config_diff", "diff", "wrong_payload"),
                 ("unknown_config", "not_run", "explore_media_coverage"),
                 ("audio_diff", "diff", "wrong_payload"),
                 *((fault, "not_run", "explore_media_coverage") for fault in
                    ("invalid_rows", "missing_marker", "duplicate_marker", "after_marker", "bad_marker")))
        for case, status, kind in cases:
            with self.subTest(case=case):
                self.calls.clear()
                report = explore(self.p, partial(factory, "left"), partial(factory, "right"),
                                 continuous=True, report_event_counts=True, optional_event_domains=domains)
                rows = {row["path"]: row for row in report["results"]}
                edge = rows[target]
                self.assertEqual((report["status"], edge["status"]), (status, status), report)
                self.assertEqual(None if edge["first"] is None else edge["first"]["kind"], kind, report)
                if case in ("invalid_rows", "missing_marker", "duplicate_marker", "after_marker", "bad_marker"):
                    self.assertEqual(edge["first"], {"kind": "explore_media_coverage", "side": "right"})
                    self.assertNotIn((*target, "finish"), rows)
                    self.assertNotIn("domain_coverage", edge)
                    self.assertFalse(any(name == "finish" for _, _, name in self.calls))
                    continue
                self.assertEqual(rows[(*target, "finish")]["status"], "pass", report)
                self.assertEqual(self.calls.count(("left", "shelf", "enter_shop")), 1)
                if case in ("observed", "missing_actual_audio"):
                    self.assertNotIn("domain_coverage", edge)
                    if case == "missing_actual_audio":
                        self.assertEqual(edge["event_count_diffs"], {
                            "entries": [{"event": "audio.start", "left": 1, "right": 0}], "omitted_event_types": 0})
                else:
                    marker = "config.coverage" if case in ("unknown_config", "audio_diff") else "audio.coverage"
                    self.assertEqual(edge["domain_coverage"], {
                        "status": "partial", "entries": [{"event": marker,
                            "left": "unverified" if case == "both_unknown" else "observed", "right": "unverified"}]})
                    self.assertNotIn("event_count_diffs", edge)
                if case in ("config_diff", "audio_diff"):
                    self.assertEqual(edge["first"]["event"], "config.value" if case == "config_diff" else "audio.start")
                    self.assertEqual(edge["first"]["fields"], ["value"] if case == "config_diff" else ["cue"])

    def test_optional_unknown_domain_does_not_hide_a_fresh_complete_terminal_difference(self):
        self.p["events"]["sample.coverage"] = {"fields": {"status": "str"}}
        self.p["events"]["sample.start"] = {"fields": {"cue": "str"}}
        self.catalogs = {(side, place): True for side in ("left", "right") for place in self.graph}

        @contextmanager
        def factory(side):
            with self.factory(side)() as session:
                original_view = session.observe

                def view():
                    ready = original_view()
                    if session.place == "workshop":
                        if side == "right":
                            ready.update(enabled=[], terminal=True, catalog_complete=fault != "partial")
                        elif fault == "stale" and ("right", "shelf", "enter_shop") in self.calls:
                            ready.update(enabled=[], terminal=True)
                    return ready

                @contextmanager
                def measure(name, original):
                    with original() as receipt:
                        rows = read_trace(self.p, side, receipt)
                        stamp = rows[-1]["t_us"]
                        unknown = side == "right" and name == "enter_shop"
                        observed = []
                        if side == "left" and name == "enter_shop":
                            observed.append(self.event("sample.start", stamp, cue="activation"))
                        observed.append(self.event("sample.coverage", stamp,
                                                   status="unverified" if unknown else "observed"))
                        yield stream(session.header, *rows[:-1], *observed, rows[-1], {"end": True})

                session.observe = view
                for name, callback in tuple(session.actions.items()):
                    session.actions[name] = partial(measure, name, callback)
                yield session

        cases = ((None, "diff", {"kind": "state_mismatch"}),
                 ("partial", "not_run", {"kind": "explore_media_coverage"}),
                 ("stale", "not_run", {"kind": "action_view_changed", "side": "left"}))
        for fault, status, first in cases:
            with self.subTest(fault=fault):
                self.calls.clear()
                report = explore(self.p, partial(factory, "left"), partial(factory, "right"),
                                 report_extra_actions=True, continuous=True,
                                 optional_event_domains={"sample.coverage": ("sample.start",)})
                self.assertEqual(report["status"], status, report)
                self.assertEqual(report["results"][-1], {
                    "path": ("enter_shop",), "status": status, "first": first}, report)
                self.assertIn({"at": ("enter_shop",), "kind": "blocked_branch"}, report["frontier"])
                self.assertFalse(any(name == "show_film" for _, _, name in self.calls))

    def test_optional_domains_reject_invalid_or_overlapping_declarations_before_open(self):
        self.p["events"]["audio.coverage"] = {"fields": {"status": "str"}}
        self.p["events"]["config.coverage"] = {"fields": {"status": "str"}}
        for value in (True, {}, {"unknown.coverage": ("audio.on",)},
                      {"audio.coverage": []}, {"audio.coverage": ("audio.on", "audio.on")},
                      {"audio.coverage": ("action.accepted",)},
                      {"audio.coverage": ("visual.begin",)},  # timed
                      {"audio.coverage": ("audio.coverage",)},
                      {"audio.coverage": ("config.coverage",), "config.coverage": ("audio.on",)},
                      {"audio.coverage": ("audio.on",), "config.coverage": ("audio.on",)}):
            with self.subTest(value=value), self.assertRaisesRegex(Refused, "^explore_media_coverage$"):
                self.run_explorer(optional_event_domains=value)
        with self.assertRaisesRegex(Refused, "^explore_media_coverage$"):
            self.run_explorer(optional_event_domains={"audio.coverage": ("audio.on",)},
                              aligned_payload_keys={"audio.coverage": ("status",)})
        self.assertFalse(self.calls or self.closed)

    def test_ordered_domain_declaration_rejects_unknown_duplicate_or_partial_member(self):
        self.p["events"].update({
            "sample.coverage": {"fields": {"status": "str"}},
            "sample.start": {"fields": {"identity": "str", "source": "str"}},
        })
        domains = {"sample.coverage": ("sample.start",)}
        for ordered in (["sample.coverage"], ("sample.other",), ("sample.coverage",) * 2, (True,)):
            with self.subTest(ordered=ordered), self.assertRaisesRegex(Refused, "^explore_media_coverage$"):
                self.run_explorer(optional_event_domains=domains, ordered_event_domains=ordered)
        with self.assertRaisesRegex(Refused, "^explore_media_coverage$"):
            self.run_explorer(ordered_event_domains=("sample.coverage",))
        with self.assertRaisesRegex(Refused, "^explore_media_coverage$"):
            self.run_explorer(optional_event_domains=domains, ordered_event_domains=("sample.coverage",),
                              aligned_payload_keys={"sample.start": ("identity",)},
                              unverified_payload_fields={"sample.start": ("source",)})
        self.assertFalse(self.calls or self.closed)

    def test_ordered_domain_sequence_proof_keeps_replay_and_owned_teardown_strict(self):
        self.p["events"].update({
            "sample.coverage": {"fields": {"status": "str"}},
            "sample.start": {"fields": {"channel": "str", "source": "str"}},
            "setting.value": {"fields": {"name": "str", "value": "str"}},
        })
        self.graph["screen"].update(finish="attic", leave="attic")
        target = ("enter_shop", "show_film")

        @contextmanager
        def factory(side):
            with self.factory(side)() as session:
                @contextmanager
                def measure(name, original):
                    with original() as receipt:
                        rows = read_trace(self.p, side, receipt)
                        stamp = rows[-1]["t_us"]
                        observed = []
                        if name == "show_film":
                            drift = fault == "drift" and self.calls.count(("left", "workshop", "show_film")) > 1
                            right = side == "right"
                            for source in ("first", "other" if right else "changed" if drift else "second"):
                                observed.append(self.event("sample.start", stamp, channel="ui", source=source))
                            observed.append(self.event("setting.value", stamp, name="volume",
                                                       value="unverified" if right else "5"))
                        observed.append(self.event("sample.coverage", stamp, status="observed"))
                        yield stream(session.header, *rows[:-1], *observed, rows[-1], {"end": True})

                for name, callback in tuple(session.actions.items()):
                    session.actions[name] = partial(measure, name, callback)
                if side == "right":
                    def close_ack():
                        if fault == "close" and session.place == "screen":
                            raise Refused("explore_action_receipt")
                    session.verify_retained_close = close_ack
                yield session

        for fault in (None, "drift", "close"):
            with self.subTest(fault=fault):
                self.calls.clear()
                report = explore(self.p, partial(factory, "left"), partial(factory, "right"),
                                 continuous=True,
                                 optional_event_domains={"sample.coverage": ("sample.start",)},
                                 ordered_event_domains=("sample.coverage",),
                                 aligned_payload_keys={"sample.start": ("channel",), "setting.value": ("name",)},
                                 unverified_payload_fields={"setting.value": ("value",)})
                rows = {row["path"]: row for row in report["results"]}
                if fault == "close":
                    self.assertEqual(report["status"], "not_run", report)
                    self.assertEqual(rows[("enter_shop",)]["first"], {"kind": "explore_action_receipt"}, report)
                    self.assertNotIn(target, rows, report)
                else:
                    self.assertEqual(report["status"], "diff", report)
                    self.assertEqual(rows[target]["first"], {"kind": "domain_sequence_mismatch", "event": "sample.coverage"}, report)
                    self.assertEqual(rows[target]["payload_coverage"],
                                     {"status": "not_run", "reason": "unaligned_occurrences"}, report)
                    for name in ("finish", "leave"):
                        row = rows[(*target, name)]
                        if fault == "drift":
                            self.assertEqual(row["first"], {"kind": "replay_changed"}, report)
                        else:
                            self.assertEqual(row["status"], "pass", report)
                if fault:
                    self.assertFalse(any(name in ("finish", "leave") for _, _, name in self.calls), report)

    def test_optional_domain_projection_does_not_weaken_replay_and_cleanup(self):
        self.p["events"]["sample.coverage"] = {"fields": {"status": "str"}}
        self.p["events"]["sample.start"] = {"fields": {"cue": "str"}}
        self.graph["screen"].update(finish="attic", leave="attic")
        target = ("enter_shop", "show_film")

        @contextmanager
        def factory(side):
            with self.factory(side)() as session:
                @contextmanager
                def measure(name, original):
                    with original() as receipt:
                        rows = read_trace(self.p, side, receipt)
                        stamp = rows[-1]["t_us"]
                        observed = []
                        unknown = side == "right" and name == "show_film"
                        if name == "show_film" and not unknown:
                            cue = ("changed" if fault == "drift"
                                   and self.calls.count(("left", "workshop", "show_film")) > 1 else "initial")
                            observed.append(self.event("sample.start", stamp, cue=cue))
                        observed.append(self.event("sample.coverage", stamp,
                                                   status="unverified" if unknown else "observed"))
                        yield stream(session.header, *rows[:-1], *observed, rows[-1], {"end": True})

                for name, callback in tuple(session.actions.items()):
                    session.actions[name] = partial(measure, name, callback)
                if side == "left":
                    original_view = session.observe

                    def stale():
                        view = original_view()
                        if fault == "stale" and session.place == "screen" and ("right", "workshop", "show_film") in self.calls:
                            view["state"]["fields"]["place"] = "elsewhere"
                        return view

                    session.observe = stale
                if side == "right":
                    def close_ack():
                        if fault == "close" and session.place == "screen":
                            raise Refused("explore_action_receipt")
                    session.verify_retained_close = close_ack
                yield session

        for fault in (None, "drift", "stale", "close"):
            with self.subTest(fault=fault):
                self.calls.clear()
                report = explore(self.p, partial(factory, "left"), partial(factory, "right"),
                                 continuous=True, optional_event_domains={"sample.coverage": ("sample.start",)})
                rows = {row["path"]: row for row in report["results"]}
                self.assertEqual(report["status"], "not_run", report)
                if fault == "close":
                    self.assertEqual(rows[("enter_shop",)]["first"], {"kind": "explore_action_receipt"})
                    self.assertNotIn(target, rows)
                elif fault == "stale":
                    self.assertEqual(rows[target]["first"], {"kind": "action_view_changed", "side": "left"})
                    self.assertNotIn("domain_coverage", rows[target])
                else:
                    self.assertEqual(rows[target]["domain_coverage"]["status"], "partial")
                    for name in ("finish", "leave"):
                        row = rows[(*target, name)]
                        if fault == "drift":
                            self.assertEqual(row["first"], {"kind": "replay_changed"})
                        else:
                            self.assertEqual(row["status"], "pass")
                if fault:
                    self.assertFalse(any(name in ("finish", "leave") for _, _, name in self.calls))

    def test_unaligned_optional_fields_still_report_proven_type_order_and_count(self):
        for fault, kind in (("omit_audio", "missing_event"), ("reorder_effects", "wrong_order")):
            with self.subTest(fault=fault):
                self.payload_fixture()
                self.extra_payloads["right"][0]["mode"] = "unverified"
                self.faults = {("right", fault)}
                result = self.run_explorer(aligned_payload_keys={"effect.detail": ("identity",)},
                                           unverified_payload_fields={"effect.detail": ("mode",)},
                                           report_event_counts=True)["results"][-1]
                self.assertEqual((result["status"], result["first"]["kind"]), ("diff", kind))
                self.assertEqual(result["payload_coverage"], {"status": "not_run", "reason": "unaligned_occurrences"})
                self.assertNotIn("aligned_payload_diffs", result)
                self.assertNotIn("timing_diffs", result)
                if fault == "omit_audio":
                    self.assertEqual(result["event_count_diffs"]["entries"],
                                     [{"event": "audio.on", "left": 1, "right": 0}])
                else:
                    self.assertNotIn("event_count_diffs", result)

    def test_coverage_limit_and_invalid_scope_never_mask_identity_or_timing(self):
        self.payload_fixture(MAX_EVENT_COUNT_DIFFS + 3)
        keys = {"effect.detail": ("identity",)}
        for declared in (True, {"effect.detail": ("identity",)}, {"effect.detail": ("undeclared",)},
                         {"effect.detail": ("mode", "mode")}, {"unknown.event": ("mode",)}):
            with self.assertRaisesRegex(Refused, "^explore_media_coverage$"):
                self.run_explorer(aligned_payload_keys=keys, unverified_payload_fields=declared)
        self.p["events"]["effect.detail"]["max_delta_us"] = 100
        with self.assertRaisesRegex(Refused, "^explore_media_coverage$"):
            self.run_explorer(aligned_payload_keys=keys, unverified_payload_fields={"effect.detail": ("mode",)})
        self.assertFalse(self.calls)
        del self.p["events"]["effect.detail"]["max_delta_us"]
        for side in ("left", "right"):
            for row in self.extra_payloads[side]:
                row["mode"] = "unverified"
        edge = self.run_explorer(aligned_payload_keys=keys,
                                 unverified_payload_fields={"effect.detail": ("mode",)})["results"][-1]
        self.assertEqual(edge["status"], "not_run")
        self.assertEqual(len(edge["payload_coverage"]["entries"]), MAX_EVENT_COUNT_DIFFS)
        self.assertEqual(edge["payload_coverage"]["omitted_occurrences"], 3)

    def test_replay_of_passing_edge_rejects_changed_typed_window(self):
        # Same ready scene/catalog and same verdict on both runs are not
        # proof that a descendant was reached through the same transition.
        self.catalogs = {(side, place): True for side in ("left", "right") for place in self.graph}
        self.p["events"]["visual.begin"]["max_delta_us"] = 350
        for catalogs in (False, True):
            for drift in ("payload", "within_tolerance"):
                with self.subTest(catalogs=catalogs, drift=drift):
                    self.calls.clear()
                    if drift == "payload":
                        self.faults = {(side, "replayed_payload_drift") for side in ("left", "right")}
                    else:
                        # The right onset is 300 us late on first observation
                        # and 330 us on replay, both within the declared cap.
                        self.faults = {("right", "late_shop_visual")}
                    report = self.run_explorer(report_extra_actions=catalogs)
                    self.assertEqual(report["results"][-2], {
                        "path": ("enter_shop",), "status": "pass", "first": None})
                    path = ("enter_shop", "show_film")
                    if drift == "payload":
                        self.assertEqual(report["status"], "not_run")
                        self.assertEqual(report["results"][-1], {
                            "path": path, "status": "not_run", "first": {"kind": "replay_changed"}})
                        self.assertEqual(report["frontier"], [{"at": path, "kind": "blocked_branch"}])
                        self.assertFalse(any(action == "show_film" for _, _, action in self.calls))
                    else:
                        self.assertEqual(report["status"], "pass")
                        self.assertIn(("right", "workshop", "show_film"), self.calls)

    def test_difference_does_not_exempt_a_subtree_from_depth_or_edge_limit(self):
        self.faults = {("right", "omit_shop_visual"), ("right", "omit_audio")}
        for limits, kind in (({"max_depth": 1}, "depth_limit"), ({"max_edges": 2}, "edge_limit")):
            with self.subTest(limits=limits):
                r = self.run_explorer(**limits)
                self.assertEqual(r["status"], "diff")
                self.assertEqual(r["results"][-1]["path"], ("enter_shop",))
                self.assertEqual(r["frontier"], [{"path": ("enter_shop", "show_film"), "kind": kind}])
                self.assertFalse(any(action == "show_film" for _, _, action in self.calls))

    def test_continuous_linear_chain_preserves_complete_window_differences_and_budgets(self):
        self.graph["shelf"].pop("enter_attic")
        self.faults = {("right", "omit_shop_visual"), ("right", "omit_audio")}
        for limits in ({}, {"max_depth": 1}, {"max_edges": 1}, {"max_edges": 0},
                       {"prepare_right_first": True, "report_extra_actions": True}):
            with self.subTest(limits=limits):
                expected = self.run_explorer(report_event_counts=True, **limits)
                self.calls.clear()
                self.closed.clear()
                result = self.run_explorer(continuous=True, report_event_counts=True, **limits)
                self.assertEqual(result, expected)
                self.assertEqual(len(self.closed), 2)
                path = expected["results"][-1]["path"]
                self.assertEqual(self.calls, [(side, place, action) for place, action in
                    zip(("shelf", "workshop"), path) for side in ("left", "right")])
        with self.assertRaisesRegex(Refused, "^explore_continuous_option$"):
            self.run_explorer(continuous=1)
        for side in ("left", "right"):
            for fault, kind in (("truncated_show_film", "trace_missing_end"),
                                ("receipt_show_film", "explore_action_receipt")):
                with self.subTest(side=side, fault=fault):
                    self.calls.clear()
                    self.faults = {(side, fault), ("right", "omit_shop_visual")}
                    result = self.run_explorer(continuous=True, report_event_counts=True)
                    self.assertEqual(result["status"], "diff")  # A sealed earlier diff is not erased.
                    self.assertIn("event_count_diffs", result["results"][1])
                    self.assertEqual(result["results"][2]["first"], {"kind": kind, "side": side})
                    if side == "left":
                        self.assertNotIn(("right", "workshop", "show_film"), self.calls)

        self.calls.clear()
        self.faults = {("right", "settled_elsewhere")}
        result = self.run_explorer(continuous=True)
        self.assertEqual(result["status"], "diff")
        self.assertEqual(result["results"][-1]["first"]["kind"], "wrong_payload")
        self.assertEqual(result["frontier"], [{"at": ("enter_shop",), "kind": "blocked_branch"}])
        self.assertFalse(any(action == "show_film" for _, _, action in self.calls))

    def test_continuous_stale_right_view_blocks_input_on_both_sides(self):
        create = self.factory("right")

        @contextmanager
        def drifting():
            with create() as session:
                original = session.observe
                visits = 0

                def observe():
                    nonlocal visits
                    row = original()
                    if session.place == "workshop":
                        visits += 1
                        if visits > 1:
                            row["state"]["fields"]["place"] = "elsewhere"
                    return row

                session.observe = observe
                yield session

        path = ("enter_shop", "show_film")
        for queued in (True, False):
            with self.subTest(queued=queued):
                if not queued:
                    self.graph["shelf"].pop("enter_attic")
                self.calls.clear()
                result = explore(self.p, self.factory("left"), drifting, continuous=True,
                                 fair_branches=queued, frontier_hints=(path,) if queued else ())
                result_by_path = {row["path"]: row for row in result["results"]}
                self.assertEqual(result_by_path[path]["first"], {"kind": "action_view_changed", "side": "right"})
                expected = ["enter_shop"] * 2 + (["enter_attic"] * 2 if queued else [])
                self.assertEqual([action for _, _, action in self.calls], expected)

    def test_continuous_branch_restart_keeps_hidden_siblings_and_strict_replay(self):
        self.graph["shelf"].pop("enter_attic")
        self.graph["workshop"]["read_manual"] = "screen"
        self.graph["screen"]["finish"] = "attic"
        expected = self.run_explorer()
        self.calls.clear()
        self.closed.clear()
        result = self.run_explorer(continuous=True)
        self.assertEqual(result, expected)
        children = [r["path"] for r in result["results"] if len(r["path"]) == 3]
        self.assertEqual(children, [("enter_shop", "read_manual", "finish"),
                                    ("enter_shop", "show_film", "finish")])
        self.assertEqual(self.calls.count(("right", "workshop", "read_manual")), 2)
        self.assertEqual(self.calls.count(("right", "workshop", "show_film")), 2)
        self.assertEqual(len(self.closed), 10)  # Root + its single child share a pair; siblings do not.

        # Same ready fields after replay are not permission to reach a sibling.
        for fault in ("replayed_payload_drift", "replayed_truncated"):
            with self.subTest(fault=fault):
                self.calls.clear()
                self.faults = {("right", fault)}
                result = self.run_explorer(continuous=True)
                expected = ({"kind": "trace_missing_end", "side": "right", "replay_at": ("enter_shop",)}
                            if fault == "replayed_truncated" else {"kind": "replay_changed"})
                self.assertEqual([r["first"] for r in result["results"][2:]], [expected] * 2)
                self.assertFalse(any(action != "enter_shop" for _, _, action in self.calls))

    def test_continuous_late_close_failure_discards_unsealed_prefix_without_retry(self):
        self.graph["shelf"].pop("enter_attic")
        self.faults = {("right", "omit_shop_visual")}
        create = self.factory("right")

        @contextmanager
        def failed_close():
            with create() as session:
                yield session
                self.assertEqual(session.place, "screen")  # Failure occurs after the second action.
                raise OSError("private cleanup detail")

        result = explore(self.p, self.factory("left"), failed_close, continuous=True, report_event_counts=True)
        self.assertEqual(result["results"], [{"path": (), "status": "not_run", "first": {"kind": "adapter_error"}}])
        self.assertEqual(result["frontier"], [{"at": (), "kind": "blocked_branch"}])
        self.assertEqual(len(self.closed), 2)
        self.assertEqual([action for _, _, action in self.calls], ["enter_shop"] * 2 + ["show_film"] * 2)

    def test_failure_does_not_block_sibling_or_dispatch_untrusted_action(self):
        self.faults.update({("left", "unknown"), ("right", "duplicate")})
        r = self.run_explorer()
        self.assertEqual(r["status"], "not_run")
        self.assertEqual(r["results"][1]["first"], {"kind": "ambiguous_action", "side": "right"})
        self.assertEqual(r["results"][-1]["status"], "pass")
        self.assertTrue(any(n["kind"] == "unsupported_action" for n in r["frontier"]))
        self.assertNotIn("copied.unmapped.opaque", repr(r))
        self.assertFalse(any(call[-1] == "enter_attic" for call in self.calls))

    def test_unverified_receipt_and_truncation_are_not_differences(self):
        for fault, kind in (("truncated_enter_attic", "trace_missing_end"),
                            ("receipt_enter_attic", "explore_action_receipt"),
                            ("error_enter_attic", "adapter_error"),
                            ("wrong_end_enter_attic", "explore_settlement"),
                            ("omit_end_enter_attic", "explore_window_size")):
            with self.subTest(fault=fault):
                self.calls.clear()
                self.faults = {("left", fault)}
                r = self.run_explorer()
                self.assertEqual(r["status"], "not_run")
                self.assertEqual(r["results"][1]["first"], {"kind": kind, "side": "left"})
                self.assertNotIn(("right", "shelf", "enter_attic"), self.calls)
                self.assertNotIn("opaque-adapter-message", repr(r))
                self.assertEqual(r["results"][-1]["status"], "pass")

    def test_suppressed_trace_refusal_never_reuses_the_peer_window(self):
        self.catalogs = {(side, place): True for side in ("left", "right") for place in self.graph}

        @contextmanager
        def scoped(factory):
            with factory() as session:
                original = session.actions["enter_shop"]

                @contextmanager
                def handle_read_failure():
                    with original() as rows, suppress(Refused):
                        yield rows

                session.actions["enter_shop"] = handle_read_failure
                yield session

        for check_catalog in (False, True):
            for failed_side in ("left", "right"):
                with self.subTest(check_catalog=check_catalog, failed_side=failed_side):
                    self.calls.clear()
                    self.faults = {(failed_side, "truncated_enter_shop")}
                    starts = {side: self.factory(side) for side in ("left", "right")}
                    starts[failed_side] = partial(scoped, starts[failed_side])
                    report = explore(self.p, starts["left"], starts["right"], report_extra_actions=check_catalog)
                    self.assertEqual(report["status"], "not_run", report)
                    self.assertEqual(report["results"][-2]["status"], "pass")  # Unrelated attic.
                    self.assertEqual(report["results"][-1], {"path": ("enter_shop",), "status": "not_run",
                        "first": {"kind": "explore_action_receipt", "side": failed_side}})
                    self.assertFalse(any(call[-1] == "show_film" for call in self.calls))
                    if failed_side == "left":
                        self.assertNotIn(("right", "shelf", "enter_shop"), self.calls)

    def test_owned_walk_never_reuses_previous_window_after_suppressed_read(self):
        from owned_explorer_pipe import walk_owned_actions

        profile = self.p
        ready = self.event("scene.ready", place="story_wait")

        class Port:
            action_limit = 8
            header = _channel_header(profile, "right")

            def __init__(self, broken, suppressed):
                self.broken, self.suppressed = broken, suppressed
                self.history = []
                self.actions = {"advance": self.advance}

            def observe(self):
                return {"state": ready, "enabled": ["advance"] if len(self.history) < 2 else [],
                        "terminal": False, "catalog_complete": False}

            @contextmanager
            def advance(self):
                self.history.append("advance")
                end = () if len(self.history) == self.broken else ({"end": True},)
                with suppress(Refused) if self.suppressed else nullcontext():
                    yield stream(self.header, _accepted_action("advance"), ready, *end)

        for broken in (None, 1, 2):
            for suppressed in (False, True):
                with self.subTest(broken=broken, suppressed=suppressed):
                    port, progress = Port(broken, suppressed), []
                    run = partial(walk_owned_actions, profile, port, ready["fields"],
                                  lambda _: {"advance"}, progress.append)
                    if broken is None:
                        self.assertEqual(run(), ([ready["fields"]] * 3, "actions_unverified"))
                    else:
                        reason = "explore_action_receipt" if suppressed else "trace_missing_end"
                        with self.assertRaisesRegex(Refused, "^" + reason + "$"):
                            run()
                    self.assertEqual(port.history, ["advance"] * (broken or 2))
                    self.assertEqual(progress.count("port_settlement"), 2 if broken is None else broken - 1)

    def test_valid_missing_action_differs_from_missing_code_binding(self):
        for fault, status, kind in (("missing", "diff", "action_missing"),
                                    ("handler_enter_attic", "not_run", "unsupported_action")):
            with self.subTest(fault=fault):
                self.calls.clear()
                self.faults = {("right", fault)}
                r = self.run_explorer()
                self.assertEqual(r["status"], status)
                self.assertEqual(r["results"][1]["first"]["kind"], kind)
                self.assertFalse(any(call[-1] == "enter_attic" for call in self.calls))

    def test_identity_and_limits_fail_safe(self):
        r = self.run_explorer(max_depth=1)
        self.assertEqual(r["status"], "not_run")
        self.assertEqual(r["frontier"], [{"path": ("enter_shop", "show_film"), "kind": "depth_limit"}])
        self.calls.clear()
        r = self.run_explorer(max_edges=0)
        self.assertEqual(r["status"], "not_run")
        self.assertEqual(r["frontier"], [{"path": ("enter_attic",), "kind": "edge_limit"},
                                         {"path": ("enter_shop",), "kind": "edge_limit"}])
        self.assertEqual(self.calls, [])
        self.faults.add(("right", "identity"))
        r = self.run_explorer()
        self.assertEqual(r["status"], "not_run")
        self.assertEqual(r["results"][0]["first"]["kind"], "unsupported_fingerprint")
        self.assertEqual(self.calls, [])

    def test_replay_cannot_open_branch_after_checkpoint_changes(self):
        source = self.factory("left")

        @contextmanager
        def drifting_source():
            with source() as session:
                original = session.observe

                def observe():
                    report = original()
                    if self.calls.count(("left", "shelf", "enter_shop")) == 2 and session.place == "workshop":
                        report["state"]["fields"]["place"] = "unfinished"
                    return report

                session.observe = observe
                yield session

        r = explore(self.p, drifting_source, self.factory("right"))
        self.assertEqual(r["status"], "not_run")
        self.assertEqual(r["results"][-1]["first"], {"kind": "explore_settlement", "side": "left",
                                                      "replay_at": ("enter_shop",)})
        self.assertFalse(any(call[-1] == "show_film" for call in self.calls))

    def test_unverified_readiness_and_empty_nonterminal_are_not_pass(self):
        for side, fault, kind in (("left", "blank_frontier", "explore_unobserved_frontier"),
                                  ("right", "blank_frontier", "explore_unobserved_frontier"),
                                  ("left", "view_error", "adapter_error"),
                                  ("right", "bad_clock", "trace_clock")):
            with self.subTest(side=side, fault=fault):
                self.faults = {(side, fault)}
                r = self.run_explorer()
                self.assertEqual(r["status"], "not_run")
                self.assertEqual(r["results"][0]["first"]["kind"], kind)
                self.assertNotIn("opaque-observer-data", repr(r))
                self.assertFalse(self.calls)
        self.faults = {("right", "blank_attic")}
        r = self.run_explorer(report_event_counts=True)
        self.assertNotIn("event_count_diffs", r["results"][1])
        self.assertEqual(r["results"][1]["first"],
                         {"kind": "explore_unobserved_frontier", "side": "right"})
        self.assertEqual(r["results"][-1]["status"], "pass")

    def test_port_readiness_is_rechecked_after_reference_dispatch(self):
        original_port = self.factory("right")

        @contextmanager
        def drifting_port():
            with original_port() as session:
                original = session.observe
                calls_before = self.calls.count(("left", "shelf", "enter_attic"))

                def observe():
                    report = original()
                    if self.calls.count(("left", "shelf", "enter_attic")) > calls_before:
                        report["enabled"].remove("enter_attic")
                    return report

                session.observe = observe
                yield session

        r = explore(self.p, self.factory("left"), drifting_port, report_event_counts=True)
        self.assertEqual(r["status"], "not_run")
        self.assertEqual(r["results"][1]["first"], {"kind": "action_view_changed", "side": "right"})
        self.assertNotIn("event_count_diffs", r["results"][1])
        self.assertNotIn(("right", "shelf", "enter_attic"), self.calls)
        self.assertEqual(r["results"][-1]["status"], "pass")

    def test_cycles_are_not_treated_as_complete_coverage(self):
        self.graph["workshop"] = {"return_to_shelf": "shelf"}
        r = self.run_explorer(max_depth=2)
        self.assertEqual(r["status"], "not_run")
        self.assertIn({"path": ("enter_shop", "return_to_shelf", "enter_shop"), "kind": "depth_limit"},
                      r["frontier"])


class CoveragePriorityTests(unittest.TestCase):
    """Exercise actual explorer scheduling with independent generated sessions."""

    def run_graph(self, graph, *, aliases=None, variants=None, extra=None, no_close=(),
                  gaps=None, measured=False, **options):
        aliases, variants, extra, gaps = aliases or {}, variants or {}, extra or {}, gaps or {}
        events = {"fixture.ready": {"fields": {"scene": "str", "variant": "int"}},
                  "action.accepted": {"fields": {"name": "str"}}}
        if measured:
            events.update({"fixture.sample": {"fields": {"origin": "str", "value": "str"}},
                           "fixture.media_done": {"fields": {"status": "str"}}})
        profile = load_profile(stream({"schema": 1, "id": "generated.coverage",
            "left": {"adapter": "fixture_original", "fingerprint": "coverage-left"},
            "right": {"adapter": "fixture_port", "fingerprint": "coverage-right"},
            "events": events, "route": [{"expect": "fixture.ready"}]}))
        self.executed, self.teardown = [], []

        def ready(node):
            return {"event": "fixture.ready", "t_us": 0,
                    "fields": {"scene": aliases.get(node, node), "variant": variants.get(node, 0)}}

        @contextmanager
        def start(side):
            probe = self

            class Session:
                def __init__(self):
                    self.header = {"schema": 1, **profile[side], "status": "ready"}
                    self.node, self.path = "shelf", ()
                    registry = {act for choices in (*graph.values(), *extra.values()) for act in choices}
                    self.actions = {act: partial(self.act, act) for act in registry}

                def observe(self):
                    offered = [*graph[self.node], *extra.get((side, self.node), ())]
                    return {"state": ready(self.node), "enabled": offered,
                            "terminal": not offered, "catalog_complete": True}

                @contextmanager
                def act(self, action):
                    # A port-only offer must never be sent to either session.
                    probe.assertIn(action, graph[self.node])
                    node = self.node
                    self.node = graph[node][action]
                    self.path += (action,)
                    probe.executed.append((side, self.path))
                    interior = []
                    if measured:
                        gap = gaps.get((side, node, action))
                        if gap != "domain":
                            interior.append({"event": "fixture.sample", "t_us": 0,
                                "fields": {"origin": "meter", "value": "unverified" if gap else "reported"}})
                        interior.append({"event": "fixture.media_done", "t_us": 0,
                                         "fields": {"status": "unverified" if gap == "domain" else "observed"}})
                    yield stream(self.header, _accepted_action(action), *interior,
                                 ready(self.node), {"end": True})

            peer = Session()
            try:
                yield peer
            finally:
                self.teardown.append((side, peer.path))
                if side == "right" and peer.path in no_close:
                    raise Refused("explore_action_receipt")

        return explore(profile, partial(start, "left"), partial(start, "right"),
                       report_extra_actions=True, **options)

    def test_new_coverage_beats_a_return_loop_without_hiding_the_frontier(self):
        graph = {"shelf": {"enter_loop": "loop", "open_branch": "branch"},
                 "loop": {"back": "shelf"}, "branch": {"open_panel": "panel"},
                 "panel": {"inspect": "done"}, "done": {}}
        loop_path = ("enter_loop", "back")
        fresh = ("open_branch", "open_panel", "inspect")
        old = self.run_graph(graph, max_edges=5)
        self.assertNotIn(fresh, [r["path"] for r in old["results"]])
        result = self.run_graph(graph, max_edges=5, fair_branches=True)
        self.assertEqual(result["results"][-1], {"path": fresh, "status": "pass", "first": None})
        self.assertEqual(result["status"], "not_run")
        self.assertEqual(result["frontier"], [
            {"path": (*loop_path, "enter_loop"), "kind": "edge_limit"},
            {"path": (*loop_path, "open_branch"), "kind": "edge_limit"},
        ])
        self.assertEqual(self.executed[-2:], [("left", fresh), ("right", fresh)])
        self.assertEqual(self.teardown[-2:], [("right", fresh), ("left", fresh)])

    def test_continuous_retains_only_the_next_hinted_single_successor(self):
        graph = {"shelf": {"open_a": "a", "open_b": "b"}, "a": {"inspect": "done_a"},
                 "b": {"inspect": "done_b"}, "done_a": {}, "done_b": {}}
        a, b = ("open_a", "inspect"), ("open_b", "inspect")
        options = {"aliases": {"a": "one_panel", "b": "one_panel", "done_a": "end", "done_b": "end"},
                   "extra": {("right", "done_b"): {"port_only": "done_b"}},
                   "fair_branches": True, "frontier_hints": (a,)}
        isolated = self.run_graph(graph, **options)
        self.assertEqual([r["path"] for r in isolated["results"]], [(), a[:-1], a, b[:-1], b])
        self.assertEqual(self.executed.count(("left", a[:-1])), 2)
        isolated_launches = len(self.teardown)
        retained = self.run_graph(graph, continuous=True, **options)
        self.assertEqual(retained, isolated)
        self.assertEqual(retained["status"], "diff")  # The other context still has its own evidence.
        self.assertEqual(self.executed.count(("left", a[:-1])), 1)
        self.assertEqual(self.executed.count(("left", a)), 1)
        self.assertEqual(self.executed.count(("left", b)), 1)
        self.assertEqual(len(self.teardown), isolated_launches - 4)
        self.assertFalse(any("port_only" in path for _, path in self.executed))

        # Neither a failed retained close nor its tentative priority counts
        # can publish either unsealed path or hide the unrelated sibling.
        refused = self.run_graph(graph, continuous=True, no_close=(a,), **options)
        self.assertEqual([r["path"] for r in refused["results"]], [(), a[:-1], b[:-1], b])
        self.assertEqual(refused["results"][1]["first"], {"kind": "explore_action_receipt"})
        self.assertEqual(refused["results"][-1], isolated["results"][-1])
        self.assertEqual(refused["frontier"], [{"at": a[:-1], "kind": "blocked_branch"}, *isolated["frontier"]])
        self.assertEqual(self.executed.count(("left", a)), 1)
        self.assertEqual(self.executed.count(("left", b)), 1)

    def test_continuous_never_retains_behind_older_equal_priority(self):
        graph = {"shelf": {"open_a": "a", "open_b": "b"},
                 "a": {"inspect": "done"}, "b": {"inspect": "done"}, "done": {}}
        a, b = ("open_a", "inspect"), ("open_b", "inspect")
        options = {"fair_branches": True}
        isolated = self.run_graph(graph, **options)
        self.assertEqual([r["path"] for r in isolated["results"]], [(), a[:-1], b[:-1], a, b])
        retained = self.run_graph(graph, continuous=True, **options)
        self.assertEqual(retained, isolated)
        self.assertEqual(self.executed.count(("left", b[:-1])), 2)
        self.assertEqual(len(self.teardown), 10)

    def test_continuous_keeps_fair_coverage_and_periodic_breadth_choices(self):
        graph = {"shelf": {"enter_loop": "loop", "open_branch": "branch"},
                 "loop": {"back": "shelf"}, "branch": {"first": "one"},
                 "one": {"second": "two"}, "two": {"third": "three"},
                 "three": {"fourth": "four"}, "four": {"fifth": "done"}, "done": {}}
        options = {"max_edges": 8, "fair_branches": True}
        isolated = self.run_graph(graph, **options)
        isolated_executions = len(self.executed)
        isolated_launches = len(self.teardown)
        retained = self.run_graph(graph, continuous=True, **options)
        self.assertEqual(retained, isolated)
        self.assertLess(len(self.executed), isolated_executions)
        self.assertLess(len(self.teardown), isolated_launches)
        self.assertEqual(retained["results"][-1]["path"], ("enter_loop", "back", "enter_loop"))

    def test_continuous_frontier_matches_isolated_over_bounded_graph_family(self):
        from random import Random

        nodes = ("shelf", "one", "two", "three", "four", "five", "done")
        aliases = {"one": "same", "two": "same"}
        for case in range(24):
            rng = Random(case)
            graph = {node: {name: rng.choice(nodes) for name in
                            rng.sample(("open", "view", "next", "back"), rng.randrange(1, 4))}
                     for node in nodes[:-1]}
            graph["done"] = {}
            hints = []
            for _ in range(2):
                node, path = "shelf", []
                for _ in range(4):
                    if not graph[node]:
                        break
                    name = rng.choice(tuple(graph[node]))
                    path.append(name)
                    node = graph[node][name]
                if tuple(path) not in hints:
                    hints.append(tuple(path))
            for fair, preferred in ((False, ()), (False, tuple(hints)), (True, ()), (True, tuple(hints))):
                with self.subTest(case=case, fair=fair, hints=bool(preferred)):
                    options = {"aliases": aliases, "fair_branches": fair, "frontier_hints": preferred,
                               "max_edges": 12, "max_depth": 4}
                    isolated = self.run_graph(graph, **options)
                    self.assertEqual(self.run_graph(graph, continuous=True, **options), isolated)

    def test_forty_five_control_catalog_covers_more_distinct_positive_offers(self):
        # Independently reached copies of a settings view have the full same
        # typed state and catalog. The finite budget must still be original led.
        parents = ("a_menu", "b_menu", "c_menu")
        controls = tuple(f"control_{i:02d}" for i in range(45))
        graph = {"shelf": {name: name for name in parents}}
        aliases = {}
        for name in parents:
            config = name + "_panel"
            graph[name] = {"settings": config}
            graph[config] = dict.fromkeys(controls, config)
            aliases[config] = "settings"
        preferred = self.run_graph(graph, aliases=aliases, max_edges=64, fair_branches=True)
        def visited(report):
            return {r["path"][-1] for r in report["results"]
                    if r["path"] and r["path"][-1] in controls}
        self.assertGreaterEqual(len(visited(preferred)), 40)  # The old fair scheduler covered 20.
        covered_contexts = {r["path"][0] for r in preferred["results"]
                            if r["path"] and r["path"][-1] in controls}
        self.assertEqual(covered_contexts, set(parents))
        self.assertEqual(len(preferred["results"]), 65)
        self.assertEqual(preferred["status"], "not_run")
        self.assertTrue(any(row["kind"] == "edge_limit" for row in preferred["frontier"]))

    def test_periodic_breadth_turn_attempts_an_actual_repeated_context(self):
        graph = {"shelf": {"enter_loop": "loop", "open_branch": "branch"},
                 "loop": {"back": "shelf"}, "branch": {"first": "one"},
                 "one": {"second": "two"}, "two": {"third": "three"},
                 "three": {"fourth": "four"}, "four": {"fifth": "done"}, "done": {}}
        result = self.run_graph(graph, max_edges=8, fair_branches=True)
        deep = ("open_branch", "first", "second", "third", "fourth")
        repeat = ("enter_loop", "back", "enter_loop")
        self.assertEqual([r["path"] for r in result["results"]][-2:], [deep, repeat])
        self.assertEqual(result["results"][-1]["status"], "pass")
        self.assertIn({"path": (*deep, "fifth"), "kind": "edge_limit"}, result["frontier"])
        self.assertEqual(self.executed[-2:], [("left", repeat), ("right", repeat)])

    def test_same_name_never_merges_structured_state_catalog_or_hidden_context(self):
        graph = {"shelf": {"a_open": "main", "b_open": "other", "c_open": "variant"},
                 "main": {"inspect": "done"}, "other": {"inspect": "reveal"},
                 "variant": {"inspect": "done"}, "reveal": {"hidden": "done"}, "done": {}}
        aliases = dict.fromkeys(("main", "other", "variant"), "panel")
        for control in ("state", "catalog"):
            selected = {key: dict(value) for key, value in graph.items()}
            if control == "catalog":
                selected["variant"]["special"] = "done"
            options = {"aliases": aliases, "variants": {"variant": 7} if control == "state" else {},
                       "extra": {("right", "reveal"): {"port_only": "done"}}, "fair_branches": True}
            with self.subTest(control=control):
                bounded = self.run_graph(selected, max_edges=5, **options)
                fresh = ("c_open", "inspect")
                repeated = ("b_open", "inspect")
                self.assertEqual(bounded["results"][-1]["path"], fresh)
                self.assertIn({"path": repeated, "kind": "edge_limit"}, bounded["frontier"])
                self.assertEqual(bounded["status"], "not_run")

                expanded = self.run_graph(selected, max_edges=9, **options)
                outcomes = {row["path"]: row for row in expanded["results"]}
                self.assertEqual(outcomes[repeated]["first"], {
                    "kind": "extra_enabled_actions", "side": "right", "actions": ["port_only"]})
                self.assertEqual(outcomes[(*repeated, "hidden")]["status"], "pass")
                self.assertEqual(expanded["status"], "diff")
                self.assertTrue(any(path == (*repeated, "hidden") for _, path in self.executed))
                self.assertFalse(any("port_only" in path for _, path in self.executed))

    def test_only_closed_windows_and_independently_observed_domains_count(self):
        graph = {"shelf": {"a_open": "first", "b_open": "second", "c_open": "same_second",
                            "d_open": "same_first"},
                 **{node: {"inspect": "done"} for node in ("first", "second", "same_second", "same_first")},
                 "done": {}}
        aliases = {"first": "modes_one", "same_first": "modes_one",
                   "second": "modes_two", "same_second": "modes_two"}
        earlier, repeat = ("a_open", "inspect"), ("d_open", "inspect")
        for missing in ("close", "domain", "payload"):
            options = {}
            if missing == "close":
                options["no_close"] = (earlier,)
            else:
                options.update(measured=True, gaps={("right", "first", "inspect"): missing},
                    optional_event_domains={"fixture.media_done": ("fixture.sample",)},
                    aligned_payload_keys={"fixture.sample": ("origin",)},
                    unverified_payload_fields={"fixture.sample": ("value",)})
            with self.subTest(missing=missing):
                result = self.run_graph(graph, aliases=aliases, max_edges=7, fair_branches=True, **options)
                outcomes = {row["path"]: row for row in result["results"]}
                self.assertEqual(outcomes[earlier]["status"], "not_run")
                self.assertEqual(result["results"][-1], {"path": repeat, "status": "pass", "first": None})
                self.assertIn({"path": ("c_open", "inspect"), "kind": "edge_limit"}, result["frontier"])
                self.assertEqual(result["status"], "not_run")


# Both fixtures exercise the same framing, not the same authored profile.
_ENTIS_CHANNEL = TitleChannel(
    b"ENTIS_TITLE_CHANNEL_V1 ", "tests/test_entis_hosted_player.gd", "--generated-entis-title-channel-v1",
    {"config": b"C", "continue": b"L"}, ("config", "load"), True)
_HY_CHANNEL = TitleChannel(
    HY_PREFIX, "tests/kogado_hy/test_hy_launcher.gd", "--generated-hy-title-channel-v1",
    HY_CODES, HY_STATES, False)
_CHANNEL_GODOT = os.environ.get("URGAL_GENERATED_CHANNEL_GODOT") or os.environ.get("URGAL_ENTIS_CHANNEL_GODOT")


def _assert_observed_durations(test, samples):
    for sample in samples:
        test.assertEqual(set(sample), {"action", "status", "duration_us"})
        test.assertEqual(sample["status"], "observed")
        test.assertIs(type(sample["duration_us"]), int)
        test.assertTrue(0 < sample["duration_us"] <= MAX_ACCEPTANCE_DURATION_US)


def _start_generated_title_port(godot, profile, channel, mode, accepts):
    return start_title_port(godot, channel, _channel_header(profile, "right"), (mode,), accepts)


@contextmanager
def _diagnose_generated_title_attempt(launch, diagnostics):
    """Test-only breadcrumbs; do not alter the child, wire, or thresholds."""
    stages = ["launch"]
    report = {"stages": stages, "refusals": []}
    diagnostics.append(report)
    since = monotonic()

    def mark(stage):
        nonlocal since
        if stage != stages[-1]:
            stages.append(stage)
            since = monotonic()

    def progress(label):
        if label == "port_offer":
            mark("offer")
        elif label == "port_offer_ready":
            mark("ready")
        elif label in ("port_close", "port_process_cleanup", "port_temp_cleanup"):
            mark("close")

    def refused(err):
        causes = (err, err.__cause__, getattr(err.__cause__, "__cause__", None))
        if any(isinstance(c, (Empty, subprocess.TimeoutExpired)) for c in causes):
            reason = "deadline"
        elif isinstance(err, OSError):
            reason = "io"
        else:
            # Legacy TitlePort seals both EOF and a rejected frame as the
            # same refusal; do not guess from elapsed time or inspect output.
            reason = "unresolved"
        report["refusals"].append({"stage": stages[-1], "reason": reason,
                                   "elapsed_250ms": int((monotonic() - since) * 4)})

    @contextmanager
    def action(callback):
        mark("action")
        try:
            with callback() as rows:
                yield rows
        except (Refused, OSError) as err:
            refused(err)
            raise

    try:
        with launch(progress=progress) as port:
            yield SimpleNamespace(header=port.header, observe=port.observe,
                                  actions={name: partial(action, fn) for name, fn in port.actions.items()})
    except (Refused, OSError) as err:
        refused(err)
        raise


def _channel_header(profile, side):
    return {"schema": 1, **profile[side], "status": "ready"}


def _entis_generated_profile():
    # Untimed protocol fixture: relative CPU sample stamps are not handset,
    # visible frame, or native timing receipts.
    doc = {"schema": 1, "id": "entis_generated_owned_port",
           "left": {"adapter": "entis_reference_fixture", "fingerprint": "reference-v1"},
           "right": {"adapter": "entis_port_fixture", "fingerprint": "generated-csx-v1"},
           "events": {"scene.ready": {"fields": {"scene": "str"}},
                      "action.accepted": {"fields": {"name": "str"}}},
           "route": [{"expect": "scene.ready"}]}
    return load_profile(stream(doc))


class _GeneratedTitleReference:
    # The two callers supply independently authored fixture choices. Nothing
    # in a port packet or fixed route can determine the reference catalog.
    def __init__(self, profile, plans, omitted=None):
        self.header = _channel_header(profile, "left")
        self.scene = "title"
        self.buttons = {name: scene for name, scene in plans.items() if name != omitted}
        self.actions = {name: partial(self._select, name) for name in plans}

    def observe(self):
        terminal = self.scene != "title"
        return {"state": _scene_state(self.scene), "enabled": [] if terminal else sorted(self.buttons),
                "terminal": terminal}

    @contextmanager
    def _select(self, name):
        if self.scene != "title" or name not in self.buttons:
            raise Refused("explore_action_receipt")
        self.scene = self.buttons[name]
        yield stream(self.header, _accepted_action(name), _scene_state(self.scene), {"end": True})


@contextmanager
def _stage_entis_fixture(self, layout):
    project = ROOT.parent.parent
    with tempfile.TemporaryDirectory(prefix="urgal-entis-authored-fixture-") as workspace:
        folder = Path(workspace).resolve(strict=True)
        prep = subprocess.run(
            [str(self.godot), "--headless", "--audio-driver", "Dummy", "--path", str(project),
             "--script", "res://tests/test_entis_hosted_player.gd", "--",
             "--stage-entis-input-fixture", str(folder), layout],
            cwd=project, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
        self.assertTrue(prep.returncode == 0
                        and prep.stdout.splitlines().count(b"ENTIS_GENERATED_INPUT_FIXTURE=READY") == 1
                        and b"SCRIPT ERROR:" not in prep.stdout and b"Parse Error:" not in prep.stdout,
                        "Generated Entis game directory was not staged")
        yield project, folder / "game"


@unittest.skipUnless(_CHANNEL_GODOT, "opt-in generated Godot channel")
class EntisGeneratedPortChannelTests(unittest.TestCase):
    def setUp(self):
        self.profile = _entis_generated_profile()
        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        self.accepted = []

    def run_pair(self, reference_continue, port_mode, *, diagnostics=None):
        @contextmanager
        def reference():
            yield _GeneratedTitleReference(self.profile, {"config": "config", "continue": "load"},
                                           None if reference_continue else "continue")
        right = partial(_start_generated_title_port, self.godot, self.profile, _ENTIS_CHANNEL, port_mode, self.accepted)
        if diagnostics is not None:
            launch = partial(start_title_port, self.godot, _ENTIS_CHANNEL, _channel_header(self.profile, "right"),
                             (port_mode,), self.accepted)
            right = partial(_diagnose_generated_title_attempt, launch, diagnostics)
        return explore(self.profile, reference, right, max_depth=1, max_edges=2)

    def test_explorer_dispatches_only_observed_reference_offers(self):
        paired = self.run_pair(True, "both")
        self.assertEqual(paired["status"], "pass", paired)
        self.assertEqual([r["path"] for r in paired["results"]], [(), ("config",), ("continue",)])
        self.assertEqual(self.accepted, ["config", "continue"])
        self.accepted.clear()
        narrowed = self.run_pair(False, "both")
        self.assertEqual(narrowed["status"], "pass", narrowed)
        self.assertEqual([r["path"] for r in narrowed["results"]], [(), ("config",)])
        self.assertEqual(self.accepted, ["config"])

    def test_complete_port_offer_missing_continue_is_a_diff(self):
        diagnostics = []
        result = self.run_pair(True, "config-only", diagnostics=diagnostics)
        details = {"comparison": result, "generated_children": diagnostics}
        self.assertEqual(result["status"], "diff", details)
        self.assertEqual(result["results"][-1], {"path": ("continue",), "status": "diff",
                                                "first": {"kind": "action_missing", "side": "right"}}, details)
        self.assertEqual(self.accepted, ["config"], details)

    def test_stale_and_overlong_requests_do_not_produce_action_windows(self):
        for stale in (True, False):
            with self.subTest(stale=stale), _start_generated_title_port(
                    self.godot, self.profile, _ENTIS_CHANNEL, "both", self.accepted) as port:
                if stale:
                    port.nonce = ("0" if port.nonce[0] != "0" else "1") + port.nonce[1:]
                with self.assertRaisesRegex(Refused, "explore_action_receipt"):
                    port._finish(b"C" if stale else b"Cx", "action", {"accepted", "scene", "after_us"})
                self.assertEqual(port.proc.wait(timeout=_CHANNEL_TIMEOUT), 2)
        self.assertEqual(self.accepted, [])

    def _staged_input_game(self, layout):
        return _stage_entis_fixture(self, layout)

    @unittest.skipUnless(os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1", "requires staged real Entis codec")
    def test_authored_input_port_keeps_live_title_and_modal_owners(self):
        import compare_entis_owned as owned

        tree = "e" * 40  # Generated staged files through the ordinary launcher.
        profile = {**self.profile, "right": {"adapter": ENTIS_INPUT_ADAPTER, "fingerprint": tree},
                   "events": {**self.profile["events"], "scene.ready": {"fields": {
                       "scene": "str", "modal_depth": "int"}}}}

        def ready(scene, depth):
            return {"event": "scene.ready", "t_us": 0, "fields": {"scene": scene, "modal_depth": depth}}

        title, modal, nested = ready("title", 0), ready("front_modal", 1), ready("front_modal", 2)
        for layout in ("both", "continue-only"):
            with self.subTest(layout=layout), self._staged_input_game(layout) as (project, game):
                with start_entis_authored_input_port(self.godot, profile, game, port_tree=tree, project=project) as port:
                    enabled = ["config", "continue"] if layout == "both" else ["continue"]

                    def check_view(state, actions):
                        self.assertEqual(port.observe(), {"state": state, "enabled": actions,
                                                          "terminal": False, "catalog_complete": False})

                    def act(name, destination, actions):
                        with port.actions[name]() as window:
                            self.assertEqual(read_trace(profile, "right", window), [_accepted_action(name), destination])
                        check_view(destination, actions)

                    check_view(title, enabled)
                    with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                        with port.actions["cancel_request" if layout == "both" else "config"]():
                            self.fail("sent an action that did not belong to the observed owner")
                    if layout == "both":
                        act("config", modal, ["cancel_request"])
                        act("cancel_request", title, enabled)
                    act("continue", modal, ["cancel_request"])
                    act("cancel_request", nested, ["cancel_request"])
                    act("cancel_request", title, enabled)
                self.assertEqual(port.proc.returncode, 0)
                # The codec gate already imported this project. The real
                # probe chooses live offers and reports only after close.
                with patch.object(owned, "_import_owned_port", return_value=None):
                    summary, rc = owned._port_input_only(game, self.godot, game.parent, tree,
                                                         acceptance_timing=layout == "both")
                self.assertEqual(rc, 3)
                if layout == "both":
                    samples = summary["right"].pop("acceptance_timing")
                    self.assertEqual(len(samples), 8)
                    self.assertEqual({s["action"] for s in samples}, {"config", "continue", "cancel_request"})
                    _assert_observed_durations(self, samples)
                self.assertEqual(summary, {"status": "not_run", "first": {"kind": "original_not_run"},
                                           "original": "not_run", "right": {
                                               "status": "observed", "catalog_complete": False,
                                               "verified_steps": 8, "max_modal_depth": 2,
                                               "frontier": "action_limit"}})


    @unittest.skipUnless(os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1", "requires staged real Entis codec")
    def test_recorded_reference_drives_normal_entis_launcher(self):
        from hashlib import sha256
        from reference_replay import replay_owned_semantic_reference

        reference = self.profile["left"]
        header = _channel_header(self.profile, "left")

        def view(scene, depth, enabled):
            state = {"event": "scene.ready", "t_us": 0, "fields": {"scene": scene, "modal_depth": depth}}
            return {"state": state, "enabled": enabled, "terminal": False, "catalog_complete": False}

        title = view("title", 0, ["continue"])
        modal = view("front_modal", 1, ["cancel_request"])
        nested = view("front_modal", 2, ["cancel_request"])
        with self._staged_input_game("continue-only") as (project, game):
            for wrong in (False, True):
                with self.subTest(wrong=wrong):
                    # Independent reference: the alternative expects Cancel
                    # to close the window instead of opening the nested modal.
                    steps = [("continue", modal), ("cancel_request", title if wrong else nested)]
                    recording = {"schema": 1, "header": header, "initial": title, "end": True,
                                 "steps": [{"action": action, "ready": ready,
                                            "window": [header, _accepted_action(action), ready["state"], {"end": True}]}
                                           for action, ready in steps]}
                    raw = json.dumps(recording).encode("ascii")
                    report = replay_owned_semantic_reference(
                        "entis", io.BytesIO(raw), reference_identity=reference, source="generated_fixture",
                        expected_sha256=sha256(raw).hexdigest(), godot=self.godot, game=game, project=project,
                        port_tree="e" * 40)
                    self.assertEqual(report["profile"], "entis_owned_recorded_semantic")
                    self.assertFalse(report["original_live"])
                    rows = report["results"]
                    self.assertEqual([row["path"] for row in rows],
                                     [(), ("continue",), ("continue", "cancel_request")], report)
                    self.assertEqual(rows[1]["action_window_status"], "pass", report)
                    if wrong:
                        self.assertEqual(report["status"], "diff", report)
                        self.assertEqual(rows[-1]["first"],
                                         {"kind": "wrong_payload", "step": 1, "event": "scene.ready",
                                          "fields": ["modal_depth", "scene"]}, report)
                        self.assertNotIn("recorded_path_status", report)
                    else:
                        self.assertEqual((report["status"], report.get("recorded_path_status")),
                                         ("not_run", "pass"), report)
                        self.assertEqual(rows[-1]["action_window_status"], "pass", report)
                        self.assertEqual(rows[-1]["first"]["kind"], "action_catalog_incomplete", report)
    @unittest.skipUnless(os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1", "requires staged real Entis codec")
    def test_named_modal_depth_relative_to_retained_title(self):
        from adapters.entis_port import ENTIS_NAMED_MODAL_ADAPTER, _ENTIS_NAMED_MODAL_EVENTS
        tree = "e" * 40
        profile = load_profile(stream({
            "schema": 1, "id": "entis_named_depth_generated",
            "left": {"adapter": "generated_native_depth", "fingerprint": "checked-title-root"},
            "right": {"adapter": ENTIS_NAMED_MODAL_ADAPTER, "fingerprint": tree},
            "events": _ENTIS_NAMED_MODAL_EVENTS, "route": [{"expect": "scene.ready"}],
        }))
        for layout in ("named-modals", "named-modals-retained-title"):
            for action, kind in (("config", "config"), ("continue", "load")):
                with self.subTest(layout=layout, action=action), _stage_entis_fixture(self, layout) as (project, game):
                    with start_entis_authored_input_port(self.godot, profile, game,
                            port_tree=tree, project=project, named_modal=True) as port:
                        self.assertEqual(port.observe()["state"]["fields"],
                                         {"scene": "title", "modal_depth": 0, "modal_kind": "none"})
                        with port.actions[action]():
                            pass
                        self.assertEqual(port.observe()["state"]["fields"],
                                         {"scene": "front_modal", "modal_depth": 1, "modal_kind": kind})

    @unittest.skipUnless(os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1", "requires staged real Entis codec")
    def test_named_modal_discovered_buttons_consume_actual_command_fields(self):
        from hashlib import sha256
        from adapters.entis_port import (ENTIS_NAMED_MODAL_ADAPTER, _ENTIS_NAMED_MODAL_EVENTS,
                                          entis_modal_command_event)
        tree = "e" * 40
        profile = load_profile(stream({
            "schema": 1, "id": "entis_named_live_buttons_generated",
            "left": {"adapter": "generated_native_buttons", "fingerprint": "technical-buttons"},
            "right": {"adapter": ENTIS_NAMED_MODAL_ADAPTER, "fingerprint": tree},
            "events": _ENTIS_NAMED_MODAL_EVENTS, "route": [{"expect": "scene.ready"}],
        }))
        ids = ("ID_GENERATED_TOGGLE", "ID_GENERATED_RADIO")
        digests = {name: sha256(name.encode("utf-16le")).hexdigest() for name in ids}
        names = {name: "b." + digest[:62] for name, digest in digests.items()}
        for variant, first, kind in (
                ("named-modals-dynamic", "config", "config"),
                ("named-modals-dynamic-retained", "continue", "load")):
            with self.subTest(variant=variant), _stage_entis_fixture(self, variant) as (project, game):
                with start_entis_authored_input_port(self.godot, profile, game,
                        port_tree=tree, project=project, named_modal=True) as port:
                    with port.actions[first]():
                        pass
                    view = port.observe()
                    self.assertEqual(set(view["enabled"]), set(names.values()), view)
                    self.assertFalse(view["catalog_complete"])
                    self.assertEqual(view["state"]["fields"], {"scene": "front_modal", "modal_depth": 1,
                                                                 "modal_kind": kind})
                    for id_ in ids:
                        action = names[id_]
                        with port.actions[action]() as wire:
                            rows = [json.loads(line) for line in wire]
                        # Independent fixture declaration: a page, then its attached
                        # sender twice, following native Q's ordinary full-ID build.
                        full_id = "\\".join(("ID_PAGE_" + kind.upper(), id_, id_))
                        self.assertIn(entis_modal_command_event({
                            "id_sha256": digests[id_],
                            "full_id_sha256": sha256(full_id.encode("utf-16le")).hexdigest(),
                            "notification": 0, "parameter": 0}, action), rows)
                        self.assertEqual(set(port.observe()["enabled"]), set(names.values()))

    @unittest.skipUnless(os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1", "requires staged real Entis codec")
    def test_named_modal_distinct_parent_instances_have_independent_pointer_offers(self):
        from hashlib import sha256
        from adapters.entis_port import (ENTIS_NAMED_MODAL_ADAPTER, _ENTIS_NAMED_MODAL_EVENTS,
            _ENTIS_NAMED_PATH_EVENTS, entis_modal_command_event)
        tree = "e" * 40
        def profile(events):
            return load_profile(stream({"schema": 1, "id": "entis_named_paths_generated",
                "left": {"adapter": "generated_native_paths", "fingerprint": "technical-paths"},
                "right": {"adapter": ENTIS_NAMED_MODAL_ADAPTER, "fingerprint": tree},
                "events": events, "route": [{"expect": "scene.ready"}]}))
        def digest(value):
            return sha256(value.encode("utf-16le")).hexdigest()
        def action(value):
            return "b." + digest(value)[:62]
        leaf = "ID_GENERATED_SLOT"
        top = ("ID_GENERATED_TOGGLE", "ID_GENERATED_RADIO")
        slots = ["\\".join(["ID_PAGE_LOAD", f"ID_SELECT{i:02d}", leaf, leaf]) for i in range(1, 10)]
        with _stage_entis_fixture(self, "named-modals-dynamic-path") as (project, game):
            # The old leaf-only recording semantics really lose all nine
            # independent current slot buttons, not just the generated names.
            with start_entis_authored_input_port(self.godot, profile(_ENTIS_NAMED_MODAL_EVENTS), game,
                    port_tree=tree, project=project, named_modal=True) as port:
                with port.actions["continue"]():
                    pass
                self.assertNotIn(action(leaf), port.observe()["enabled"])
                self.assertEqual(set(port.observe()["enabled"]), set(map(action, top)))
            with start_entis_authored_input_port(self.godot, profile(_ENTIS_NAMED_PATH_EVENTS), game,
                    port_tree=tree, project=project, named_modal=True) as port:
                with port.actions["continue"]():
                    pass
                expected = set(map(action, slots + list(top)))
                self.assertEqual(set(port.observe()["enabled"]), expected)
                actual = []
                for path in slots[:2]:
                    name = action(path)
                    with port.actions[name]() as wire:
                        row = next(row for row in map(json.loads, wire) if row.get("event") == "entis.command")
                    fields = row["fields"]
                    # The action identity comes from actual attached ancestry;
                    # the emitted command fields are independently copied back
                    # and still reveal differences rather than normalizing them.
                    self.assertEqual(fields["id_sha256"], digest(leaf))
                    self.assertEqual(fields["control_sha256"], digest(path))
                    self.assertEqual(fields["full_id_sha256"], digest(path))
                    self.assertEqual(row, entis_modal_command_event(fields, name, path_identity=True))
                    actual.append(fields["full_id_sha256"])
                    self.assertEqual(set(port.observe()["enabled"]), expected)
                self.assertEqual(len(set(actual)), 2)
        with _stage_entis_fixture(self, "named-modals-dynamic-path-overlap") as (project, game):
            with start_entis_authored_input_port(self.godot, profile(_ENTIS_NAMED_PATH_EVENTS), game,
                    port_tree=tree, project=project, named_modal=True) as port:
                with port.actions["continue"]():
                    pass
                # A same-name sibling physically obscures this point. The
                # independently discovered identity does not authorize a
                # click to the wrong hovered object.
                with port.actions[action(slots[0])]():
                    pass
                with self.assertRaises(Refused):
                    with port.actions[action(slots[1])]():
                        pass
        with _stage_entis_fixture(self, "named-modals-dynamic-duplicate") as (project, game):
            with start_entis_authored_input_port(self.godot, profile(_ENTIS_NAMED_PATH_EVENTS), game,
                    port_tree=tree, project=project, named_modal=True) as port:
                with port.actions["config"]():
                    pass
                self.assertEqual(set(port.observe()["enabled"]), {action(top[1])})

    @unittest.skipUnless(os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1", "requires staged real Entis codec")
    def test_named_full_path_keeps_actual_command_difference_in_shared_explorer(self):
        self._exercise_named_full_path_difference(False)

    @unittest.skipUnless(os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1", "requires staged real Entis codec")
    def test_named_path_glyph_keeps_actual_command_difference_in_shared_explorer(self):
        self._exercise_named_full_path_difference(True)

    @unittest.skipUnless(os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1", "requires staged real Entis codec")
    def test_named_unique_leaf_reaches_real_command_despite_different_ancestry(self):
        for glyph_domain in (False, True):
            self._exercise_named_full_path_difference(glyph_domain, unique_leaf=True)

    def _exercise_named_full_path_difference(self, combined_glyph, unique_leaf=False):
        from hashlib import sha256
        from adapters.entis_port import (ENTIS_NAMED_MODAL_ADAPTER, _ENTIS_NAMED_PATH_EVENTS,
            _ENTIS_NAMED_PATH_GLYPH_EVENTS, ENTIS_GLYPH_DOMAINS,
            _entis_named_modal_state, entis_modal_command_event, entis_glyph_rows)
        tree = "e" * 40
        def profile_for(events):
            return load_profile(stream({"schema": 1, "id": "entis_named_path_difference_generated",
                "left": {"adapter": "generated_native_paths", "fingerprint": "technical-paths"},
                "right": {"adapter": ENTIS_NAMED_MODAL_ADAPTER, "fingerprint": tree},
                "events": events, "route": [{"expect": "scene.ready"}]}))
        profile = profile_for(_ENTIS_NAMED_PATH_GLYPH_EVENTS if combined_glyph else _ENTIS_NAMED_PATH_EVENTS)
        leaf = "ID_GENERATED_TOGGLE" if unique_leaf else "ID_GENERATED_SLOT"
        source = "\\".join(["ID_PAGE_LOAD", *([] if unique_leaf else ["ID_SELECT01"]), leaf, leaf])
        digest = lambda value: sha256(value.encode("utf-16le")).hexdigest()
        path = digest(source)
        control = digest(leaf) if unique_leaf else path
        action = "b." + control[:62]
        title = _entis_named_modal_state({"scene": "title", "modal_depth": 0, "modal_kind": "none"})
        load = _entis_named_modal_state({"scene": "front_modal", "modal_depth": 1, "modal_kind": "load"})
        command = None

        class Reference:
            header = {"schema": 1, **profile["left"], "status": "ready"}

            def __init__(self):
                self.state = title
                self.actions = {"continue": self.enter}

            def observe(self):
                return {"state": self.state, "enabled": sorted(self.actions),
                        "terminal": False, "catalog_complete": False}

            @contextmanager
            def enter(self):
                self.state = load
                self.actions = {action: self.button}
                glyph = entis_glyph_rows(load) if combined_glyph else ()
                yield stream(self.header, _accepted_action("continue"), *glyph, load, {"end": True})

            @contextmanager
            def button(self):
                glyph = entis_glyph_rows(load) if combined_glyph else ()
                yield stream(self.header, _accepted_action(action), *glyph, command, load, {"end": True})

        @contextmanager
        def left():
            yield Reference()

        other_path = digest(source.replace("ID_PAGE_LOAD", "ID_PAGE_ORIGINAL_GENERATED"))
        for full_digest, expected in ((path, "pass"), (other_path, "diff")):
            # A correct independent authored path is genuinely equivalent.
            # The actual command is copied back separately, so a different
            # reference FullID must remain a known difference even when the
            # independently discovered control identity agrees.
            command = entis_modal_command_event({"control_sha256": control, "id_sha256": digest(leaf),
                "full_id_sha256": full_digest, "notification": 0, "parameter": 0}, action, path_identity=True)
            with self.subTest(combined_glyph=combined_glyph, expected=expected), _stage_entis_fixture(self, "named-modals-dynamic-path") as (project, game):
                report = explore(profile, left, lambda: start_entis_authored_input_port(
                    self.godot, profile, game, port_tree=tree, project=project, named_modal=True),
                    max_depth=2, max_edges=2, prepare_right_first=True, report_extra_actions=True,
                    optional_event_domains=ENTIS_GLYPH_DOMAINS if combined_glyph else None)
                row = next(edge for edge in report["results"] if edge["path"] == ("continue", action))
                self.assertEqual(row.get("action_window_status"), expected, row)
                if expected == "diff":
                    self.assertEqual(row["first"]["event"], "entis.command", report)
                    self.assertEqual(row["first"]["fields"], ["full_id_sha256"], report)

    @unittest.skipUnless(os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1", "requires staged real Entis codec")
    def test_named_modal_duplicate_technical_identity_is_not_a_pointer_offer(self):
        from hashlib import sha256
        from adapters.entis_port import ENTIS_NAMED_MODAL_ADAPTER, _ENTIS_NAMED_MODAL_EVENTS
        tree = "e" * 40
        profile = load_profile(stream({
            "schema": 1, "id": "entis_named_duplicate_buttons_generated",
            "left": {"adapter": "generated_native_buttons", "fingerprint": "technical-buttons"},
            "right": {"adapter": ENTIS_NAMED_MODAL_ADAPTER, "fingerprint": tree},
            "events": _ENTIS_NAMED_MODAL_EVENTS, "route": [{"expect": "scene.ready"}],
        }))
        unique = "b." + sha256("ID_GENERATED_RADIO".encode("utf-16le")).hexdigest()[:62]
        duplicate = "b." + sha256("ID_GENERATED_TOGGLE".encode("utf-16le")).hexdigest()[:62]
        with _stage_entis_fixture(self, "named-modals-dynamic-duplicate") as (project, game):
            with start_entis_authored_input_port(self.godot, profile, game,
                    port_tree=tree, project=project, named_modal=True) as port:
                with port.actions["config"]():
                    pass
                self.assertEqual(port.observe()["enabled"], [unique])
                self.assertNotIn(duplicate, port.actions)
                with port.actions[unique]():
                    pass

    @unittest.skipUnless(os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1", "requires staged real Entis codec")
    def test_named_modal_command_difference_survives_shared_explorer(self):
        from hashlib import sha256
        from adapters.entis_port import (ENTIS_NAMED_MODAL_ADAPTER, _ENTIS_NAMED_MODAL_EVENTS,
            _ENTIS_NAMED_GLYPH_EVENTS, ENTIS_GLYPH_DOMAINS,
            _entis_named_modal_state, entis_modal_command_event, entis_glyph_rows)
        tree = "e" * 40
        digest = sha256("ID_GENERATED_TOGGLE".encode("utf-16le")).hexdigest()
        action = "b." + digest[:62]
        title = _entis_named_modal_state({"scene": "title", "modal_depth": 0, "modal_kind": "none"})
        config = _entis_named_modal_state({"scene": "front_modal", "modal_depth": 1, "modal_kind": "config"})
        # Actual native ancestry is not normalized. Preserve both the known
        # exact value and deliberately wrong value; independent unknown glyph
        # coverage cannot turn either a difference or uncertainty into pass.
        full = "ID_PAGE_CONFIG\\ID_GENERATED_TOGGLE\\ID_GENERATED_TOGGLE"
        exact_digest = sha256(full.encode("utf-16le")).hexdigest()
        for glyph_domain, full_digest, expected in (
                (False, exact_digest, "pass"), (False, "b" * 64, "diff"),
                (True, exact_digest, "not_run"), (True, "b" * 64, "diff")):
            command = entis_modal_command_event({"id_sha256": digest,
                "full_id_sha256": full_digest, "notification": 0, "parameter": 0}, action)
            profile = load_profile(stream({
                "schema": 1, "id": "entis_named_command_difference_generated",
                "left": {"adapter": "generated_native_buttons", "fingerprint": "technical-buttons"},
                "right": {"adapter": ENTIS_NAMED_MODAL_ADAPTER, "fingerprint": tree},
                "events": _ENTIS_NAMED_GLYPH_EVENTS if glyph_domain else _ENTIS_NAMED_MODAL_EVENTS,
                "route": [{"expect": "scene.ready"}],
            }))

            class Reference:
                header = {"schema": 1, **profile["left"], "status": "ready"}

                def __init__(self):
                    self.state = title
                    self.actions = {"config": self.enter}

                def observe(self):
                    return {"state": self.state, "enabled": sorted(self.actions),
                            "terminal": False, "catalog_complete": False}

                @contextmanager
                def enter(self):
                    self.state = config
                    self.actions = {action: self.button}
                    rows = entis_glyph_rows(config) if glyph_domain else ()
                    yield stream(self.header, _accepted_action("config"), *rows, config, {"end": True})

                @contextmanager
                def button(self):
                    unknown = ({"event": "entis.glyph_coverage", "t_us": 0,
                                "fields": {"status": "unverified"}},) if glyph_domain else ()
                    yield stream(self.header, _accepted_action(action), *unknown, command, config, {"end": True})

            @contextmanager
            def left():
                yield Reference()

            with self.subTest(glyph_domain=glyph_domain, expected=expected), _stage_entis_fixture(self, "named-modals-dynamic") as (project, game):
                report = explore(profile, left, lambda: start_entis_authored_input_port(
                    self.godot, profile, game, port_tree=tree, project=project, named_modal=True),
                    max_depth=2, max_edges=2, prepare_right_first=True, report_extra_actions=True,
                    optional_event_domains=ENTIS_GLYPH_DOMAINS if glyph_domain else None)
                row = next(edge for edge in report["results"] if edge["path"] == ("config", action))
                self.assertEqual(row["action_window_status"], expected, report)
                if expected == "diff":
                    self.assertEqual(row["first"]["event"], "entis.command", report)
                    self.assertEqual(row["first"]["fields"], ["full_id_sha256"], report)
                if glyph_domain:
                    self.assertEqual(row["domain_coverage"]["entries"], [{"event": "entis.glyph_coverage",
                        "left": "unverified", "right": "observed"}], report)


    @unittest.skipUnless(os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1", "requires staged real Entis codec")
    def test_named_extra_real_scope_remains_a_depth_difference(self):
        from adapters.entis_port import ENTIS_NAMED_MODAL_ADAPTER, _ENTIS_NAMED_MODAL_EVENTS, _entis_named_modal_state
        tree = "e" * 40
        profile = load_profile(stream({
            "schema": 1, "id": "entis_named_extra_depth_generated",
            "left": {"adapter": "generated_native_depth", "fingerprint": "checked-title-root"},
            "right": {"adapter": ENTIS_NAMED_MODAL_ADAPTER, "fingerprint": tree},
            "events": _ENTIS_NAMED_MODAL_EVENTS, "route": [{"expect": "scene.ready"}],
        }))
        title = _entis_named_modal_state({"scene": "title", "modal_depth": 0, "modal_kind": "none"})
        config = _entis_named_modal_state({"scene": "front_modal", "modal_depth": 1, "modal_kind": "config"})

        class Reference:
            header = {"schema": 1, **profile["left"], "status": "ready"}
            state = title

            def __init__(self):
                self.actions = {"config": self.act}

            def observe(self):
                return {"state": self.state, "enabled": sorted(self.actions),
                        "terminal": False, "catalog_complete": False}

            @contextmanager
            def act(self):
                self.state = config
                self.actions = {}
                yield stream(self.header, _accepted_action("config"), self.state, {"end": True})

        @contextmanager
        def left():
            yield Reference()

        with _stage_entis_fixture(self, "named-modals-nested-config") as (project, game):
            children = []

            @contextmanager
            def right():
                with start_entis_authored_input_port(self.godot, profile, game,
                        port_tree=tree, project=project, named_modal=True) as port:
                    children.append(port)
                    yield port

            result = explore(profile, left, right, max_edges=1, max_depth=1, report_extra_actions=True)
        self.assertEqual(result["status"], "diff", result)
        self.assertEqual(result["results"][-1]["path"], ("config",))
        self.assertEqual(result["results"][-1]["first"],
                         {"kind": "wrong_payload", "event": "scene.ready", "fields": ["modal_depth"], "step": 1}, result)
        actual, = [child for child in children if child.history == ["config"]]
        self.assertEqual(actual.state["fields"], {"scene": "front_modal", "modal_depth": 2, "modal_kind": "config"})
        self.assertEqual(actual.proc.returncode, 0)

    @unittest.skipUnless(os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1", "requires staged real Entis codec")
    def test_recorded_named_modal_scope(self):
        from hashlib import sha256
        from reference_replay import replay_owned_semantic_reference

        reference = self.profile["left"]
        header = _channel_header(self.profile, "left")

        def view(scene, depth, kind, enabled):
            state = {"event": "scene.ready", "t_us": 0,
                     "fields": {"scene": scene, "modal_depth": depth, "modal_kind": kind}}
            return {"state": state, "enabled": enabled, "terminal": False, "catalog_complete": False}

        title = view("title", 0, "none", ["config", "continue"])
        cases = (
            ("named-modals", "config", "config", "pass"),
            ("named-modals", "continue", "load", "pass"),
            # Same accepted command/scene/depth; the authored path
            # actually opens Load instead of Config.
            ("named-modals-swapped", "config", "config", "diff"),
            ("named-modals-save", "continue", "load", "not_run"),
            ("named-modals-wrong-page", "config", "config", "not_run"),
        )
        for layout, action, kind, status in cases:
            with self.subTest(layout=layout, action=action), self._staged_input_game(layout) as (project, game):
                modal = view("front_modal", 1, kind, [])
                doc = {"schema": 1, "header": header, "initial": title, "end": True, "steps": [{
                    "action": action, "ready": modal,
                    "window": [header, _accepted_action(action), modal["state"], {"end": True}],
                }]}
                raw = json.dumps(doc).encode("ascii")
                result = replay_owned_semantic_reference(
                    "entis", io.BytesIO(raw), reference_identity=reference, source="generated_fixture",
                    expected_sha256=sha256(raw).hexdigest(), godot=self.godot, game=game, project=project,
                    port_tree="e" * 40, entis_named_modal=True)
                self.assertFalse(result["original_live"], result)
                self.assertEqual([edge["path"] for edge in result["results"]], [(), (action,)], result)
                edge = result["results"][-1]
                if status == "pass":
                    self.assertEqual((result["status"], result.get("recorded_path_status"),
                                      edge["action_window_status"]), ("not_run", "pass", "pass"), result)
                elif status == "diff":
                    self.assertEqual(result["status"], "diff", result)
                    self.assertEqual(edge["first"], {"kind": "wrong_payload", "step": 1,
                                                     "event": "scene.ready", "fields": ["modal_kind"]}, result)
                else:
                    self.assertEqual((result["status"], edge["status"]), ("not_run", "not_run"), result)
                    self.assertNotIn("recorded_path_status", result)
                    self.assertNotIn("action_window_status", edge)
                    self.assertEqual(edge["first"], {"kind": "explore_action_receipt", "side": "right"}, result)



@unittest.skipUnless(_CHANNEL_GODOT and os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1",
                     "requires the actual staged Entis codec")
class EntisGeneratedStorySuccessorTests(unittest.TestCase):
    def test_new_entis_modal_depth_precedes_an_already_seen_title_context(self):
        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        tree = "e" * 40
        profile = load_profile(stream({"schema": 1, "id": "entis_native_coverage_priority",
            "left": {"adapter": "generated_source", "fingerprint": "entis-coverage-left"},
            "right": {"adapter": ENTIS_INPUT_ADAPTER, "fingerprint": tree},
            "events": {"scene.ready": {"fields": {"scene": "str", "modal_depth": "int"}},
                       "action.accepted": {"fields": {"name": "str"}}},
            "route": [{"expect": "scene.ready"}]}))
        # These are independently authored generated expectations. Both
        # depth-one waits have the same observed state/catalog, but an
        # ordinary Cancel closes Config and advances Load into a new popup.
        graph = {"title": {"config": "config", "continue": "load"},
                 "config": {"cancel_request": "title"}, "load": {"cancel_request": "popup"},
                 "popup": {"cancel_request": "title"}}
        depths = {"title": 0, "config": 1, "load": 1, "popup": 2}

        class Reference:
            header = _channel_header(profile, "left")
            node = "title"

            def __init__(self):
                self.actions = {act: partial(self.act, act) for offers in graph.values() for act in offers}

            def observe(self):
                depth = depths[self.node]
                return {"state": {"event": "scene.ready", "t_us": 0,
                                  "fields": {"scene": "front_modal" if depth else "title",
                                             "modal_depth": depth}},
                        "enabled": sorted(graph[self.node]), "terminal": False, "catalog_complete": False}

            @contextmanager
            def act(self, action):
                self.node = graph[self.node][action]
                yield stream(self.header, _accepted_action(action), self.observe()["state"], {"end": True})

        @contextmanager
        def left():
            yield Reference()

        children = []

        @contextmanager
        def right():
            with start_entis_authored_input_port(self.godot, profile, game,
                                               port_tree=tree, project=project) as port:
                children.append(port)
                yield port

        with _stage_entis_fixture(self, "both") as (project, game):
            report = explore(profile, left, right, fair_branches=True, continuous=True,
                             report_extra_actions=True, max_edges=5, max_depth=3)
        novel = ("continue", "cancel_request", "cancel_request")
        self.assertEqual(report["results"][-1]["path"], novel, report)
        self.assertEqual(report["results"][-1]["action_window_status"], "pass", report)
        self.assertIn({"path": ("config", "cancel_request", "config"), "kind": "edge_limit"}, report["frontier"])
        self.assertEqual(children[-1].history, list(novel))
        children[-1].verify_retained_close()

    def test_original_led_named_profile_accepts_live_story_wait_not_just_start_command(self):
        from adapters.entis_port import ENTIS_NAMED_MODAL_ADAPTER, _ENTIS_NAMED_MODAL_EVENTS, _entis_named_modal_state

        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        tree = "e" * 40
        profile = load_profile(stream({
            "schema": 1, "id": "entis_named_story_generated",
            "left": {"adapter": "generated_native_story_wait", "fingerprint": "generated-story-contract"},
            "right": {"adapter": ENTIS_NAMED_MODAL_ADAPTER, "fingerprint": tree},
            "events": _ENTIS_NAMED_MODAL_EVENTS, "route": [{"expect": "scene.ready"}],
        }))
        title = _entis_named_modal_state({"scene": "title", "modal_depth": 0, "modal_kind": "none"})
        story = _entis_named_modal_state({"scene": "story_wait", "modal_depth": 0, "modal_kind": "none"})

        # Independent semantic oracle, never reading the generated port's
        # scene/texture or choosing from its offers. Ordinary native Start
        # consumption on the real generated port must close a fresh wait.
        class Reference:
            header = {"schema": 1, **profile["left"], "status": "ready"}
            state = title

            def __init__(self):
                self.actions = {"new_game": self.start}
                self.advances = 0

            def observe(self):
                return {"state": self.state, "enabled": sorted(self.actions),
                        "terminal": False, "catalog_complete": False}

            @contextmanager
            def start(self):
                self.state = story
                self.actions = {"advance": self.advance}
                yield stream(self.header, _accepted_action("new_game"), self.state, {"end": True})

            @contextmanager
            def advance(self):
                self.advances += 1
                self.actions = {"advance": self.advance} if self.advances < 2 else {}
                yield stream(self.header, _accepted_action("advance"), self.state, {"end": True})

        @contextmanager
        def left():
            yield Reference()

        for layout in ("story-advance", "story-unready"):
            with self.subTest(layout=layout), _stage_entis_fixture(self, layout) as (project, game):
                children = []

                @contextmanager
                def right():
                    with start_entis_authored_input_port(self.godot, profile, game,
                             port_tree=tree, project=project, named_modal=True) as port:
                        self.assertIn("new_game", port.observe()["enabled"])
                        children.append(port)
                        yield port

                report = explore(profile, left, right, max_edges=3, max_depth=3, report_extra_actions=True)
                self.assertEqual(report["status"], "not_run", report) # incomplete native actions/catalog
                paths = [(), ("new_game",)]
                if layout == "story-advance":
                    paths += [("new_game", "advance"), ("new_game", "advance", "advance")]
                self.assertEqual([r["path"] for r in report["results"]], paths, report)
                edge = report["results"][-1]
                if layout == "story-advance":
                    for row in report["results"][1:]:
                        self.assertEqual(row["action_window_status"], "pass", report)
                    settled, = [child for child in children if child.history == ["new_game", "advance", "advance"]]
                    self.assertEqual(settled.state, story)
                    self.assertEqual(settled.proc.returncode, 0)
                else:
                    # The dynamic protocol explicitly closes a typed consumed-but-
                    # unobserved successor; it is not an unclosed transport.
                    self.assertEqual(edge["first"], {"kind": "explore_settlement", "side": "right"}, report)
                    self.assertNotIn("action_window_status", edge)

    def test_named_story_glyph_difference_does_not_block_real_ordinary_advances(self):
        from adapters.entis_port import (ENTIS_NAMED_MODAL_ADAPTER, _ENTIS_NAMED_GLYPH_EVENTS,
            ENTIS_GLYPH_DOMAINS, _entis_named_modal_state, entis_glyph_rows)
        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        tree = "e" * 40
        source = {"schema": 1, "id": "entis_named_story_glyph_generated",
            "left": {"adapter": "generated_native_story_wait", "fingerprint": "generated-glyph-contract"},
            "right": {"adapter": ENTIS_NAMED_MODAL_ADAPTER, "fingerprint": tree},
            "events": _ENTIS_NAMED_GLYPH_EVENTS, "route": [{"expect": "scene.ready"}]}
        base = load_profile(stream(source))
        # Test-only independent unknown audio domain: no audio has been
        # measured in this test. It must not mask the actual glyph mismatch.
        extra = {"fixture.audio_coverage": {"fields": {"status": "str"}},
                 "fixture.audio": {"fields": {"cue": "bool"}}}
        profile = load_profile(stream({**source, "events": {**source["events"], **extra}}))
        domains = {**ENTIS_GLYPH_DOMAINS, "fixture.audio_coverage": ("fixture.audio",)}
        title = _entis_named_modal_state({"scene": "title", "modal_depth": 0, "modal_kind": "none"})
        story = _entis_named_modal_state({"scene": "story_wait", "modal_depth": 0, "modal_kind": "none"})

        def audio(action):
            return {"event": "fixture.audio_coverage", "t_us": 0,
                    "fields": {"status": "unverified" if action == "new_game" else "observed"}}

        class Reference:
            header = {"schema": 1, **profile["left"], "status": "ready"}
            state = title

            def __init__(self):
                self.actions = {"new_game": self.start}
                self.advances = 0

            def observe(self):
                return {"state": self.state, "enabled": sorted(self.actions),
                        "terminal": False, "catalog_complete": False}

            @contextmanager
            def start(self):
                self.state = story
                self.actions = {"advance": self.advance}
                # Generated native callback fixture independently established
                # this same semantic wait with an empty glyph producer.
                yield stream(self.header, _accepted_action("new_game"),
                    *entis_glyph_rows(story, "absent"), audio("new_game"), story, {"end": True})

            @contextmanager
            def advance(self):
                self.advances += 1
                self.actions = {"advance": self.advance} if self.advances < 2 else {}
                glyph = "unverified" if self.advances == 1 else "present"
                yield stream(self.header, _accepted_action("advance"),
                    *entis_glyph_rows(story, glyph), audio("advance"), story, {"end": True})

        @contextmanager
        def left():
            yield Reference()

        with _stage_entis_fixture(self, "story-advance") as (project, game):
            children = []

            @contextmanager
            def right():
                with start_entis_authored_input_port(self.godot, base, game,
                        port_tree=tree, project=project, named_modal=True) as actual:
                    children.append(actual)

                    class AdditionalUnknownAudio:
                        header = actual.header

                        def __getattr__(self, name):
                            return getattr(actual, name)

                        def observe(self):
                            view = actual.observe()
                            self.actions = {name: partial(self.act, name, actual.actions[name]) for name in view["enabled"]}
                            return view

                        @contextmanager
                        def act(self, name, invoke):
                            with invoke() as real:
                                rows = read_trace(base, "right", real)
                                yield stream(self.header, *rows[:-1], audio(name), rows[-1], {"end": True})

                    yield AdditionalUnknownAudio()

            report = explore(profile, left, right, max_depth=3, max_edges=3,
                prepare_right_first=True, report_extra_actions=True, optional_event_domains=domains)
            self.assertEqual(report["status"], "diff", report)
            rows = {tuple(edge["path"]): edge for edge in report["results"]}
            missing = rows[("new_game",)]
            self.assertEqual(missing["action_window_status"], "diff", report)
            self.assertEqual(missing["first"]["event"], "entis.glyph_presence", report)
            self.assertEqual(missing["first"]["fields"], ["present"], report)
            self.assertEqual(missing["domain_coverage"]["entries"], [{"event": "fixture.audio_coverage",
                "left": "unverified", "right": "unverified"}], report)
            unknown = rows[("new_game", "advance")]
            self.assertEqual(unknown["action_window_status"], "not_run", report)
            self.assertEqual(unknown["domain_coverage"]["entries"], [{"event": "entis.glyph_coverage",
                "left": "unverified", "right": "observed"}], report)
            self.assertEqual(rows[("new_game", "advance", "advance")]["action_window_status"], "pass", report)
            settled, = [child for child in children if child.history == ["new_game", "advance", "advance"]]
            self.assertEqual(settled.proc.returncode, 0)
            settled.verify_retained_close()

    def test_named_path_glyph_schema_preserves_ordinary_story_receipts(self):
        from adapters.entis_port import (ENTIS_NAMED_MODAL_ADAPTER, _ENTIS_NAMED_PATH_GLYPH_EVENTS)
        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        tree = "e" * 40
        profile = load_profile(stream({"schema": 1, "id": "entis_named_path_glyph_story_generated",
            "left": {"adapter": "generated_native_story_wait", "fingerprint": "technical-path-glyph"},
            "right": {"adapter": ENTIS_NAMED_MODAL_ADAPTER, "fingerprint": tree},
            "events": _ENTIS_NAMED_PATH_GLYPH_EVENTS, "route": [{"expect": "scene.ready"}]}))
        with _stage_entis_fixture(self, "story-advance") as (project, game):
            with start_entis_authored_input_port(self.godot, profile, game, port_tree=tree,
                    project=project, named_modal=True) as port:
                for action in ("new_game", "advance", "advance"):
                    self.assertIn(action, port.observe()["enabled"])
                    with port.actions[action]() as wire:
                        rows = read_trace(profile, "right", wire)
                    self.assertEqual([r["fields"] for r in rows if r["event"] == "entis.glyph_presence"],
                                     [{"present": True}])
                    self.assertEqual([r["fields"] for r in rows if r["event"] == "entis.glyph_coverage"],
                                     [{"status": "observed"}])
                    self.assertFalse(any(r["event"] == "entis.command" for r in rows))
                    self.assertEqual(port.observe()["state"]["fields"]["scene"], "story_wait")

    def test_named_story_positive_count_comparison_preserves_ordinary_advance(self):
        from adapters.entis_port import (ENTIS_NAMED_MODAL_ADAPTER, _ENTIS_NAMED_GLYPH_EVENTS, _ENTIS_NAMED_PATH_GLYPH_EVENTS,
                                          _entis_named_modal_state, entis_glyph_rows)
        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        tree = "e" * 40
        story = _entis_named_modal_state({"scene": "story_wait", "modal_depth": 0, "modal_kind": "none"})
        for events in (_ENTIS_NAMED_GLYPH_EVENTS, _ENTIS_NAMED_PATH_GLYPH_EVENTS):
            profile = load_profile(stream({"schema": 1, "id": "entis_story_positive_count_compare",
                "left": {"adapter": "generated_native_story_wait", "fingerprint": "generated-glyph-contract"},
                "right": {"adapter": ENTIS_NAMED_MODAL_ADAPTER, "fingerprint": tree},
                "events": events, "route": [{"expect": "scene.ready"}]}))
            for variant in ("story-advance-positive-compare", "story-advance-direct-positive-compare"):
                with self.subTest(variant=variant, full_path=events is _ENTIS_NAMED_PATH_GLYPH_EVENTS), \
                        _stage_entis_fixture(self, variant) as (project, game):
                    with start_entis_authored_input_port(self.godot, profile, game,
                            port_tree=tree, project=project, named_modal=True) as port:
                        for action in ("new_game", "advance", "advance"):
                            self.assertIn(action, port.observe()["enabled"])
                            with port.actions[action]() as trace:
                                rows = read_trace(profile, "right", trace)
                            self.assertEqual(rows, [_accepted_action(action), *entis_glyph_rows(story, "present"), story])
                    port.verify_retained_close()

    def test_named_story_transparent_projection_preserves_real_input_not_fake_text(self):
        from adapters.entis_port import (ENTIS_NAMED_MODAL_ADAPTER, _ENTIS_NAMED_GLYPH_EVENTS,
                                          _entis_named_modal_state, entis_glyph_rows)
        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        tree = "e" * 40
        profile = load_profile(stream({"schema": 1, "id": "entis_named_story_glyph_transparent",
            "left": {"adapter": "generated_native_story_wait", "fingerprint": "generated-glyph-contract"},
            "right": {"adapter": ENTIS_NAMED_MODAL_ADAPTER, "fingerprint": tree},
            "events": _ENTIS_NAMED_GLYPH_EVENTS, "route": [{"expect": "scene.ready"}]}))
        story = _entis_named_modal_state({"scene": "story_wait", "modal_depth": 0, "modal_kind": "none"})
        with _stage_entis_fixture(self, "story-advance-glyph-transparent") as (project, game):
            with start_entis_authored_input_port(self.godot, profile, game,
                    port_tree=tree, project=project, named_modal=True) as port:
                for action in ("new_game", "advance", "advance"):
                    self.assertIn(action, port.observe()["enabled"])
                    with port.actions[action]() as trace:
                        rows = read_trace(profile, "right", trace)
                    self.assertEqual(rows, [_accepted_action(action), *entis_glyph_rows(story, "absent"), story])
            port.verify_retained_close()

    @staticmethod
    def _menu_ready(scene):
        return {"event": "entis.story_menu_ready", "t_us": 0,
                "fields": {"scene": scene, "modal_depth": int(scene == "story_config")}}

    def _menu_profile(self):
        from adapters.entis_port import ENTIS_STORY_CONFIG_ADAPTER, ENTIS_STORY_CONFIG_EVENTS

        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        return load_profile(stream({
            "schema": 1, "id": "entis_story_config_generated",
            "left": {"adapter": ENTIS_STORY_CONFIG_ADAPTER, "fingerprint": "d" * 40},
            "right": {"adapter": ENTIS_STORY_CONFIG_ADAPTER, "fingerprint": "d" * 40},
            "events": ENTIS_STORY_CONFIG_EVENTS, "route": [{"expect": "entis.story_menu_ready"}],
        }))

    def _menu_start(self, profile, project, game):
        from adapters.entis_port import start_entis_story_config_port

        return partial(start_entis_story_config_port, self.godot, profile, game,
                       port_tree=profile["right"]["fingerprint"], project=project)

    def _bgm_profile(self):
        from adapters.entis_port import ENTIS_STORY_BGM_ADAPTER, ENTIS_STORY_BGM_EVENTS

        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        return load_profile(stream({
            "schema": 1, "id": "entis_story_bgm_generated",
            "left": {"adapter": ENTIS_STORY_BGM_ADAPTER, "fingerprint": "b" * 40},
            "right": {"adapter": ENTIS_STORY_BGM_ADAPTER, "fingerprint": "b" * 40},
            "events": ENTIS_STORY_BGM_EVENTS, "route": [{"expect": "entis.story_menu_ready"}],
        }))

    def _bgm_start(self, profile, project, game):
        from adapters.entis_port import start_entis_story_bgm_port

        return partial(start_entis_story_bgm_port, self.godot, profile, game,
                       port_tree=profile["right"]["fingerprint"], project=project)

    def _story_scope_pair(self, profile, factory, healthy, candidate, names, edges):
        children = {"left": [], "right": []}

        @contextmanager
        def child(side, launch):
            with launch() as port:
                # Limit what this test may actuate, not what either actual
                # native observer discovers. Out-of-scope offers stay partial.
                port.actions = {name: callback for name, callback in port.actions.items() if name in names}
                self.assertFalse(port.observe()["catalog_complete"])
                children[side].append(port)
                yield port

        with _stage_entis_fixture(self, healthy) as (left_project, left_game), \
                _stage_entis_fixture(self, candidate) as (right_project, right_game):
            self.assertNotEqual(left_game, right_game)
            left = partial(child, "left", factory(profile, left_project, left_game))
            right = partial(child, "right", factory(profile, right_project, right_game))
            report = explore(profile, left, right, max_edges=edges, max_depth=3,
                             report_extra_actions=True, continuous=True)
        return report, children

    def test_story_bgm_reference_discovers_both_volume_changes_in_relocated_forms(self):
        profile = self._bgm_profile()
        levels = {"bgm_lower": 64, "bgm_raise": 192}
        prefix = ("new_game", "story_config")
        actions = {*prefix, *levels, "config"}
        report, children = self._story_scope_pair(profile, self._bgm_start, "story-config-bgm",
                                                  "story-config-bgm-relocated", actions, 5)
        self.assertEqual(report["status"], "not_run", report)
        rows = {edge["path"]: edge for edge in report["results"]}
        self.assertEqual(set(rows), {(), ("config",), prefix[:1], prefix, *(prefix + (a,) for a in levels)}, report)
        for path in set(rows) - {()}:
            self.assertEqual(rows[path]["action_window_status"], "pass", report)
        for ports in children.values():
            self.assertTrue(all(port._closed and port.proc.returncode == 0 for port in ports))
            # Independent known authored levels remain an oracle. Actual
            # agreeing ports that both applied the wrong gain must still fail.
            observed = {}
            for port in ports:
                if port.history and port.history[-1] in levels:
                    effect, settled = port.window_rows
                    self.assertEqual((effect["event"], settled), ("entis.bgm_applied", self._menu_ready("story_config")))
                    observed[port.history[-1]] = effect["fields"]["step"]
                if port.history == ["config"]:
                    self.assertEqual(port.state["fields"], {"scene": "front_modal", "modal_depth": 1})
            self.assertEqual(observed, levels)

    def test_story_bgm_settings_reach_the_settled_software_mix(self):
        godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        project = ROOT.parent.parent
        result = subprocess.run([str(godot), "--headless", "--audio-driver", "Dummy", "--path", str(project),
                                 "--script", "res://tests/test_entis_hosted_player.gd", "--",
                                 "--generated-entis-story-bgm-pcm"], cwd=project, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, timeout=45)
        self.assertEqual(result.returncode, 0, result.stdout.decode(errors="replace"))
        self.assertEqual(result.stdout.splitlines().count(
            b"PASS generated Entis BGM PCM: unchanged transport, 0.5x/1.5x gain, model-only 1.0x"), 1)
        self.assertNotIn(b"SCRIPT ERROR:", result.stdout)

    def test_story_bgm_rejects_ambiguous_disabled_and_nonconsuming_rails(self):
        profile = self._bgm_profile()
        for mutation in ("disabled", "ambiguous", "peek"):
            with self.subTest(mutation=mutation), _stage_entis_fixture(
                    self, "story-config-bgm-" + mutation) as (project, game):
                with self._bgm_start(profile, project, game)() as port:
                    for action in ("new_game", "story_config"):
                        with port.actions[action]():
                            pass
                    offer = port.observe()
                    self.assertEqual(offer["state"], self._menu_ready("story_config"))
                    self.assertFalse(offer["catalog_complete"])
                    self.assertFalse({"bgm_lower", "bgm_raise"}.intersection(offer["enabled"]))

    def test_story_bgm_refuses_thumb_only_model_only_and_restarted_audio(self):
        profile = self._bgm_profile()
        prefix = ("new_game", "story_config")
        for mutation in ("knob-only", "model-only", "restart"):
            with self.subTest(mutation=mutation):
                report, children = self._story_scope_pair(
                    profile, self._bgm_start, "story-config-bgm", "story-config-bgm-" + mutation,
                    {*prefix, "bgm_lower", "config"}, 4)
                self.assertEqual(report["status"], "not_run", report)
                rows = {edge["path"]: edge for edge in report["results"]}
                invalid = rows[prefix + ("bgm_lower",)]
                self.assertEqual((invalid["status"], invalid["first"]),
                                 ("not_run", {"kind": "explore_action_receipt", "side": "right"}), report)
                # The BGM modal has not proved Cancel at its initial poll.
                # Title's independent, ordinary native Config still settles.
                self.assertEqual(rows[("config",)]["action_window_status"], "pass", report)
                for side, ports in children.items():
                    pressed, = [port for port in ports if port.history == [*prefix, "bgm_lower"]]
                    if side == "left":
                        self.assertTrue(pressed._closed)
                        self.assertEqual(pressed.window_rows[0]["fields"], {"step": 64})
                    else:
                        self.assertFalse(pressed._closed)
                        self.assertNotEqual(pressed.proc.returncode, 0)
                    sibling, = [port for port in ports if port.history == ["config"]]
                    self.assertTrue(sibling._closed)
                    self.assertEqual(sibling.state["fields"], {"scene": "front_modal", "modal_depth": 1})

    def test_story_config_and_return_are_discovered_by_independent_ports(self):
        profile = self._menu_profile()
        ready = self._menu_ready
        report, _ = self._story_scope_pair(profile, self._menu_start, "story-config", "story-config",
                                           {"new_game", "story_config", "cancel_request"}, 3)
        self.assertEqual(report["status"], "not_run", report)  # Catalogs remain deliberately partial.
        self.assertEqual([entry["path"] for entry in report["results"]], [
            (), ("new_game",), ("new_game", "story_config"),
            ("new_game", "story_config", "cancel_request")], report)
        self.assertTrue(all(entry["action_window_status"] == "pass" for entry in report["results"][1:]), report)
        with _stage_entis_fixture(self, "story-config") as (project, game):
            with self._menu_start(profile, project, game)() as port:
                # Longer single-child regression, independent of the compare.
                for action, scene in (("new_game", "story_wait"), ("story_config", "story_config"),
                                      ("cancel_request", "story_wait"), ("story_config", "story_config"),
                                      ("cancel_request", "story_wait")):
                    with port.actions[action]() as receipt:
                        self.assertEqual(read_trace(profile, "right", receipt), [_accepted_action(action), ready(scene)])
                    offer = port.observe()
                    self.assertFalse(offer["catalog_complete"])
                    self.assertIn("cancel_request" if scene == "story_config" else "story_config", offer["enabled"])
            self.assertEqual(port.proc.returncode, 0)

    def test_story_config_offer_needs_typed_local_poll_and_enabled_control(self):
        profile = self._menu_profile()
        for mode in ("no-poll", "untyped", "foreign", "disabled"):
            with self.subTest(mode=mode), _stage_entis_fixture(self, "story-config-" + mode) as (project, game):
                with self._menu_start(profile, project, game)() as port:
                    with port.actions["new_game"]() as receipt:
                        self.assertEqual(read_trace(profile, "right", receipt),
                                         [_accepted_action("new_game"), self._menu_ready("story_wait")])
                    self.assertEqual(port.observe()["enabled"], ["advance"])
                self.assertEqual(port.proc.returncode, 0)

    def test_story_config_refuses_unconsumed_wrong_or_leftover_modal(self):
        profile = self._menu_profile()
        for mode in ("flush", "wrong-page", "no-cancel", "still-open", "residual"):
            with self.subTest(mode=mode), _stage_entis_fixture(self, "story-config-" + mode) as (project, game):
                with self._menu_start(profile, project, game)() as port:
                    with port.actions["new_game"]():
                        pass
                    self.assertIn("story_config", port.observe()["enabled"])
                    if mode in ("flush", "wrong-page"):
                        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), port.actions["story_config"]():
                            self.fail("unconsumed or wrong modal supplied a settled action")
                        continue
                    with port.actions["story_config"]() as receipt:
                        self.assertEqual(read_trace(profile, "right", receipt), [
                            _accepted_action("story_config"), self._menu_ready("story_config")])
                    if mode == "no-cancel":
                        self.assertEqual(port.observe()["enabled"], [])
                    else:
                        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), port.actions["cancel_request"]():
                            self.fail("a scoped Escape without the retired modal reached Story")

    def test_extended_owned_story_walk_passes_step_eight_and_closes(self):
        import compare_entis_owned as owned

        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        with _stage_entis_fixture(self, "story-advance") as (_project, game), \
                patch.object(owned, "_import_owned_port", return_value=None):
            report, rc = owned._port_input_only(game, self.godot, game.parent, "e" * 40,
                                                 extended_continuation=True)
        self.assertEqual((report["original"], report["status"], rc), ("not_run", "not_run", 3), report)
        self.assertEqual(report["right"], {"status": "observed", "catalog_complete": False,
                         "frontier": "action_limit", "verified_steps": 16, "verified_new_game": 1,
                         "verified_story_advances": 10, "max_modal_depth": 2}, report)

    def test_advance_binds_real_query_and_new_wait(self):
        import compare_entis_owned as owned

        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        for layout in ("story-advance", "story-advance-direct", "story-advance-direct-global",
                       "story-advance-direct-foreign", "story-advance-window-global",
                       "story-advance-window-foreign", "story-advance-ambiguous",
                       "story-advance-mouse", "story-advance-no-output"):
            with self.subTest(layout=layout), _stage_entis_fixture(self, layout) as (project, game), \
                    patch.object(owned, "_import_owned_port", return_value=None):
                report, rc = owned._port_input_only(game, self.godot, game.parent, "e" * 40)
                if layout == "story-advance-no-output":
                    self.assertEqual((report["original"], rc), ("not_run", 2), report)
                    self.assertNotIn("verified_story_advances", str(report))
                    continue
                self.assertEqual((report["original"], rc), ("not_run", 3), report)
                right = report["right"]
                self.assertEqual(right["verified_new_game"], 1, report)
                if layout in ("story-advance", "story-advance-direct", "story-advance-direct-global",
                              "story-advance-window-global", "story-advance-window-foreign"):
                    self.assertEqual(right["verified_story_advances"], 2, report)
                    self.assertEqual(right["frontier"], "action_limit", report)
                    self.assertEqual(right["verified_steps"], 8, report)
                else:
                    self.assertNotIn("verified_story_advances", right)
                    self.assertEqual(right["frontier"], "actions_unverified", report)
                    expected = {"story-advance-ambiguous": "keyboard_mapping_ambiguous",
                                "story-advance-mouse": "no_keyboard_mapping",
                                "story-advance-direct-foreign": "filter_window_mismatch"}[layout]
                    self.assertEqual(right["story_frontier"], expected, report)

    def test_title_quarantines_ambiguous_aliases_without_losing_disjoint_successors(self):
        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        tree = "e" * 40  # One owned runtime, two independent generated file sets.
        identity = {"adapter": ENTIS_INPUT_ADAPTER, "fingerprint": tree}
        profile = {**_entis_generated_profile(), "left": identity, "right": identity,
                   "events": {"scene.ready": {"fields": {"scene": "str", "modal_depth": "int"}},
                              "action.accepted": {"fields": {"name": "str"}}}}
        incomplete = {side: {"kind": "action_catalog_incomplete", "side": side} for side in ("left", "right")}

        @contextmanager
        def authored(project, game, offers, children, story):
            with start_entis_authored_input_port(self.godot, profile, game, port_tree=tree, project=project,
                                                 story_successor=story) as child:
                view = child.observe()
                self.assertEqual((view["enabled"], view["catalog_complete"]), (offers, False))
                children.append(child)
                yield child

        for overlap in (False, True):
            with self.subTest(overlap=overlap):
                healthy = "story" if overlap else "both"
                layout = "story-title-duplicate-overlap" if overlap else "story-title-duplicate"
                # Both sides independently read their own live native form.
                # The expected offers are an oracle, not an input sequence.
                reference = ["config", "continue", "new_game"] if overlap else ["config", "continue"]
                observed = "new_game" if overlap else "continue"
                left_children, right_children = [], []
                with _stage_entis_fixture(self, healthy) as (left_project, left_game), \
                        _stage_entis_fixture(self, layout) as (right_project, right_game):
                    self.assertNotEqual(left_game, right_game)
                    left = partial(authored, left_project, left_game, reference, left_children, overlap)
                    right = partial(authored, right_project, right_game, [observed], right_children, overlap)
                    report = explore(profile, left, right, max_depth=1, max_edges=len(reference),
                                     report_extra_actions=True)
                rows = {r["path"]: r for r in report["results"]}
                self.assertEqual(report["status"], "not_run", report)
                self.assertEqual(rows[()]["first"], incomplete["left"], report)
                self.assertEqual(rows[(observed,)]["action_window_status"], "pass", report)
                self.assertEqual(set(rows), {(), *((name,) for name in reference)}, report)
                for name in set(reference) - {observed}:
                    self.assertEqual(rows[(name,)],
                                     {"path": (name,), "status": "not_run", "first": incomplete["right"]}, report)
                destination = {"scene": "story_wait", "modal_depth": 0} if overlap else {
                    "scene": "front_modal", "modal_depth": 1}
                for children in (left_children, right_children):
                    self.assertEqual([c.proc.returncode for c in children], [0] * len(children))
                    self.assertEqual([action for c in children for action in c.history], [observed])
                    self.assertEqual([c.state["fields"] for c in children if c.history], [destination])

    def test_actual_start_proves_only_the_current_projected_story_wait(self):
        import compare_entis_owned as owned

        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        for layout in ("story", "story-unready", "story-foreign"):
            with self.subTest(layout=layout), _stage_entis_fixture(self, layout) as (project, game), \
                    patch.object(owned, "_import_owned_port", return_value=None):
                report, rc = owned._port_input_only(game, self.godot, game.parent, "e" * 40)
                self.assertEqual(report["original"], "not_run")
                if layout == "story":
                    self.assertEqual(rc, 3, report)
                    self.assertEqual(report["right"],
                        {"status": "observed", "catalog_complete": False, "verified_steps": 6,
                         "max_modal_depth": 2, "frontier": "actions_unverified", "verified_new_game": 1,
                         "story_frontier": "window_filter_unbound"}, report)
                else:
                    self.assertEqual(rc, 2, report)
                    self.assertEqual(report["right"], {"status": "incomplete", "catalog_complete": False})
                    self.assertNotIn("verified_new_game", str(report))


class GeneratedTitleDiagnosticTests(unittest.TestCase):
    def test_offer_deadline_launch_io_and_unclassified_close_stay_distinct(self):
        cases = [
            ("port_spawn", OSError("opaque path"), "launch", "io"),
            ("port_offer", Empty("opaque queue"), "offer", "deadline"),
            ("port_close", Refused("opaque wire"), "close", "unresolved"),
        ]
        port = SimpleNamespace(header={}, observe=lambda: {}, actions={})
        for label, error, stage, reason in cases:
            with self.subTest(stage=stage):
                @contextmanager
                def launch(progress):
                    if label == "port_close":
                        progress("port_offer")
                        progress("port_offer_ready")
                        yield port
                    progress(label)
                    if isinstance(error, Empty):
                        raise Refused("opaque receive") from error
                    raise error
                diagnostics = []
                with self.assertRaises((Refused, OSError)), _diagnose_generated_title_attempt(launch, diagnostics):
                    pass
                failure, = diagnostics[0]["refusals"]
                self.assertEqual((failure["stage"], failure["reason"]), (stage, reason))
                self.assertGreaterEqual(failure["elapsed_250ms"], 0)
                self.assertNotIn("opaque", repr(diagnostics))

    def test_wrapped_action_preserves_receipt_and_original_callback(self):
        rows = object()
        calls = []

        @contextmanager
        def act():
            calls.append("config")
            yield rows

        port = SimpleNamespace(header={}, observe=lambda: {}, actions={"config": act})

        @contextmanager
        def launch(progress):
            progress("port_offer")
            progress("port_offer_ready")
            yield port
            progress("port_close")

        audit = []
        with _diagnose_generated_title_attempt(launch, audit) as tracked:
            with self.assertRaises(Refused), tracked.actions["config"]() as observed:
                self.assertIs(observed, rows)
                raise Refused("opaque action")
            self.assertIs(port.actions["config"], act)
            self.assertIs(tracked.observe, port.observe)
        self.assertEqual(audit[0]["stages"], ["launch", "offer", "ready", "action", "close"])
        failure, = audit[0]["refusals"]
        self.assertEqual((failure["stage"], failure["reason"]), ("action", "unresolved"))
        self.assertNotIn("opaque", repr(audit))
        self.assertEqual(calls, ["config"])


class GeneratedTitleFramingTests(unittest.TestCase):
    def test_parked_title_offer_is_not_ready_after_exit_eof_or_unsolicited_packet(self):
        nonce = "a" * 32
        for fault in ("live", "exit", "eof", "traffic", "spent"):
            with self.subTest(fault=fault), patch.object(TitlePort, "_read_pipe", lambda _: None):
                proc = SimpleNamespace(poll=lambda: 2 if fault == "exit" else None)
                port = TitlePort(proc, _HY_CHANNEL, nonce, {}, None)
                port.output.put(json.dumps({"nonce": nonce, "kind": "offer", "enabled": ["start"]}).encode())
                port.read_offer()
                if fault in ("eof", "traffic"):
                    port.output.put(None if fault == "eof" else b"unsolicited")
                port.sent = fault == "spent"
                if fault == "live":
                    self.assertEqual(port.observe()["enabled"], ["start"])
                    self.assertFalse(port.sent)
                else:
                    with self.assertRaisesRegex(Refused, "^explore_view$"):
                        port.observe()
                port.reader.join(timeout=_CHANNEL_TIMEOUT)

    def test_foreign_unknown_and_incomplete_replies_never_attest(self):
        nonce = "a" * 32
        reply = {"nonce": nonce, "kind": "action", "accepted": "start", "scene": "story_wait"}
        offer = {"nonce": nonce, "kind": "offer", "enabled": ["start"]}
        def pack(prefix, row):
            return prefix + json.dumps(row).encode() + b"\n"
        pre = pack(_HY_CHANNEL.prefix, offer)
        valid = pack(_HY_CHANNEL.prefix, reply)
        rejects = (
            pack(_ENTIS_CHANNEL.prefix, reply),
            pack(b"HY_TITLE_CHANNEL_V2 ", reply),
            pack(_HY_CHANNEL.prefix, {**reply, "kind": "unknown"}),
            pack(_HY_CHANNEL.prefix, {**reply, "scene": "load"}),
            valid + valid,
            valid + b"SCRIPT ERROR: generated failure after response\n",
            b"",
        )
        for i, tail in enumerate(rejects):
            with self.subTest(case=i):
                proc = SimpleNamespace(stdin=io.BytesIO(), stdout=io.BytesIO(pre + tail), wait=lambda timeout: 0)
                received = []
                port = TitlePort(proc, _HY_CHANNEL, nonce, {}, received)
                port.read_offer()
                with self.assertRaises(Refused), port.actions["start"]():
                    self.fail("Unverified packet was accepted")
                port.reader.join(timeout=_CHANNEL_TIMEOUT)
                self.assertEqual(received, [])


    def test_successor_catalog_is_optional_on_a_closed_authored_entis_action_only(self):
        nonce = "a" * 32
        profile = _entis_generated_profile()
        header = _channel_header(profile, "right")
        offer = {"nonce": nonce, "kind": "offer", "enabled": ["config"]}
        reply = {"nonce": nonce, "kind": "action", "accepted": "config", "scene": "config"}

        def pack(channel, row):
            return channel.prefix + json.dumps(row).encode() + b"\n"

        def make_port(channel, transcript, wait_status=0):
            proc = SimpleNamespace(stdin=io.BytesIO(), stdout=io.BytesIO(transcript),
                                   wait=lambda timeout: wait_status)
            return TitlePort(proc, channel, nonce, header, [])

        observed = dict(reply, successor_catalog="observed")
        unverified = dict(reply, successor_catalog="unverified")
        pre = pack(_ENTIS_AUTHORED, offer)
        for packet, expected in ((reply, None), (observed, "observed"), (unverified, "unverified")):
            with self.subTest(accepted=expected):
                port = make_port(_ENTIS_AUTHORED, pre + pack(_ENTIS_AUTHORED, packet))
                port.read_offer()
                self.assertIsNone(port.successor_catalog)
                with port.actions["config"]() as window:
                    self.assertEqual(read_trace(profile, "right", window),
                                     [_accepted_action("config"), _scene_state("config")])
                self.assertEqual(port.successor_catalog, expected)
                self.assertEqual(port.observe(), {"state": _scene_state("config"), "enabled": [], "terminal": True})
                port.reader.join(_CHANNEL_TIMEOUT)

        good = pack(_ENTIS_AUTHORED, observed)
        for tail, code in (
                (pack(_ENTIS_AUTHORED, dict(reply, successor_catalog=True)), 0),
                (pack(_ENTIS_AUTHORED, dict(reply, successor_catalog={"commands": ["not allowed"]})), 0),
                (pack(_ENTIS_AUTHORED, dict(reply, successor_catalog="not allowed")), 0),
                (pack(_ENTIS_AUTHORED, dict(observed, commands=["not allowed"])), 0),
                (pack(_ENTIS_AUTHORED, dict(observed, nonce="b" * 32)), 0),
                (pack(_ENTIS_AUTHORED, dict(observed, accepted="continue")), 0),
                (good[:-2] + b',"successor_catalog":"unverified"}\n', 0),
                (good[:-1], 0),
                (good + good, 0),
                (good + b"SCRIPT ERROR: late failure\n", 0),
                (good, 2)):
            with self.subTest(rejected=tail, exit=code):
                port = make_port(_ENTIS_AUTHORED, pre + tail, code)
                port.read_offer()
                with self.assertRaises(Refused), port.actions["config"]():
                    self.fail("Invalid catalogue receipt accepted")
                self.assertIsNone(port.successor_catalog)
                self.assertEqual(port.accepts, [])
                port.reader.join(_CHANNEL_TIMEOUT)

        # The same marker is an error on a legacy generated Entis action,
        # on Hy, on an offer, or on an explicitly closed no-action response.
        legacy = dict(observed, after_us=0)
        hy = dict(observed, accepted="start", scene="story_wait")
        for channel, offer_row, action, packet in (
                (_ENTIS_CHANNEL, offer, "config", legacy),
                (_HY_CHANNEL, dict(offer, enabled=["start"]), "start", hy),
                (_ENTIS_AUTHORED, dict(offer, successor_catalog="observed"), None, None),
                (_ENTIS_AUTHORED, offer, None, {"kind": "closed", "nonce": nonce, "successor_catalog": "observed"})):
            with self.subTest(channel=channel.flag, packet=packet):
                port = make_port(channel, pack(channel, offer_row) + (pack(channel, packet) if packet else b""))
                if packet is None:
                    with self.assertRaises(Refused):
                        port.read_offer()
                else:
                    port.read_offer()
                    with self.assertRaises(Refused):
                        if action is None:
                            port.close()
                        else:
                            with port.actions[action]():
                                self.fail("Catalog escaped the authored Entis action")
                self.assertIsNone(port.successor_catalog)
                port.reader.join(_CHANNEL_TIMEOUT)

    def test_entis_refusals_need_exact_phase_nonce_and_owned_exit(self):
        child = r"""
import json, sys
prefix, nonce, phase, reason, case = sys.argv[1:]

def send(row):
    print(prefix + json.dumps(row), flush=True)

if phase == 'action':
    send({'kind':'offer', 'enabled':['config'], 'nonce':nonce})
    assert sys.stdin.buffer.read() == (nonce + ':C').encode()
row = {'kind':'refused', 'nonce':nonce, 'reason':reason}
if case == 'wrong_nonce':
    row['nonce'] = '0' * 32
if case == 'extra_field':
    row['path'] = 'private/path'
if case == 'duplicate_key':
    print(prefix + json.dumps(row)[:-1] + ',"reason":"port_game_boot_unverified"}', flush=True)
else:
    send(row)
if case == 'extra_row':
    send(row)
if case == 'late_error':
    print('SCRIPT ERROR: private child diagnostics', flush=True)
sys.exit(0 if case == 'wrong_exit' else 2)
"""
        cases = (
            ("offer", "port_game_boot_unverified", "closed", "port_game_boot_unverified"),
            ("offer", "port_title_owner_unverified", "closed", "port_title_owner_unverified"),
            ("offer", "port_title_targets_unavailable", "closed", "port_title_targets_unavailable"),
            ("action", "port_title_owner_unverified", "closed", None),
            ("action", "port_consume_output_unverified", "closed", "port_consume_output_unverified"),
            ("action", "port_ready_unverified", "closed", "port_ready_unverified"),
            ("offer", "port_consume_output_unverified", "closed", None),
            ("action", "port_codec_not_loaded", "closed", None),
            ("offer", "private/path", "closed", None),
            ("offer", "port_game_boot_unverified", "wrong_nonce", None),
            ("action", "port_consume_output_unverified", "extra_field", None),
            ("offer", "port_game_boot_unverified", "duplicate_key", None),
            ("offer", "port_game_boot_unverified", "extra_row", "port_child_exit_unverified"),
            ("action", "port_consume_output_unverified", "late_error", "port_child_exit_unverified"),
            ("action", "port_consume_output_unverified", "wrong_exit", "port_child_exit_unverified"),
        )
        nonce = "a" * 32
        for phase, reason, case, classified in cases:
            with self.subTest(phase=phase, reason=reason, case=case), subprocess.Popen(
                    [sys.executable, "-c", child, _ENTIS_AUTHORED.prefix.decode(), nonce, phase, reason, case],
                    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as proc:
                acceptances = []
                port = TitlePort(proc, _ENTIS_AUTHORED, nonce, {}, acceptances)
                if phase == "action":
                    port.read_offer()
                with self.assertRaises(Refused) as refused:
                    if phase == "offer":
                        port.read_offer()
                    else:
                        with port.actions["config"]():
                            self.fail("Unverified action was accepted")
                proc.wait(timeout=5)
                self.assertEqual(acceptances, [])
                if classified is None:
                    self.assertNotIsInstance(refused.exception, TitlePortFailure)
                else:
                    self.assertIsInstance(refused.exception, TitlePortFailure)
                    self.assertEqual(str(refused.exception), classified)
                self.assertNotIn("private", str(refused.exception))


def _hy_generated_profile():
    # A distinct local build/profile, not Entis's scene map or original SR.
    doc = {"schema": 1, "id": "hy_generated_owned_port",
           "left": {"adapter": "hy_reference_fixture", "fingerprint": "reference-title-v1"},
           "right": {"adapter": "hy_port_fixture", "fingerprint": "generated-dfm-sr01-v1"},
           "events": {"scene.ready": {"fields": {"scene": "str"}},
                      "action.accepted": {"fields": {"name": "str"}}},
           "route": [{"expect": "scene.ready"}]}
    return load_profile(stream(doc))


@contextmanager
def _stage_hy_fixture(self, *, authored_read=False, story=None, rhythm=None, album=None, system=None):
    project = ROOT.parent.parent
    with tempfile.TemporaryDirectory(prefix="urgal-hy-authored-fixture-") as workspace:
        folder = Path(workspace).resolve(strict=True)
        modes = (["--generated-authored-read"] if authored_read else [f"--generated-story-{story}"] if story
                 else [f"--generated-system-{system}"] if system
                 else ([f"--generated-rhythm-{rhythm}"] if rhythm else [])
                 + ([f"--generated-album-{album}"] if album else []))
        prep = subprocess.run(
            [str(self.godot), "--headless", "--audio-driver", "Dummy", "--path", str(project), "--script",
             "res://" + _HY_CHANNEL.script, "--", "--stage-generated-hy-title-fixture", folder.as_posix(), *modes],
            cwd=project, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=20)
        self.assertTrue(len(prep.stdout) <= 8192 and prep.returncode == 0
                        and prep.stdout.splitlines().count(b"HY_GENERATED_TITLE_FIXTURE=READY") == 1
                        and b"SCRIPT ERROR:" not in prep.stdout and b"Parse Error:" not in prep.stdout,
                        "Generated game directory was not staged")
        yield project, folder / "game"


class HyPointerCatalogContractTests(unittest.TestCase):
    def test_role_receipts_refuse_identity_or_unknown_rows_and_preserve_orthogonal_coverage(self):
        from adapters.hy_port import hy_audio_window_rows
        starts=[{"channel":"voice","phase":"before"},{"channel":"se","phase":"after"}]
        packet={"status":"unverified","roles":{"status":"observed","starts":starts}}
        rows=hy_audio_window_rows(packet,True)
        self.assertEqual(rows[0]["fields"],{"status":"unverified"})
        self.assertEqual([r["fields"] for r in rows if r["event"]=="hy.audio.role_started"],starts)
        self.assertEqual(rows[-2]["fields"],{"status":"observed"})
        self.assertEqual(rows[-1]["fields"],{"status":"unverified"})
        empty=hy_audio_window_rows({"status":"observed","starts":[],"roles":{"status":"observed","starts":[]}},True)
        self.assertEqual(empty[-1]["fields"],{"status":"observed"})
        unknown=hy_audio_window_rows({"status":"observed","starts":[],"roles":{"status":"unverified"}},True)
        self.assertEqual(unknown[-2]["fields"],{"status":"unverified"})
        self.assertEqual(unknown[-1]["fields"],{"status":"unverified"})
        for role in ({"status":"unverified","starts":starts},
                     {"status":"observed","starts":[dict(starts[0],source="unverified")]},
                     {"status":"observed","starts":starts[::-1]},
                     {"status":"observed","starts":[{"channel":"environment","phase":"before"}]},
                     {"status":"observed","starts":starts*49},None):
            with self.subTest(role=role), self.assertRaises(Refused):
                hy_audio_window_rows({"status":"unverified","roles":role},True)
        with self.assertRaises(Refused):
            hy_audio_window_rows(packet)
        with self.assertRaises(Refused):
            hy_audio_window_rows({"status":"unverified"},True)

    def test_current_menu_bgm_domain_does_not_fabricate_stopped_or_start_rows(self):
        from adapters.hy_port import hy_audio_window_rows
        base={"status":"observed","starts":[],"roles":{"status":"observed","starts":[]}}
        for packet,scene,expected,status in (
                ({"status":"observed","playing":True},"title","playing","observed"),
                ({"status":"observed","playing":False},"config","stopped","observed"),
                ({"status":"unverified"},"album",None,"unverified"),
                ({"status":"not_applicable"},"story_wait","not_applicable","observed")):
            rows=hy_audio_window_rows({**base,"bgm_current":packet},True,True,scene)
            self.assertEqual([r["fields"]["state"] for r in rows if r["event"]=="hy.audio.bgm_current"],
                             [] if expected is None else [expected])
            self.assertEqual(next(r["fields"] for r in rows if r["event"]=="hy.audio.bgm_current_coverage"),{"status":status})
            self.assertEqual(next(r["fields"] for r in rows if r["event"]=="hy.audio.role_identity_coverage"),{"status":"observed"})
            self.assertFalse(any(r["event"]=="hy.audio.started" for r in rows))
        for packet,scene in (({"status":"observed","playing":1},"title"),
                             ({"status":"observed","playing":True,"source":"bad"},"title"),
                             ({"status":"unverified","playing":False},"title"),
                             ({"status":"not_applicable"},"title"),
                             ({"status":"observed","playing":False},"story_wait"),
                             ({"status":"unverified"},"story_wait"),
                             ({"status":"observed","playing":True},None),
                             ({"status":"unverified"},[])):
            with self.subTest(packet=packet,scene=scene),self.assertRaises(Refused):
                hy_audio_window_rows({**base,"bgm_current":packet},True,True,scene)
        with self.assertRaises(Refused):
            hy_audio_window_rows({**base,"bgm_current":{"status":"unverified"}},True)
        with self.assertRaises(Refused):
            hy_audio_window_rows(base,True,True,"title")

    def test_raw_identity_map_only_canonical_current_ordinals(self):
        from adapters.hy_port import HyControlIdentityPort
        port = object.__new__(HyControlIdentityPort)
        state = {"fields": {"scene": "config"}}
        self.assertEqual(port._admit_codes(state, ["tconfigmenu.bgmvbtnl", "tconfigmenu.voicevbtnr"]),
                         {"tconfigmenu.bgmvbtnl": b"@00", "tconfigmenu.voicevbtnr": b"@01"})
        for names in (["tconfigmenu.voicevbtnr", "tconfigmenu.bgmvbtnl"],
                      ["tconfigmenu.bgmvbtnl"] * 2, ["ttitlemenu.btnconfig"],
                      ["tconfigmenu.BGMVBtnL"], ["tconfigmenu.bgmvbtnl.extra"], ["tconfigmenu." + "a" * 64],
                      ["tconfigmenu.x%02d" % i for i in range(97)], ["cfg_slider_bgm_vol"]):
            with self.subTest(names=names), self.assertRaises(Refused):
                port._admit_codes(state, names)
        story = {"fields": {"scene":"story_wait","selection":"none"}}
        self.assertEqual(port._admit_codes(story, []), {})
        self.assertEqual(port._admit_codes(story, ["advance"]), {"advance":b"@00"})
        for names in (["tsubwinunit.meswinmousedown"],["advance","advance"],["ttitlemenu.btnstart","advance"]):
            with self.assertRaises(Refused):
                port._admit_codes(story,names)
        with self.assertRaises(Refused):
            port._admit_codes(state,["advance"])

    def test_raw_control_drag_accepts_only_typed_value_window(self):
        from adapters.hy_port import _control_drag_row
        name = "tconfigmenu.speedslider"
        valid = dict(kind="drag", before=37, down=75, move=25, maximum=100, inverse=True)
        self.assertEqual(_control_drag_row(name, {"kind": "ordinary"}), ())
        self.assertEqual(_control_drag_row(name, valid)[0]["fields"],
                         dict(name=name, before=37, down=75, move=25, maximum=100, inverse=True))
        # A real observed stationary or reversed stored value is a difference,
        # not a malformed receipt or a value guessed from the requested x.
        self.assertEqual(_control_drag_row(name, {**valid, "move": 75})[0]["fields"]["move"], 75)
        self.assertEqual(_control_drag_row(name, {**valid, "move": 95})[0]["fields"]["move"], 95)
        for defect in ({"down": 101}, {"maximum": 101}, {"inverse": 1},
                       {"before": True}, {"move": -1}, {"unexpected": 0}, {"kind": "unknown"}):
            with self.subTest(defect=defect), self.assertRaises(Refused):
                _control_drag_row(name, {**valid, **defect})

    def test_config_value_rows_preserve_missing_and_renamed_fields_as_unverified(self):
        from adapters.hy_port import _config_value_rows, _config_value_vector
        valid = {"name": "tconfigmenu.bgmvslider", "value": 37, "maximum": 100, "inverse": False}
        rows = _config_value_rows("before", [valid])
        self.assertEqual(len(rows), 9)
        self.assertEqual(sum(r["fields"]["value"] == "unverified" for r in rows), 8)
        known = next(r["fields"] for r in rows if r["fields"]["name"] == valid["name"])
        self.assertEqual(known, {"name": valid["name"], "phase": "before", "value": "37",
                                 "maximum": "100", "inverse": "no"})
        renamed = _config_value_rows("after", [{**valid, "name": "tconfigmenu.renamedgain"}])
        self.assertTrue(all(r["fields"]["value"] == "unverified" for r in renamed))
        for value in ([valid, valid], [{**valid, "value": 101}], [{**valid, "value": True}],
                      [{**valid, "maximum": 999}], [{**valid, "inverse": 1}],
                      [{**valid, "name": "ttitlemenu.btnconfig"}], [{**valid, "unknown": 1}]):
            with self.subTest(value=value), self.assertRaises(Refused):
                _config_value_vector(value)

    def test_system_save_scope_only_adds_two_standard_files(self):
        from adapters.hy_port import _verify_hy_pointer_saves
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            install = root / ("symphonic_rain-" + "a" * 32)
            install.mkdir()
            for name in ("SRConfig.json", "SR.ini"):
                (install / name).write_bytes(b"generated-only")
            with self.assertRaisesRegex(Refused, "^owned_save_scope$"):
                _verify_hy_pointer_saves(root)
            _verify_hy_pointer_saves(root, system_menus=True)
            (install / "unexpected.sav").write_bytes(b"generated-only")
            with self.assertRaisesRegex(Refused, "^owned_save_scope$"):
                _verify_hy_pointer_saves(root, system_menus=True)

    def test_mixed_catalog_cannot_start_timing_or_rhythm_measurement_lanes(self):
        from adapters import hy_port

        profile = {"events": hy_port._HY_POINTER_EVENTS}
        for incompatible in ({"diagnostic": False}, {"acceptance_timing": True}, {"dialogue_timing": True},
                             {"dialogue_timing": True, "extended_continuation": True},
                             {"rhythm_window": True}, {"natural_window": True}):
            with self.subTest(incompatible=incompatible), \
                    patch.object(hy_port, "_prepared_authored_port", return_value=(None, None, None, {})), \
                    patch.object(hy_port, "start_owned_port") as launch:
                options = {"diagnostic": True, "album_entry": True, "rhythm_entry": True, **incompatible}
                with self.assertRaisesRegex(Refused, "^explore_state$"):
                    start_hy_authored_pointer_port(None, profile, None, port_tree="c" * 40, **options)
                launch.assert_not_called()

    def test_raw_audio_projection_admits_only_explicit_complete_start_rows(self):
        from adapters import hy_port
        import hy_title_explore as original
        profile=original.title_profile("c"*40,control_identity=True,audio_starts=True)
        with patch.object(hy_port,"_prepared_authored_port") as prepare:
            for supplied, flag in ((profile,False),(original.title_profile("c"*40,control_identity=True),True)):
                with self.assertRaises(Refused):
                    hy_port.start_hy_authored_control_identity_port(None,supplied,None,port_tree="c"*40,
                        dfm_source_sha="a"*64,audio_starts=flag)
            prepare.assert_not_called()
        row={"channel":"ui_se","source":"syssefixture","phase":"before"}
        self.assertEqual(hy_port.hy_audio_start_rows([]),())
        self.assertEqual(hy_port.hy_audio_window_rows({"status":"unverified"}),
                         ({"event":"hy.audio.coverage","t_us":0,"fields":{"status":"unverified"}},))
        with self.assertRaisesRegex(Refused,"^explore_media_coverage$"):
            hy_port.hy_audio_window_rows({"status":"incomplete"})
        with self.assertRaises(Refused):
            hy_port.hy_audio_window_rows({"status":"unverified","starts":[row]})
        for rows in ([{**row,"source":"song_sr01","channel":"bgm"}], [{**row,"phase":"after"},row],
                     [{**row,"source":"unsafe/path"}], [row]*97):
            with self.assertRaisesRegex(Refused,"^explore_action_receipt$"):
                hy_port.hy_audio_start_rows(rows)

    def test_action_events_require_explicit_matching_scope_and_closed_packet(self):
        from adapters import hy_port
        import hy_title_explore as original

        for control in (False, True):
            extended = {**original.title_profile("c" * 40, control_catalog=control), "events": hy_port._HY_ACTION_EVENTS}
            with patch.object(original, "verified_runtime") as verify, patch.object(original, "owned_hy_child") as launch:
                with self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
                    factory = (original.start_hy_original_control("generated", extended, lambda _: None) if control
                               else original.start_hy_original_title("generated", extended, {}, lambda _: None))
                    with factory:
                        self.fail("No matching native media projection was admitted")
                verify.assert_not_called()
                launch.assert_not_called()

        with patch.object(hy_port, "_prepared_authored_port", return_value=(None, None, None, {})), \
                patch.object(hy_port, "start_owned_port") as launch:
            for events, enabled in ((hy_port._HY_POINTER_EVENTS, True), (hy_port._HY_ACTION_EVENTS, False)):
                with self.assertRaisesRegex(Refused, "^explore_state$"):
                    start_hy_authored_pointer_port(None, {"events": events}, None, port_tree="c" * 40,
                        diagnostic=True, album_entry=True, rhythm_entry=True, action_events=enabled)
            launch.assert_not_called()
        state = hy_port._hy_pointer_state({"scene": "title"})
        packet = {"status": "observed", "settled_us": 30, "events": [
            {"event": "hy.audio.bgm_slot", "t_us": 0, "fields": {"phase": "before", "source": "none"}},
            {"event": "hy.frame.cpu", "t_us": 20, "fields": {"width": 640, "height": 480, "sha256": "a" * 64}},
            {"event": "hy.audio.bgm_slot", "t_us": 30, "fields": {"phase": "after", "source": "none"}},
        ]}
        self.assertEqual(hy_port._hy_action_event_rows(state, packet)[-1], {**state, "t_us": 30})
        with self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
            hy_port._hy_action_event_rows(state, {"status": "incomplete"})
        for event, fields, stamp in (("hy.transition.motion", {"kind": "page"}, 10),
                ("hy.audio.started", {"phase": "before", "channel": "ui_se", "source": "sysserain03"}, 10),
                ("hy.audio.started", {"phase": "after", "channel": "ui_se", "source": "arbitrary/path"}, 10),
                ("hy.frame.cpu", {"width": 640, "height": 480, "sha256": "a" * 64}, 10)):
            with self.subTest(event=event, fields=fields), self.assertRaises(Refused):
                hy_port._hy_action_event_rows(state, {**packet, "events": [packet["events"][0],
                    {"event": event, "fields": fields, "t_us": stamp}, *packet["events"][1:]]})


@unittest.skipUnless(_CHANNEL_GODOT, "opt-in generated Godot channel")
class HyGeneratedPortChannelTests(unittest.TestCase):
    def test_new_hy_album_page_scope_precedes_an_already_seen_title_context(self):
        from hashlib import sha256
        from adapters.hy_port import start_hy_authored_control_identity_port
        from test_hy_title_explore import GeneratedControlRPC
        import hy_title_explore as hy

        self.godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        profile = hy.title_profile("1" * 40, control_identity=True)
        title, album1, album2 = ("title", "none"), ("album", "page_1"), ("album", "page_2")
        song = ("song_select", "SR01")
        album, free_play = "ttitlemenu.btnalbum", "ttitlemenu.btnfreeplay"
        album_exit, page_two, free_exit = "talbummenu.exitbtn", "talbummenu.pagebtn2", "tsongselectmenu.btnexit"
        offers = {title: {album: album1, free_play: song}, album1: {album_exit: title, page_two: album2},
                  album2: {album_exit: title}, song: {free_exit: title}}
        children = []

        @contextmanager
        def left():
            rpc = GeneratedControlRPC(offers)
            with patch.object(hy, "foreground_owned_client", return_value=99), \
                    patch.object(hy, "tap_owned_client", side_effect=rpc.tap), patch.object(hy, "sleep"):
                waiter = hy.ClosedOfferWaiter()
                try:
                    yield hy.OriginalControlCatalog(rpc.live(), profile, waiter)
                finally:
                    self.assertTrue(waiter.reap_after_close())

        @contextmanager
        def right():
            with start_hy_authored_control_identity_port(self.godot, profile, game, port_tree="1" * 40,
                    dfm_source_sha=sha256((game / "FixtureRuntime.exe").read_bytes()).hexdigest(),
                    project=project) as port:
                children.append(port)
                yield port

        with _stage_hy_fixture(self, system="identity_full") as (project, game):
            report = explore(profile, left, right, fair_branches=True, continuous=True,
                             report_extra_actions=True, prune_unpaired_actions=True,
                             max_edges=6, max_depth=3)
        novel = (album, page_two, album_exit)
        self.assertEqual(report["results"][-1]["path"], novel, report)
        self.assertEqual(report["results"][-1]["action_window_status"], "pass", report)
        self.assertIn({"path": (album, album_exit, album), "kind": "edge_limit"}, report["frontier"])
        self.assertEqual(children[-1].history, list(novel))
        children[-1].verify_retained_close()

    def test_prior_scalar_frontier_restarts_real_hy_instead_of_repeating_shallow_branch(self):
        from hashlib import sha256
        from adapters.hy_port import start_hy_authored_control_identity_port
        import hy_title_explore as hy
        from test_hy_title_explore import GeneratedControlRPC
        from frontier_hints import parse_hints, encode_hints, from_log
        from test_frontier_hints import envelope, report_log

        profile=hy.title_profile("1"*40,control_identity=True)
        title, album1, album2=("title","none"),("album","page_1"),("album","page_2")
        song=("song_select","SR01")
        album, free_play="ttitlemenu.btnalbum","ttitlemenu.btnfreeplay"
        album_exit, page_two, free_exit="talbummenu.exitbtn","talbummenu.pagebtn2","tsongselectmenu.btnexit"
        offers={title:{album:album1,free_play:song},album1:{album_exit:title,page_two:album2},
                album2:{album_exit:title},song:{free_exit:title}}
        original_sessions, port_sessions=[],[]

        @contextmanager
        def left():
            rpc=GeneratedControlRPC(offers)
            original_sessions.append(rpc)
            with (patch.object(hy,"foreground_owned_client",return_value=99),
                  patch.object(hy,"tap_owned_client",side_effect=rpc.tap), patch.object(hy,"sleep")):
                waiter=hy.ClosedOfferWaiter()
                try:
                    yield hy.OriginalControlCatalog(rpc.live(),profile,waiter)
                finally:
                    self.assertTrue(waiter.reap_after_close())

        with _stage_hy_fixture(self,system="identity_full") as (project,game):
            @contextmanager
            def right():
                with start_hy_authored_control_identity_port(self.godot,profile,game,port_tree="1"*40,
                        dfm_source_sha=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest(),
                        project=project) as port:
                    port_sessions.append(port)
                    yield port

            options={"max_edges":3,"max_depth":3,"fair_branches":True,"continuous":True,
                     "report_extra_actions":True,"prune_unpaired_actions":True}
            prior=explore(profile,left,right,**options)
            old_paths={r["path"] for r in prior["results"]}
            repeated=explore(profile,left,right,**options)
            self.assertEqual({row["path"] for row in repeated["results"]},old_paths,repeated)
            hints=from_log(report_log(envelope(prior)))  # Generated owner-shaped scalar only.
            self.assertTrue(hints)
            self.assertTrue(all(path not in old_paths for path in hints))
            # Same CLI transport and owner budget binding, only a smaller
            # test edge budget to demonstrate which true target is reached.
            fresh_budget=hy._control_explore_budget(True,parse_hints(encode_hints(hints)))
            old_original,old_port=len(original_sessions),len(port_sessions)
            resumed=explore(profile,left,right,**{**fresh_budget,**options})
            exit_target = (free_play, free_exit)
            self.assertIn(exit_target, hints)
            exact = {**options, "max_edges": 2, "frontier_hints": (exit_target,)}
            before = len(port_sessions)
            isolated = explore(profile, left, right, **{**exact, "continuous": False})
            self.assertEqual(len(port_sessions) - before, 3)
            before = len(port_sessions)
            retained = explore(profile, left, right, **exact)
            self.assertEqual(len(port_sessions) - before, 2)
            self.assertEqual(retained, isolated)
            self.assertEqual([row["path"] for row in retained["results"]], [(), exit_target[:-1], exit_target])
            self.assertEqual(retained["results"][-1]["action_window_status"], "pass")
            self.assertIn({"path": (album,), "kind": "edge_limit"}, retained["frontier"])
            self.assertEqual(port_sessions[-1].history, list(exit_target))
        new_edges=[r for r in resumed["results"] if r["path"] not in old_paths]
        self.assertTrue(new_edges,resumed)
        self.assertIn(new_edges[0]["path"],hints)
        self.assertEqual(new_edges[0].get("action_window_status"),"pass",resumed)
        self.assertFalse(resumed["status"]=="pass") # Unknown catalog remains unknown.
        target=list(new_edges[0]["path"])
        self.assertTrue(any(rpc.clicks==target for rpc in original_sessions[old_original:]))
        self.assertTrue(any(port.history==target for port in port_sessions[old_port:]))
        self.assertTrue(all(port.proc.returncode==0 for port in port_sessions))
        for port in port_sessions[old_port:]:
            port.verify_retained_close()

    def setUp(self):
        self.profile = _hy_generated_profile()
        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        self.accepted = []

    @staticmethod
    def _generated_action_cues(game, *, activation=True):
        import struct
        import wave

        # Nonmusical generated fixture: distinct files using an arbitrary
        # alternating PCM test signal. Nothing is extracted from a game.
        paths = [game / "BGM/Track14.bgm", game / "SR/SysSERain02.adp"]
        if activation:
            paths.append(game / "SR/SysSERain03.adp")
        for path in paths:
            path.parent.mkdir(exist_ok=True)
            with wave.open(str(path), "wb") as out:
                out.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
                out.writeframes(struct.pack("<800h", *[1200 if i % 2 else -1200 for i in range(800)]))

    def test_action_events_find_missing_cue_in_actual_discovered_siblings(self):
        from adapters.hy_port import _HY_ACTION_EVENTS

        left_id = {"adapter": HY_POINTER_ADAPTER, "fingerprint": "a" * 40}
        right_id = {"adapter": HY_POINTER_ADAPTER, "fingerprint": "b" * 40}
        profile = {**self.profile, "left": left_id, "right": right_id, "events": _HY_ACTION_EVENTS}
        reference_profile = {**profile, "right": left_id}
        opts = {"diagnostic": True, "album_entry": True, "rhythm_entry": True, "action_events": True}
        with _stage_hy_fixture(self, album="open", rhythm="ready") as (project, left_game), \
                _stage_hy_fixture(self, album="open", rhythm="ready") as (_, right_game):
            self._generated_action_cues(left_game)
            self._generated_action_cues(right_game, activation=False)

            left = partial(start_hy_authored_pointer_port, self.godot, reference_profile, left_game,
                           project=project, port_tree=left_id["fingerprint"], **opts)
            right = partial(start_hy_authored_pointer_port, self.godot, profile, right_game,
                            project=project, port_tree=right_id["fingerprint"], **opts)
            report = explore(profile, left, right, max_depth=1, max_edges=2,
                             continuous=True, report_extra_actions=True, report_event_counts=True)
            self.assertEqual(report["status"], "diff", report)
            discovered = [edge for edge in report["results"] if edge["path"]]
            self.assertEqual([edge["path"] for edge in discovered], [("album",), ("free_play",)], report)
            for edge in discovered:
                self.assertEqual(edge["first"]["event"], "hy.audio.started", edge)
                self.assertEqual(edge["first"]["kind"], "missing_event", edge)
                self.assertIn({"event": "hy.audio.started", "left": 2, "right": 1},
                              edge["event_count_diffs"]["entries"], edge)

            # Restore the single generated cue, not a renderer or an
            # acceptance/replay value. The same live walker should match.
            self._generated_action_cues(right_game)
            same = explore(profile, left, right, max_depth=1, max_edges=2,
                           continuous=True, report_extra_actions=True)
            self.assertEqual({edge["path"] for edge in same["results"] if edge.get("action_window_status") == "pass"},
                             {("album",), ("free_play",)}, same)
            self.assertEqual(same["status"], "not_run", same)  # The offered catalogs are partial.

            (left_game / "SR/SysSERain03.adp").unlink()  # Generated left fixture only.
            extra = explore(profile, left, right, max_depth=1, max_edges=1,
                            continuous=True, report_extra_actions=True, report_event_counts=True)
            self.assertEqual(extra["status"], "diff", extra)
            self.assertIn({"event": "hy.audio.started", "left": 1, "right": 2},
                          extra["results"][1]["event_count_diffs"]["entries"], extra)
            self._generated_action_cues(left_game)
            (right_game / "BGM/Track14.bgm").unlink()
            no_bgm = explore(profile, left, right, max_depth=1, max_edges=1,
                             continuous=True, report_extra_actions=True)
            self.assertEqual(no_bgm["results"][1]["first"], {"kind": "wrong_payload", "step": 1,
                             "event": "hy.audio.bgm_slot", "fields": ["source"]}, no_bgm)

    def test_action_events_observe_projected_reveal_and_refuse_budget_exhaustion(self):
        from adapters.hy_port import _HY_ACTION_EVENTS

        tree = "c" * 40
        profile = {**self.profile, "right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree},
                   "events": _HY_ACTION_EVENTS}
        opts = {"diagnostic": True, "album_entry": True, "rhythm_entry": True, "action_events": True}
        with _stage_hy_fixture(self, story="repeat") as (project, game):
            self._generated_action_cues(game)
            with start_hy_authored_pointer_port(self.godot, profile, game,
                                                 project=project, port_tree=tree, **opts) as port:
                for action in ("start", "advance"):
                    with port.actions[action]() as stream_rows:
                        rows = read_trace(profile, "right", stream_rows)
                    self.assertEqual(rows[0], _accepted_action(action))
                    self.assertEqual(rows[-1]["fields"], {"scene": "story_wait", "selection": "none"})
                    frame, = [row for row in rows if row["event"] == "hy.frame.cpu"]
                    self.assertEqual(len(frame["fields"]["sha256"]), 64)
                    text = [row for row in rows if row["event"] == "hy.text.projected"]
                    self.assertGreater(len(text), 1)
                    self.assertEqual(text[-1]["fields"], {"occurrence": 1, "visible": 5, "total": 5})
                    self.assertGreater(text[-1]["t_us"], text[0]["t_us"])
            port.verify_retained_close()

        # Actual long text consumes the observation budget before the normal
        # runtime settles. Compare against an independently staged short line.
        left_id = {"adapter": HY_POINTER_ADAPTER, "fingerprint": "a" * 40}
        profile["left"] = left_id
        reference_profile = {**profile, "right": left_id}
        with _stage_hy_fixture(self, story="repeat") as (project, left_game), \
                _stage_hy_fixture(self, story="event_budget") as (_, game):
            left = partial(start_hy_authored_pointer_port, self.godot, reference_profile, left_game,
                           project=project, port_tree=left_id["fingerprint"], **opts)
            live = []

            @contextmanager
            def right():
                with start_hy_authored_pointer_port(self.godot, profile, game,
                                                     project=project, port_tree=tree, **opts) as port:
                    live.append(port)
                    yield port

            incomplete = explore(profile, left, right, max_depth=1, max_edges=2,
                                 continuous=True, report_extra_actions=True)
            self.assertEqual(incomplete["status"], "not_run", incomplete)
            self.assertEqual(incomplete["results"][-1], {"path": ("start",), "status": "not_run",
                             "first": {"kind": "adapter_unavailable", "side": "right"}}, incomplete)
            for port in live:
                port.verify_retained_close()

    def test_action_events_detect_changed_cpu_canvas_and_real_intermediate_submissions(self):
        from adapters.hy_port import _HY_ACTION_EVENTS

        left_id = {"adapter": HY_POINTER_ADAPTER, "fingerprint": "a" * 40}
        right_id = {"adapter": HY_POINTER_ADAPTER, "fingerprint": "b" * 40}
        profile = {**self.profile, "left": left_id, "right": right_id, "events": _HY_ACTION_EVENTS}
        reference_profile = {**profile, "right": left_id}
        opts = {"diagnostic": True, "album_entry": True, "rhythm_entry": True, "action_events": True}
        with _stage_hy_fixture(self, album="open", rhythm="ready") as (project, left_game), \
                _stage_hy_fixture(self, album="disabled", rhythm="ready") as (_, right_game):
            left = partial(start_hy_authored_pointer_port, self.godot, reference_profile, left_game,
                           project=project, port_tree=left_id["fingerprint"], **opts)
            right = partial(start_hy_authored_pointer_port, self.godot, profile, right_game,
                            project=project, port_tree=right_id["fingerprint"], **opts)
            # Different generated, authored gallery paint, with the same
            # independently accepted semantic destination. No raw media export.
            result = explore(profile, left, right, max_depth=1, max_edges=1,
                             continuous=True, report_extra_actions=True)
            self.assertEqual(result["results"][1]["first"], {"kind": "wrong_payload", "step": 2,
                             "event": "hy.frame.cpu", "fields": ["sha256"]}, result)
            with left() as port:
                with port.actions["album"]():
                    pass
                with port.actions["album_exit"]() as stream_rows:
                    rows = read_trace(profile, "left", stream_rows)
                self.assertIn({"kind": "title_return"},
                    [row["fields"] for row in rows if row["event"] == "hy.transition.motion"], rows)
                self.assertEqual(rows[-1]["fields"], {"scene": "title", "selection": "none"})
                with port.actions["free_play"]():
                    pass
                with port.actions["play"]() as stream_rows:
                    rows = read_trace(profile, "left", stream_rows)
                self.assertIn({"channel": "bgm", "phase": "after", "source": "song_sr01"},
                    [row["fields"] for row in rows if row["event"] == "hy.audio.started"], rows)
            port.verify_retained_close()

    def run_pair(self, omitted, mode):
        @contextmanager
        def reference():
            yield _GeneratedTitleReference(self.profile, {"start": "story_wait", "free_play": "song_select"}, omitted)
        return explore(self.profile, reference,
                       partial(_start_generated_title_port, self.godot, self.profile, _HY_CHANNEL, mode, self.accepted),
                       max_depth=1, max_edges=2)

    def test_hy_live_port_follows_independent_reference_offers(self):
        full = self.run_pair(None, "both-delayed")
        self.assertEqual(full["status"], "pass", full)
        self.assertEqual([r["path"] for r in full["results"]], [(), ("free_play",), ("start",)])
        self.assertEqual(self.accepted, ["free_play", "start"])
        self.accepted.clear()
        narrow = self.run_pair("free_play", "both")
        self.assertEqual(narrow["status"], "pass", narrow)
        self.assertEqual([r["path"] for r in narrow["results"]], [(), ("start",)])
        self.assertEqual(self.accepted, ["start"])

    def test_hy_missing_free_play_is_a_diff_and_start_remains(self):
        result = self.run_pair(None, "start-only")
        self.assertEqual(result["status"], "diff", result)
        self.assertEqual(result["results"][1], {"path": ("free_play",), "status": "diff",
                                               "first": {"kind": "action_missing", "side": "right"}})
        self.assertEqual(self.accepted, ["start"])

    def _staged_title(self, *, authored_read=False):
        return _stage_hy_fixture(self, authored_read=authored_read)

    def test_actual_authored_endpoint_with_generated_data(self):
        with self._staged_title() as (project, game):
            tree = "b" * 40  # Test stamp, not an authored installation or attestation.
            profile = {**self.profile, "right": {"adapter": HY_AUTHORED_ADAPTER, "fingerprint": tree}}
            for name, scene in {"start": "story_wait", "free_play": "song_select"}.items():
                with start_hy_authored_title_port(self.godot, profile, game,
                                                 port_tree=tree, project=project) as session:
                    self.assertEqual(set(session.observe()["enabled"]), {"start", "free_play"})
                    with session.actions[name]() as window:
                        self.assertEqual(read_trace(profile, "right", window),
                                         [_accepted_action(name), _scene_state(scene)])
                    self.assertEqual(session.observe(), {"state": _scene_state(scene), "enabled": [], "terminal": True})

    def test_actual_pointer_endpoint_reaches_successive_ready_owners_with_fresh_saves(self):
        tree = "c" * 40  # A generated staged game through the authored entry.
        profile = {**self.profile, "right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree},
                   "events": {**self.profile["events"], "scene.ready": {"fields": {
                       "scene": "str", "selection": "str"}}}}

        def ready(scene, selection="none"):
            return {"event": "scene.ready", "t_us": 0, "fields": {"scene": scene, "selection": selection}}

        with self._staged_title() as (project, game):
            with start_hy_authored_pointer_port(self.godot, profile, game, port_tree=tree, project=project,
                                                acceptance_timing=True) as port:
                def check_view(state, enabled):
                    self.assertEqual(port.observe(), {"state": state, "enabled": enabled,
                                                      "terminal": False, "catalog_complete": False})

                def click(name, destination):
                    with port.actions[name]() as window:
                        self.assertEqual(read_trace(profile, "right", window), [_accepted_action(name), destination])

                title, selector, story = ready("title"), ready("song_select", "SR01"), ready("story_wait")
                check_view(title, ["free_play", "start"])
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                    with port.actions["exit"]():
                        self.fail("sent an action that was not enabled")
                click("free_play", selector)
                check_view(selector, ["back", "exit", "next"])
                self.assertNotIn("play", port.actions)
                click("next", selector)  # SR02 exists, but an empty profile unlocks only SR01.
                click("exit", title)
                check_view(title, ["free_play", "start"])
                click("start", story)
                check_view(story, [])  # A scoped observation, not a terminal game state.
                self.assertEqual(port.history, ["free_play", "next", "exit", "start"])
            self.assertEqual(port.proc.returncode, 0)
            self.assertEqual([s["action"] for s in port.acceptance_timings], port.history)
            _assert_observed_durations(self, port.acceptance_timings)

    def test_owned_album_discovers_new_rendered_successors_and_returns_on_real_noise_endpoint(self):
        from adapters.hy_port import _HY_POINTER_EVENTS

        tree = "c" * 40  # Staged owned fixture, not an observation of the original.
        profile = {**self.profile, "id": "hy_owned_album",
                   "right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree}, "events": _HY_POINTER_EVENTS}
        candidates = {"none": {"album": "page_1"},
                      "page_1": {"album_exit": "none", "album_page_two": "page_2"},
                      "page_2": {"album_exit": "none", "album_page_one": "page_1"}}

        # Independently authored semantic reference. No coordinates, renderer
        # state/metadata, authored component names or fixed route.
        class Reference:
            header = _channel_header(profile, "left")
            selection = "none"

            def __init__(self):
                self.actions = {name: partial(self.act, name) for options in candidates.values() for name in options}

            def observe(self):
                fields = {"scene": "title" if self.selection == "none" else "album", "selection": self.selection}
                return {"state": {"event": "scene.ready", "t_us": 0, "fields": fields},
                        "enabled": list(candidates[self.selection]), "terminal": False, "catalog_complete": False}

            @contextmanager
            def act(self, name):
                self.selection = candidates[self.selection][name]
                yield stream(self.header, _accepted_action(name), self.observe()["state"], {"end": True})

        @contextmanager
        def left():
            yield Reference()

        live = []
        with _stage_hy_fixture(self, album="open") as (project, game):
            @contextmanager
            def right():
                with start_hy_authored_pointer_port(self.godot, profile, game, port_tree=tree,
                                                     project=project, diagnostic=True, album_entry=True) as port:
                    live.append(port)
                    yield port

            report = explore(profile, left, right, max_depth=3, max_edges=6, report_extra_actions=True)
        expected = {("album",), ("album", "album_exit"), ("album", "album_page_two"),
                    ("album", "album_exit", "album"), ("album", "album_page_two", "album_exit"),
                    ("album", "album_page_two", "album_page_one")}
        self.assertEqual({tuple(p.history) for p in live if p.history}, expected, report)
        self.assertEqual({edge["path"] for edge in report["results"] if edge.get("action_window_status") == "pass"},
                         expected, report)
        self.assertEqual(report["status"], "not_run", report)  # Positive attestations, not exhaustive parity.
        self.assertTrue(all(p.proc.returncode == 0 and p.action_limit == 8 for p in live))

    def test_owned_album_disabled_and_legacy_opt_out_never_dispatch(self):
        from adapters.hy_port import _HY_POINTER_EVENTS, _hy_pointer_state

        tree = "c" * 40
        profile = {**self.profile, "right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree},
                   "events": _HY_POINTER_EVENTS}
        for state in ({"scene": "album", "selection": "page_1"}, {"scene": "album", "selection": "page_3"}):
            with self.assertRaisesRegex(Refused, "^explore_settlement$"):
                _hy_pointer_state(state, album_entry=state["selection"] == "page_3")
        with _stage_hy_fixture(self, album="disabled") as (project, game):
            launch = partial(start_hy_authored_pointer_port, self.godot, profile, game, port_tree=tree, project=project)
            with launch(diagnostic=True) as legacy:
                self.assertNotIn("album", legacy.observe()["enabled"])
                self.assertNotIn("album", legacy.actions)
            with launch(diagnostic=True, album_entry=True) as port:
                with port.actions["album"]():
                    self.assertEqual(port.observe()["enabled"], ["album_exit", "album_page_one"])
                    for name in ("album", "album_page_two"):
                        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), port.actions[name]():
                            self.fail("did not refuse a foreign or disabled control")
                with port.actions["album_page_one"]():
                    self.assertEqual(port.observe()["state"]["fields"], {"scene": "album", "selection": "page_1"})
                self.assertEqual(port.history, ["album", "album_page_one"])
                with port.actions["album_exit"]():
                    self.assertEqual(port.observe()["state"]["fields"], {"scene": "title", "selection": "none"})
            self.assertEqual(port.proc.returncode, 0)

    def test_owned_catalog_discovers_album_and_rhythm_from_one_title(self):
        from adapters.hy_port import _HY_POINTER_EVENTS

        tree = "c" * 40
        profile = {**self.profile, "right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree},
                   "events": _HY_POINTER_EVENTS}
        # Independently specified generated offers, not a script route or a
        # catalog copied from the live port. The walker chooses both siblings.
        offers = {("title", "none"): {"album": ("album", "page_1"), "free_play": ("song_select", "SR01")},
                  ("album", "page_1"): {"album_page_two": ("album", "page_2")},
                  ("song_select", "SR01"): {"play": ("rhythm_ready", "SR01")}}

        class Reference:
            header = _channel_header(profile, "left")
            ready = ("title", "none")

            def __init__(self):
                self.actions = {name: partial(self.act, name) for group in offers.values() for name in group}

            def observe(self):
                scene, selection = self.ready
                return {"state": {"event": "scene.ready", "t_us": 0, "fields": {"scene": scene, "selection": selection}},
                        "enabled": list(offers.get(self.ready, {})), "terminal": False, "catalog_complete": False}

            @contextmanager
            def act(self, name):
                self.ready = offers[self.ready][name]
                yield stream(self.header, _accepted_action(name), self.observe()["state"], {"end": True})

        @contextmanager
        def left():
            yield Reference()

        live = []
        with _stage_hy_fixture(self, rhythm="ready", album="open") as (project, game):
            @contextmanager
            def right():
                with start_hy_authored_pointer_port(self.godot, profile, game, port_tree=tree, project=project,
                                                     diagnostic=True, album_entry=True, rhythm_entry=True) as port:
                    live.append(port)
                    self.assertEqual(port.observe()["enabled"], ["album", "free_play", "start"])
                    yield port

            report = explore(profile, left, right, max_depth=2, max_edges=4,
                             continuous=True, report_extra_actions=True)
        expected = {("album",), ("album", "album_page_two"), ("free_play",), ("free_play", "play")}
        self.assertEqual({edge["path"] for edge in report["results"] if edge.get("action_window_status") == "pass"},
                         expected, report)
        self.assertEqual({tuple(port.history) for port in live if port.history}, expected, report)
        self.assertEqual(report["status"], "not_run", report)  # A partial catalog never establishes parity.
        for port in live:
            port.verify_retained_close()
            self.assertEqual(port.proc.returncode, 0)

    def test_owned_mixed_catalog_requires_current_enabled_controls(self):
        from adapters.hy_port import _HY_POINTER_EVENTS

        tree = "c" * 40
        profile = {**self.profile, "right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree},
                   "events": _HY_POINTER_EVENTS}
        with _stage_hy_fixture(self, rhythm="disabled", album="disabled") as (project, game):
            with start_hy_authored_pointer_port(self.godot, profile, game, port_tree=tree, project=project,
                                                 diagnostic=True, album_entry=True, rhythm_entry=True) as port:
                def refuse(*names):
                    history = port.history.copy()
                    for name in names:
                        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), port.actions[name]():
                            self.fail(f"Dispatch outside the current enabled catalog: {name}")
                    self.assertEqual(port.history, history)

                refuse("album_page_two", "play")
                with port.actions["album"]():
                    self.assertEqual(port.observe()["enabled"], ["album_exit", "album_page_one"])
                refuse("album_page_two", "free_play", "play")
                with port.actions["album_page_one"]():
                    self.assertEqual(port.observe()["state"]["fields"], {"scene": "album", "selection": "page_1"})
                with port.actions["album_exit"]():
                    self.assertEqual(port.observe()["enabled"], ["album", "free_play", "start"])
                with port.actions["free_play"]():
                    self.assertEqual(port.observe()["enabled"], ["back", "exit", "next"])
                refuse("album", "album_exit", "play")
                self.assertEqual(port.history, ["album", "album_page_one", "album_exit", "free_play"])
            port.verify_retained_close()
            self.assertEqual(port.proc.returncode, 0)

    def test_owned_system_catalog_real_config_and_load(self):
        from adapters.hy_port import _HY_POINTER_EVENTS, _hy_pointer_state
        tree = "c" * 40
        profile = {**self.profile, "right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree},
                   "events": _HY_POINTER_EVENTS}
        for scene in ("config", "load"):
            with self.assertRaisesRegex(Refused, "^explore_settlement$"):
                _hy_pointer_state({"scene": scene}, album_entry=True)
            with self.assertRaisesRegex(Refused, "^explore_settlement$"):
                _hy_pointer_state({"scene": scene, "selection": "made_up"}, album_entry=True, rhythm_entry=True)
        with _stage_hy_fixture(self, system="open") as (project, game):
            launch = partial(start_hy_authored_pointer_port, self.godot, profile, game,
                             port_tree=tree, project=project, diagnostic=True)
            with launch(album_entry=True) as narrow:
                self.assertNotIn("config", narrow.actions)
                self.assertNotIn("load", narrow.observe()["enabled"])
            with launch(album_entry=True, rhythm_entry=True) as port:
                self.assertEqual(port.observe()["enabled"], ["config", "free_play", "load", "start"])
                def pick(name, scene, enabled):
                    with port.actions[name]() as window:
                        rows = read_trace(profile, "right", window)
                    view = port.observe()
                    self.assertEqual(rows, [_accepted_action(name), view["state"]])
                    self.assertEqual(view["state"]["fields"], {"scene": scene, "selection": "none"})
                    self.assertEqual(view["enabled"], enabled)
                    self.assertFalse(view["catalog_complete"])
                    self.assertFalse(view["terminal"])
                pick("config", "config", ["bgm_lower", "bgm_raise", "config_exit"])
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), port.actions["load_exit"]():
                    self.fail("foreign close")
                pick("bgm_lower", "config", ["bgm_lower", "bgm_raise", "config_exit"])
                pick("bgm_raise", "config", ["bgm_lower", "bgm_raise", "config_exit"])
                pick("config_exit", "title", ["config", "free_play", "load", "start"])
                pick("load", "load", ["load_exit"])
                pick("load_exit", "title", ["config", "free_play", "load", "start"])
            port.verify_retained_close()
            self.assertEqual(port.proc.returncode, 0)

    def test_owned_system_catalog_original_led_explorer(self):
        from adapters.hy_port import _HY_POINTER_EVENTS
        tree = "c" * 40
        profile = {**self.profile, "right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree},
                   "events": _HY_POINTER_EVENTS}
        # Independent synthetic reference offers, intentionally including a
        # still-unsupported Ranking action. No right-side routes copied.
        offers = {"title": {"config": "config", "load": "load", "ranking": "ranking"},
                  "config": {"bgm_lower": "config", "bgm_raise": "config", "config_exit": "title"},
                  "load": {"load_exit": "title"}}

        class Reference:
            header = _channel_header(profile, "left")
            ready = "title"

            def __init__(self):
                self.actions = {name: partial(self.act, name) for group in offers.values() for name in group}

            def observe(self):
                return {"state": {"event": "scene.ready", "t_us": 0, "fields": {
                    "scene": self.ready, "selection": "none"}}, "enabled": list(offers.get(self.ready, {})),
                    "terminal": False, "catalog_complete": False}

            @contextmanager
            def act(self, name):
                self.ready = offers[self.ready][name]
                yield stream(self.header, _accepted_action(name), self.observe()["state"], {"end": True})

        @contextmanager
        def left():
            yield Reference()

        live = []
        with _stage_hy_fixture(self, system="open") as (project, game):
            @contextmanager
            def right():
                with start_hy_authored_pointer_port(self.godot, profile, game, port_tree=tree, project=project,
                                                     diagnostic=True, album_entry=True, rhythm_entry=True) as port:
                    live.append(port)
                    yield port
            report = explore(profile, left, right, max_depth=2, max_edges=7, continuous=True,
                             report_extra_actions=True)
        expected = {("config",), ("load",), ("config", "bgm_lower"), ("config", "bgm_raise"),
                    ("config", "config_exit"), ("load", "load_exit")}
        actual = {edge["path"] for edge in report["results"] if edge.get("action_window_status") == "pass"}
        self.assertEqual(actual, expected, report)
        self.assertEqual(report["status"], "not_run", report)
        self.assertTrue(any(edge["path"] == ("ranking",) and edge.get("first") ==
                            {"kind": "unsupported_action", "side": "right"} for edge in report["results"]), report)
        self.assertTrue(all("ranking" not in port.history for port in live))
        for port in live:
            port.verify_retained_close()
            self.assertEqual(port.proc.returncode, 0)

    def test_owned_system_catalog_with_optional_media_same_process(self):
        from adapters.hy_port import _HY_ACTION_EVENTS
        tree = "c" * 40
        profile = {**self.profile, "right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree},
                   "events": _HY_ACTION_EVENTS}
        with _stage_hy_fixture(self, system="open") as (project, game):
            self._generated_action_cues(game)
            with start_hy_authored_pointer_port(self.godot, profile, game, port_tree=tree, project=project,
                                                 diagnostic=True, album_entry=True, rhythm_entry=True,
                                                 action_events=True) as port:
                for action, scene in (("config", "config"), ("bgm_lower", "config"), ("bgm_raise", "config"),
                                      ("config_exit", "title"), ("load", "load"), ("load_exit", "title")):
                    self.assertIn(action, port.observe()["enabled"])
                    with port.actions[action]() as window:
                        rows = read_trace(profile, "right", window)
                    self.assertEqual(rows[-1]["fields"], {"scene": scene, "selection": "none"})
                    self.assertEqual(sum(row["event"] == "hy.frame.cpu" for row in rows), 1)
                    self.assertEqual([row["fields"]["phase"] for row in rows if row["event"] == "hy.audio.bgm_slot"],
                                     ["before", "after"])
                    if action in ("config", "config_exit"):
                        self.assertIn({"kind": "page"}, [row["fields"] for row in rows
                                      if row["event"] == "hy.transition.motion"])
                    self.assertFalse(port.observe()["catalog_complete"])
                self.assertEqual(port.history, ["config", "bgm_lower", "bgm_raise", "config_exit", "load", "load_exit"])
            port.verify_retained_close()
            self.assertEqual(port.proc.returncode, 0)

    def _start_raw_identity_fixture(self, project, game, *, source_sha=None, control_drag=False, audio_starts=False):
        from hashlib import sha256
        from adapters.hy_port import (_HY_CONTROL_DRAG_EVENTS, _HY_POINTER_EVENTS, HY_CONTROL_IDENTITY_ADAPTER,
                                      _HY_AUDIO_START_EVENTS, _HY_CONTROL_DRAG_AUDIO_EVENTS,
                                      start_hy_authored_control_identity_port)
        tree = "c" * 40
        profile = {**self.profile, "right": {"adapter": HY_CONTROL_IDENTITY_ADAPTER, "fingerprint": tree},
                   "events": (_HY_CONTROL_DRAG_AUDIO_EVENTS if control_drag and audio_starts else _HY_AUDIO_START_EVENTS
                              if audio_starts else _HY_CONTROL_DRAG_EVENTS if control_drag else _HY_POINTER_EVENTS)}
        source_sha = source_sha if source_sha is not None else sha256((game / "FixtureRuntime.exe").read_bytes()).hexdigest()
        launch = partial(start_hy_authored_control_identity_port, self.godot, profile, game, port_tree=tree,
                         dfm_source_sha=source_sha, project=project, audio_starts=audio_starts)
        return profile, launch

    def test_raw_config_slider_and_audio_are_one_actual_owned_gesture(self):
        with _stage_hy_fixture(self, system="identity_open") as (project, game):
            self._generated_action_cues(game)
            profile, launch = self._start_raw_identity_fixture(project, game, control_drag=True, audio_starts=True)
            field = "tconfigmenu.bgmvslider"
            actions = ("ttitlemenu.btnconfig", field, "tconfigmenu.btnexit")
            with launch() as port:
                for name in actions:
                    with port.actions[name]() as window:
                        rows = read_trace(profile, "right", window)
                    self.assertEqual(rows[0], _accepted_action(name))
                    self.assertEqual(rows[-1], port.observe()["state"])
                    self.assertEqual([row["fields"] for row in rows if row["event"] == "hy.audio.coverage"],
                                     [{"status":"observed"}], rows)
                    if name == field:
                        gesture = next(row["fields"] for row in rows if row["event"] == "hy.control.drag")
                        before, after = ({row["fields"]["name"]: row["fields"]["value"] for row in rows
                                          if row["event"] == "hy.config.value" and row["fields"]["phase"] == phase}
                                         for phase in ("before","after"))
                        self.assertEqual(len(before),9)
                        self.assertEqual(before[field],str(gesture["before"]))
                        self.assertEqual(after,{**before,field:str(gesture["move"])})
                self.assertEqual(port.history,list(actions))
            port.verify_retained_close()
            self.assertEqual(port.proc.returncode,0)

    def test_raw_control_drag_all_nine_actual_value_windows(self):
        from hashlib import sha256
        from adapters.hy_port import (_HY_CONTROL_DRAG_EVENTS, HY_CONTROL_IDENTITY_ADAPTER,
                                      start_hy_authored_control_identity_port)
        tree = "c" * 40
        profile = {**self.profile, "right": {"adapter": HY_CONTROL_IDENTITY_ADAPTER, "fingerprint": tree},
                   "events": _HY_CONTROL_DRAG_EVENTS}
        expected = {name: (25, 75, 100, False) for name in ("bgmvslider", "voicevslider", "sevslider",
                    "rearvslider", "mesboxslider", "mainvslider", "keyvslider")}
        expected.update(speedslider=(75, 25, 100, True), askipslider=(1250, 3750, 5000, False))
        expected = {"tconfigmenu." + name: value for name, value in expected.items()}
        with _stage_hy_fixture(self, system="identity_open") as (project, game):
            source = sha256((game / "FixtureRuntime.exe").read_bytes()).hexdigest()
            # Keep the existing eight-action lease limit; each fresh owned
            # process independently offers all nine tracks.
            entries = list(expected.items())
            for batch in (entries[:5], entries[5:]):
                with start_hy_authored_control_identity_port(self.godot, profile, game, port_tree=tree,
                        dfm_source_sha=source, project=project) as port:
                    with port.actions["ttitlemenu.btnconfig"]() as window:
                        rows = read_trace(profile, "right", window)
                    self.assertEqual([row["event"] for row in rows],
                                     ["action.accepted"] + ["hy.config.value"] * 9 + ["scene.ready"])
                    current = {row["fields"]["name"]: row["fields"]["value"] for row in rows[1:-1]}
                    self.assertEqual(set(current), set(expected))
                    self.assertNotIn("unverified", current.values())
                    self.assertEqual({name for name in port.observe()["enabled"] if name.endswith("slider")}, set(expected))
                    stale = port.actions[next(iter(expected))]
                    for action, values in batch:
                        with port.actions[action]() as window:
                            rows = read_trace(profile, "right", window)
                        self.assertEqual([row["event"] for row in rows], ["action.accepted"] + ["hy.config.value"] * 9
                                         + ["hy.control.drag"] + ["hy.config.value"] * 9 + ["scene.ready"])
                        fields = rows[10]["fields"]
                        self.assertEqual(fields["name"], action)
                        self.assertEqual(tuple(fields[key] for key in ("down", "move", "maximum", "inverse")), values)
                        self.assertTrue(0 <= fields["before"] <= fields["maximum"])
                        before = {row["fields"]["name"]: row["fields"]["value"] for row in rows[1:10]}
                        after = {row["fields"]["name"]: row["fields"]["value"] for row in rows[11:20]}
                        self.assertEqual(before, current)
                        self.assertEqual(after, {**before, action: str(fields["move"])})
                        current = after
                        self.assertEqual(rows[-1]["fields"], {"scene": "config", "selection": "none"})
                        self.assertFalse(port.observe()["catalog_complete"])
                    with self.assertRaises(Refused), stale():
                        pass
                    with port.actions["tconfigmenu.btnexit"]() as window:
                        self.assertEqual(read_trace(profile, "right", window)[-1]["fields"],
                                         {"scene": "title", "selection": "none"})
                port.verify_retained_close()
                self.assertEqual(port.proc.returncode, 0)

    def test_raw_config_value_projection_real_button_and_reset(self):
        with _stage_hy_fixture(self, system="identity_open") as (project, game):
            profile, launch = self._start_raw_identity_fixture(project, game, control_drag=True)
            name = "tconfigmenu.bgmvslider"
            def values(rows, phase):
                return {r["fields"]["name"]: r["fields"]["value"] for r in rows
                        if r["event"] == "hy.config.value" and r["fields"]["phase"] == phase}
            with launch() as port:
                with port.actions["ttitlemenu.btnconfig"]() as window:
                    initial = values(read_trace(profile, "right", window), "after")
                self.assertEqual(len(initial), 9)
                self.assertEqual(initial[name], "70")
                for button, expected in (("tconfigmenu.bgmvbtnl", "69"),
                                         ("tconfigmenu.bgmvbtnr", "70"),
                                         ("tconfigmenu.bgmvbtnl", "69"),
                                         ("tconfigmenu.sysbtnnormalset", "70")):
                    with port.actions[button]() as window:
                        rows = read_trace(profile, "right", window)
                    self.assertNotIn("hy.control.drag", [r["event"] for r in rows])
                    before, after = values(rows, "before"), values(rows, "after")
                    self.assertEqual(before, initial)
                    self.assertEqual(after, {**before, name: expected})
                    initial = after
                with port.actions["tconfigmenu.btnexit"]() as window:
                    rows = read_trace(profile, "right", window)
                self.assertEqual(values(rows, "before"), initial)
                self.assertEqual(values(rows, "after"), {})
            port.verify_retained_close()

    def test_raw_config_repeated_radio_and_arrow_keep_owned_readback(self):
        # The native #763 failures were second occurrences of AnimeON
        # and ASkipBtnL. Exercise both actual ordinary repeats within
        # the existing action budget in a separate retained session.
        with _stage_hy_fixture(self, system="identity_open") as (project, game):
            profile, launch = self._start_raw_identity_fixture(project, game, control_drag=True)
            delay = "tconfigmenu.askipslider"
            def values(rows, phase):
                return {r["fields"]["name"]: r["fields"]["value"] for r in rows
                        if r["event"] == "hy.config.value" and r["fields"]["phase"] == phase}
            with launch() as port:
                with port.actions["ttitlemenu.btnconfig"]() as window:
                    initial = values(read_trace(profile, "right", window), "after")
                self.assertEqual(len(initial), 9)
                self.assertGreaterEqual(int(initial[delay]), 200)
                for button in ("tconfigmenu.animeon", "tconfigmenu.animeon",
                               "tconfigmenu.askipbtnl", "tconfigmenu.askipbtnl"):
                    expected = dict(initial)
                    if button.endswith("askipbtnl"):
                        expected[delay] = str(((int(initial[delay]) - 1) // 100) * 100)
                    with port.actions[button]() as window:
                        rows = read_trace(profile, "right", window)
                    self.assertNotIn("hy.control.drag", [r["event"] for r in rows])
                    self.assertEqual(values(rows, "before"), initial)
                    self.assertEqual(values(rows, "after"), expected)
                    initial = expected
                with port.actions["tconfigmenu.btnexit"]() as window:
                    rows = read_trace(profile, "right", window)
                self.assertEqual(values(rows, "before"), initial)
                self.assertEqual(values(rows, "after"), {})
            port.verify_retained_close()

    def test_raw_start_only_media_uses_same_config_field_and_semantic_wait(self):
        from hashlib import sha256
        from adapters.hy_port import _HY_AUDIO_START_EVENTS, HY_CONTROL_IDENTITY_ADAPTER, start_hy_authored_control_identity_port
        tree="c"*40
        profile={**self.profile,"right":{"adapter":HY_CONTROL_IDENTITY_ADAPTER,"fingerprint":tree},"events":_HY_AUDIO_START_EVENTS}
        for variant, actions in (("identity_open",("ttitlemenu.btnconfig","tconfigmenu.bgmvbtnl","tconfigmenu.btnexit")),
                                 ("identity_story",("ttitlemenu.btnstart","advance","advance"))):
            with self.subTest(variant=variant), _stage_hy_fixture(self,system=variant) as (project,game):
                self._generated_action_cues(game)
                source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
                with start_hy_authored_control_identity_port(self.godot,profile,game,port_tree=tree,
                        dfm_source_sha=source,project=project,audio_starts=True) as port:
                    for name in actions:
                        with port.actions[name]() as stream_rows:
                            rows=read_trace(profile,"right",stream_rows)
                        self.assertEqual(rows[0],_accepted_action(name))
                        self.assertEqual(rows[-1],port.observe()["state"])
                        self.assertEqual(rows[-2], {"event": "hy.audio.coverage", "fields": {"status": "observed"}, "t_us": 0})
                        self.assertTrue(all(r["event"]=="hy.audio.started" and r["t_us"]==0 for r in rows[1:-2]))
                    self.assertEqual(port.history,list(actions))
                port.verify_retained_close()

    def test_raw_audio_song_source_not_certified_as_empty_start_window(self):
        from hashlib import sha256
        from adapters.hy_port import _HY_AUDIO_START_EVENTS, HY_CONTROL_IDENTITY_ADAPTER, start_hy_authored_control_identity_port
        tree="c"*40
        profile={**self.profile,"right":{"adapter":HY_CONTROL_IDENTITY_ADAPTER,"fingerprint":tree},"events":_HY_AUDIO_START_EVENTS}
        with _stage_hy_fixture(self,system="identity_full") as (project,game):
            self._generated_action_cues(game)
            source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
            with start_hy_authored_control_identity_port(self.godot,profile,game,port_tree=tree,
                    dfm_source_sha=source,project=project,audio_starts=True) as port:
                with port.actions["ttitlemenu.btnfreeplay"]() as rows:
                    self.assertEqual(read_trace(profile,"right",rows)[0],_accepted_action("ttitlemenu.btnfreeplay"))
                with port.actions["tsongselectmenu.btnplay"]() as window:
                    rows = read_trace(profile, "right", window)
                self.assertEqual(rows[0], _accepted_action("tsongselectmenu.btnplay"))
                self.assertEqual(rows[-2], {"event": "hy.audio.coverage", "fields": {"status": "unverified"}, "t_us": 0})
                self.assertNotIn("hy.audio.started", [row["event"] for row in rows])
                self.assertEqual(rows[-1]["fields"]["scene"], "rhythm_ready")
            port.verify_retained_close()

    def test_raw_identity_catalog_all_local_config_buttons(self):
        # Independent expected generated DFM fields, not dispatch opcodes.
        fields = """advbtnnormalset animeoff animeon askipbtnl askipbtnr autoadvoff autoadvon
        autofreeoff autofreeon bgmvbtnl bgmvbtnr btnexit effectnormal effectsimple fps30btn
        fpsfullbtn fpsnosyncbtn keyvbtnl keyvbtnr mainvbtnl mainvbtnr mesboxbtnl mesboxbtnr
        musicbtnnormalset placeoff placeon rankeasy rankhard ranknormal rearvbtnl rearvbtnr
        sevbtnl sevbtnr speedbtnl speedbtnr sysbtnnormalset timingsound timingtimer voicevbtnl
        voicevbtnr wordhiquality wordnormal wordoff""".split()
        expected = sorted("tconfigmenu." + field for field in fields)
        self.assertEqual(len(expected), 43) # 45 authored buttons less two host display changes.
        local = [name for name in expected if name != "tconfigmenu.btnexit"]
        visited = set()
        with _stage_hy_fixture(self, system="identity_open") as (project, game):
            profile, launch = self._start_raw_identity_fixture(project, game)
            for i in range(0, len(local), 6):
                with launch() as port:
                    self.assertEqual(port.observe()["enabled"], ["ttitlemenu.btnconfig", "ttitlemenu.btnfreeplay",
                                                                 "ttitlemenu.btnload", "ttitlemenu.btnstart"])
                    with port.actions["ttitlemenu.btnconfig"]():
                        self.assertEqual(port.observe()["enabled"], expected)
                        self.assertFalse(port.observe()["catalog_complete"])
                        self.assertNotIn("tconfigmenu.dispfullbtn", port.actions)
                        self.assertNotIn("tconfigmenu.dispwindowbtn", port.actions)
                        self.assertNotIn("tconfigmenu.bgmvslider", port.actions)
                    for name in local[i:i + 6]:
                        with port.actions[name]() as win:
                            rows = read_trace(profile, "right", win)
                        self.assertEqual(rows, [_accepted_action(name), port.observe()["state"]])
                        self.assertEqual(rows[-1]["fields"], {"scene": "config", "selection": "none"})
                        visited.add(name)
                    with port.actions["tconfigmenu.btnexit"]():
                        self.assertEqual(port.observe()["state"]["fields"], {"scene": "title", "selection": "none"})
                        visited.add("tconfigmenu.btnexit")
                port.verify_retained_close()
                self.assertEqual(port.proc.returncode, 0)
            self.assertEqual(visited, set(expected))
            with launch() as port:
                with port.actions["ttitlemenu.btnload"]():
                    self.assertEqual(port.observe()["enabled"], ["tsavemenu.closebutton"])
                    self.assertNotIn("tsavemenu.loadbutton", port.actions)
                with port.actions["tsavemenu.closebutton"]():
                    self.assertEqual(port.observe()["state"]["fields"], {"scene": "title", "selection": "none"})
            port.verify_retained_close()

    def test_raw_identity_across_real_album_selector_and_nonbutton_wait(self):
        with _stage_hy_fixture(self, system="identity_full") as (project, game):
            profile, launch = self._start_raw_identity_fixture(project, game)
            with launch() as port:
                self.assertEqual(port.observe()["enabled"], ["ttitlemenu.btnalbum", "ttitlemenu.btnconfig",
                    "ttitlemenu.btnfreeplay", "ttitlemenu.btnload", "ttitlemenu.btnstart"])
                for action, scene, selection in (
                        ("ttitlemenu.btnalbum", "album", "page_1"),
                        ("talbummenu.pagebtn2", "album", "page_2"),
                        ("talbummenu.exitbtn", "title", "none"),
                        ("ttitlemenu.btnfreeplay", "song_select", "SR01"),
                        # The pristine generated system has only SR01
                        # unlocked. Both genuine wrap clicks keep that item.
                        ("tsongselectmenu.btnnext", "song_select", "SR01"),
                        ("tsongselectmenu.btnback", "song_select", "SR01"),
                        ("tsongselectmenu.btnplay", "rhythm_ready", "SR01")):
                    self.assertIn(action, port.observe()["enabled"])
                    with port.actions[action]() as window:
                        rows = read_trace(profile, "right", window)
                    self.assertEqual(rows, [_accepted_action(action), port.observe()["state"]])
                    self.assertEqual(rows[-1]["fields"], {"scene": scene, "selection": selection})
                    self.assertFalse(port.observe()["catalog_complete"])
                self.assertEqual(port.observe()["enabled"], [])
            port.verify_retained_close()
            with launch() as port:
                with port.actions["ttitlemenu.btnstart"]():
                    self.assertEqual(port.observe()["state"]["fields"], {"scene": "story_wait", "selection": "none"})
                    # This generated stop has no presented message. A
                    # broad story_wait label alone cannot offer advance.
                    self.assertEqual(port.observe()["enabled"], [])
                    self.assertNotIn("advance",port.actions)
            port.verify_retained_close()

    def test_raw_story_requires_current_manual_wait_and_fresh_ordinary_advance(self):
        for control_drag in (False, True):
            with self.subTest(control_drag=control_drag):
                with _stage_hy_fixture(self,system="identity_story") as (project,game):
                    profile, launch = self._start_raw_identity_fixture(project,game,control_drag=control_drag)
                    with launch() as port:
                        self.assertNotIn("advance",port.actions)  # A non-WAIT cannot offer it.
                        with port.actions["ttitlemenu.btnstart"]():
                            self.assertEqual(port.observe()["enabled"],["advance"])
                        old=port.actions["advance"]
                        with old() as window:
                            rows=read_trace(profile,"right",window)
                        self.assertEqual(rows,[_accepted_action("advance"),port.observe()["state"]])
                        self.assertEqual(rows[-1]["fields"],{"scene":"story_wait","selection":"none"})
                        self.assertEqual(port.observe()["enabled"],["advance"])
                        prior=port.history.copy()
                        with self.assertRaises(Refused), old():
                            self.fail("stale manual WAIT retargeted new occurrence")
                        self.assertEqual(port.history,prior)
                        with port.actions["advance"]() as window:
                            rows=read_trace(profile,"right",window)
                        self.assertEqual(rows,[_accepted_action("advance"),port.observe()["state"]])
                        self.assertEqual(port.history,["ttitlemenu.btnstart","advance","advance"])
                        self.assertFalse(port.observe()["catalog_complete"])
                    port.verify_retained_close()


    def test_raw_identity_refuses_alias_guess_disabled_hidden_unknown_or_bad_art(self):
        for variant in ("identity_alias", "identity_disabled", "identity_collision", "identity_obscured", "identity_badart"):
            with self.subTest(variant=variant), _stage_hy_fixture(self, system=variant) as (project, game):
                _, launch = self._start_raw_identity_fixture(project, game)
                with launch() as port:
                    if variant == "identity_disabled":
                        self.assertNotIn("ttitlemenu.btnload", port.actions)
                    with port.actions["ttitlemenu.btnconfig"]():
                        enabled = port.observe()["enabled"]
                        self.assertNotIn("tconfigmenu.bgmvbtnl", enabled)
                        self.assertNotIn("tconfigmenu.unknownoverlay", enabled)
                        self.assertFalse(port.observe()["catalog_complete"])
                        if variant == "identity_alias":
                            # A changed DFM raw component name is a new identity,
                            # even if its callback and resource stayed the same.
                            self.assertIn("tconfigmenu.renamedgaincontrol", port.actions)
                        elif variant == "identity_disabled":
                            self.assertNotIn("tconfigmenu.voicevbtnr", enabled)
                        elif variant == "identity_badart":
                            self.assertEqual(enabled, [])
                    if variant == "identity_alias":
                        with port.actions["tconfigmenu.renamedgaincontrol"]():
                            self.assertEqual(port.observe()["state"]["fields"], {"scene": "config", "selection": "none"})
                    if variant != "identity_badart":
                        with port.actions["tconfigmenu.btnexit"]():
                            pass
                port.verify_retained_close()
                self.assertEqual(port.proc.returncode, 0)

    def test_raw_identity_requires_pinned_unique_loaded_executable_form(self):
        with _stage_hy_fixture(self, system="identity_open") as (project, game):
            _, wrong = self._start_raw_identity_fixture(project, game, source_sha="0" * 64)
            with wrong() as port:
                self.assertEqual(port.observe()["enabled"], [])
                self.assertEqual(port.actions, {})
                self.assertFalse(port.observe()["catalog_complete"])
            port.verify_retained_close()
            from hashlib import sha256
            authored = (game / "FixtureRuntime.exe").read_bytes()
            # Duplicate form classes across two authored sources, then
            # duplicate streams inside a single source. Neither picks a winner.
            (game / "FixtureDuplicate.exe").write_bytes(authored)
            _, duplicate_source = self._start_raw_identity_fixture(project, game)
            with duplicate_source() as port:
                self.assertEqual(port.observe()["enabled"], [])
            port.verify_retained_close()
            (game / "FixtureDuplicate.exe").unlink()
            (game / "FixtureRuntime.exe").write_bytes(authored + authored)
            _, duplicate_stream = self._start_raw_identity_fixture(project, game,
                                                                   source_sha=sha256(authored + authored).hexdigest())
            with duplicate_stream() as port:
                self.assertEqual(port.observe()["enabled"], [])
            port.verify_retained_close()

    def test_raw_identity_stale_lease_and_invalid_ordinal_refuse(self):
        from owned_explorer_pipe import OwnedPortFailure
        with _stage_hy_fixture(self, system="identity_open") as (project, game):
            _, launch = self._start_raw_identity_fixture(project, game)
            with launch() as port:
                config = "ttitlemenu.btnconfig"
                lower = "tconfigmenu.bgmvbtnl"
                close = "tconfigmenu.btnexit"
                with port.actions[config]():
                    old = port.actions[lower]
                with port.actions[close]():
                    pass
                with port.actions[config]():
                    self.assertIn(lower, port.actions)
                prior = port.history.copy()
                with self.assertRaises(Refused), old():
                    self.fail("stale field lease retargeted a later view")
                self.assertEqual(port.history, prior)
                with port.actions[lower]():
                    pass
            port.verify_retained_close()
            for invalid in (b"@99", b"@a1"):
                with self.subTest(invalid=invalid), launch() as port:
                    name = "ttitlemenu.btnconfig"
                    port.codes[name] = invalid # Forge only a generated child request.
                    with self.assertRaisesRegex(OwnedPortFailure, "^port_dispatch$"), port.actions[name]():
                        self.fail("invalid ordinal dispatched an ordinary gesture")
                self.assertEqual(port.proc.returncode, 2)
                with self.assertRaises(OwnedPortFailure):
                    port.verify_retained_close()
            with launch() as port:
                with port.actions["ttitlemenu.btnconfig"]():
                    pass
                # A request carrying a former step cannot resolve a current
                # ordinal even if that ordinal would be valid in this view.
                prior = f"{port.nonce}:0:@00".encode("ascii")
                port.broken = True
                self.assertEqual(port.proc.stdin.write(prior), len(prior))
                port.proc.stdin.flush()
                row = json.loads(port._next())
                self.assertEqual(row, {"nonce": port.nonce, "step": 2, "kind": "refused", "phase": "port_dispatch"})
                self.assertIsNone(port._next())
                self.assertEqual(port.proc.wait(timeout=10), 2)
            with self.assertRaises(Refused):
                port.verify_retained_close()

    def test_raw_identity_independent_catalog_walks_without_alias_guess(self):
        # No port coordinates, opcodes, or callback names enter this reference.
        offers = {"title": {"ttitlemenu.btnconfig": "config", "ttitlemenu.btnload": "load"},
                  "config": {"tconfigmenu.bgmvbtnl": "config", "tconfigmenu.rankhard": "config",
                             "tconfigmenu.btnexit": "title"},
                  "load": {"tsavemenu.closebutton": "title"}}
        for variant in ("identity_open", "identity_alias"):
            with self.subTest(variant=variant), _stage_hy_fixture(self, system=variant) as (project, game):
                profile, launch = self._start_raw_identity_fixture(project, game)
                submitted = []
                class Reference:
                    header = _channel_header(profile, "left")
                    ready = "title"

                    def __init__(self):
                        self.actions = {name: partial(self.act, name) for group in offers.values() for name in group}

                    def observe(self):
                        return {"state": {"event": "scene.ready", "t_us": 0, "fields": {
                            "scene": self.ready, "selection": "none"}}, "enabled": list(offers[self.ready]),
                            "terminal": False, "catalog_complete": False}

                    @contextmanager
                    def act(self, name):
                        submitted.append(name)
                        self.ready = offers[self.ready][name]
                        yield stream(self.header, _accepted_action(name), self.observe()["state"], {"end": True})

                @contextmanager
                def left():
                    yield Reference()

                report = explore(profile, left, launch, max_depth=2, max_edges=6, continuous=True,
                                 report_extra_actions=True)
                passing = {edge["path"] for edge in report["results"] if edge.get("action_window_status") == "pass"}
                config, load = "ttitlemenu.btnconfig", "ttitlemenu.btnload"
                expected = {(config,), (load,), (config, "tconfigmenu.rankhard"),
                            (config, "tconfigmenu.btnexit"), (load, "tsavemenu.closebutton")}
                if variant == "identity_open":
                    expected.add((config, "tconfigmenu.bgmvbtnl"))
                else:
                    self.assertNotIn("tconfigmenu.bgmvbtnl", submitted)
                    self.assertTrue(any(edge["path"] == (config, "tconfigmenu.bgmvbtnl") and
                        edge.get("first") == {"kind": "unsupported_action", "side": "right"}
                        for edge in report["results"]), report)
                self.assertEqual(passing, expected, report)
                self.assertEqual(report["status"], "not_run", report)

    def test_owned_system_catalog_updates_current_bgm_boundary(self):
        from adapters.hy_port import _HY_POINTER_EVENTS
        tree = "c" * 40
        profile = {**self.profile, "right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree},
                   "events": _HY_POINTER_EVENTS}
        with _stage_hy_fixture(self, system="open") as (project, game):
            (game / "SR.ini").write_text("[SR]\nVolumeBGM=100\n", encoding="ascii")
            with start_hy_authored_pointer_port(self.godot, profile, game, port_tree=tree, project=project,
                                                 diagnostic=True, album_entry=True, rhythm_entry=True) as port:
                with port.actions["config"]():
                    self.assertEqual(port.observe()["enabled"], ["bgm_lower", "config_exit"])
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), port.actions["bgm_raise"]():
                    self.fail("clamped arrow is not a demonstrated change")
                with port.actions["bgm_lower"]():
                    self.assertEqual(port.observe()["enabled"], ["bgm_lower", "bgm_raise", "config_exit"])
                with port.actions["bgm_raise"]():
                    self.assertEqual(port.observe()["enabled"], ["bgm_lower", "config_exit"])
                with port.actions["config_exit"]():
                    self.assertEqual(port.observe()["enabled"], ["config", "free_play", "load", "start"])
            port.verify_retained_close()
            self.assertEqual(port.proc.returncode, 0)

    def test_owned_system_catalog_refuses_disabled_controls(self):
        from adapters.hy_port import _HY_POINTER_EVENTS
        tree = "c" * 40
        profile = {**self.profile, "right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree},
                   "events": _HY_POINTER_EVENTS}
        with _stage_hy_fixture(self, system="disabled") as (project, game):
            with start_hy_authored_pointer_port(self.godot, profile, game, port_tree=tree, project=project,
                                                 diagnostic=True, album_entry=True, rhythm_entry=True) as port:
                self.assertEqual(port.observe()["enabled"], ["config", "free_play", "start"])
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), port.actions["load"]():
                    self.fail("disabled load")
                with port.actions["config"]():
                    self.assertEqual(port.observe()["enabled"], ["bgm_raise", "config_exit"])
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), port.actions["bgm_lower"]():
                    self.fail("disabled BGM arrow")
                with port.actions["config_exit"]():
                    self.assertEqual(port.observe()["enabled"], ["config", "free_play", "start"])
                self.assertEqual(port.history, ["config", "config_exit"])
            port.verify_retained_close()
            self.assertEqual(port.proc.returncode, 0)

    def test_owned_local_choices_discover_unknown_sites_and_revisit_only_current_slots(self):
        from adapters.hy_port import HY_LOCAL_CHOICE_ADAPTER, HY_LOCAL_CHOICE_EVENTS, start_hy_local_choice_port

        tree = "c" * 40  # Owned fixture build stamp, not an independent game reference.
        profile = {**self.profile, "id": "hy_local_choice_fixture",
                   "right": {"adapter": HY_LOCAL_CHOICE_ADAPTER, "fingerprint": tree},
                   "events": HY_LOCAL_CHOICE_EVENTS, "route": [{"expect": "hy.local_ready"}]}

        def pick(port, name, scene, enabled):
            with port.actions[name]() as window:
                rows = read_trace(profile, "right", window)
            view = port.observe()
            self.assertEqual(rows, [_accepted_action(name), view["state"]])
            self.assertEqual(view["enabled"], enabled)
            self.assertFalse(view["terminal"])
            self.assertFalse(view["catalog_complete"])
            self.assertEqual(view["state"]["event"], "hy.local_ready")
            fields = view["state"]["fields"]
            self.assertEqual((fields["scene"], fields["selection"]), (scene, "none"))
            if scene == "choice_wait":
                self.assertRegex(fields["site"], r"^hc_[0-9a-f]{24}_(?:0[1-9]|1[0-6])$")
            else:
                self.assertEqual(fields["site"], "none")
            return fields["site"]

        with _stage_hy_fixture(self, story="choices") as (project, game):
            with start_hy_local_choice_port(self.godot, profile, game, port_tree=tree, project=project) as port:
                self.assertEqual(port.observe()["state"]["fields"], {"scene": "title", "selection": "none", "site": "none"})
                pick(port, "start", "story_wait", ["advance"])
                fork = pick(port, "advance", "choice_wait", ["choose_0", "choose_2"])
                retired_slot, retained_common = port.actions["choose_2"], port.actions["choose_0"]
                nested = pick(port, "choose_2", "choice_wait", ["choose_0", "choose_3"])
                self.assertNotEqual(nested, fork)
                for stale in (retired_slot, retained_common):
                    with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), stale():
                        self.fail("a stale callback must not spend its ordinal in the next menu")
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), port.actions["choose_2"]():
                    self.fail("the new menu does not offer the old slot")
                self.assertEqual(port.history, ["start", "advance", "choose_2"])
                self.assertEqual(pick(port, "choose_0", "choice_wait", ["choose_0", "choose_2"]), fork)
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), retained_common():
                    self.fail("matching local identity is not a fresh menu occurrence")
                self.assertEqual(pick(port, "choose_2", "choice_wait", ["choose_0", "choose_3"]), nested)
                updated = pick(port, "choose_3", "choice_wait", ["choose_0", "choose_2"])
                self.assertNotIn(updated, (fork, nested))  # Same site/labels, different authored list.
                pick(port, "choose_0", "story_wait", ["advance"])
                self.assertEqual(len(port.history), 7)
            with start_hy_local_choice_port(self.godot, profile, game, port_tree=tree, project=project) as other:
                pick(other, "start", "story_wait", ["advance"])
                first = pick(other, "advance", "choice_wait", ["choose_0", "choose_2"])
                self.assertNotEqual(fork, first)  # Opaque names cannot equate separate sessions.

        from reference_replay import replay_recorded_reference
        result = replay_recorded_reference(
            profile, io.BytesIO(b""), lambda: self.fail("local IDs must not start a semantic replay"),
            source="generated_fixture", expected_sha256="0" * 64, admit_state=lambda _: True)
        self.assertEqual(result["first"], {"kind": "recording_scope", "side": "left"})

    def test_recorded_reference_drives_normal_hy_launcher(self):
        from hashlib import sha256
        from reference_replay import replay_owned_semantic_reference

        reference = self.profile["left"]
        header = _channel_header(self.profile, "left")

        def view(scene, selection, enabled):
            state = {"event": "scene.ready", "t_us": 0, "fields": {"scene": scene, "selection": selection}}
            return {"state": state, "enabled": enabled, "terminal": False, "catalog_complete": False}

        title = view("title", "none", ["free_play", "start"])
        selector = view("song_select", "SR01", ["back", "exit", "next"])
        with self._staged_title() as (project, game):
            for wrong in (False, True):
                with self.subTest(wrong=wrong):
                    # An independent reference can expect Next to advance.
                    # The actual generated port keeps SR01 in a fresh profile.
                    later = view("song_select", "SR02", ["back", "exit", "next"]) if wrong else selector
                    recording = {"schema": 1, "header": header, "initial": title, "end": True,
                                 "steps": [{"action": action, "ready": ready,
                                            "window": [header, _accepted_action(action), ready["state"], {"end": True}]}
                                           for action, ready in [("free_play", selector), ("next", later)]]}
                    raw = json.dumps(recording).encode("ascii")
                    report = replay_owned_semantic_reference(
                        "hy", io.BytesIO(raw), reference_identity=reference, source="generated_fixture",
                        expected_sha256=sha256(raw).hexdigest(), godot=self.godot, game=game, project=project,
                        port_tree="c" * 40)
                    self.assertEqual(report["profile"], "hy_owned_recorded_semantic")
                    self.assertFalse(report["original_live"])
                    rows = report["results"]
                    self.assertEqual([row["path"] for row in rows],
                                     [(), ("free_play",), ("free_play", "next")], report)
                    self.assertEqual(rows[1]["action_window_status"], "pass", report)
                    if wrong:
                        self.assertEqual(report["status"], "diff", report)
                        self.assertEqual(rows[-1]["first"],
                                         {"kind": "wrong_payload", "step": 1, "event": "scene.ready",
                                          "fields": ["selection"]}, report)
                        self.assertNotIn("recorded_path_status", report)
                    else:
                        self.assertEqual((report["status"], report.get("recorded_path_status")),
                                         ("not_run", "pass"), report)
                        self.assertEqual(rows[-1]["action_window_status"], "pass", report)
                    self.assertTrue(any(f["kind"] == "recorded_offer_without_window" for f in report["frontier"]))

    def test_owned_generated_free_play_naturally_returns_and_reoffers_real_selector(self):
        from generated_explorer_pipe import generated_port
        from owned_explorer_pipe import walk_owned_actions
        from adapters.hy_port import _HY_POINTER_EVENTS, _hy_pointer_state

        profile = {**self.profile, "events": _HY_POINTER_EVENTS}
        initial = {"scene": "title", "selection": "none"}
        selected = {"scene": "song_select", "selection": "SR01"}

        def allowed(fields):
            return {"free_play"} if fields == initial else {"play", "exit"} if fields == selected else set()

        for variant in (0, 1):
            with self.subTest(variant=variant):
                sessions = []
                with generated_port("hy_rhythm_return", _hy_pointer_state, profile, variant, sessions) as port:
                    states, frontier = walk_owned_actions(profile, port, initial, allowed,
                                                         preferred_action="play", prefer_once=True)
                self.assertTrue(port._closed)
                self.assertEqual(states[:4], [initial, selected, selected, initial])
                self.assertEqual(port.history[:3], ["free_play", "play", "exit"])
                self.assertEqual(frontier, "action_limit")
                self.assertEqual(len(states), port.action_limit + 1)

    def test_owned_generated_rhythm_end_does_not_accept_abort_or_unwitnessed_return(self):
        from generated_explorer_pipe import generated_port
        from owned_explorer_pipe import OwnedPortFailure, walk_owned_actions
        from adapters.hy_port import _HY_POINTER_EVENTS, _hy_pointer_state

        profile = {**self.profile, "events": _HY_POINTER_EVENTS}
        initial = {"scene": "title", "selection": "none"}
        cases = ("abort", "truncated", "owner", "missing_result", "missing_score", "stale_selector_redrawn")
        for variant, reason in enumerate(cases, 2):
            with self.subTest(reason=reason):
                sessions = []
                with self.assertRaises(OwnedPortFailure) as caught:
                    with generated_port("hy_rhythm_return", _hy_pointer_state, profile, variant, sessions) as port:
                        walk_owned_actions(profile, port, initial,
                            lambda fields: {"free_play"} if fields == initial else {"play", "exit"},
                            preferred_action="play")
                self.assertEqual(caught.exception.args, (reason,))
                _, attempts = sessions[0]
                self.assertEqual(attempts, ["free_play", "play"])
                self.assertFalse(port._closed)  # No synthetic end or follow-up selector input.

    def test_recorded_play_reaches_only_actual_owned_rhythm_canvas(self):
        from hashlib import sha256
        from reference_replay import replay_owned_semantic_reference

        reference = self.profile["left"]
        header = _channel_header(self.profile, "left")

        def view(scene, selection, enabled):
            state = {"event": "scene.ready", "t_us": 0, "fields": {"scene": scene, "selection": selection}}
            return {"state": state, "enabled": enabled, "terminal": False, "catalog_complete": False}

        title = view("title", "none", ["free_play", "start"])
        selector = view("song_select", "SR01", ["back", "exit", "next", "play"])
        for case, expected in (("ready", "SR01"), ("ready", "SR02"), ("disabled", "SR01"), ("no_audio", "SR01")):
            with self.subTest(case=case, expected=expected), _stage_hy_fixture(self, rhythm=case) as (project, game):
                steps = [("free_play", selector), ("play", view("rhythm_ready", expected, []))]
                recording = {"schema": 1, "header": header, "initial": title, "end": True,
                             "steps": [{"action": action, "ready": ready,
                                        "window": [header, _accepted_action(action), ready["state"], {"end": True}]}
                                       for action, ready in steps]}
                raw = json.dumps(recording).encode("ascii")
                report = replay_owned_semantic_reference(
                    "hy", io.BytesIO(raw), reference_identity=reference, source="generated_fixture",
                    expected_sha256=sha256(raw).hexdigest(), godot=self.godot, game=game, project=project,
                    port_tree="c" * 40, hy_rhythm_entry=True)
                self.assertFalse(report["original_live"])
                rows = report["results"]
                self.assertEqual([row["path"] for row in rows],
                                 [(), ("free_play",), ("free_play", "play")], report)
                self.assertEqual(rows[1]["action_window_status"], "pass", report)
                if case == "ready" and expected == "SR01":
                    self.assertEqual((report["status"], report.get("recorded_path_status")),
                                     ("not_run", "pass"), report)
                    self.assertEqual(rows[-1]["action_window_status"], "pass", report)
                elif case == "ready":
                    self.assertEqual(report["status"], "diff", report)
                    self.assertEqual(rows[-1]["first"], {"kind": "wrong_payload", "step": 1,
                                     "event": "scene.ready", "fields": ["selection"]}, report)
                else:
                    self.assertEqual(report["status"], "not_run", report)
                    reason = "action_catalog_incomplete" if case == "disabled" else "adapter_error"
                    self.assertEqual(rows[-1]["first"], {"kind": reason, "side": "right"}, report)
                    self.assertNotIn("recorded_path_status", report)

    def test_continuous_rhythm_goal_follows_actual_owned_player_offers(self):
        import run_hy_port_authored_smoke as smoke

        expected = {
            "ready": {"status": "not_run", "reason": "glyph_source_unavailable"},
            "live": {"status": "observed", "note_motion": "bounced", "treble": "animated",
                     "upper_art": "matched_samples", "software_mix": "nonquiet", "key_voice": "started"},
            "live_overlap": {"status": "not_run", "reason": "note_overlap"},
        }
        expected["live_long"] = expected["live"]
        expected["live_post_late_miss"] = {**expected["live"], "treble": "animated_prefix"}
        expected["live_post_early_miss"] = {"status": "not_run", "reason": "post_hit_miss_interference"}
        for case in (*expected, "disabled", "no_audio"):
            with self.subTest(case=case), _stage_hy_fixture(self, rhythm=case) as (project, game):
                histories = []

                @contextmanager
                def watch(*args, **options):
                    with start_hy_authored_pointer_port(*args, **options) as port:
                        try:
                            yield port
                        finally:
                            histories.append(port.history.copy())

                phases = []
                with patch.object(smoke, "start_hy_authored_pointer_port", watch):
                    result, code = smoke._pointer_only(game, self.godot, "f" * 40, project,
                                                       phases.append, rhythm_entry=True)
                history, = histories
                if case in expected:
                    self.assertEqual(history, ["free_play", "play"])
                    self.assertEqual(code, 3, result)
                    self.assertEqual(result, {"status": "not_run", "first": {"kind": "original_not_run"},
                        "original": "not_run", "right": {"status": "observed", "catalog_complete": False,
                        "frontier": "actions_unverified", "rhythm_ready": True, "verified_steps": 2,
                        "rhythm_window": expected[case]}})
                else:
                    self.assertEqual((result, code), ("POINTER_UNVERIFIED", 2))
                    if case == "disabled":
                        self.assertNotIn("play", history)
                        self.assertIn("start", history)  # Generic fallback took a different offered branch.
                    else:
                        self.assertEqual(history, ["free_play", "play"])  # Attempted, not settled.
                        self.assertEqual(phases[-1], "port_settlement")

    def test_owned_rhythm_window_is_not_released_if_owned_save_cleanup_refuses(self):
        import run_hy_port_authored_smoke as smoke

        with _stage_hy_fixture(self, rhythm="ready") as (project, game):
            phases = []
            with patch("adapters.hy_port._verify_hy_pointer_saves", side_effect=Refused("unexported test path")) as verify:
                receipt, code = smoke._pointer_only(game, self.godot, "f" * 40, project, phases.append, rhythm_entry=True)
            verify.assert_called_once()
            self.assertEqual((receipt, code), ("POINTER_UNVERIFIED", 2))
            self.assertEqual(phases[-1], "port_save_scope")

    def test_owned_pointer_smoke_follows_staged_launcher_offers(self):
        from run_hy_port_authored_smoke import _pointer_only

        with self._staged_title() as (project, game):
            result, code = _pointer_only(game, self.godot, "f" * 40, project)
            timed, timed_code = _pointer_only(game, self.godot, "f" * 40, project, acceptance_timing=True)
        self.assertEqual(code, 3, result)
        self.assertEqual(timed_code, code, timed)
        samples = timed["right"].pop("acceptance_timing")
        self.assertEqual(len(samples), result["right"]["verified_steps"])
        self.assertEqual(samples[-1]["action"], "start")
        phase = samples[-1].pop("start_phases")
        self.assertEqual(phase["status"], "observed", phase)
        self.assertEqual(sum(phase["same_phase_wall_us"].values()) + phase["unattributed_wall_us"],
                         samples[-1]["duration_us"])
        self.assertLessEqual(phase["first_non_title_cpu_us"], phase["first_avg_cpu_us"])
        self.assertIsNotNone(phase["preparation"])
        _assert_observed_durations(self, samples)
        self.assertEqual(timed, result)
        self.assertEqual(result, {
            "status": "not_run", "first": {"kind": "original_not_run"}, "original": "not_run",
            "right": {"status": "observed", "catalog_complete": False, "frontier": "actions_unverified",
                      "verified_steps": 4},
        })

    def test_owned_pointer_discards_real_authored_read_file_only_after_the_child_closes(self):
        from run_hy_port_authored_smoke import _pointer_only
        from adapters.hy_port import _verify_hy_pointer_saves

        with self._staged_title(authored_read=True) as (project, game), tempfile.TemporaryDirectory() as exterior:
            outside = Path(exterior).resolve()
            real_saves = outside / "user-save-sentinel"
            real_saves.write_bytes(b"outside-owned-root")
            for unexpected in (False, True):
                with self.subTest(unexpected=unexpected):
                    directories = []
                    phases = []

                    def inspect(folder):
                        directories.append(folder.parent)
                        self.assertEqual(folder.name, "owned-saves")
                        self.assertNotEqual(folder.parent, outside)
                        install, = folder.iterdir()
                        ledger, = install.iterdir()
                        self.assertEqual(ledger.name, "SRAuthoredRead-v1.dat")
                        self.assertEqual(ledger.read_bytes()[:8], b"UHR1\x01\x00\x00\x00")
                        if unexpected:
                            (install / ".unexpected").write_bytes(b"generated refusal")
                        _verify_hy_pointer_saves(folder)

                    with patch("adapters.hy_port._verify_hy_pointer_saves", inspect), patch.dict(os.environ, {
                            "URGAL_OWNED_EXPLORER_SAVE_DIR": str(outside), "HOME": str(outside),
                            "APPDATA": str(outside), "USERPROFILE": str(outside)}):
                        result, code = _pointer_only(game, self.godot, "e" * 40, project, phases.append,
                                                     acceptance_timing=True)
                    self.assertEqual(phases[-3:], ["port_close", "port_child_exit", "port_save_scope"])
                    self.assertEqual(len(directories), 1)
                    self.assertFalse(directories[0].exists(), "owned scope was not removed after process exit")
                    self.assertEqual(list(outside.iterdir()), [real_saves])
                    self.assertEqual(real_saves.read_bytes(), b"outside-owned-root")
                    if unexpected:
                        self.assertEqual((result, code), ("POINTER_UNVERIFIED", 2))
                    else:
                        self.assertEqual(code, 3, result)
                        samples = result["right"].pop("acceptance_timing")
                        self.assertEqual(len(samples), 4)
                        self.assertEqual(samples[-1]["action"], "start")
                        phase = samples[-1].pop("start_phases")
                        self.assertEqual(phase["status"], "observed", phase)
                        _assert_observed_durations(self, samples)
                        self.assertEqual(result, {
                            "status": "not_run", "first": {"kind": "original_not_run"}, "original": "not_run",
                            "right": {"status": "observed", "catalog_complete": False,
                                      "frontier": "actions_unverified", "verified_steps": 4},
                        })

    def test_opened_owned_pointer_reports_a_closed_boot_refusal_on_empty_game(self):
        from owned_explorer_pipe import OwnedPortFailure
        from adapters.hy_port import _HY_POINTER_EVENTS

        with tempfile.TemporaryDirectory(prefix="urgal-hy-empty-fixture-") as empty:
            tree = "f" * 40
            profile = {"right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree},
                       "events": _HY_POINTER_EVENTS}
            with self.assertRaisesRegex(OwnedPortFailure, "^port_boot$"):
                with start_hy_authored_pointer_port(self.godot, profile, empty, port_tree=tree, diagnostic=True):
                    self.fail("missing owned game was offered to the walker")

    def test_owned_pointer_diagnostic_refuses_a_trailing_close_byte_and_withholds_timing(self):
        from owned_explorer_pipe import OwnedPortFailure
        from adapters.hy_port import _HY_POINTER_EVENTS

        tree = "f" * 40
        profile = {"right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree}, "events": _HY_POINTER_EVENTS}
        with self._staged_title() as (project, game):
            with start_hy_authored_pointer_port(self.godot, profile, game, port_tree=tree,
                                                 project=project, diagnostic=True, acceptance_timing=True) as port:
                with port.actions["start"]() as window:
                    rows = read_trace(profile, "right", window)
                self.assertEqual((len(rows), rows[0]), (2, _accepted_action("start")))
                self.assertEqual(port._acceptance_timings[0]["start_phases"]["status"], "observed")
                with self.assertRaises(Refused):
                    _ = port.acceptance_timings
                port._send(b"Xx")  # Owned synthetic child, deliberately invalid close with extra data.
                port.proc.stdin.close()
                with self.assertRaisesRegex(OwnedPortFailure, "^port_close$"):
                    port._reply("closed", set())
                self.assertEqual(port.proc.returncode, 2)
                self.assertEqual(port.history, ["start"])
            with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                _ = port.acceptance_timings

    def test_hy_refuses_an_entis_only_action_code(self):
        with _start_generated_title_port(self.godot, self.profile, _HY_CHANNEL, "both", self.accepted) as port:
            with self.assertRaisesRegex(Refused, "explore_action_receipt"):
                port._finish(_ENTIS_CHANNEL.codes["config"], "action", {"accepted", "scene"})
            self.assertEqual(port.proc.wait(timeout=_CHANNEL_TIMEOUT), 2)
        self.assertEqual(self.accepted, [])


@unittest.skipUnless(_CHANNEL_GODOT, "opt-in generated Godot channel")
class HyGeneratedStoryContinuationTests(unittest.TestCase):
    def test_extended_owned_story_walk_keeps_ordered_dialogue_receipts(self):
        from run_hy_port_authored_smoke import _pointer_only

        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        with _stage_hy_fixture(self, story="repeat") as (project, game):
            report, rc = _pointer_only(game, self.godot, "f" * 40, project, extended_continuation=True)
        self.assertEqual((report["original"], report["status"], rc), ("not_run", "not_run", 3), report)
        samples = report["right"].pop("dialogue_timing")
        self.assertEqual(report["right"], {"status": "observed", "catalog_complete": False,
                         "frontier": "action_limit", "verified_steps": 16, "verified_story_advances": 12}, report)
        self.assertEqual(len(samples), 12, samples)
        for sample in samples:
            self.assertEqual(sample["status"], "observed", sample)
            self.assertTrue(0 <= sample["consume_us"] <= sample["emit_us"]
                            <= sample["first_text_state_cpu_us"] <= sample["ready_us"] <= 60_000_000, sample)

    def test_owned_story_advances_same_text_and_wait_across_real_script_loads(self):
        from run_hy_port_authored_smoke import _pointer_only

        self.godot = Path(_CHANNEL_GODOT).resolve(strict=True)
        for script in ("repeat", "reload", "paced", "voice", "timer"):
            with self.subTest(script=script), _stage_hy_fixture(self, story=script) as (project, game):
                result, code = _pointer_only(game, self.godot, "f" * 40, project)
                self.assertEqual(code, 3, result)
                samples = result["right"].pop("dialogue_timing")
                self.assertEqual(len(samples), 4, samples)
                for sample in samples:
                    self.assertEqual(sample["status"], "observed", sample)
                    self.assertTrue(0 <= sample["consume_us"] <= sample["emit_us"]
                                    <= sample["first_text_state_cpu_us"] <= sample["ready_us"] <= 60_000_000, sample)
                    detail = sample["detail"]
                    self.assertEqual(detail["status"], "observed", sample)
                    self.assertLessEqual(detail["authored_text_us"], detail["logical_first_us"], sample)
                    self.assertLessEqual(detail["logical_first_us"], sample["first_text_state_cpu_us"], sample)
                    self.assertEqual(detail["voice_calls"], int(script == "voice"), sample)
                    self.assertEqual(detail["voice_streams"], int(script == "voice"), sample)
                    if script != "voice":
                        self.assertEqual(detail["voice_us"], 0, sample)
                    waits = detail["pre_text_wait"]
                    self.assertEqual(waits["status"], "observed", sample)
                    self.assertEqual(sum(waits[k] for k in ("panel_transition_us", "script_timer_us",
                                                            "stage_transition_us", "unattributed_us")),
                                     detail["authored_text_us"] - sample["consume_us"], sample)
                    if script == "timer":
                        self.assertGreater(waits["script_timer_us"], 100_000, sample)
                    else:
                        self.assertEqual(waits["script_timer_us"], 0, sample)
                    if script == "paced":
                        self.assertGreater(detail["reveal_delay_units"], 0, sample)
                        self.assertLess(sample["first_text_state_cpu_us"], sample["ready_us"], sample)
                self.assertEqual(result["right"], {"status": "observed", "catalog_complete": False,
                                 "frontier": "action_limit", "verified_steps": 8,
                                 "verified_story_advances": 4}, result)
                self.assertEqual(result["original"], "not_run")

class HyDialogueTimingBoundaryTests(unittest.TestCase):
    def test_receipt_is_bound_to_advance_and_ordered_cpu_text_state(self):
        from adapters.hy_port import _hy_dialogue_timing, _hy_pointer_state

        story = _hy_pointer_state({"scene": "story_wait"})
        title = _hy_pointer_state({"scene": "title"})
        unknown = {"status": "unobserved"}
        phases = {"status": "observed", "consume_us": 0, "emit_us": 3,
                  "first_text_state_cpu_us": 7}
        good = {"status": "observed", "duration_us": 10, "dialogue_phases": phases}

        def verify(sample, prior=story, action="advance", state=story,
                   enabled=("advance",), media=None):
            return _hy_dialogue_timing(sample, prior, action, state, enabled, media)

        self.assertEqual(verify(good), good)
        self.assertEqual(verify(unknown), unknown)
        no_phases = {**good, "dialogue_phases": unknown}
        self.assertEqual(verify(no_phases), no_phases)
        self.assertEqual(verify(unknown, title, "start", story, ()), unknown)
        detail = {"authored_text_us": 2, "compose_us": 1, "dispatch_return_us": 3, "logical_first_us": 3,
                  "reveal_delay_units": 30000, "status": "observed", "texture_update_call_us": 2,
                  "voice_calls": 1, "voice_streams": 1, "voice_us": 2}
        for extra in (detail, unknown):
            qualified = {**good, "dialogue_phases": {**phases, "detail": extra}}
            self.assertEqual(verify(qualified), qualified)
        waits = {"panel_transition_us": 0, "script_timer_us": 1, "stage_transition_us": 0,
                 "unattributed_us": 1, "max_callback_gap_us": 1, "skipped_pairs": 0, "status": "observed"}
        for extra in (waits, unknown):
            qualified = {**good, "dialogue_phases": {**phases, "detail": {**detail, "pre_text_wait": extra}}}
            self.assertEqual(verify(qualified), qualified)
        for invalid_wait in ({**waits, "script_timer_us": 2}, {**waits, "unattributed_us": 0},
                             {**waits, "panel_transition_us": True}, {**waits, "max_callback_gap_us": 3},
                             {**waits, "skipped_pairs": 1000001}, {**waits, "source": "private"},
                             {"status": "unobserved", "unattributed_us": 2}):
            with self.subTest(invalid_wait=invalid_wait), self.assertRaises(Refused):
                verify({**good, "dialogue_phases": {**phases, "detail": {**detail, "pre_text_wait": invalid_wait}}})
        for invalid in ({**detail, "authored_text_us": 4}, {**detail, "logical_first_us": 1},
                        {**detail, "logical_first_us": 8}, {**detail, "dispatch_return_us": 11},
                        {**detail, "compose_us": 3}, {**detail, "texture_update_call_us": 4},
                        {**detail, "voice_us": 3}, {**detail, "voice_calls": 0}, {**detail, "voice_calls": 33}, {**detail, "voice_streams": 2},
                        {**detail, "reveal_delay_units": 30001}, {**detail, "voice_us": False},
                        {**detail, "source": "private"}, {**unknown, "voice_us": 0}):
            with self.subTest(invalid=invalid), self.assertRaises(Refused):
                verify({**good, "dialogue_phases": {**phases, "detail": invalid}})
        bad = [{**good, "dialogue_phases": v} for v in (
            None, {}, {**unknown, "emit_us": 3},
            {**phases, "consume_us": True}, {**phases, "consume_us": -1},
            {**phases, "consume_us": 4}, {**phases, "emit_us": 8},
            {**phases, "first_text_state_cpu_us": 11},
            {**phases, "first_text_state_cpu_us": 7.0}, {**phases, "content": "private"},
        )] + [{**good, "duration_us": 0}, {**good, "duration_us": 60000001},
              {**good, "duration_us": True}, {"status": "observed", "duration_us": 10}]
        for sample in bad:
            with self.subTest(sample=sample), self.assertRaises(Refused):
                verify(sample)
        for kwargs in ({"prior": title}, {"state": title}, {"action": "start"},
                       {"enabled": ("advance", "exit")}, {"media": {"count": 1}}):
            with self.subTest(kwargs=kwargs), self.assertRaises(Refused):
                verify(good, **kwargs)

class EntisFinalCatalogReasonTests(unittest.TestCase):
    def test_ordinal_reason_is_bound_to_final_parked_story_without_catalog_claim(self):
        from adapters.entis_port import ENTIS_STORY_FRONTIER_REASONS, _entis_catalog_reason, _entis_input_state

        story = _entis_input_state({"scene": "story_wait", "modal_depth": 0}, story_successor=True)
        title = _entis_input_state({"scene": "title", "modal_depth": 0})
        for reason in ENTIS_STORY_FRONTIER_REASONS:
            self.assertEqual(_entis_catalog_reason(reason, story, ()), reason)
            with self.assertRaises(Refused):
                _entis_catalog_reason(reason, story, ("advance",))
            with self.assertRaises(Refused):
                _entis_catalog_reason(reason, title, ())
        self.assertEqual(_entis_catalog_reason("advance_available", story, ("advance",)), "advance_available")
        self.assertEqual(_entis_catalog_reason("not_story_wait", title, ("config",)), "not_story_wait")
        for reason in ("advance_available", "not_story_wait", "", "private/path", None, True):
            with self.assertRaises(Refused):
                _entis_catalog_reason(reason, story, ())


class AuthoredTitleFactoryTests(unittest.TestCase):
    def test_authored_session_uses_prepared_project_and_separate_identity(self):
        tree = "a" * 40
        identity = {"adapter": HY_AUTHORED_ADAPTER, "fingerprint": tree}
        with patch("title_channel.start_title_port") as launch:
            with self.assertRaisesRegex(Refused, "unsupported_fingerprint"):
                start_hy_authored_title_port(sys.executable, _hy_generated_profile(), ROOT, port_tree=tree)
            launch.assert_not_called()
            result = start_hy_authored_title_port(sys.executable, {"right": identity}, ROOT, port_tree=tree)
            positional, kwargs = launch.call_args
            self.assertIs(result, launch.return_value)
            self.assertEqual(positional[1].script, "tools/runtime_compare/drivers/hy_title_channel.gd")
            self.assertEqual(positional[2], {"schema": 1, **identity, "status": "ready"})
            self.assertEqual(positional[3], (str(ROOT.resolve()),))
            self.assertEqual(kwargs["project"] / "project.godot", ROOT.parent.parent / "project.godot")

    def test_continuous_hy_factory_rejects_one_action_identity_and_wrong_state_schema(self):
        tree = "d" * 40
        profile = _hy_generated_profile()
        with patch("adapters.hy_port.start_owned_port") as launch:
            for adapter, reason in ((HY_AUTHORED_ADAPTER, "unsupported_fingerprint"),
                                    (HY_POINTER_ADAPTER, "explore_state")):
                candidate = {**profile, "right": {"adapter": adapter, "fingerprint": tree}}
                with self.assertRaisesRegex(Refused, "^" + reason + "$"):
                    start_hy_authored_pointer_port(sys.executable, candidate, ROOT, port_tree=tree)
            identity = {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree}
            events = {"scene.ready": {"fields": {"scene": "str", "selection": "str"}},
                      "action.accepted": {"fields": {"name": "str"}}}
            for schema in ({**events, "audio.cue": {"fields": {"cue": "str"}}},
                           {**events, "scene.ready": {**events["scene.ready"], "max_delta_us": 10}}):
                with self.assertRaisesRegex(Refused, "^explore_state$"):
                    start_hy_authored_pointer_port(sys.executable, {"right": identity, "events": schema},
                                                  ROOT, port_tree=tree)
            launch.assert_not_called()

    def test_continuous_entis_factory_requires_its_untimed_semantic_profile(self):
        tree = "e" * 40
        events = {"scene.ready": {"fields": {"scene": "str", "modal_depth": "int"}},
                  "action.accepted": {"fields": {"name": "str"}}}
        with patch("adapters.entis_port.start_owned_port") as launch:
            for adapter, schema, reason in (
                    (ENTIS_AUTHORED_ADAPTER, events, "unsupported_fingerprint"),
                    (ENTIS_INPUT_ADAPTER, _entis_generated_profile()["events"], "explore_state"),
                    (ENTIS_INPUT_ADAPTER, {**events, "frame.submit": {"fields": {}}}, "explore_state"),
                    (ENTIS_INPUT_ADAPTER, {**events, "scene.ready": {**events["scene.ready"], "max_delta_us": 1}},
                     "explore_state")):
                profile = {"right": {"adapter": adapter, "fingerprint": tree}, "events": schema}
                with self.assertRaisesRegex(Refused, "^" + reason + "$"):
                    start_entis_authored_input_port(sys.executable, profile, ROOT, port_tree=tree)
            launch.assert_not_called()
        for state in ({"scene": "title", "modal_depth": 1}, {"scene": "front_modal", "modal_depth": 0},
                      {"scene": "front_modal", "modal_depth": True}, {"scene": "front_modal", "modal_depth": 65},
                      {"scene": "front_modal", "modal_depth": 1, "local_instance": 3}):
            with self.assertRaisesRegex(Refused, "^explore_settlement$"):
                _entis_input_state(state)


@unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "requires real generated Godot sessions")
class ReplayTypedLiveGeneratedTests(unittest.TestCase):
    def test_real_hy_and_entis_replay_preserves_blocked_prefix_and_closes_actual_children(self):
        from generated_explorer_pipe import generated_port
        import test_hy_generated_explorer as hy
        import test_entis_generated_explorer as entis
        for fixture, source, layout, first, child, fields, side in (
                ("hy",hy,1,"free_play","next",{"scene":"str","selection":"str"},"left"),
                ("entis",entis,0,"config","cancel_request",{"page":"str"},"right")):
            with self.subTest(fixture=fixture):
                event="scene.ready" if fixture=="hy" else "window.ready"
                p=load_profile(stream({"schema":1,"id":fixture+"_typed_replay_refusal",
                    "left":{"adapter":"independent_generated_model","fingerprint":fixture+"-model"},
                    "right":{"adapter":"actual_generated_child","fingerprint":fixture+"-fixture"},
                    "events":{event:{"fields":fields},"action.accepted":{"fields":{"name":"str"}}},
                    "route":[{"expect":event}]}))
                sources, children, sessions = [], [], []
                def refuse(): raise Refused("explore_media_coverage")
                @contextmanager
                def left():
                    model=source._Reference(p,layout,False,False,None if fixture=="entis" else False)
                    sources.append(model)
                    if side=="left" and len(sources)==3: model.actions[first]=refuse
                    yield model
                @contextmanager
                def right():
                    with generated_port(fixture,source._parse_state,p,layout,sessions) as port:
                        children.append(port)
                        if side=="right" and len(children)==3: port.actions[first]=refuse
                        yield port
                report=explore(p,left,right,report_extra_actions=True,prune_unpaired_actions=True,
                               max_edges=2,max_depth=2)
                self.assertEqual(len(children),3,report)
                self.assertEqual([port.history for port in children],[[],[first],[]])
                self.assertEqual(report["results"][-1],{"path":(first,child),"status":"not_run",
                    "first":{"kind":"explore_media_coverage","side":side,"replay_at":(first,)}},report)
                self.assertEqual(report["results"][1]["action_window_status"],"pass")
                for port in children: port.verify_retained_close()


    def test_fair_generated_hy_and_entis_visit_multiple_parents_with_known_difference(self):
        from hashlib import sha256
        from generated_explorer_pipe import generated_port
        from canvas_phase_window import phase_events
        from test_hy_title_explore import GeneratedControlRPC
        import hy_title_explore as hy
        import test_entis_generated_explorer as entis
        from adapters.hy_port import start_hy_authored_control_identity_port

        self.godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        for fixture in ("hy", "entis"):
            with self.subTest(fixture=fixture):
                if fixture == "hy":
                    base = hy.title_profile("1" * 40, control_identity=True)
                    first = "ttitlemenu.btnconfig"
                    max_edges, max_depth = 6, 2
                else:
                    base = load_profile(stream({"schema": 1, "id": "entis_fair_source",
                        "left": {"adapter": "independent_generated_model", "fingerprint": "entis-fair-model"},
                        "right": {"adapter": "actual_generated_child", "fingerprint": "entis-fair-fixture"},
                        "events": {"window.ready": {"fields": {"page": "str"}},
                                   "action.accepted": {"fields": {"name": "str"}}, **phase_events()},
                        "route": [{"expect": "window.ready"}]}))
                    first = "config"
                    max_edges, max_depth = 4, 3
                profile = {**base, "id": fixture + "_fair_frontier", "events": {**base["events"],
                    "fixture.value": {"fields": {"name": "str", "value": "int"}},
                    "fixture.audio_started": {"fields": {"cue": "str"}},
                    "fixture.audio_coverage": {"fields": {"status": "str"}}}}
                owned = []

                class Measured:
                    # Wrap only the already closed generated receipt; do not
                    # replace advertised actions, owner lease, or port state.
                    def __init__(self, peer, side):
                        self.peer, self.side = peer, side
                    def __getattr__(self, name):
                        return getattr(self.peer, name)
                    @property
                    def actions(self):
                        return {action: partial(self.measure, action, callback)
                                for action, callback in self.peer.actions.items()}

                    @contextmanager
                    def measure(self, action, callback):
                        with callback() as receipt:
                            rows = read_trace(base, self.side, receipt)
                            t = rows[-1]["t_us"]
                            first_action = action == first
                            more = []
                            if first_action and self.side == "left":
                                more.append({"event": "fixture.audio_started", "t_us": t, "fields": {"cue": "test"}})
                            more.append({"event": "fixture.audio_coverage", "t_us": t, "fields": {
                                "status": "unverified" if first_action and self.side == "right" else "observed"}})
                            if first_action:
                                more.append({"event": "fixture.value", "t_us": t, "fields": {
                                    "name": "test", "value": 7 if self.side == "right" else 5}})
                            yield stream(self.header, *rows[:-1], *more, rows[-1], {"end": True})

                if fixture == "hy":
                    title, album1, album2 = ("title", "none"), ("album", "page_1"), ("album", "page_2")
                    config, song = ("config", "none"), ("song_select", "SR01")
                    offers = {title: {"ttitlemenu.btnalbum": album1, first: config, "ttitlemenu.btnfreeplay": song},
                        album1: {"talbummenu.exitbtn": title, "talbummenu.pagebtn2": album2},
                        album2: {"talbummenu.exitbtn": title},
                        config: {"tconfigmenu.advbtnnormalset": config, "tconfigmenu.animeoff": config,
                                 "tconfigmenu.bgmvbtnl": config, "tconfigmenu.btnexit": title},
                        song: {"tsongselectmenu.btnexit": title}}

                    @contextmanager
                    def left():
                        rpc = GeneratedControlRPC(offers)
                        with patch.object(hy, "foreground_owned_client", return_value=99), \
                                patch.object(hy, "tap_owned_client", side_effect=rpc.tap), \
                                patch.object(hy, "sleep"):
                            waiter = hy.ClosedOfferWaiter()
                            try:
                                yield Measured(hy.OriginalControlCatalog(rpc.live(), base, waiter), "left")
                            finally:
                                self.assertTrue(waiter.reap_after_close())

                    @contextmanager
                    def right():
                        with start_hy_authored_control_identity_port(self.godot, base, game, port_tree="1" * 40,
                                dfm_source_sha=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest(),
                                project=project) as peer:
                            owned.append(peer)
                            yield Measured(peer, "right")

                    stage = _stage_hy_fixture(self, system="identity_full")
                else:
                    @contextmanager
                    def left():
                        yield Measured(entis._Reference(base, 1, False, phases=True), "left")

                    @contextmanager
                    def right():
                        with generated_port("entis_phases", entis._parse_state, base, 6, []) as peer:
                            owned.append(peer)
                            yield Measured(peer, "right")

                    stage = nullcontext((None, None))

                with stage as (project, game):
                    report = explore(profile, left, right, fair_branches=True, max_edges=max_edges,
                                     max_depth=max_depth, continuous=True, prepare_right_first=True,
                                     report_extra_actions=True, prune_unpaired_actions=True,
                                     aligned_payload_keys={"fixture.value": ("name",)},
                                     optional_event_domains={"fixture.audio_coverage": ("fixture.audio_started",)})
                rows = {row["path"]: row for row in report["results"]}
                self.assertEqual(report["status"], "diff", report)
                self.assertEqual(len(rows), max_edges + 1, report)
                self.assertEqual(rows[(first,)]["first"]["kind"], "wrong_payload", report)
                self.assertEqual(rows[(first,)]["first"]["event"], "fixture.value", report)
                self.assertEqual(rows[(first,)]["domain_coverage"], {"status": "partial", "entries": [{
                    "event": "fixture.audio_coverage", "left": "observed", "right": "unverified"}]}, report)
                self.assertTrue(any(row["kind"] == "edge_limit" for row in report["frontier"]), report)
                if fixture == "hy":
                    self.assertEqual({path[0] for path in rows if len(path) == 2}, set(offers[title]), report)
                    self.assertEqual(len([path for path in rows if len(path) == 2]), 3, report)
                else:
                    self.assertEqual({path for path in rows if len(path) == 2},
                                     {("config", "cancel_request"), ("continue", "cancel_request")}, report)
                for port in owned:
                    port.verify_retained_close()
                    self.assertTrue(port._closed and port.proc.returncode == 0)

    def test_actual_generated_hy_and_entis_continue_past_unaligned_optional_fields(self):
        self._walk_generated_optional_fields("unaligned_only")

    def test_actual_generated_hy_and_entis_preserve_independent_known_payload(self):
        for test_case in ("known_config", "inverse"):
            with self.subTest(test_case=test_case):
                self._walk_generated_optional_fields(test_case)

    def test_actual_generated_hy_and_entis_keep_known_domain_with_wholly_unknown_peer(self):
        for test_case in ("whole_config_diff", "whole_audio_unknown", "whole_audio_diff", "whole_invalid"):
            with self.subTest(test_case=test_case):
                self._walk_generated_optional_fields(test_case)

    def test_actual_generated_hy_and_entis_keep_complete_repeated_ordered_domain_difference(self):
        for test_case in ("ordered_diff", "ordered_reordered", "ordered_same", "ordered_unknown",
                          "ordered_invalid", "ordered_unknown_member", "ordered_legacy"):
            with self.subTest(test_case=test_case):
                self._walk_generated_optional_fields(test_case)

    def _walk_generated_optional_fields(self, test_case):
        from generated_explorer_pipe import generated_port
        from hy_choice_generated import choice_profile, _ready as hy_ready
        import test_entis_generated_explorer as entis

        # Hy uses two actual independent generated VM layouts; Entis uses
        # its independently authored modal model and real CSX/Godot child.
        # Only the test-only scalar observation is synthetic. No production
        # catalog, receipt, successor state, or lease is replaced.
        for fixture, event, first, follow, fields in (
                ("hy_choice", "scene.ready", "start", "advance", choice_profile()["events"]["scene.ready"]["fields"]),
                ("entis", "window.ready", "config", "cancel_request", {"page": "str"})):
            with self.subTest(fixture=fixture):
                profile = load_profile(stream({
                    "schema": 1, "id": fixture + "_unaligned_optional",
                    "left": {"adapter": "independent_generated_source", "fingerprint": fixture + "-source"},
                    "right": {"adapter": "actual_generated_child", "fingerprint": fixture + "-fixture"},
                    "events": {event: {"fields": fields}, "action.accepted": {"fields": {"name": "str"}},
                               "fixture.measurement": {"fields": {"identity": "str", "sample": "str"}},
                               "fixture.config_value": {"fields": {"phase": "str", "name": "str", "value": "str"}},
                               "fixture.audio_start": {"fields": {"cue": "str"}},
                               "fixture.ordered_start": {"fields": {"phase": "str", "channel": "str", "cue": "str"}},
                               "fixture.audio_coverage": {"fields": {"status": "str"}},
                               "fixture.config_coverage": {"fields": {"status": "str"}}},
                    "route": [{"expect": event}],
                }))
                sessions, children = {"left": [], "right": []}, {"left": [], "right": []}

                ordered = test_case.startswith("ordered_")
                whole = ordered or test_case.startswith("whole_")

                def markers(side, stamp, first_action):
                    # These are authored test scalars, deliberately independent
                    # of the actual UI receipts; not real audio/Config samples.
                    right = side == "right"
                    if ordered:
                        unknown = first_action and right and test_case in ("ordered_unknown", "ordered_invalid")
                        if first_action and (not unknown or test_case == "ordered_invalid"):
                            cues = ("first", "second")
                            if right and test_case in ("ordered_diff", "ordered_legacy"):
                                cues = ("first", "other")
                            elif right and test_case == "ordered_reordered":
                                cues = tuple(reversed(cues))
                            elif right and test_case == "ordered_unknown_member":
                                cues = ("first", "unverified")
                            for cue in cues:
                                yield {"event": "fixture.ordered_start", "t_us": stamp,
                                       "fields": {"phase": "before", "channel": "ui_se", "cue": cue}}
                        yield {"event": "fixture.audio_coverage", "t_us": stamp,
                               "fields": {"status": "unverified" if unknown else "observed"}}
                        if first_action:
                            yield {"event": "fixture.config_value", "t_us": stamp,
                                   "fields": {"phase": "after", "name": "volume", "value": "unverified" if right else "5"}}
                        yield {"event": "fixture.config_coverage", "t_us": stamp, "fields": {"status": "observed"}}
                        return
                    if whole:
                        audio_unknown = first_action and right and test_case != "whole_audio_diff"
                        config_unknown = first_action and right and test_case == "whole_audio_diff"
                        if first_action and (not audio_unknown or test_case == "whole_invalid"):
                            cue = "other" if test_case == "whole_audio_diff" and right else "activation"
                            yield {"event": "fixture.audio_start", "t_us": stamp, "fields": {"cue": cue}}
                        yield {"event": "fixture.audio_coverage", "t_us": stamp,
                               "fields": {"status": "unverified" if audio_unknown else "observed"}}
                        if first_action and not config_unknown:
                            yield {"event": "fixture.config_value", "t_us": stamp, "fields": {
                                "phase": "after", "name": "volume", "value": "7" if right and test_case == "whole_config_diff" else "5"}}
                        yield {"event": "fixture.config_coverage", "t_us": stamp,
                               "fields": {"status": "unverified" if config_unknown else "observed"}}
                        return
                    media = {"identity": side + "-scope", "sample": "unverified" if right else "known"}
                    if test_case == "inverse":
                        media = {"identity": "same-scope", "sample": "known"}
                    yield {"event": "fixture.measurement", "t_us": stamp, "fields": media}
                    if test_case != "unaligned_only":
                        values = {"phase": "after", "name": "volume", "value": "5"}
                        if right:
                            values.update(name="other" if test_case == "inverse" else "volume",
                                          value="unverified" if test_case == "inverse" else "7")
                        yield {"event": "fixture.config_value", "t_us": stamp, "fields": values}

                @contextmanager
                def real(side, layout):
                    map_state = hy_ready if fixture == "hy_choice" else entis._parse_state
                    with generated_port(fixture, map_state, profile, layout,
                                        sessions[side], side=side) as port:
                        children[side].append(port)
                        window = port._window

                        def observed(state, row, action, media):
                            rows = window(state, row, action, media)
                            if whole or action == first:
                                return (*rows[:-1], *markers(side, rows[-1]["t_us"], action == first), rows[-1])
                            return rows

                        port._window = observed
                        yield port

                @contextmanager
                def model():
                    source = entis._Reference(profile, 0, False)
                    @contextmanager
                    def observed(action, original):
                        with original() as receipt:
                            rows = read_trace(profile, "left", receipt)
                            yield stream(source.header, *rows[:-1], *markers("left", rows[-1]["t_us"], action == first),
                                         rows[-1], {"end": True})

                    for action, callback in tuple(source.actions.items()):
                        if whole or action == first:
                            source.actions[action] = partial(observed, action, callback)
                    yield source

                left = partial(real, "left", 3) if fixture == "hy_choice" else model
                report = explore(profile, left, partial(real, "right", 0),
                                 max_edges=2, max_depth=2, continuous=True, report_extra_actions=True,
                                 prune_unpaired_actions=True,
                                 aligned_payload_keys={"fixture.measurement": ("identity",),
                                                       "fixture.config_value": ("phase", "name"),
                                                       "fixture.ordered_start": ("phase", "channel")},
                                 unverified_payload_fields={"fixture.measurement": ("sample",),
                                                            "fixture.config_value": ("value",)},
                                 optional_event_domains={"fixture.audio_coverage": ("fixture.ordered_start" if ordered else "fixture.audio_start",),
                                                         "fixture.config_coverage": ("fixture.config_value",)} if whole else None,
                                 ordered_event_domains=("fixture.audio_coverage",) if ordered and test_case != "ordered_legacy" else ())
                diff_case = test_case in ("known_config", "whole_config_diff", "whole_audio_diff",
                                          "ordered_diff", "ordered_reordered")
                self.assertEqual(report["status"], "diff" if diff_case else "not_run", report)
                rows = {row["path"]: row for row in report["results"]}
                prefix = rows[(first,)]
                if ordered:
                    if test_case in ("ordered_invalid", "ordered_unknown_member"):
                        self.assertEqual(prefix["first"], {"kind": "explore_media_coverage", "side": "right"}, report)
                        self.assertNotIn((first, follow), rows)
                    elif test_case == "ordered_unknown":
                        self.assertEqual(prefix["first"], {"kind": "explore_media_coverage"}, report)
                        self.assertEqual(prefix["domain_coverage"], {"status": "partial", "entries": [{
                            "event": "fixture.audio_coverage", "left": "observed", "right": "unverified"}]}, report)
                        self.assertEqual(prefix["payload_coverage"]["status"], "partial", report)
                    else:
                        first_diff = {"kind": "domain_sequence_mismatch", "event": "fixture.audio_coverage"}
                        self.assertEqual(prefix["first"], first_diff if diff_case else {"kind": "explore_media_coverage"}, report)
                        self.assertEqual(prefix["payload_coverage"], {"status": "not_run", "reason": "unaligned_occurrences"}, report)
                        self.assertNotIn("domain_coverage", prefix)
                elif whole:
                    if test_case == "whole_invalid":
                        self.assertEqual(prefix["first"], {"kind": "explore_media_coverage", "side": "right"}, report)
                        self.assertNotIn((first, follow), rows)
                        self.assertNotIn("domain_coverage", prefix)
                    else:
                        if diff_case:
                            audio_diff = test_case == "whole_audio_diff"
                            self.assertEqual(prefix["first"], {"kind": "wrong_payload", "step": 1,
                                "event": "fixture.audio_start" if audio_diff else "fixture.config_value",
                                "fields": ["cue" if audio_diff else "value"]}, report)
                        else:
                            self.assertEqual(prefix["first"], {"kind": "explore_media_coverage"}, report)
                        self.assertEqual(prefix["domain_coverage"], {"status": "partial", "entries": [{
                            "event": "fixture.config_coverage" if test_case == "whole_audio_diff" else "fixture.audio_coverage",
                            "left": "observed", "right": "unverified"}]})
                else:
                    if test_case == "known_config":
                        self.assertEqual(prefix["first"], {"kind": "wrong_payload", "step": 2,
                                                          "event": "fixture.config_value", "fields": ["value"]}, report)
                    else:
                        self.assertEqual(prefix["first"], {"kind": "explore_media_coverage"}, report)
                    self.assertEqual(prefix["payload_coverage"], {
                        "status": "not_run", "reason": "unaligned_occurrences"})
                self.assertNotIn("aligned_payload_diffs", prefix)
                if test_case not in ("whole_invalid", "ordered_invalid", "ordered_unknown_member"):
                    self.assertEqual(rows[(first, follow)]["action_window_status"], "pass", report)
                self.assertTrue(children["right"], report)
                for side in ("left", "right"):
                    if fixture == "entis" and side == "left":
                        continue
                    self.assertEqual(len(children[side]), 1, (side, report))
                    child, = children[side]
                    self.assertEqual(child.history, [first] if test_case in ("whole_invalid", "ordered_invalid", "ordered_unknown_member") else [first, follow], (side, report))
                    child.verify_retained_close()
                    self.assertTrue(child._closed and child.proc.returncode == 0)


if __name__ == "__main__":
    unittest.main()
