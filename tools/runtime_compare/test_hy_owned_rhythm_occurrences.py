"""Use the shared comparer on closed ordered rows from the generated Hy run."""
from contextlib import contextmanager
from functools import partial
import os
from pathlib import Path
import unittest

from compare import Refused, _json, compare, explore, load_profile
from generated_explorer_pipe import GENERATED_GODOT, _GeneratedPort, generated_port
from hy_owned_rhythm_rows import FIELDS as _FIELDS, NOTE as _EVENT, VISUAL_FIELDS, note_occurrence_rows
from title_channel import _HY_POINTER_EVENTS, _hy_pointer_state, _stream

_PREFIX = b"HY_OWNED_NOTE_EPISODE "


def _compare_pair(left, right, shape):
    scope = f"hy_generated_note_pair_{shape}"
    identity = {"adapter": "hy_generated_note_pair", "fingerprint": scope}
    profile = load_profile(_stream({"schema": 1, "id": scope, "left": identity, "right": identity,
                                   "events": {_EVENT: {"fields": _FIELDS}},
                                   "route": [{"expect": _EVENT, "where": {"ordinal": i}} for i in (1, 2)]}))

    def admitted(episode):
        rows, reason = note_occurrence_rows(episode)
        header = {"schema": 1, **identity, "status": "ready" if reason is None else "unavailable"}
        return _stream(header, *rows, {"end": True}) if reason is None else _stream(header)

    return compare(profile, admitted(left), admitted(right))


class OwnedNoteOccurrenceAdmission(unittest.TestCase):
    def test_missing_or_mixed_note_is_not_an_omitted_event(self):
        def note(i):
            return {"event": _EVENT, "t_us": 0, "fields": {
                "ordinal": i, "judge": "great", "points": 35, "motion": "bounced", "key_mix": "present"}}
        ref = {"status": "observed", "rows": [note(1), note(2)], "end": True}
        gap = {"status": "not_run", "reason": "post_hit_paint_gap", "end": True}
        self.assertEqual(note_occurrence_rows(gap), ((), "post_hit_paint_gap"))
        for right in (dict(ref, rows=[note(1)]), dict(ref, rows=[note(1), note(1)]),
                      dict(ref, rows=[note(1), {"event": _EVENT, "t_us": 1, "fields": note(2)["fields"]}]),
                      dict(ref, end=False), dict(ref, marker="raw"), dict(gap, reason="raw"), gap):
            if right != gap:
                self.assertEqual(note_occurrence_rows(right), ((), "invalid"))
            result = _compare_pair(ref, right, 0)
            self.assertEqual((result["status"], result["first"]),
                             ("not_run", {"kind": "adapter_unavailable", "side": "right"}))
        later = note(2)
        later["fields"].update(judge="good", points=8)
        result = _compare_pair(ref, dict(ref, rows=[note(1), later]), 0)
        self.assertEqual((result["status"], result["first"]["step"], result["first"]["fields"]),
                         ("diff", 1, ["judge", "points"]))

    def test_visual_profile_does_not_admit_prefix_lost_layer_or_mixed_schema(self):
        f = {"ordinal": 1, "judge": "great", "points": 35, "motion": "bounced", "key_mix": "present",
             "treble": "animated", "upper_art": "matched_samples"}
        row = {"event": _EVENT, "t_us": 0, "fields": f}
        known = {"status": "observed", "rows": [row, dict(row, fields=dict(f, ordinal=2))], "end": True}
        self.assertEqual(note_occurrence_rows(known, visual=True), (tuple(known["rows"]), None))
        self.assertEqual(note_occurrence_rows(known), ((), "invalid"))
        for wrongly_known in ({"treble": "animated_prefix"}, {"treble": "unverified"}, {"upper_art": "unverified"}):
            invalid = dict(known, rows=[row, dict(row, fields=dict(f, ordinal=2, **wrongly_known))])
            self.assertEqual(note_occurrence_rows(invalid, visual=True), ((), "invalid"))
        partial = dict(known, rows=[row, dict(row, fields=dict(f, ordinal=2, treble="unverified"))])
        self.assertEqual(note_occurrence_rows(partial, visual=True, partial_visual=True), (tuple(partial["rows"]), None))
        for unbound in (dict(f, key_mix="unverified"), dict(f, treble="animated_prefix"), dict(f, ordinal=1)):
            packet = dict(known, rows=[row, dict(row, fields=unbound)])
            self.assertEqual(note_occurrence_rows(packet, visual=True, partial_visual=True), ((), "invalid"))
        unknown = {"status": "not_run", "reason": "visual_unverified", "end": True}
        self.assertEqual(note_occurrence_rows(unknown, visual=True), ((), "visual_unverified"))
        self.assertEqual(note_occurrence_rows(unknown), ((), "invalid"))


    def test_legacy_mixed_wire_never_drops_a_second_observation(self):
        port = _GeneratedPort.__new__(_GeneratedPort)
        port.visual_layers, port.visual_packets = {"play": None}, None
        port.audio_cues, port.audio_packets = {"play": "activation"}, None
        state = {"event": "scene.ready", "fields": {"scene": "song_select"}, "t_us": 0}
        row = {"visual": {"status": "observed", "settled_us": 30, "mixed_us": 10},
               "audio": {"status": "observed", "cue": True},
               "post_action": {"status": "not_run", "reason": "visual_unverified", "end": True}}
        # Even a valid first packet must not silently hide the second.
        self.assertEqual(len(port._window(state, row, "play", {"visual"})), 2)
        self.assertEqual(len(port._window(state, row, "play", {"audio"})), 2)
        for keys in ({"visual", "audio"}, {"visual", "post_action"}, {"audio", "post_action"}):
            with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                port._window(state, row, "play", keys)


@unittest.skipUnless(os.environ.get("URGAL_GENERATED_NOTE_REPORT"), "requires actual generated note observations")
class GeneratedOwnedNoteOccurrences(unittest.TestCase):
    def test_later_motion_and_keysound_differ_despite_the_same_first_note_and_result(self):
        with Path(os.environ["URGAL_GENERATED_NOTE_REPORT"]).open("rb") as stream:
            lines = stream.read(16385).splitlines()
        episodes = {}
        for line in lines:
            if line.startswith(_PREFIX):
                entry = _json(line[len(_PREFIX):])
                self.assertEqual(set(entry), {"case", "shape", "proof"})
                self.assertNotIn(entry["case"], episodes)
                episodes[entry["case"]] = entry
        self.assertEqual(set(episodes), {"normal", "flat", "silent", "gap", "ambiguous"})
        shape = episodes["normal"]["shape"]
        self.assertIn(shape, (0, 1))
        self.assertEqual({x["shape"] for x in episodes.values()}, {shape})
        reports = {k: v["proof"] for k, v in episodes.items()}
        ref = reports["normal"]
        for case in ("flat", "silent", "gap"):
            self.assertEqual((reports[case]["owner"], reports[case]["result"], reports[case]["final"]), (True, True, 90))
            self.assertEqual(reports[case]["old_first"], ref["old_first"])
        self.assertEqual(_compare_pair(ref["episode"], ref["episode"], shape)["status"], "pass")
        for case, field in (("flat", "motion"), ("silent", "key_mix")):
            result = _compare_pair(ref["episode"], reports[case]["episode"], shape)
            self.assertEqual((result["status"], result["first"]), ("diff", {
                "kind": "wrong_payload", "step": 1, "event": _EVENT, "fields": [field]}))
        for case in ("gap", "ambiguous"):
            result = _compare_pair(ref["episode"], reports[case]["episode"], shape)
            self.assertEqual((result["status"], result["first"]), ("not_run", {
                "kind": "adapter_unavailable", "side": "right"}))


@unittest.skipUnless(GENERATED_GODOT, "requires Godot and the imported asset-free project")
class GeneratedRhythmOccurrenceExplorer(unittest.TestCase):
    def walk(self, right, *, follow=False, left=0, visual=False, partial_visual=False, **diagnostics):
        profile = load_profile(_stream({
            "schema": 1, "id": "hy_generated_discovered_visuals" if visual else "hy_generated_discovered_notes",
            "left": {"adapter": "hy_generated_note_reference", "fingerprint": "authored-hy-reference"},
            "right": {"adapter": "hy_generated_note_port", "fingerprint": "authored-hy-candidate"},
            "events": {**_HY_POINTER_EVENTS, _EVENT: {"fields": VISUAL_FIELDS if visual else _FIELDS}},
            "route": [{"expect": "scene.ready"}],
        }))
        children = {"left": [], "right": []}
        packets = {"left": [], "right": []}

        @contextmanager
        def launch(side, variant):
            with generated_port("hy_rhythm_notes", _hy_pointer_state, profile, variant, [],
                                note_packets=packets[side], side=side, note_visual=visual, partial_note_visual=partial_visual) as child:
                children[side].append(child)
                yield child

        report = explore(profile, partial(launch, "left", left), partial(launch, "right", right),
                         continuous=True, max_depth=3 if follow else 2, max_edges=5 if follow else 3, **diagnostics)
        windows = {row["path"]: row for row in report["results"]}
        for side in ("left", "right"):
            self.assertTrue(children[side], report)
            self.assertTrue(all(child._closed for child in children[side]), report)
            self.assertTrue(all(history[:2] == ["free_play", "play"]
                                for child in children[side]
                                if "play" in (history := child.history)), report)
        self.assertEqual(windows[("free_play",)]["status"], "pass", report)
        self.assertIn(("free_play", "exit"), windows, report)  # Independently discovered sibling.
        self.assertTrue(packets["left"] and packets["right"], report)
        for packet in packets["left"]:
            rows, reason = note_occurrence_rows(packet, visual=visual, partial_visual=partial_visual)
            self.assertIsNone(reason)
            self.assertEqual([(r["fields"]["judge"], r["fields"]["points"]) for r in rows],
                             [("great", 35), ("great", 55)])
            if visual:
                self.assertEqual([(r["fields"]["treble"], r["fields"]["upper_art"]) for r in rows],
                                 [("animated", "matched_samples")] * 2)
        return report, windows, children, packets

    def test_natural_return_reoffers_ordinary_selector_to_shared_explore(self):
        # A different generated chart layout/key pair on both sides; no live
        # game, prerecorded path, fake score, or authored route in Python.
        report, windows, children, packets = self.walk(4, left=4, follow=True)
        self.assertEqual(windows[("free_play", "play")]["status"], "pass", report)
        self.assertEqual(windows[("free_play", "play", "exit")]["status"], "pass", report)
        for side in ("left", "right"):
            self.assertTrue(any(child.history == ["free_play", "play", "exit"] for child in children[side]), report)
        self.assertEqual(packets["left"], packets["right"])

    def check_second_note(self, variant, field):
        report, windows, _, packets = self.walk(variant)
        play = windows[("free_play", "play")]
        self.assertEqual((report["status"], play["first"]), ("diff", {
            "kind": "wrong_payload", "step": 2, "event": _EVENT, "fields": [field]}), report)
        self.assertEqual(packets["left"][0]["rows"][0], packets["right"][0]["rows"][0])
        # Each real child was closed only after its actual natural score 90.

    def test_discovered_play_detects_second_motion_with_same_result(self):
        self.check_second_note(1, "motion")

    def test_discovered_play_detects_second_cue_with_same_result(self):
        self.check_second_note(2, "key_mix")

    def test_discovered_real_pair_reports_both_known_payload_diffs_and_keeps_independent_exit(self):
        report, windows, _, packets = self.walk(
            9, follow=True, report_event_counts=True, aligned_payload_keys={_EVENT: ("ordinal",)})
        play = windows[("free_play", "play")]
        self.assertEqual(play["first"], {
            "kind": "wrong_payload", "step": 1, "event": _EVENT, "fields": ["motion"]}, report)
        self.assertNotIn("event_count_diffs", play)
        self.assertEqual(play["aligned_payload_diffs"], {
            "entries": [{"step": 1, "event": _EVENT, "fields": ["motion"]},
                        {"step": 2, "event": _EVENT, "fields": ["key_mix"]}],
            "total_occurrences": 2, "omitted_occurrences": 0,
        })
        for packet in packets["right"]:
            self.assertEqual([(f["ordinal"], f["points"], f["motion"], f["key_mix"])
                              for f in (row["fields"] for row in packet["rows"])],
                             [(1, 35, "stationary", "present"), (2, 55, "bounced", "quiet")])
        # Both branches independently offer Exit, first at the initial
        # selector and then after the exact natural return/score 90.
        self.assertEqual(windows[("free_play", "exit")]["status"], "pass", report)
        self.assertEqual(windows[("free_play", "play", "exit")]["status"], "pass", report)

    def test_discovered_play_does_not_report_gap_or_later_offer_as_known(self):
        report, windows, children, packets = self.walk(3, follow=True)
        play = windows[("free_play", "play")]
        self.assertEqual((play["status"], play["first"]), ("not_run", {
            "kind": "adapter_unavailable", "side": "right"}), report)
        self.assertEqual(packets["right"], [{"status": "not_run", "reason": "post_hit_paint_gap", "end": True}])
        self.assertEqual([child.history for child in children["right"] if "play" in child.history],
                         [["free_play", "play"]], report)
        self.assertIn({"at": ("free_play", "play"), "kind": "blocked_branch"}, report["frontier"])
        self.assertFalse(any(path[:2] == ("free_play", "play") and len(path) > 2 for path in windows), report)

    def check_second_visual(self, variant, field):
        report, windows, _, packets = self.walk(variant, left=5, visual=True)
        play = windows[("free_play", "play")]
        self.assertEqual((report["status"], play["first"]), ("diff", {
            "kind": "wrong_payload", "step": 2, "event": _EVENT, "fields": [field]}), report)
        self.assertEqual(packets["left"][0]["rows"][0], packets["right"][0]["rows"][0])
        # Natural result, fresh selector, and exact score 90 from both remain
        # required by the ordinary generated child lifecycle.

    def test_discovered_play_detects_frozen_second_clef(self):
        self.check_second_visual(6, "treble")

    def test_discovered_play_detects_second_upper_art_omission(self):
        self.check_second_visual(7, "upper_art")

    def test_discovered_play_does_not_call_hidden_clef_stationary(self):
        report, windows, children, packets = self.walk(8, left=5, visual=True, follow=True)
        play = windows[("free_play", "play")]
        self.assertEqual((play["status"], play["first"]), ("not_run", {
            "kind": "adapter_unavailable", "side": "right"}), report)
        self.assertEqual(packets["right"], [{"status": "not_run", "reason": "visual_unverified", "end": True}])
        self.assertEqual([c.history for c in children["right"] if "play" in c.history], [["free_play", "play"]])
        self.assertIn({"at": ("free_play", "play"), "kind": "blocked_branch"}, report["frontier"])


    def _partial_visual_walk(self, variant, *, follow=False):
        return self.walk(variant, left=5, visual=True, partial_visual=True, follow=follow,
                         aligned_payload_keys={_EVENT: ("ordinal",)},
                         unverified_payload_fields={_EVENT: ("treble", "upper_art")})

    def test_same_observed_notes_and_unknown_clef_never_become_a_full_pass(self):
        for variant in (5, 10):
            with self.subTest(variant=variant):
                report, windows, _, packets = self._partial_visual_walk(variant)
                play = windows[("free_play", "play")]
                if variant == 5:
                    self.assertEqual(play["status"], "pass", report)
                    self.assertNotIn("payload_coverage", play)
                else:
                    self.assertEqual((play["status"], play["first"]),
                                     ("not_run", {"kind": "explore_media_coverage"}), report)
                    self.assertEqual(play["payload_coverage"], {
                        "status": "partial",
                        "entries": [{"step": 2, "event": _EVENT, "left": [], "right": ["treble"]}],
                        "omitted_occurrences": 0,
                    })
                    self.assertEqual(packets["right"][0]["rows"][1]["fields"],
                                     dict(packets["left"][0]["rows"][1]["fields"], treble="unverified"))
                self.assertNotIn("event_count_diffs", play)

    def test_unknown_clef_cannot_hide_the_second_owned_keysound_difference(self):
        report, windows, _, packets = self._partial_visual_walk(11, follow=True)
        play = windows[("free_play", "play")]
        self.assertEqual((play["status"], play["first"]), ("diff", {
            "kind": "wrong_payload", "step": 2, "event": _EVENT, "fields": ["key_mix"]}), report)
        self.assertEqual(play["payload_coverage"], {
            "status": "partial",
            "entries": [{"step": 2, "event": _EVENT, "left": [], "right": ["treble"]}],
            "omitted_occurrences": 0,
        })
        self.assertNotIn("event_count_diffs", play)
        for actual in packets["right"]:
            self.assertEqual(actual["rows"][1]["fields"],
                             dict(packets["left"][0]["rows"][1]["fields"], treble="unverified", key_mix="quiet"))
        self.assertEqual(windows[("free_play", "exit")]["status"], "pass", report)
        self.assertEqual(windows[("free_play", "play", "exit")]["status"], "pass", report)
