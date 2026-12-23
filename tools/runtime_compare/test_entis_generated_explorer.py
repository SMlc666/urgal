"""Independent generated Entis modal model through the shared owned pipe."""
from contextlib import contextmanager
from functools import partial
from hashlib import sha256
from io import BytesIO
import json
import unittest

from compare import Refused, explore, load_profile
from generated_explorer_pipe import GENERATED_GODOT, NATIVE_WINDOW_TIMING_BINDING, _check, _visual_rows, generated_port
from title_channel import _stream, accepted_action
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
    def __init__(self, profile, layout, wrong_cancel, audio=False, visual_end_us=None):
        self.header = {"schema": 1, **profile["left"], "status": "ready"}
        self.actions = {a: partial(self.act, a) for a in ("config", "continue", "cancel_request")}
        self.page = "title"
        self.title_choice = "config" if layout == 0 else "continue"
        self.wrong_cancel, self.audio, self.visual_end_us = wrong_cancel, audio, visual_end_us

    def observe(self):
        offered = [self.title_choice] if self.page == "title" else ["cancel_request"]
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
        if self.audio:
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
        yield _stream(self.header, accepted_action(action), *interior, settled, {"end": True})


@contextmanager
def _reference(profile, layout, wrong_cancel, audio=False, visual_end_us=None):
    yield _Reference(profile, layout, wrong_cancel, audio, visual_end_us)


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
                   visual_variant=None, visual_packets=None, recorded_visual=False):
        audio, visual = audio_variant is not None, visual_variant is not None
        self.assertFalse(audio and visual)
        paced = visual and visual_variant in (3, 4, 5)
        label = f"audio_{audio_variant}" if audio else (f"native_visual_{visual_variant}" if visual else str(layout))
        if paced:
            label = f"native_visual_timing_{visual_variant}"
        events = {"window.ready": {"fields": {"page": "str"}},
                  "action.accepted": {"fields": {"name": "str"}}}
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
        fixture = "entis_audio" if audio else ("entis_visual" if visual else "entis")
        variant = audio_variant if audio else (visual_variant if visual else layout)
        visual_end_us = (_VISUAL_PACED_END_NOMINAL_US if paced else 80_000) if visual else None
        start_right = partial(generated_port, fixture, _parse_state, p, variant, sessions,
                              audio_packets=audio_packets, visual_packets=visual_packets)
        if not recorded_visual:
            report = explore(p, partial(_reference, p, layout, wrong_cancel, audio, visual_end_us),
                             start_right, max_edges=2, max_depth=2,
                             report_extra_actions=True, report_event_counts=audio or visual)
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

class EntisGeneratedOwnedExplorerTests(_GeneratedExplorerCase):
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
