"""Independent generated Entis modal model through the shared owned pipe."""
from contextlib import contextmanager
from functools import partial
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
import unittest

from canvas_phase_window import phase_action_rows, phase_events
from closed_audio_cues import BOUNDARY, audio_cue_events, audio_cue_rows
from compare import Refused, explore, load_profile, _stream, accepted_action, read_trace
from generated_explorer_pipe import (ENTIS_CUE_EPISODE, ENTIS_PHASE_WINDOW, GENERATED_GODOT,
                                     NATIVE_WINDOW_TIMING_BINDING, _check, _visual_rows, generated_port)
from owned_explorer_pipe import OwnedPort, _IncompleteMedia, start_owned_port, PROJECT
from reference_replay import replay_recorded_reference


# Nominal model and deliberately broad tolerance for the generated control,
# not fitted to measured port times or meant to set game/handset thresholds.
_VISUAL_MIX_NOMINAL_US = 15_000
_VISUAL_MIX_TOLERANCE_US = 150_000
_VISUAL_PACED_END_NOMINAL_US = 700_000


def _ready(page):
    return {"event": "window.ready", "t_us": 0, "fields": {"page": page}}


def _parse_state(state):
    _check(type(state) is dict and set(state) == {"page"}
           and state["page"] in ("title", "review_sheet", "save_shelf", "follow_up"))
    return _ready(state["page"])


class _Reference:
    def __init__(self, profile, layout, wrong_cancel, audio=False, visual_end_us=None, phases=False):
        self.header = {"schema": 1, **profile["left"], "status": "ready"}
        self.actions = {a: partial(self.act, a) for a in ("config", "continue", "cancel_request")}
        self.page = "title"
        self.title_choice = "config" if layout == 0 else "continue"
        self.wrong_cancel, self.audio, self.visual_end_us = wrong_cancel, audio, visual_end_us
        self.phases = phases

    def observe(self):
        branching = self.audio == "identified" or self.phases
        offered = (["config", "continue"] if branching else [self.title_choice]) \
            if self.page == "title" else ["cancel_request"]
        return {"state": _ready(self.page), "enabled": offered, "terminal": False, "catalog_complete": True}

    @contextmanager
    def act(self, action):
        assert action in self.observe()["enabled"]
        source = self.page
        if self.page == "title":
            self.page = "review_sheet" if action == "config" else "save_shelf"
        elif self.page == "save_shelf" and not self.wrong_cancel:
            self.page = "follow_up"
        else:
            self.page = "title"
        interior = ()
        if self.audio == "identified":
            cue = "modal_cancel" if action == "cancel_request" else "title_choice"
            interior = ({"event": "audio.consume.cue", "t_us": 0, "fields": {"cue": cue}},
                        {"event": "audio.stage_done", "t_us": 0, "fields": {"stage": "consume"}})
        elif self.audio:
            # Independent expected cue names. No inspection of the port's
            # loaded resource, play state, or measured software samples.
            cue = "modal_cancel" if action == "cancel_request" else "title_choice"
            interior = ({"event": "audio.cue", "t_us": 0,
                         "fields": {"cue": cue, "layer": "godot_software_stereo_bus_mix"}},)
        settled = _ready(self.page)
        if self.visual_end_us is not None and source == "save_shelf" and action == "cancel_request":
            # Independent generated contract. Neither bitmap, script variant,
            # wall-clock duration nor renderer counters inform this expectation.
            interior = ({"event": "visual.transition", "t_us": _VISUAL_MIX_NOMINAL_US,
                         "fields": {"phase": "mixed", "layer": "entis_native_window_cpu_composite"}},)
            settled = {**settled, "t_us": self.visual_end_us}
        if self.phases and source == "save_shelf" and action == "cancel_request":
            # Semantic authored expectation, not the right's imagery, render
            # revision count, layout positions, or clock.
            order = (("begin", "base"), ("phase", "first"), ("phase", "second"),
                     ("phase", "popup"), ("end", "popup"))
            interior = tuple({"event": "visual." + event, "t_us": i, "fields": {"phase": phase}}
                             for i, (event, phase) in enumerate(order))
            settled = {**settled, "t_us": len(order)}
        yield _stream(self.header, accepted_action(action), *interior, settled, {"end": True})


@contextmanager
def _reference(profile, layout, wrong_cancel, audio=False, visual_end_us=None, phases=False):
    yield _Reference(profile, layout, wrong_cancel, audio, visual_end_us, phases)


class EntisGeneratedVisualPacketTests(unittest.TestCase):
    def test_only_scoped_complete_visual_windows_produce_events_or_absence(self):
        ready = _ready("follow_up")
        layer = "entis_native_window_cpu_composite"
        complete = {"status": "observed", "settled_us": 90, "mixed_us": None}
        self.assertEqual(_visual_rows(ready, complete, layer), ({**ready, "t_us": 90},))
        event, end = _visual_rows(ready, {**complete, "mixed_us": 3}, layer)
        self.assertEqual((event, end), (
            {"event": "visual.transition", "t_us": 3, "fields": {"phase": "mixed", "layer": layer}},
            {**ready, "t_us": 90},
        ))
        for reason in ("capture_gap", "source_unavailable", "unverified"):
            with self.subTest(reason=reason), self.assertRaisesRegex(Refused, "^adapter_unavailable$"):
                _visual_rows(ready, {"status": "incomplete", "reason": reason}, layer)
        for bad in ({**complete, "mixed_us": 0}, {**complete, "mixed_us": 90},
                    {**complete, "layer": layer}, {"status": "incomplete", "reason": ["capture_gap"]},
                    {"status": "incomplete", "reason": "invented"}):
            with self.subTest(bad=bad), self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                _visual_rows(ready, bad, layer)


@unittest.skipUnless(GENERATED_GODOT, "requires the imported project and Godot")
class _GeneratedExplorerCase(unittest.TestCase):
    def run_layout(self, layout, *, wrong_cancel=False, audio_variant=None, audio_packets=None,
                   visual_variant=None, visual_packets=None, recorded_visual=False, cue_variant=None,
                   phase_variant=None):
        audio, visual = audio_variant is not None, visual_variant is not None
        cues, phases = cue_variant is not None, phase_variant is not None
        self.assertLessEqual(audio + visual + cues + phases, 1)
        paced = visual and visual_variant in (3, 4, 5)
        label = (f"phases_{phase_variant}" if phases else f"cues_{cue_variant}" if cues else f"audio_{audio_variant}"
                 if audio else f"native_visual_{visual_variant}" if visual else str(layout))
        if paced:
            label = f"native_visual_timing_{visual_variant}"
        events = {"window.ready": {"fields": {"page": "str"}},
                  "action.accepted": {"fields": {"name": "str"}}}
        if phases:
            events.update(phase_events())
        if cues:
            events.update(audio_cue_events(ENTIS_CUE_EPISODE[1]))
        if audio:
            events["audio.cue"] = {"fields": {"cue": "str", "layer": "str"}}
        if visual:
            events["visual.transition"] = {"fields": {"phase": "str", "layer": "str"}}
        if paced:
            events["visual.transition"]["max_delta_us"] = _VISUAL_MIX_TOLERANCE_US
        p = load_profile(_stream({
            "schema": 1, "id": f"entis_generated_owned_{label}",
            "left": {"adapter": "entis_generated_modal_model", "fingerprint": f"generated-model-{label}-r1"},
            "right": {"adapter": "entis_generated_modal_child", "fingerprint": f"generated-csx-{label}-r1"},
            "events": events,
            "route": [{"expect": "window.ready"}],
        }))
        sessions = []
        fixture = ("entis_phases" if phases else "entis_cues" if cues else "entis_audio" if audio
                   else "entis_visual" if visual else "entis")
        variant = (phase_variant if phases else cue_variant if cues else audio_variant if audio
                   else visual_variant if visual else layout)
        visual_end_us = (_VISUAL_PACED_END_NOMINAL_US if paced else 80_000) if visual else None
        start_right = partial(generated_port, fixture, _parse_state, p, variant, sessions,
                              audio_packets=audio_packets, visual_packets=visual_packets)
        if not recorded_visual:
            report = explore(p, partial(_reference, p, layout, wrong_cancel, "identified" if cues else audio,
                                         visual_end_us, phases),
                             start_right, max_edges=4 if cues or phases else 2, max_depth=2,
                             report_extra_actions=True, report_event_counts=audio or visual or cues or phases)
        else:
            assert visual and layout == 1
            model = _Reference(p, layout, False, visual_end_us=visual_end_us)
            doc = {"schema": 1, "header": model.header, "initial": model.observe(),
                   "steps": [], "end": True}
            for action in ("continue", "cancel_request"):
                with model.act(action) as stream:
                    window = [json.loads(line) for line in stream]
                packet = None if action == "continue" else {
                    "status": "observed", "settled_us": visual_end_us, "mixed_us": _VISUAL_MIX_NOMINAL_US}
                if packet is not None and paced:
                    packet["clock"] = NATIVE_WINDOW_TIMING_BINDING[3]
                doc["steps"].append({"action": action, "ready": model.observe(), "window": window, "media": packet})
            raw = json.dumps(doc).encode("ascii")

            def admit_media(before, action, target, rows, packet):
                if action == "continue" and before["state"] == _ready("title") and packet is None:
                    return ()
                if action == "cancel_request" and before["state"] == _ready("save_shelf"):
                    return NATIVE_WINDOW_TIMING_BINDING if paced else NATIVE_WINDOW_TIMING_BINDING[:3]
                return None

            report = replay_recorded_reference(
                p, BytesIO(raw), start_right, source="generated_fixture", expected_sha256=sha256(raw).hexdigest(),
                admit_state=lambda row: row["fields"]["page"] in ("title", "save_shelf", "follow_up"),
                mode="visual_timing" if paced else "visual", admit_media=admit_media)
        return report, sessions

@unittest.skipUnless(GENERATED_GODOT, "requires the imported project and Godot")
class EntisGeneratedUnpairedPruningTests(unittest.TestCase):
    def test_independent_modal_catalog_prunes_unimplemented_reference_command(self):
        profile=load_profile(_stream({"schema":1,"id":"entis_generated_pruned_modal",
            "left":{"adapter":"entis_generated_modal_model","fingerprint":"pruning-model"},
            "right":{"adapter":"entis_generated_modal_child","fingerprint":"pruning-fixture"},
            "events":{"window.ready":{"fields":{"page":"str"}},
                      "action.accepted":{"fields":{"name":"str"}}},"route":[{"expect":"window.ready"}]}))
        class Source(_Reference):
            def observe(self):
                view=super().observe()
                if self.page=="title": view["enabled"].append("fixture_reference_only")
                return view
        @contextmanager
        def left():
            model=Source(profile,0,False)
            model.actions["fixture_reference_only"]=lambda:self.fail("unpaired input sent")
            yield model
        sessions=[]
        result=explore(profile,left,partial(generated_port,"entis",_parse_state,profile,0,sessions),
            continuous=True,report_extra_actions=True,prune_unpaired_actions=True,max_depth=2,max_edges=2)
        self.assertEqual(len(sessions),1,result)
        self.assertEqual(sessions[0][1],["config","cancel_request"])
        edges={r["path"]:r for r in result["results"]}
        self.assertEqual(edges[("config","cancel_request")].get("action_window_status"),"pass",result)
        self.assertIn({"path":("fixture_reference_only",),"kind":"unsupported_action","side":"right"},result["frontier"])
        self.assertEqual(result["status"],"not_run")


class EntisGeneratedOwnedExplorerTests(_GeneratedExplorerCase):
    def test_unoffered_callback_cannot_dispatch_in_a_later_native_offer(self):
        profile = load_profile(_stream({
            "schema": 1, "id": "entis_generated_offer_lease",
            "left": {"adapter": "entis_generated_reference", "fingerprint": "fixture-left"},
            "right": {"adapter": "entis_generated_owned", "fingerprint": "fixture-right"},
            "events": {"window.ready": {"fields": {'page': 'str'}},
                       "action.accepted": {"fields": {"name": "str"}}},
            "route": [{"expect": "window.ready"}],
        }))
        with generated_port("entis", _parse_state, profile, 0, []) as port:
            self.assertNotIn("cancel_request", port.observe()["enabled"])
            retired = port.actions["cancel_request"]
            delayed = retired()  # Even a context created before the offer must not acquire the later lease.
            with port.actions["config"]() as stream:
                self.assertEqual(read_trace(profile, "right", stream)[0], accepted_action("config"))
            current = port.observe()
            self.assertIn("cancel_request", current["enabled"])
            for revoked in (retired(), delayed):
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), revoked:
                    self.fail("retired callback reached the current offered native control")
                self.assertEqual(port.history, ["config"])
                self.assertEqual(port.observe(), current)
            with port.actions["cancel_request"]() as stream:
                self.assertEqual(read_trace(profile, "right", stream)[0], accepted_action("cancel_request"))
        self.assertEqual(port.history, ["config", "cancel_request"])
        self.assertTrue(port._closed and port.proc.returncode == 0)

    def test_reference_discovers_cancel_to_title_or_popup_on_one_real_child(self):
        for layout, choice in ((0, "config"), (1, "continue")):
            with self.subTest(layout=layout):
                report, sessions = self.run_layout(layout)
                self.assertEqual(report["status"], "not_run", report)
                self.assertEqual([tuple(history) for _, history in sessions if len(history) == 2],
                                 [(choice, "cancel_request")])
                edges = report["results"][1:]
                self.assertEqual(len(edges), 2, report)
                for edge in edges:
                    self.assertEqual(edge["action_window_status"], "pass", report)
                    self.assertEqual(edge["extra_action_check"]["first"],
                                     {"kind": "action_catalog_incomplete", "side": "right"})
                if layout == 0:  # A real extra offer is not permission to dispatch it.
                    self.assertTrue(sessions)
                    for offered, history in sessions:
                        self.assertIn("continue", offered)
                        self.assertNotIn("continue", history)

    def test_observed_popup_does_not_match_wrong_title_reference(self):
        report, sessions = self.run_layout(1, wrong_cancel=True)
        self.assertIn(("continue", "cancel_request"), [tuple(history) for _, history in sessions])
        edge = report["results"][-1]
        self.assertEqual(edge["path"], ("continue", "cancel_request"))
        self.assertEqual((report["status"], edge["first"]["kind"], edge["first"]["event"], edge["first"]["fields"]),
                         ("diff", "wrong_payload", "window.ready", ["page"]))


class _VisualExplorerCase(_GeneratedExplorerCase):
    def _run_visual(self, variant):
        packets = []
        report, sessions = self.run_layout(1, visual_variant=variant, visual_packets=packets)
        self.assertIn(("continue", "cancel_request"), [tuple(history) for _, history in sessions], report)
        edges = {edge["path"]: edge for edge in report["results"]}
        self.assertEqual(edges[("continue",)]["action_window_status"], "pass", report)
        self.assertEqual(len(packets), 1, report)  # The semantic prefix emitted no visual claim.
        return report, edges["continue", "cancel_request"], packets[0]


class EntisGeneratedVisualExplorerTests(_VisualExplorerCase):
    def test_recorded_visual_prefix_and_native_window_scope(self):
        for variant, verdict in ((0, "pass"), (1, "diff"), (2, "not_run")):
            with self.subTest(variant=variant):
                report, sessions = self.run_layout(1, visual_variant=variant, recorded_visual=True)
                self.assertEqual(report["comparison_scope"], "recorded_visual_path")
                edges = {edge["path"]: edge for edge in report["results"]}
                self.assertEqual(edges["continue",]["action_window_status"], "pass", report)
                edge = edges["continue", "cancel_request"]
                self.assertEqual(edge.get("action_window_status", edge["status"]), verdict, report)
                if verdict == "diff":
                    self.assertEqual(edge["event_count_diffs"]["entries"],
                                     [{"event": "visual.transition", "left": 1, "right": 0}])
                else:
                    self.assertNotIn("event_count_diffs", edge)

    def test_real_native_window_mix_and_omission_have_identical_settled_pixels(self):
        report, edge, packet = self._run_visual(0)
        self.assertEqual(packet["status"], "observed", report)
        self.assertGreater(packet["mixed_us"], 0)
        self.assertLess(packet["mixed_us"], packet["settled_us"])
        self.assertEqual(edge["action_window_status"], "pass", report)

        report, edge, packet = self._run_visual(1)
        self.assertEqual(packet["status"], "observed", report)
        self.assertIsNone(packet["mixed_us"])
        self.assertEqual((report["status"], edge["action_window_status"]), ("diff", "diff"), report)
        self.assertEqual((edge["first"]["kind"], edge["first"]["event"]), ("missing_event", "visual.transition"))
        self.assertEqual(edge["event_count_diffs"], {
            "entries": [{"event": "visual.transition", "left": 1, "right": 0}],
            "omitted_event_types": 0,
        })

    def test_coalesced_native_window_revisions_are_a_gap_not_a_missing_effect(self):
        report, edge, packet = self._run_visual(2)
        self.assertEqual(packet, {"status": "incomplete", "reason": "capture_gap"}, report)
        self.assertEqual(report["status"], "not_run", report)
        self.assertEqual(edge["first"], {"kind": "adapter_unavailable", "side": "right"})
        self.assertNotIn("event_count_diffs", edge)


    def test_exploration_preserves_actual_preview_phase_order_and_coverage(self):
        for variant, expected in ((6, ["base", "first", "second", "popup"]),
                                  (7, ["base", "first", "first", "popup"]),
                                  (8, ["base", "second", "first", "popup"]), (9, None)):
            with self.subTest(variant=variant):
                packets = []
                report, sessions = self.run_layout(1, phase_variant=variant, visual_packets=packets)
                edges = {row["path"]: row for row in report["results"]}
                passes = [("config",), ("continue",), ("config", "cancel_request")]
                self.assertTrue(all(edges[path]["action_window_status"] == "pass" for path in passes), report)
                self.assertEqual({tuple(history) for _, history in sessions if len(history) == 2},
                                 {("config", "cancel_request"), ("continue", "cancel_request")}, report)
                packet, = packets  # Only the Save Shelf Cancel owns this CPU track.
                target = edges["continue", "cancel_request"]
                self.assertEqual(packet["boundary"], ENTIS_PHASE_WINDOW["boundary"])
                if expected is None:
                    self.assertEqual((report["status"], target["first"]),
                                     ("not_run", {"kind": "adapter_unavailable", "side": "right"}), report)
                    self.assertEqual((packet["status"], packet["reason"]), ("incomplete", "capture_gap"))
                    self.assertNotIn("event_count_diffs", target)
                    self.assertNotIn("action_window_status", target)
                    continue
                self.assertEqual([row[3][0] for row in packet["samples"]], expected, report)
                self.assertEqual([row[0] for row in packet["samples"]], [0, 1, 2, 3], report)
                self.assertEqual(phase_action_rows(packet, **dict(ENTIS_PHASE_WINDOW, boundary="cpu_canvas_submit")),
                                 (None, "invalid"))  # Never substitute the Hy submission layer.
                if variant == 6:
                    self.assertEqual((report["status"], target["action_window_status"]), ("not_run", "pass"), report)
                else:
                    self.assertEqual((report["status"], target["first"]["kind"], target["first"]["event"]),
                                     ("diff", "wrong_payload", "visual.phase"), report)
                    self.assertEqual(target["first"]["fields"], ["phase"])
                    if variant == 7:
                        self.assertEqual(target["event_count_diffs"]["entries"],
                                         [{"event": "visual.phase", "left": 3, "right": 2}])
                    else:
                        self.assertNotIn("event_count_diffs", target)


class EntisGeneratedVisualTimingTests(_VisualExplorerCase):
    def test_recorded_timing_uses_the_same_actual_cpu_witness_and_preserves_gaps(self):
        for variant, verdict in ((3, "pass"), (4, "diff"), (5, "not_run")):
            with self.subTest(variant=variant):
                packets = []
                report, _ = self.run_layout(1, visual_variant=variant, visual_packets=packets,
                                            recorded_visual=True)
                self.assertEqual(report["comparison_scope"], "recorded_visual_timing_path")
                self.assertFalse(report["original_live"])
                self.assertEqual(len(packets), 1, report)
                prefix, final = report["results"][1:]
                self.assertEqual(prefix["action_window_status"], "pass", report)
                self.assertEqual(final["path"], ("continue", "cancel_request"), report)
                self.assertEqual(final.get("action_window_status", final["status"]), verdict, report)
                self.assertNotIn("event_count_diffs", final)
                if verdict == "pass":
                    self.assertEqual((report["status"], report["recorded_path_status"]), ("not_run", "pass"), report)
                elif verdict == "diff":
                    self.assertEqual(report["status"], "diff", report)
                    self.assertNotIn("recorded_path_status", report)
                    self.assertEqual(final["first"], {
                        "kind": "late_event", "step": 1, "event": "visual.transition", "side": "right",
                        "delta_us": packets[0]["mixed_us"] - _VISUAL_MIX_NOMINAL_US,
                        "max_delta_us": _VISUAL_MIX_TOLERANCE_US,
                    })
                else:
                    self.assertEqual(report["status"], "not_run", report)
                    self.assertEqual(final["first"], {"kind": "adapter_unavailable", "side": "right"})
                    self.assertEqual(packets[0], {"status": "incomplete", "reason": "capture_gap"})
                    self.assertNotIn("recorded_path_status", report)

    def test_same_native_window_effect_can_be_late_without_any_missing_event(self):
        report, edge, on_time = self._run_visual(3)
        self.assertEqual(on_time["status"], "observed", report)
        self.assertLessEqual(abs(on_time["mixed_us"] - _VISUAL_MIX_NOMINAL_US),
                             _VISUAL_MIX_TOLERANCE_US, report)
        self.assertEqual(edge["action_window_status"], "pass", report)

        report, edge, delayed = self._run_visual(4)
        self.assertEqual(delayed["status"], "observed", report)
        nominal_delta = delayed["mixed_us"] - _VISUAL_MIX_NOMINAL_US
        self.assertGreater(nominal_delta, _VISUAL_MIX_TOLERANCE_US, report)
        self.assertGreater(delayed["mixed_us"] - on_time["mixed_us"], _VISUAL_MIX_TOLERANCE_US, report)
        self.assertEqual((report["status"], edge["action_window_status"]), ("diff", "diff"), report)
        self.assertEqual(edge["first"], {"kind": "late_event", "step": 1, "event": "visual.transition",
                                        "side": "right", "delta_us": nominal_delta,
                                        "max_delta_us": _VISUAL_MIX_TOLERANCE_US})
        self.assertNotIn("event_count_diffs", edge)
        print(f"Entis generated CPU preview onset: normal={on_time['mixed_us']}us "
              f"delayed={delayed['mixed_us']}us reference={_VISUAL_MIX_NOMINAL_US}us "
              f"tolerance={_VISUAL_MIX_TOLERANCE_US}us", flush=True)

    def test_paced_native_window_with_a_gap_is_not_a_timing_difference(self):
        report, edge, packet = self._run_visual(5)
        self.assertEqual(packet, {"status": "incomplete", "reason": "capture_gap"}, report)
        self.assertEqual(report["status"], "not_run", report)
        self.assertEqual(edge["first"], {"kind": "adapter_unavailable", "side": "right"})
        self.assertNotIn("event_count_diffs", edge)


class EntisGeneratedAudioExplorerTests(_GeneratedExplorerCase):
    def _run_audio(self, variant, expected_cancel):
        packets = []
        report, sessions = self.run_layout(1, audio_variant=variant, audio_packets=packets)
        self.assertIn(("continue", "cancel_request"), [tuple(history) for _, history in sessions], report)
        edges = {edge["path"]: edge for edge in report["results"]}
        self.assertEqual(edges[("continue",)]["action_window_status"], "pass", report)
        heard = {"status": "observed", "cue": True}
        # One first edge, then independently replayed first edge + Cancel.
        self.assertEqual(packets, [heard, heard, expected_cancel], report)
        return report, edges["continue", "cancel_request"]

    def test_real_csx_cancel_cue_omission_is_visible_with_identical_settled_pixels(self):
        report, edge = self._run_audio(0, {"status": "observed", "cue": True})
        self.assertEqual(edge["action_window_status"], "pass", report)
        self.assertNotIn("event_count_diffs", edge)
        report, edge = self._run_audio(1, {"status": "observed", "cue": False})
        self.assertEqual((report["status"], edge["action_window_status"]), ("diff", "diff"), report)
        self.assertEqual((edge["first"]["kind"], edge["first"]["event"]), ("missing_event", "audio.cue"))
        self.assertEqual(edge["event_count_diffs"], {
            "entries": [{"event": "audio.cue", "left": 1, "right": 0}],
            "omitted_event_types": 0,
        })

    def test_real_csx_cancel_gap_and_unavailable_are_distinct_and_not_missing_audio(self):
        for variant, reason in ((2, "capture_gap"), (3, "source_unavailable")):
            with self.subTest(reason=reason):
                report, edge = self._run_audio(variant, {"status": "incomplete", "reason": reason})
                self.assertEqual(report["status"], "not_run", report)
                self.assertEqual(edge["first"], {"kind": "adapter_unavailable", "side": "right"})
                self.assertNotIn("event_count_diffs", edge)


    def _run_cue_episode(self, variant):
        cue_packets = []
        report, sessions = self.run_layout(1, cue_variant=variant, audio_packets=cue_packets)
        self.assertEqual({tuple(history) for _, history in sessions if len(history) == 2},
                         {("config", "cancel_request"), ("continue", "cancel_request")}, report)
        edges = {entry["path"]: entry for entry in report["results"]}
        for prefix in (("config",), ("continue",)):
            self.assertEqual(edges[prefix]["action_window_status"], "pass", report)
        target = edges["continue", "cancel_request"]
        scope = ENTIS_CUE_EPISODE[0]
        self.assertEqual(len(cue_packets), 6, report)
        self.assertTrue(all(packet["scope"] == scope and packet["boundary"] == BOUNDARY
                            and packet["end"] is True for packet in cue_packets))
        return report, edges["config", "cancel_request"], target, cue_packets[-1]

    def test_real_deep_cue_identity_detects_the_wrong_nonquiet_tone(self):
        for variant, event, cue in ((4, None, "modal_cancel"), (5, "missing_event", None),
                                    (8, "wrong_payload", "title_choice")):
            with self.subTest(variant=variant):
                report, sibling, target, captured = self._run_cue_episode(variant)
                self.assertEqual((captured["status"], captured["windows"]),
                                 ("observed", [["consume", cue]]), report)
                self.assertEqual(sibling["action_window_status"], "pass", report)
                if event is None:
                    self.assertEqual((report["status"], target["action_window_status"]), ("not_run", "pass"), report)
                else:
                    self.assertEqual((report["status"], target["status"], target["first"]["kind"],
                                      target["first"]["event"]), ("diff", "diff", event, "audio.consume.cue"), report)
                    if cue is None:
                        self.assertEqual(target["event_count_diffs"]["entries"],
                                         [{"event": "audio.consume.cue", "left": 1, "right": 0}])
                    else:
                        self.assertEqual(target["first"]["fields"], ["cue"])
                        self.assertNotIn("event_count_diffs", target)

    def test_cue_episode_gap_missing_receiver_and_unknown_tone_stay_unverified(self):
        for variant, reason in ((6, "capture_gap"), (7, "receiver_unverified"), (9, "unverified")):
            with self.subTest(variant=variant):
                report, _sibling, target, captured = self._run_cue_episode(variant)
                self.assertEqual((captured["status"], captured["reason"]), ("incomplete", reason), report)
                self.assertEqual((report["status"], target["first"]),
                                 ("not_run", {"kind": "adapter_unavailable", "side": "right"}), report)
                self.assertNotIn("action_window_status", target)
                self.assertNotIn("event_count_diffs", target)


_STORY_AUDIO_SCOPE = "entis_generated_story_sound"
_STORY_AUDIO_STAGES = ("music", "voice", "effect")
_STORY_MUSIC = ("retained_music", "stopped_music", "restarted_music", "switched_music")
_STORY_AUDIO_CUES = (*_STORY_MUSIC, "first_voice", "next_voice", "story_effect")
_STORY_CODES = {"new_game": b"N", "advance": b"A"}


def _owned_story_ready(state):
    _check(type(state) is dict and state.keys() == {"scene"} and state["scene"] in ("title", "story_wait"))
    return {"event": "scene.ready", "t_us": 0, "fields": dict(state)}


class _StoryAudioPort(OwnedPort):
    def __init__(self, *args, packets, **kwargs):
        self.packets = packets
        super().__init__(*args, **kwargs)

    def _media_fields(self, action):
        return {"post_action"} if action in _STORY_CODES else set()

    def _window(self, state, row, action, media):
        if not media:
            return (state,)
        packet = row["post_action"]
        observed, reason = audio_cue_rows(packet, _STORY_AUDIO_SCOPE, _STORY_AUDIO_STAGES, _STORY_AUDIO_CUES)
        _check(reason != "invalid")
        self.packets.append((action, packet, state))
        if reason is not None:
            raise _IncompleteMedia("adapter_unavailable")
        music, voice, effect = [cue for _, cue in packet["windows"]]
        _check(music in (_STORY_MUSIC if action == "advance" else ("retained_music",))
               and voice in (None, "first_voice", "next_voice") and effect in (None, "story_effect"))
        return (*observed, state)


@contextmanager
def _story_audio_child(profile, side, variant, children, packets):
    _check(side in ("left", "right") and type(variant) is int and 0 <= variant <= 13)
    header = {"schema": 1, **profile[side], "status": "ready"}
    with start_owned_port(Path(GENERATED_GODOT).resolve(strict=True), PROJECT,
                          "tests/test_entis_hosted_player.gd", "--generated-entis-story-sound-v1", (str(variant),),
                          header, b"ENTIS_GENERATED_STORY_SOUND_V1 ", _STORY_CODES, _owned_story_ready,
                          timeout=12, session_factory=partial(_StoryAudioPort, packets=packets[side])) as port:
        children[side].append(port)
        yield port
    _check(port._closed)


@unittest.skipUnless(GENERATED_GODOT and os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1",
                     "requires the actual staged Entis codec")
class EntisGeneratedStorySoundTests(unittest.TestCase):
    def _walk(self, variant, reference):
        identity = {"adapter": "entis_generated_story_sound", "fingerprint": "file_backed_cue_scope"}
        profile = load_profile(_stream({
            "schema": 1, "id": _STORY_AUDIO_SCOPE, "left": identity,
            "right": {**identity, "adapter": "entis_generated_story_sound_candidate"},
            "events": {"scene.ready": {"fields": {"scene": "str"}}, "action.accepted": {"fields": {"name": "str"}},
                       **audio_cue_events(_STORY_AUDIO_STAGES)},
            "route": [{"expect": "scene.ready"}],
        }))
        children, packets = ({"left": [], "right": []} for _ in range(2))
        report = explore(profile, partial(_story_audio_child, profile, "left", reference, children, packets),
                         partial(_story_audio_child, profile, "right", variant, children, packets),
                         max_edges=2, max_depth=2, continuous=True, report_extra_actions=True,
                         report_event_counts=True)
        self.assertTrue(all(len(ports) == 1 and ports[0]._closed for ports in children.values()))
        self.assertEqual([state for _, _, state in packets["left"]], [state for _, _, state in packets["right"]],
                         (report, packets))
        return report, packets

    def walk(self, variant, reference=0, music="retained_music"):
        report, packets = self._walk(variant, reference)
        self.assertEqual([row["path"] for row in report["results"]], [(), ("new_game",), ("new_game", "advance")])
        self.assertEqual(report["results"][1]["action_window_status"], "pass", report)
        expected = [[["music", "retained_music"], ["voice", "first_voice"], ["effect", None]],
                    [["music", music], ["voice", "next_voice"], ["effect", "story_effect"]]]
        self.assertEqual([p["windows"] for _, p, _ in packets["left"]], expected)
        self.assertEqual(packets["left"][0], packets["right"][0])
        return report, packets["right"][-1][1], expected[-1]

    def test_file_backed_voice_and_effect_omissions_are_detected_under_retained_bgm(self):
        for variant, stage in ((0, None), (1, "voice"), (2, "effect")):
            with self.subTest(variant=variant):
                report, final, expected = self.walk(variant)
                edge = report["results"][-1]
                if stage is None:
                    self.assertEqual((edge["action_window_status"], final["windows"]), ("pass", expected), report)
                    continue
                self.assertEqual(report["status"], "diff", report)
                event = f"audio.{stage}.cue"
                self.assertEqual((edge["first"]["kind"], edge["first"].get("event")), ("missing_event", event), report)
                self.assertEqual(edge["event_count_diffs"], {
                    "entries": [{"event": event, "left": 1, "right": 0}], "omitted_event_types": 0,
                }, report)
                self.assertEqual(final["windows"], [[name, None if name == stage else cue] for name, cue in expected])

    def test_uncovered_sound_is_not_an_omission(self):
        for variant, reason in ((3, "capture_gap"), (4, "source_unavailable"), (5, "unverified")):
            with self.subTest(variant=variant):
                report, packet, _ = self.walk(variant)
                edge = report["results"][-1]
                self.assertEqual((report["status"], edge["first"]),
                                 ("not_run", {"kind": "adapter_unavailable", "side": "right"}), report)
                self.assertNotIn("event_count_diffs", edge)
                self.assertEqual(packet, {"status": "incomplete", "reason": reason, "end": True,
                                          "scope": _STORY_AUDIO_SCOPE, "boundary": BOUNDARY})

    def test_real_music_stop_same_name_replay_and_switch_are_scoped_differences(self):
        for variant, music in enumerate(_STORY_MUSIC[1:], 6):
            with self.subTest(variant=variant):
                report, packet, expected = self.walk(variant)
                edge = report["results"][-1]
                self.assertEqual((report["status"], edge["first"]["kind"], edge["first"].get("event")),
                                 ("diff", "wrong_payload", "audio.music.cue"), report)
                self.assertEqual(packet["windows"], [["music", music], *expected[1:]], report)
                self.assertNotIn("event_count_diffs", edge)
                # An independently authored matching transition on both sides
                # is valid; the comparator does not forbid every music change.
                report, packet, expected = self.walk(variant, reference=variant, music=music)
                self.assertEqual((report["results"][-1]["action_window_status"], packet["windows"]),
                                 ("pass", expected), report)

    def test_music_transport_requires_prior_source_and_both_complete_windows(self):
        report, packets = self._walk(9, 0)
        self.assertEqual([r["path"] for r in report["results"]], [(), ("new_game",)], report)
        self.assertEqual(packets["right"][0][1]["reason"], "source_unavailable", report)
        self.assertEqual(report["results"][-1]["first"], {"kind": "adapter_unavailable", "side": "right"})
        for variant, reason in ((10, "unverified"), (11, "source_unavailable"), (12, "unverified"),
                                (13, "capture_gap")):
            with self.subTest(variant=variant):
                report, packet, _ = self.walk(variant)
                edge = report["results"][-1]
                self.assertEqual((report["status"], packet["status"], packet["reason"]),
                                 ("not_run", "incomplete", reason), report)
                self.assertEqual(edge["first"], {"kind": "adapter_unavailable", "side": "right"}, report)
                self.assertNotIn("event_count_diffs", edge)


_STORY_FADE = {"scope": "entis_generated_story_fade", "boundary": "entis_native_window_cpu_composite",
               "channel": "fade", "phases": ("old", "early", "late", "new"), "max_gap_us": 120_000}


class _StoryFadePort(OwnedPort):
    def __init__(self, *args, packets, **kwargs):
        self.packets = packets
        super().__init__(*args, **kwargs)

    def _media_fields(self, action):
        return {"post_action"} if action == "advance" else set()

    def _window(self, state, row, action, media):
        if not media:
            return (state,)
        packet = row["post_action"]
        observed, reason = phase_action_rows(packet, **_STORY_FADE)
        _check(reason != "invalid")
        self.packets.append((observed, reason, state))
        if reason is not None:
            raise _IncompleteMedia("adapter_unavailable")
        _check(observed[0]["fields"] == {"phase": "old"} and observed[-1]["fields"] == {"phase": "new"})
        return (*observed, {**state, "t_us": packet["settled_us"]})


@contextmanager
def _story_fade_child(profile, side, variant, children, packets):
    _check(side in ("left", "right") and type(variant) is int and variant in range(5))
    header = {"schema": 1, **profile[side], "status": "ready"}
    with start_owned_port(Path(GENERATED_GODOT).resolve(strict=True), PROJECT,
                          "tests/test_entis_hosted_player.gd", "--generated-entis-story-fade-v1", (str(variant),),
                          header, b"ENTIS_GENERATED_STORY_FADE_V1 ", _STORY_CODES, _owned_story_ready,
                          timeout=12, session_factory=partial(_StoryFadePort, packets=packets[side])) as port:
        children[side].append(port)
        yield port
    _check(port._closed)


@unittest.skipUnless(GENERATED_GODOT and os.environ.get("URGAL_ENTIS_INPUT_CODEC") == "1",
                     "requires the actual staged Entis codec")
class EntisGeneratedStoryFadeTests(unittest.TestCase):
    def walk(self, variant):
        identity = {"adapter": "entis_story_fade_reference", "fingerprint": "file_backed_story_fade"}
        profile = load_profile(_stream({
            "schema": 1, "id": _STORY_FADE["scope"], "left": identity,
            "right": {**identity, "adapter": "entis_story_fade_candidate"},
            "events": {"scene.ready": {"fields": {"scene": "str"}}, "action.accepted": {"fields": {"name": "str"}},
                       **phase_events()},
            "route": [{"expect": "scene.ready"}],
        }))
        children, packets = ({"left": [], "right": []} for _ in range(2))
        report = explore(profile, partial(_story_fade_child, profile, "left", 0, children, packets),
                         partial(_story_fade_child, profile, "right", variant, children, packets),
                         max_edges=2, max_depth=2, continuous=True, report_extra_actions=True,
                         report_event_counts=True)
        self.assertTrue(all(len(ports) == 1 and ports[0]._closed for ports in children.values()), report)
        self.assertEqual([edge["path"] for edge in report["results"]], [(), ("new_game",), ("new_game", "advance")])
        self.assertEqual(report["results"][1]["action_window_status"], "pass", report)
        self.assertTrue(all(len(rows) == 1 for rows in packets.values()), (report, packets))
        left, gap, left_ready = packets["left"][0]
        right, reason, right_ready = packets["right"][0]
        self.assertIsNone(gap, report)
        self.assertEqual(left_ready, right_ready, report)
        self.assertEqual([e["fields"]["phase"] for e in left if e["event"] == "visual.phase"],
                         ["early", "late", "new"])
        return report, right, reason

    def test_actual_crossfade_cut_and_reversal_with_the_same_ready(self):
        for variant, expected in ((0, ["early", "late", "new"]), (1, ["new"]), (2, ["late", "early", "new"])):
            with self.subTest(variant=variant):
                report, rows, reason = self.walk(variant)
                edge = report["results"][-1]
                self.assertIsNone(reason, report)
                self.assertEqual([e["fields"]["phase"] for e in rows if e["event"] == "visual.phase"], expected)
                if variant == 0:
                    self.assertEqual(edge["action_window_status"], "pass", report)
                elif variant == 1:
                    self.assertEqual(edge["event_count_diffs"], {
                        "entries": [{"event": "visual.phase", "left": 3, "right": 1}],
                        "omitted_event_types": 0,
                    }, report)
                else:
                    self.assertEqual((edge["first"]["kind"], edge["first"]["event"]),
                                     ("wrong_payload", "visual.phase"), report)
                    self.assertNotIn("event_count_diffs", edge)
                if variant != 0:
                    self.assertEqual(report["status"], "diff", report)

    def test_unseen_native_redraw_and_unknown_outgoing_bitmap_are_not_a_cut(self):
        for variant, expected in ((3, "capture_gap"), (4, "unverified")):
            with self.subTest(variant=variant):
                report, rows, reason = self.walk(variant)
                edge = report["results"][-1]
                self.assertEqual((report["status"], rows, reason), ("not_run", None, expected), report)
                self.assertEqual(edge["first"], {"kind": "adapter_unavailable", "side": "right"})
                self.assertNotIn("event_count_diffs", edge)
