"""Closed retained no-key scalar wire controls and generated-only real port."""
from copy import deepcopy
from functools import partial
from itertools import count
import json
import os
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch

from compare import Refused
from owned_explorer_pipe import OwnedActionWindow
import owned_explorer_pipe
from adapters.hy_port import (HY_POINTER_ADAPTER, _HY_POINTER_EVENTS, NaturalPort,
    _hy_natural_window, _hy_pointer_state, start_hy_authored_pointer_port,
)


def _receipt(tier=0, before=0, after=0):
    return {"trigger": "timeout", "tier": tier, "score_before": before,
            "score_after": after, "motion": "unresolved"}


def _packet(delta=0):
    return {"schema": 1, "profile": "hy_sr01_first_l", "source": "godot",
            "surface": "final_game_canvas", "clock": "monotonic_us", "records": [
                {"kind": "frame", "seq": 0, "t_us": 100, "note_dy": 0},
                {"kind": "anchor", "name": "judgment", "action_id": "first_l",
                 "t_us": 200, "score_delta": delta},
                {"kind": "frame", "seq": 1, "t_us": 300},
                {"kind": "anchor", "name": "window_end", "action_id": "first_l", "t_us": 400},
            ]}


def _validate(value):
    prior = _hy_pointer_state({"scene": "song_select", "selection": "SR01"})
    state = _hy_pointer_state({"scene": "rhythm_ready", "selection": "SR01"}, rhythm_entry=True)
    return _hy_natural_window(value, prior, "play", state, [], set())


class NaturalWireTests(unittest.TestCase):
    def test_wrong_genuine_score_is_evidence_and_missing_optics_is_explicit(self):
        for trace in (None, _packet(8)):
            candidate = {"status": "observed", "receipt": _receipt(2, 20, 28), "trace": trace}
            self.assertEqual(_validate(candidate), candidate)
        self.assertEqual(_validate({"status": "not_run", "reason": "fixture"}),
                         {"status": "not_run", "reason": "fixture"})

    def test_optics_counts_are_optional_and_must_describe_this_trace(self):
        good = {"status": "observed", "receipt": _receipt(), "trace": _packet(),
                "optics": {"schema": 1, "post_total": 1, "last_pre": "matched_zero",
                           "post": {"other_row_overlap": 1}}}
        self.assertEqual(_validate(good), good)
        for bad in ({"trace": None}, {"optics": {**good["optics"], "post_total": 2}},
                    {"optics": {**good["optics"], "last_pre": "outside_aperture"}},
                    {"optics": {**good["optics"], "post": {"matched_zero": 1}}},
                    {"optics": {**good["optics"], "post": {"absence": 1}}},
                    {"optics": {**good["optics"], "post": {"left_of_aperture": 1}}}):
            with self.subTest(bad=bad), self.assertRaises(Refused):
                _validate({**good, **bad})

    def test_submitted_row_clip_and_possible_clef_overlap_are_only_unknown_optics(self):
        for reason in ("partially_clipped", "clef_overlap_unverified", "outside_aperture"):
            with self.subTest(reason=reason):
                value = {"status": "observed", "receipt": _receipt(), "trace": _packet(),
                         "optics": {"schema": 1, "post_total": 1, "last_pre": "matched_zero",
                                    "post": {reason: 1}}}
                self.assertEqual(_validate(value), value)
                # A possible overlap or clip never contributes identified pixels.
                self.assertNotIn("note_dy", value["trace"]["records"][2])
                value["trace"]["records"][2]["note_dy"] = 0
                with self.assertRaises(Refused):
                    _validate(value)
        for reason in ("occluded", "despawn", "row_address"):
            value = {"status": "observed", "receipt": _receipt(), "trace": _packet(),
                     "optics": {"schema": 1, "post_total": 1, "last_pre": "matched_zero",
                                "post": {reason: 1}}}
            with self.assertRaises(Refused):
                _validate(value)

    def test_trace_is_godot_natural_final_canvas_only(self):
        good = {"status": "observed", "receipt": _receipt(), "trace": _packet()}
        self.assertEqual(_validate(good), good)
        for case in ("wrong_source", "generated", "input", "score", "extra", "wrong_clock", "no_frames"):
            bad = deepcopy(good)
            p = bad["trace"]
            if case == "wrong_source":
                p["source"] = "original"
            elif case == "generated":
                p["profile"] = "hy_generated_natural"
            elif case == "input":
                p["records"].insert(1, {"kind": "anchor", "name": "input_received",
                                       "action_id": "first_l", "t_us": 150})
            elif case == "score":
                p["records"][1]["score_delta"] = 35
            elif case == "extra":
                p["records"][0]["raw"] = "forbidden"
            elif case == "wrong_clock":
                p["clock"] = "virtual"
            else:
                p["records"] = [r for r in p["records"] if r["kind"] != "frame"]
            with self.subTest(case=case), self.assertRaises(Refused):
                _validate(bad)

    def test_host_marker_order_and_scope(self):
        # Transport controls only. These scalar packets are deliberately
        # synthetic; the real generated launcher test below has no stock trace.
        child = r"""
import json, sys
nonce, case, raw = sys.argv[1:]
def send(value):
    print("HY_POINTER_CHANNEL_V1 " + json.dumps(value), flush=True)
send({"kind":"offer","nonce":nonce,"step":0,"state":{"scene":"song_select","selection":"SR01"},"enabled":["play"]})
assert sys.stdin.buffer.read(36) == (nonce+":0:P").encode()
window = {"kind":"rhythm_natural_window","nonce":nonce,"step":1}
if case not in ("missing", "no_trace"):
    if case == "wrong_step": window["step"] = 0
    if case == "wrong_nonce": window["nonce"] = "c"*32
    send(dict(window,phase="closed" if case=="reverse" else "open"))
    if case != "open_only": send(dict(window,phase="closed"))
send({"kind":"action","nonce":nonce,"step":1,"state":{"scene":"rhythm_ready","selection":"SR01"},
      "enabled":[],"accepted":"play","post_action":json.loads(raw)})
assert sys.stdin.buffer.read(36) == (nonce+":1:X").encode()
send({"kind":"closed","nonce":nonce,"step":1})
"""
        for case in ("valid", "missing", "no_trace", "reverse", "wrong_step", "wrong_nonce", "open_only", "same_tick", "deadline"):
            ticks=count(1_000_000_000,1000)
            # The coarse Windows clock may be constant across these marker
            # arrivals. Only the independently increasing high-res host counter
            # qualifies; equal high-res stamps still refuse.
            with self.subTest(case=case), patch("time.monotonic_ns",return_value=1_000_000_000), \
                    patch("time.perf_counter_ns",side_effect=lambda:1_000_000_000 if case=="same_tick" else next(ticks)):
                nonce = "b" * 32
                row = {"status": "observed", "receipt": _receipt(),
                       "trace": None if case == "no_trace" else _packet()}
                with subprocess.Popen([sys.executable, "-c", child, nonce, case, json.dumps(row)],
                                      stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                      stderr=subprocess.DEVNULL) as proc:
                    port = NaturalPort(
                        proc, {}, nonce, b"HY_POINTER_CHANNEL_V1 ", {"play": b"P"},
                        partial(_hy_pointer_state, rhythm_entry=True), timeout=3, action_limit=8,
                        action_window=OwnedActionWindow("play", 4, _hy_natural_window))
                    try:
                        port._ready_reply()
                        if case in ("valid", "no_trace"):
                            with port.act("play"):
                                pass
                            stamps = port._natural_host_window
                            self.assertEqual(len(stamps), 0 if case == "no_trace" else 2)
                            if stamps:
                                self.assertTrue(all(type(v) is int for v in stamps) and stamps[0] < stamps[1])
                            with self.assertRaises(Refused):
                                _ = port.closed_natural_host_window
                            port.close()
                            self.assertTrue(port._closed)
                            # Closing the child alone is not the existing
                            # save + temporary cleanup seal.
                            with self.assertRaises(Refused):
                                _ = port.closed_natural_host_window
                        elif case == "deadline":
                            host_time=[100.0]
                            submitted=[]
                            def consume_source():
                                submitted.append(True)
                                self.assertEqual(port._reply_deadline,104.0)
                                self.assertEqual(port.history,["play"])
                                self.assertIsNone(port._action_window_value)
                                host_time[0]=105.0  # A read cannot renew the established reply deadline.
                            with patch.object(owned_explorer_pipe,"monotonic",side_effect=lambda:host_time[0]), \
                                 self.assertRaises(Refused):
                                with port.act("play",on_submitted=consume_source):
                                    self.fail("expired reply must not be accepted")
                            self.assertEqual(submitted,[True])
                            self.assertTrue(port.broken)
                            self.assertIsNone(port._action_window_value)
                            self.assertIsNone(port._reply_deadline)
                        else:
                            with self.assertRaises(Refused):
                                with port.act("play"):
                                    pass
                    finally:
                        if proc.poll() is None:
                            proc.kill()
                        proc.wait(timeout=3)
                        port.receiver.join(timeout=3)


@unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "opt-in generated ordinary Godot")
class NaturalGeneratedPortTests(unittest.TestCase):
    def test_real_retained_wire_refuses_unbound_generated_profile(self):
        from test_compare import _hy_generated_profile, _stage_hy_fixture

        self.godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        tree = "c" * 40
        profile = {**_hy_generated_profile(), "right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree},
                   "events": _HY_POINTER_EVENTS}
        with _stage_hy_fixture(self, rhythm="live") as (project, game):
            with start_hy_authored_pointer_port(self.godot, profile, game, project=project, port_tree=tree,
                                                diagnostic=True, rhythm_entry=True, natural_window=True) as port:
                self.assertIn("free_play", port.observe()["enabled"])
                submitted=[]
                def consume_source():
                    submitted.append(True)
                    self.assertEqual(port.history,["free_play","play"])
                    self.assertIsNone(port._action_window_value)
                    self.assertIsNotNone(port._reply_deadline)
                    self.assertIsNone(port.proc.poll())
                with self.assertRaises(Refused):
                    with port.actions["free_play"](on_submitted=consume_source):
                        self.fail("callback must be exclusive to the actual bounded window")
                self.assertEqual(submitted,[])
                self.assertEqual(port.history,[])
                with port.actions["free_play"]():
                    pass
                self.assertIn("play", port.observe()["enabled"])
                with port.actions["play"](on_submitted=consume_source):
                    pass
                self.assertEqual(submitted,[True])
                self.assertEqual(port.observe()["state"]["fields"], {"scene": "rhythm_ready", "selection": "SR01"})
                with self.assertRaises(Refused):
                    _ = port.closed_action_window
            self.assertTrue(port._closed)
            self.assertEqual(port.history, ["free_play", "play"])
            self.assertEqual(port.closed_action_window, {"status": "not_run", "reason": "fixture"})
            self.assertIsNone(port.closed_natural_host_window)


if __name__ == "__main__":
    unittest.main()
