"""Generated original adapter/transport controls, no installed game or title data."""
from contextlib import contextmanager
from copy import deepcopy
from functools import partial
import hashlib
import io
import json
import os
import struct
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from compare import Refused, _stream, accepted_action, explore, load_profile, scene_state
from native import windows_siglus_spss as original
from native.hy_sr_title_pointer import TitleOfferHostDeadline


HWND, THREAD, PID = 8, 11, 33
TAGS, SIZE = (1234, 5678), (640, 480)
GATE = {"hwnd": HWND, "thread": THREAD}


def receipt(scope="hard_decide", generation=1, attempt=1, *, attribution="host_tagged_window_pair"):
    r = {"scene": scope, "generation": generation, "source": "enter", "attribution": attribution}
    if attribution == "host_tagged_window_pair":
        r["attempt"] = attempt
    return r


def sample(scope="hard_decide", generation=1, visit=1, *, ready=None, gate=True,
           consume=None, selector=None, frame=None, proc=None, proc1=None):
    if scope == "unobserved":
        generation = visit = 0
    if ready is None:
        ready = scope in ("hard_decide", "message_key_wait")
    if proc is None and scope != "unobserved":
        proc = {"type": {"hard_decide": 19, "message_key_wait": 26, "native_selbtn": 15}[scope],
                "visit": visit, "origin": "known", "generation": generation}
    return {"view": {"schema": 1, "scope": scope, "generation": generation,
                     "native_receipt": consume, "native_enter_ready": ready,
                     "native_selection": selector, "native_frame": frame},
            "visit": visit, "enter_gate": dict(GATE) if gate and ready else None, "native_proc": proc, "native_proc1": proc1}


def proc1_source(hit=True):
    return {"load": 0x63a4be, "branch": 0x63a4c7, "handler": 0x63a4c9,
            "site": 0x63a4ca, "target": 0x650010, "reason": "call", "hit": hit}


class Clock:
    def __init__(self):
        self.now = 0.0

    def __call__(self):
        return self.now

    def pause(self, _):
        self.now += .1


class GeneratedNative:
    """Independent bounded RPC fixture with explicit host-arm/consume mutations."""
    def __init__(self, initial=None, *, successor="message_key_wait"):
        self.queue = []
        self.row = initial or sample()
        self.successor = successor
        self.arm_calls = []
        self.host_calls = []
        self.visits = self.row["visit"]
        self.dispatched = False
        self.arm_response = {"attempt": 1, **GATE}
        self.after = None

    def live_sample(self):
        if self.queue:
            self.row = self.queue.pop(0)
        else:
            v = self.row["view"]
            if v["scope"] != "unobserved":
                self.row = deepcopy(self.row)
                self.row["visit"] += 1
                self.row["native_proc"]["visit"] = self.row["visit"]
        return deepcopy(self.row)

    def arm_enter(self, *args):
        self.arm_calls.append(args)
        return deepcopy(self.arm_response)

    def press(self, pid, *, expected_window, before_press, size, tags):
        assert (pid, expected_window, size, tags) == (PID, HWND, SIZE, TAGS)
        self.host_calls.append(before_press())
        if self.host_calls[-1] != (HWND, THREAD):
            return "siglus_enter_native_refused"
        self.dispatched = True
        gen = self.row["view"]["generation"]
        old = self.row["view"]["scope"]
        payload = receipt(old, gen, self.arm_response["attempt"])
        pending = sample("unobserved", consume=payload)
        new = sample(self.successor, gen + 1, self.row["visit"] + 1, consume=payload)
        self.queue = [pending, new] if self.after is None else deepcopy(self.after)
        return None

    def session(self, *, foreground=(HWND, SIZE, THREAD), press=None, waiter=None):
        clock = Clock()
        return original.SiglusOriginal(PID, self, lambda: True, Event(),
                                       client=lambda _: foreground, tags=lambda: TAGS,
                                       press=self.press if press is None else press, waiter=waiter,
                                       clock=clock, pause=clock.pause)


class SourceWireTests(unittest.TestCase):
    def test_exact_native_shapes_and_bounded_incomplete_selection(self):
        for scope in ("hard_decide", "message_key_wait"):
            row = sample(scope)
            v, visit, gate, proc, source = original._snapshot(row)
            self.assertEqual((v["scope"], visit, gate), (scope, 1, GATE))
        selector = {"generation": 2, "candidate_mask": 5, "hit_checked_mask": 5,
                    "actual_hit_slot": 2, "unmapped_slot_count": 1, "catalog_complete": False,
                    "candidates": [{"slot": 0, "rect": [1, 2, 3, 4], "hit_mode": "rect"},
                                   {"slot": 2, "rect": None, "hit_mode": "unavailable"}]}
        frame = {"sequence": 1, "layer": "gpu_backbuffer_composite", "scope": "scaled_final_composite",
                 "presentation": "unobserved"}
        v, visit, gate, proc, source = original._snapshot(sample("native_selbtn", 2, 9, consume=receipt(),
                                                    selector=selector, frame=frame))
        self.assertEqual((v["native_frame"], v["native_selection"], visit, gate), (frame, selector, 9, None))
        original._snapshot(sample("unobserved", consume=receipt()))
        original._snapshot(sample(gate=False))
        original._snapshot(sample("message_key_wait", 2, consume=receipt(attribution="native_stock_only")))

    def test_direct_native_proc_is_independent_of_admitted_scope(self):
        row = sample("unobserved", proc={"type": 14, "visit": 2, "origin": "unmapped", "generation": 0})
        v, visit, gate, proc, source = original._snapshot(row)
        self.assertEqual((v["scope"], visit, gate, proc), ("unobserved", 0, None, row["native_proc"]))
        for changed in ({"type": 53}, {"type": True}, {"visit": 0}, {"origin": "title"}, {"generation": 1}, {"ptr": 1}):
            malformed = deepcopy(row)
            malformed["native_proc"].update(changed)
            with self.assertRaisesRegex(Refused, "^explore_view$"):
                original._snapshot(malformed)
        for changed in ({"type": 26}, {"visit": 2}, {"origin": "unwitnessed"}, {"generation": 0}):
            malformed = sample()
            malformed["native_proc"].update(changed)
            with self.assertRaisesRegex(Refused, "^explore_view$"):
                original._snapshot(malformed)

    def test_type_one_source_only_joins_actual_closed_unobserved_proc(self):
        proc = {"type": 1, "visit": 1, "origin": "unwitnessed", "generation": 0, "source_epoch": 1}
        row = sample("unobserved", proc=proc, proc1=proc1_source())
        v, visit, gate, raw, source = original._snapshot(row)
        self.assertEqual((v["scope"], visit, gate, raw, source),
                         ("unobserved", 0, None, proc, proc1_source()))
        for changed in ({"load": 0x63a46f}, {"site": 0x63b657}, {"target": 1},
                        {"reason": "title"}, {"handler": 0}, {"bytes": "not_allowed"},
                        {"hit": 1}, {"target": 0}):
            bad = proc1_source()
            bad.update(changed)
            with self.assertRaisesRegex(Refused, "^explore_view$"):
                original._snapshot(sample("unobserved", proc=proc, proc1=bad))
        with self.assertRaisesRegex(Refused, "^explore_view$"):
            original._snapshot(sample(proc1=proc1_source()))
        for changed in (
            {k: v for k, v in proc.items() if k != "source_epoch"},
            {**proc, "source_epoch": 0}, {**proc, "source_epoch": True},
            {**proc, "source_epoch": 2**53}, {**proc, "type": 2},
        ):
            with self.assertRaisesRegex(Refused, "^explore_view$"):
                original._snapshot(sample("unobserved", proc=changed, proc1=proc1_source()))

    def test_type_one_source_unavailability_is_zero_address_and_never_an_offer(self):
        proc = {"type": 1, "visit": 1, "origin": "unwitnessed", "generation": 0, "source_epoch": 1}
        for reason in ("source_api", "source_header", "source_image", "source_section",
                       "source_raw", "source_pin", "source_decode", "conflict"):
            source = dict(load=0, branch=0, handler=0, site=0, target=0, reason=reason, hit=False)
            v, _, gate, raw, flow = original._snapshot(sample("unobserved", proc=proc, proc1=source))
            self.assertEqual((v["scope"], gate, raw, flow), ("unobserved", None, proc, source))
            for changed in ({"load": 0x63a4be}, {"site": 0x63a4b9}, {"hit": True}):
                with self.assertRaisesRegex(Refused, "^explore_view$"):
                    original._snapshot(sample("unobserved", proc=proc, proc1={**source, **changed}))
            with self.assertRaisesRegex(Refused, "^explore_view$"):
                original._snapshot(sample("unobserved", proc={**proc, "type": 2}, proc1=source))

    def test_optional_direct_proc_does_not_gate_existing_proven_scope(self):
        row = sample()
        row["native_proc"] = None
        v, visit, gate, proc, source = original._snapshot(row)
        self.assertEqual((v["scope"], visit, gate, proc), ("hard_decide", 1, GATE, None))

    def test_unknown_fields_types_or_unproved_receipts_refuse_closed_wire(self):
        changes = (
            lambda p: p.update(visit=True),
            lambda p: p.update(unknown="opaque"),
            lambda p: p.update(enter_gate={"hwnd": HWND, "thread": THREAD, "tag": TAGS[0]}),
            lambda p: p["view"].update(scope="title"),
            lambda p: p["view"].update(generation=0),
            lambda p: p["view"].update(native_enter_ready=False),
            lambda p: p["view"].update(schema=True),
            lambda p: p["view"].update(native_receipt=receipt(generation=1)),
            lambda p: p["view"].update(native_receipt=receipt(generation=3)),
            lambda p: p["view"].update(native_frame={"sequence": 7, "layer": "cpu"}),
        )
        for change in changes:
            row = sample()
            change(row)
            with self.subTest(change=change), self.assertRaisesRegex(Refused, "^explore_view$"):
                original._snapshot(row)
        for r in (
            {**receipt(), "attempt": True},
            {**receipt(attribution="native_window_pair"), "attempt": 7},
            {**receipt(), "source": "primary_pointer"},
            {**receipt(), "attempt": 0},
        ):
            with self.subTest(receipt=r), self.assertRaises(Refused):
                original._snapshot(sample("message_key_wait", 2, consume=r))

    def test_false_complete_duplicate_foreign_unsafe_selector_refused(self):
        selector = {"generation": 8, "candidate_mask": 1, "hit_checked_mask": 0,
                    "actual_hit_slot": None, "unmapped_slot_count": 2, "catalog_complete": False,
                    "candidates": [{"slot": 0, "rect": [1, 2, 3, 4], "hit_mode": "rect"}]}
        changes = (
            lambda s: s.update(catalog_complete=True),
            lambda s: s.update(generation=9),
            lambda s: s.update(candidate_mask=2),
            lambda s: s.update(hit_checked_mask=2),
            lambda s: s.update(actual_hit_slot=0),
            lambda s: s.update(unmapped_slot_count=257),
            lambda s: s.update(unmapped_slot_count=256),  # one listed + 256 overflow cannot fit the native vector
            lambda s: s["candidates"].append(deepcopy(s["candidates"][0])),
            lambda s: s["candidates"][0].update(rect=[1, 2, 8193, 4]),
        )
        for change in changes:
            row = deepcopy(selector)
            change(row)
            with self.subTest(change=change), self.assertRaises(Refused):
                original._snapshot(sample("native_selbtn", 8, 5, selector=row))


class OwnedWaitTests(unittest.TestCase):
    def test_type20_technical_poll_is_current_and_never_admits_scope_or_actions(self):
        def packet(visit, mark=False, **changes):
            raw = {"type": 20, "visit": visit, "origin": "unmapped", "generation": 0}
            if mark:
                raw["type20_poll"] = "ordinary_decide_poll"
            raw.update(changes)
            return sample("unobserved", proc=raw)

        for invalid in (
            packet(1, True, type=19), packet(1, True, origin="unwitnessed"),
            packet(1, True, generation=1), packet(1, True, type20_poll=True),
            packet(1, True, type20_poll="unverified_source"), packet(1, True, extra=5),
        ):
            with self.assertRaisesRegex(Refused, "^explore_view$"):
                original._snapshot(invalid)

        src = GeneratedNative(packet(1))
        src.queue = [packet(1), packet(2, True), packet(2, True)]
        owner = src.session()
        owner._read(1)
        self.assertNotIn("native_proc20", owner.summary)
        owner._read(1)
        self.assertEqual(owner.summary["native_proc20"], "ordinary_decide_poll")
        owner._read(1)
        self.assertEqual(owner.summary["native_proc20"], "ordinary_decide_poll")
        self.assertEqual(owner.summary["scope"], "unobserved")
        self.assertFalse(owner.summary["scope_settled"])
        self.assertEqual(owner.actions, {})
        with self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
            owner.observe()
        src.queue = [packet(3)]
        owner._read(1)
        self.assertNotIn("native_proc20", owner.summary)
        src.queue = [packet(3, True)]
        with self.assertRaisesRegex(Refused, "^explore_view$"):
            owner._read(1)
        self.assertEqual((src.arm_calls, src.host_calls), ([], []))

    def test_original_unmapped_proc_requires_two_distinct_closed_visits_without_actions(self):
        def row(t, visit, origin="unmapped", gen=0):
            return sample("unobserved", proc={"type": t, "visit": visit, "origin": origin, "generation": gen})
        duplicate = row(14, 1)
        src = GeneratedNative(duplicate)
        owner = src.session()
        with self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
            owner.initialize(.3)
        self.assertIsNone(owner.summary["native_proc"])
        src = GeneratedNative(duplicate)
        src.queue = [row(14, 1), row(14, 2), row(19, 3, "unwitnessed")]
        owner = src.session()
        with self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
            owner.initialize(.5)
        self.assertEqual(owner.summary["native_proc"],
                         {"type": 14, "origin": "unmapped", "generation_observed": False})
        self.assertEqual(owner.summary["scope"], "unobserved")
        self.assertEqual(owner.actions, {})
        self.assertEqual(src.host_calls, [])
        self.assertEqual(src.arm_calls, [])


    def test_type_one_source_marker_never_admits_unknown_actions(self):
        def row(visit, hit):
            return sample("unobserved", proc={"type": 1, "visit": visit, "origin": "unwitnessed", "generation": 0, "source_epoch": 1},
                          proc1=proc1_source(hit))
        src = GeneratedNative(row(1, False))
        src.queue = [row(1, False), row(2, True), row(3, False)]
        owner = src.session()
        with self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
            owner.initialize(.5)
        self.assertEqual(owner.summary["native_proc"],
                         {"type": 1, "origin": "unwitnessed", "generation_observed": False})
        self.assertEqual(owner.summary["native_proc1"], proc1_source())
        self.assertEqual(owner.summary["scope"], "unobserved")
        self.assertEqual(owner.actions, {})
        self.assertEqual(src.arm_calls, [])
        self.assertEqual(src.host_calls, [])

    def test_type_one_historical_receipts_survive_static_samples_but_not_conflict_or_lifecycle(self):
        unknown = {"load": 0, "branch": 0, "handler": 0, "site": 0x63a4c7,
                   "target": 0, "reason": "condition", "hit": False}
        hit = proc1_source()
        other = {**hit, "target": 0x650020}
        conflict = {"load": 0, "branch": 0, "handler": 0, "site": 0,
                    "target": 0, "reason": "conflict", "hit": False}
        def row(visit, source, epoch=1):
            return sample("unobserved", proc={"type": 1, "visit": visit,
                "origin": "unwitnessed", "generation": 0, "source_epoch": epoch}, proc1=source)
        cases = (
            ([row(1, hit), row(2, unknown)], hit),
            ([row(1, unknown), row(2, hit), row(3, unknown)], hit),
            ([row(1, unknown), row(2, hit), row(3, None)], hit),
            ([row(1, hit), row(2, other), row(3, unknown)], conflict),
            ([row(1, hit), row(2, conflict), row(3, unknown)], conflict),
            ([row(1, hit), row(2, unknown), row(3, unknown, 2), row(4, unknown, 2)], unknown),
        )
        for rows, expected in cases:
            src = GeneratedNative(rows[0]); src.queue = rows
            owner = src.session()
            with self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
                owner.initialize(.8)
            self.assertEqual(owner.summary["native_proc1"], expected)
            self.assertEqual(owner.summary["scope"], "unobserved")
            self.assertEqual(owner.actions, {})
            self.assertEqual(src.arm_calls, [])
            self.assertEqual(src.host_calls, [])
        for rows in (
            [row(1, hit), row(1, unknown)],  # same visit cannot change receipt
            [row(1, hit, 2), row(2, unknown, 1)],  # stale source epoch
        ):
            src = GeneratedNative(rows[0]);src.queue = rows;owner = src.session()
            with self.assertRaisesRegex(Refused, "^explore_view$"):
                owner.initialize(.5)

    def test_first_source_instruction_category_remains_an_unobserved_scope(self):
        source = {"load": 0, "branch": 0, "handler": 0, "site": 0x63a4b9, "target": 0,
                  "reason": "opcode_rep_movsd_m1134_om4wfsz_m4re0s", "hit": False}
        def row(visit):
            return sample("unobserved", proc={"type": 1, "visit": visit,
                          "origin": "unwitnessed", "generation": 0, "source_epoch": 1}, proc1=source)
        for site in (0x63a4b9, 0x63a4c0):
            source["site"] = site
            src = GeneratedNative(row(1))
            src.queue = [row(1), row(2)]
            owner = src.session()
            with self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
                owner.initialize(.3)
            self.assertEqual(owner.summary["native_proc1"], source)
            self.assertEqual(owner.summary["scope"], "unobserved")
            self.assertEqual(owner.actions, {})
            self.assertEqual(src.arm_calls, [])
            self.assertEqual(src.host_calls, [])

    def test_optional_proc_missing_throughout_does_not_block_native_action(self):
        src = GeneratedNative()
        underlying = src.live_sample
        src.live_sample = lambda: {**underlying(), "native_proc": None}
        owner = src.session()
        owner.prepare_ready()
        self.assertIn("advance_key", owner.observe()["enabled"])
        with owner.actions["advance_key"]() as stream:
            rows = [json.loads(line) for line in stream]
        self.assertEqual(rows, [owner.header, accepted_action("advance_key"),
                                scene_state("message_key_wait"), {"end": True}])
        self.assertEqual(owner.summary["host_actions"], 1)
        self.assertTrue(owner.summary["scope_settled"])
        self.assertIsNone(owner.summary["native_proc"])

    def test_only_independent_scheduler_visits_and_actual_host_tagged_successor(self):
        src = GeneratedNative()
        src.queue = [sample(visit=10), sample(visit=10), sample(visit=11)]
        owner = src.session()
        owner.initialize(seconds=1)
        view = owner.observe()
        self.assertEqual(view, {"state": scene_state("hard_decide"), "enabled": ["advance_key"],
                               "terminal": False, "catalog_complete": False})
        stale = owner.actions["advance_key"]
        with stale() as stream:
            rows = [json.loads(line) for line in stream]
        self.assertEqual(rows, [owner.header, accepted_action("advance_key"),
                                scene_state("message_key_wait"), {"end": True}])
        self.assertEqual(src.arm_calls, [(1, HWND, *TAGS)])
        self.assertEqual(src.host_calls, [(HWND, THREAD)])
        self.assertEqual(owner.expected, ("message_key_wait", 2))
        self.assertEqual(owner.summary["host_actions"], 1)
        self.assertTrue(owner.summary["scope_settled"])
        self.assertEqual(owner.observe()["state"], scene_state("message_key_wait"))
        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), stale():
            self.fail("stale callback sent input")
        self.assertEqual(len(src.host_calls), 1)
        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
            owner.verify_retained_close()

    def test_duplicate_visits_never_become_fresh_scope_or_successor(self):
        src = GeneratedNative()
        src.queue = [sample(visit=8)] * 50
        owner = src.session()
        with self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
            owner.initialize(seconds=.5)
        self.assertFalse(owner.summary["scope_settled"])
        self.assertEqual(src.host_calls, [])

        src = GeneratedNative()
        owner = src.session()
        owner.initialize()
        owner.observe()
        src.after = [sample("message_key_wait", 2, 11, consume=receipt())] * 250
        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), owner.actions["advance_key"]():
            self.fail("duplicate native scheduler receipt settled")
        self.assertTrue(owner.broken)
        self.assertEqual(owner.summary["host_actions"], 0)

    def test_native_stock_or_foreign_receipt_never_counts_as_host_input(self):
        for r in (None, receipt(attribution="native_stock_only"), receipt(attribution="native_window_pair"),
                  receipt(attempt=2), receipt(scope="message_key_wait"), receipt(generation=2)):
            src = GeneratedNative()
            owner = src.session()
            owner.initialize()
            owner.observe()
            src.after = [sample("native_selbtn", 3, 12, consume=r)]
            with self.subTest(receipt=r), self.assertRaisesRegex(Refused, "^explore_action_receipt$"), owner.actions["advance_key"]():
                self.fail("unattributed native receipt accepted")
            self.assertEqual(owner.summary["host_actions"], 0)
            self.assertEqual(len(src.arm_calls), 1)
            self.assertTrue(owner.broken)

    def test_no_fresh_successor_or_second_spontaneous_generation(self):
        for rows in ([sample("unobserved", consume=receipt())] * 250,
                     [sample("message_key_wait", 2, 12, consume=receipt()),
                      sample("native_selbtn", 3, 13, consume=receipt())]):
            src = GeneratedNative()
            owner = src.session()
            owner.initialize()
            owner.observe()
            src.after = rows
            with self.assertRaises(Refused), owner.actions["advance_key"]():
                self.fail("unsettled successor accepted")
            self.assertEqual(owner.summary["host_actions"], 0)

    def test_absent_focus_tag_api_disabled_or_partial_selector_never_dispatches(self):
        selector = {"generation": 1, "candidate_mask": 1, "hit_checked_mask": 1,
                    "actual_hit_slot": 0, "unmapped_slot_count": 0, "catalog_complete": False,
                    "candidates": [{"slot": 0, "rect": [0, 0, 20, 20], "hit_mode": "rect"}]}
        for initial, foreground in (
            (sample(), None), (sample(), (HWND + 1, SIZE, THREAD)),
            (sample(), (HWND, SIZE, THREAD + 1)),
            (sample(gate=False), (HWND, SIZE, THREAD)),
            (sample(ready=False), (HWND, SIZE, THREAD)),
            (sample("native_selbtn", selector=selector), (HWND, SIZE, THREAD)),
        ):
            src = GeneratedNative(initial)
            owner = src.session(foreground=foreground)
            owner.initialize()
            view = owner.observe()
            self.assertEqual(view["enabled"],
                             ["siglus_unbound_selector_slot_0"] if initial["view"]["native_selection"] else [])
            self.assertEqual(owner.actions, {})
            self.assertFalse(view["catalog_complete"])
            self.assertFalse(view["terminal"])
            self.assertEqual((src.arm_calls, src.host_calls), ([], []))
            if initial["view"]["scope"] == "native_selbtn":
                self.assertEqual(owner.summary["candidate_count"], 1)
                self.assertTrue(owner.summary["hover_observed"])
                self.assertEqual(view["state"], scene_state("native_selbtn"))

    def test_verified_unbound_selector_slots_remain_bounded_fresh_and_unsupported(self):
        class Peer:
            header = {"schema": 1, "status": "ready",
                      "adapter": "generated_siglus_peer", "fingerprint": "authored"}
            actions = {}

            def observe(self):
                return {"state": scene_state("native_selbtn"), "enabled": [],
                        "terminal": False, "catalog_complete": False}

        profile = load_profile(io.BytesIO(json.dumps({"schema": 1, "id": "siglus_generated_catalog",
            "left": original.SIGLUS_ORIGINAL_IDENTITY,
            "right": {k: Peer.header[k] for k in ("adapter", "fingerprint")},
            "events": original.SIGLUS_ORIGINAL_EVENTS, "route": [{"expect": "scene.ready"}]}).encode()))

        def catalog(slots, beyond):
            return {"generation": 1, "candidate_mask": sum(1 << slot for slot in slots),
                    "hit_checked_mask": 0, "actual_hit_slot": None, "unmapped_slot_count": beyond,
                    "catalog_complete": False, "candidates": [
                        {"slot": slot, "rect": None, "hit_mode": "unavailable"} for slot in slots]}

        src = GeneratedNative(sample("native_selbtn", selector=catalog((2, 8), 1)))
        owner = src.session()
        owner.initialize()
        initial = owner.observe()
        self.assertEqual(initial["enabled"], ["siglus_unbound_selector_overflow_0",
                                             "siglus_unbound_selector_slot_2",
                                             "siglus_unbound_selector_slot_8"])
        self.assertEqual(owner.actions, {})
        src.queue = [sample("native_selbtn", visit=4, selector=catalog((3, 8), 1))]
        changed = owner.observe()
        self.assertNotEqual(initial["enabled"], changed["enabled"])
        self.assertIn("siglus_unbound_selector_slot_3", changed["enabled"])
        src.queue = [sample("native_selbtn", visit=5)]
        self.assertEqual(owner.observe()["enabled"], [])
        self.assertEqual((src.arm_calls, src.host_calls), ([], []))

        @contextmanager
        def right():
            yield Peer()

        for beyond, expected in ((1, 3), (254, 96)):
            src = GeneratedNative(sample("native_selbtn", selector=catalog((2, 8), beyond)))
            @contextmanager
            def left():
                owner = src.session()
                owner.initialize()
                try:
                    yield owner
                finally:
                    owner.closed = True
            result = explore(profile, left, right, max_edges=2, max_depth=2,
                             report_extra_actions=True, prune_unpaired_actions=True)
            self.assertEqual(result["status"], "not_run", result)
            self.assertEqual(result["frontier"], [{"at": (), "kind": "unsupported_action",
                                                   "count": expected}], result)
            self.assertEqual((src.arm_calls, src.host_calls), ([], []))
            self.assertNotIn("siglus_unbound_selector", repr(result))

    def test_partial_os_result_foreign_arm_and_stale_scope_stop_without_retry(self):
        for arm in (None, {"attempt": 1, "hwnd": HWND, "thread": THREAD + 1}):
            src = GeneratedNative()
            src.arm_response = arm
            owner = src.session()
            owner.initialize()
            owner.observe()
            with self.assertRaises(Refused), owner.actions["advance_key"]():
                self.fail("foreign arm accepted")
            self.assertFalse(src.dispatched)
            self.assertTrue(owner.broken)
        src = GeneratedNative()
        owner = src.session(press=lambda *args, **kw:
                            (kw["before_press"](), "siglus_enter_send_partial")[1])
        owner.initialize()
        owner.observe()
        with self.assertRaises(Refused), owner.actions["advance_key"]():
            self.fail("partially inserted OS pair credited")
        self.assertEqual(len(src.arm_calls), 1)
        self.assertEqual(owner.summary["host_actions"], 0)
        src = GeneratedNative()
        owner = src.session()
        owner.initialize()
        owner.observe()
        src.queue = [sample("message_key_wait", 2, 6)]
        with self.assertRaisesRegex(Refused, "^explore_view$"), owner.actions["advance_key"]():
            self.fail("spontaneous wait progression credited")
        self.assertEqual(src.arm_calls, [])

    def test_rpc_deadline_and_script_failure_stop_before_any_host_call(self):
        class Deadline:
            def request_call(self, *a, **kw):
                raise TitleOfferHostDeadline("irrelevant private error")
        src = GeneratedNative()
        owner = src.session(waiter=Deadline())
        with self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
            owner.initialize()
        self.assertTrue(owner.broken)
        owner = src.session()
        owner.failed.set()
        with self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
            owner.initialize()
        self.assertEqual(src.arm_calls, [])

    def test_shared_original_led_explorer_uses_real_adapter_and_only_semantic_windows(self):
        right_id = {"adapter": "generated_siglus_peer", "fingerprint": "authored"}
        profile = load_profile(io.BytesIO(json.dumps({"schema": 1, "id": "siglus_generated_test",
            "left": original.SIGLUS_ORIGINAL_IDENTITY, "right": right_id,
            "events": original.SIGLUS_ORIGINAL_EVENTS, "route": [{"expect": "scene.ready"}]}).encode()))
        source = GeneratedNative(successor="native_selbtn")
        right_bound = True
        class Peer:
            header = {"schema": 1, "status": "ready", **right_id}
            def __init__(self):
                self.state, self.closed = "hard_decide", False
                self.actions = {"advance_key": partial(self.advance)}
            def observe(self):
                return {"state": scene_state(self.state), "enabled": sorted(self.actions),
                        "terminal": False, "catalog_complete": False}
            @contextmanager
            def advance(self):
                self.state, self.actions = "native_selbtn", {}
                yield _stream(self.header, accepted_action("advance_key"), scene_state(self.state),
                              {"end": True})
            def verify_retained_close(self):
                return self.closed
        @contextmanager
        def left():
            owned = source.session()
            owned.initialize()
            try:
                yield owned
            finally:
                owned.closed = True
        @contextmanager
        def right():
            peer = Peer()
            if not right_bound:
                peer.actions.clear()
            try:
                yield peer
            finally:
                peer.closed = True
        result = explore(profile, left, right, max_edges=1, max_depth=1, continuous=True,
                         report_extra_actions=True, prepare_right_first=True, prune_unpaired_actions=True)
        self.assertTrue(any(row["path"] == ("advance_key",) and row.get("action_window_status") == "pass"
                            for row in result["results"]), result)
        self.assertEqual(result["status"], "not_run", result)  # incomplete selectable frontier
        self.assertEqual(source.arm_calls, [(1, HWND, *TAGS)])
        self.assertNotIn('"attempt"', json.dumps(result))
        self.assertNotIn('"hwnd"', json.dumps(result))

        # Even the established native WAIT is not dispatched when the
        # independent peer has no corresponding code-bound action.
        source = GeneratedNative(successor="native_selbtn")
        right_bound = False
        blocked = explore(profile, left, right, max_edges=1, max_depth=1, continuous=True,
                          report_extra_actions=True, prepare_right_first=True, prune_unpaired_actions=True)
        self.assertEqual(blocked["status"], "not_run", blocked)
        self.assertIn({"path": ("advance_key",), "kind": "unsupported_action", "side": "right"},
                      blocked["frontier"])
        self.assertEqual((source.arm_calls, source.host_calls), ([], []))


class SchedulerSourceTests(unittest.TestCase):
    def test_held_pe_reads_only_headers_and_exact_nonwritable_scheduler_window(self):
        image_base, start, end = 0x400000, 0x63a470, 0x63b657
        text_start, raw_at, raw_size = start - 0x1000, 0x400, 0x5000
        pe, opt, count = 0x80, 0xe0, 2
        section_at = pe + 24 + opt
        raw = bytearray(0x7000)
        raw[:2] = b"MZ"
        struct.pack_into("<I", raw, 0x3c, pe)
        raw[pe:pe + 4] = b"PE\0\0"
        struct.pack_into("<HH", raw, pe + 4, 0x14c, count)
        struct.pack_into("<H", raw, pe + 20, opt)
        struct.pack_into("<H", raw, pe + 24, 0x10b)
        struct.pack_into("<I", raw, pe + 24 + 28, image_base)
        struct.pack_into("<II", raw, pe + 24 + 56, 0x4c11000, 0x400)
        # A PE section's arbitrary name is not its actual code identity.
        raw[section_at:section_at + 8] = b"CODE\0\0\0\0"
        struct.pack_into("<IIII", raw, section_at + 8, raw_size, text_start - image_base, raw_size, raw_at)
        struct.pack_into("<I", raw, section_at + 36, 0x60000020)
        raw[section_at + 40:section_at + 48] = b".rsrc\0\0\0"
        file_start = raw_at + start - text_start
        generated = bytes((i * 13 + 1) & 255 for i in range(end - start))
        raw[file_start:file_start + len(generated)] = generated

        class Spy(io.BytesIO):
            def __init__(self, data):
                super().__init__(data)
                self.reads = []

            def read(self, n=-1):
                self.reads.append((self.tell(), n))
                return super().read(n)

        image = Spy(raw)
        got = original.read_scheduler_source(image, len(raw))
        self.assertEqual(got, {"start": text_start, "end": text_start + raw_size,
                               "code": list(generated), "raw": {"offset": raw_at, "size": raw_size}})
        self.assertEqual(image.reads, [(0, 64), (pe, 24), (pe + 24, opt),
                                       (section_at, count * 40), (file_start, len(generated))])
        for at, value, reason in ((section_at + 36, 0xe0000020, "source_section"),
                                  (section_at + 36, 0x40000020, "source_section"),
                                  (section_at + 36, 0x60000000, "source_section"),
                                  (section_at + 8, 0x1000, "source_section"),
                                  (section_at + 16, 0x1000, "source_raw"),
                                  (section_at + 20, 0x40, "source_raw"),
                                  (pe + 24 + 28, 0x100000, "source_image"),
                                  (pe + 24 + 56, 0x100000, "source_image"),
                                  (pe, 0x12345678, "source_header")):
            bad = bytearray(raw)
            struct.pack_into("<I", bad, at, value)
            image = Spy(bad)
            self.assertEqual(original.read_scheduler_source(image, len(bad)), {"reason": reason})
            self.assertTrue(all(a+n <= 0x400 for a,n in image.reads))
        # Two complete VA candidates are ambiguous even with distinct names.
        bad = bytearray(raw)
        struct.pack_into("<II", bad, section_at + 40 + 8, raw_size, text_start - image_base)
        image = Spy(bad)
        self.assertEqual(original.read_scheduler_source(image, len(bad)), {"reason": "source_section"})
        self.assertTrue(all(a+n <= 0x400 for a,n in image.reads))
        for at, values, reason in ((section_at + 40 + 8, (0x1000, text_start - image_base), "source_section"),
                                   (section_at + 40 + 16, (0x200, raw_at), "source_raw")):
            bad = bytearray(raw)
            struct.pack_into("<II", bad, at, *values)
            image = Spy(bad)
            self.assertEqual(original.read_scheduler_source(image, len(bad)), {"reason": reason})
            self.assertTrue(all(a+n <= 0x400 for a,n in image.reads))


class FactoryOwnershipTests(unittest.TestCase):
    """Generated image/launch identities; tests exercise the production cleanup."""
    def test_exact_pin_normal_cwd_parent_job_and_cleanup(self):
        self._factory(qualify=True, install=True)
        self._factory(qualify=False, install=True)
        self._factory(qualify=True, install=False)

    def test_unknown_native_scope_and_unverified_exit_report_distinct_boundaries(self):
        self._factory(qualify=True, install=True, scope_ready=False)
        self._factory(qualify=True, install=True, exit_verified=False)

    def test_deferred_original_starts_before_scope_admission_and_retires_unknown(self):
        self._factory(qualify=True, install=True, deferred=True)
        self._factory(qualify=True, install=True, scope_ready=False, deferred=True)

    def _factory(self, *, qualify, install, scope_ready=True, exit_verified=True, deferred=False):
        profile = {"left": original.SIGLUS_ORIGINAL_IDENTITY, "events": original.SIGLUS_ORIGINAL_EVENTS}
        with TemporaryDirectory() as directory:
            target = Path(directory).resolve() / "StartData" / "GameData" / "data" / "SiglusEngine.exe"
            target.parent.mkdir(parents=True)
            target.write_bytes(b"authored generated process identity")
            pin = hashlib.sha256(target.read_bytes()).hexdigest()
            p = SimpleNamespace(pid=PID, exited=False)
            p.poll = lambda: 0 if p.exited else None
            actions = []
            def kill():
                p.exited = True
                actions.append("kill")
            def wait(timeout):
                self.assertEqual(timeout, 5)
                self.assertTrue(p.exited)
                actions.append("wait")
            p.kill, p.wait = kill, wait
            identity = SimpleNamespace(pid=PID, image=original._image(target))
            source = SimpleNamespace(identity=lambda pid: identity if pid == PID else None,
                                     parents=lambda: {PID: os.getpid()})
            @contextmanager
            def retain(who, job):
                self.assertIs(who, identity)
                self.assertEqual(job, 777)
                actions.append("retain")
                if not qualify:
                    raise OSError("owned_process_identity_unverified")
                def exact_exit(milliseconds):
                    self.assertEqual(milliseconds, 5000)
                    self.assertTrue(p.exited)
                    actions.append("exact_exit")
                    if not exit_verified:
                        raise OSError("owned_process_exit_unverified")
                try:
                    yield SimpleNamespace(wait_exit=exact_exit)
                finally:
                    actions.append("close_handle")
            source.retain_job_member = retain
            rpc = GeneratedNative(sample() if scope_ready else sample("unobserved"))
            def setup(path, sha, window):
                self.assertEqual((path, sha), (str(target), pin))
                self.assertEqual(window, {"reason": "source_header"})  # generated identity is not a PE
                return install
            rpc.install = setup
            callbacks = {}
            script = SimpleNamespace(exports_sync=rpc, on=lambda k, cb: callbacks.update({k: cb}),
                                     load=lambda: actions.append("load"))
            sess = SimpleNamespace(is_detached=False,
                                   on=lambda k, cb: callbacks.update({k: cb}),
                                   create_script=lambda _: script)
            def detach():
                sess.is_detached = True
                actions.append("detach")
            sess.detach = detach
            def attach(pid):
                self.assertEqual(pid, PID)
                actions.append("attach")
                return sess
            frida = SimpleNamespace(__version__=original.FRIDA_VERSION,
                                    get_local_device=lambda: SimpleNamespace(attach=attach))
            homes, reports = [], []
            def popen(argv, *, cwd, env, **kw):
                self.assertEqual((argv,cwd), ([str(target)],target.parent))
                self.assertEqual(kw, {k: original.subprocess.DEVNULL for k in
                                      ("stdin","stdout","stderr")} | {"close_fds": True})
                self.assertNotIn("PRIVATE_TEST_SECRET", env)
                self.assertEqual(env["HOME"], str(Path(env["USERPROFILE"]).parent / "HOME"))
                self.assertTrue(Path(env["LOCALAPPDATA"]).is_dir())
                homes.append(Path(env["HOME"]).parent)
                actions.append("popen")
                return p
            initialize = original.SiglusOriginal.initialize
            with (patch.object(original, "EXE_SHA256", pin),
                  patch.object(original, "EXE_BYTES", target.stat().st_size),
                  patch.object(original, "_already_owned_job", lambda j: j == 777),
                  patch.object(original, "WindowsMetadata", lambda: source),
                  patch.object(original.subprocess, "Popen", popen),
                  patch.object(original.SiglusOriginal, "initialize",
                               lambda owner: initialize(owner, seconds=.2)),
                  patch.dict(sys.modules, {"frida": frida}),
                  patch.dict(os.environ, {"PRIVATE_TEST_SECRET": "not_a_value"})):
                if deferred:
                    with original.start_siglus_original(profile, target, pin, job=777,
                                                        report_native=reports.append,
                                                        defer_initialize=True) as owner:
                        self.assertIsNone(owner.expected)
                        self.assertTrue(owner.owned_live())
                        self.assertEqual(rpc.row["visit"], 1 if scope_ready else 0)
                        with self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
                            owner.observe()
                        if scope_ready:
                            owner.prepare_ready()
                            self.assertEqual(owner.expected, ("hard_decide", 1))
                            visits = rpc.row["visit"]
                            owner.prepare_ready()
                            self.assertEqual(rpc.row["visit"], visits)
                            with patch.object(owner, "client", lambda _: (HWND, SIZE, THREAD)):
                                self.assertEqual(owner.observe()["state"], scene_state("hard_decide"))
                        else:
                            for _ in range(2):
                                with self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
                                    owner.prepare_ready()
                            self.assertTrue(owner.broken)
                            self.assertIsNone(owner.expected)
                            self.assertEqual(owner.actions, {})
                            self.assertTrue(owner.owned_live())
                    self.assertFalse(owner.owned_live())
                    self.assertTrue(owner.verify_retained_close())
                    self.assertEqual(len(reports), 1)
                    self.assertEqual(reports[0]["scope_settled"], scope_ready)
                    self.assertEqual(reports[0]["host_actions"], 0)
                elif qualify and install and scope_ready and exit_verified:
                    with original.start_siglus_original(profile, target, pin, job=777,
                                                        report_native=reports.append) as owner:
                        self.assertEqual(owner.expected, ("hard_decide", 1))
                        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                            owner.verify_retained_close()
                    self.assertTrue(owner.verify_retained_close())
                    self.assertEqual(len(reports), 1)
                    self.assertTrue(reports[0]["scope_settled"])
                elif qualify and install and scope_ready:
                    with self.assertRaisesRegex(Refused, "^adapter_unavailable$"), original.start_siglus_original(
                            profile, target, pin, job=777, report_native=reports.append) as owner:
                        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                            owner.verify_retained_close()
                    with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                        owner.verify_retained_close()
                    self.assertEqual(reports, [])
                else:
                    with self.assertRaisesRegex(Refused, "^adapter_unavailable$"), original.start_siglus_original(
                            profile, target, pin, job=777, report_native=reports.append):
                        self.fail("non-admitted launch returned an owner")
                    if qualify and install:
                        self.assertEqual(len(reports), 1)
                        self.assertEqual(reports[0]["scope"], "unobserved")
                        self.assertFalse(reports[0]["scope_settled"])
                        self.assertEqual(reports[0]["host_actions"], 0)
                    else:
                        self.assertEqual(reports, [])
            self.assertTrue(p.exited)
            self.assertTrue(homes and all(not home.exists() for home in homes))
            self.assertEqual(actions.count("kill"), 1)
            if qualify:
                self.assertEqual(actions, ["popen", "retain", "attach", "load", "kill", "wait",
                                           "exact_exit", "close_handle"]
                                           + ([] if exit_verified else ["wait"]) + ["detach"])
            else:
                self.assertEqual(actions, ["popen", "retain", "kill", "wait"])

    def test_refuses_fingerprint_or_non_owned_job_before_launch(self):
        with patch.object(original, "_already_owned_job", lambda _: False):
            with self.assertRaisesRegex(Refused, "^adapter_unavailable$"), original.start_siglus_original(
                    {"left": original.SIGLUS_ORIGINAL_IDENTITY, "events": original.SIGLUS_ORIGINAL_EVENTS},
                    Path("/not-an-image"), original.EXE_SHA256, job=9):
                self.fail("non-owned job")
        with self.assertRaisesRegex(Refused, "^unsupported_fingerprint$"), original.start_siglus_original(
                {"left": {}, "events": {}}, Path("/not-an-image"), original.EXE_SHA256, job=9):
            self.fail("wrong profile")
