"""Use the shared comparer on closed ordered rows from the generated Hy run."""
from contextlib import contextmanager
from functools import partial
import os
from pathlib import Path
import unittest

from compare import Refused, _json, compare, explore, load_profile, _stream
from generated_explorer_pipe import GENERATED_GODOT, _GeneratedPort, generated_port
from hy_owned_rhythm_rows import FIELDS as _FIELDS, NOTE as _EVENT, VISUAL_FIELDS, note_occurrence_rows
from adapters.hy_port import _HY_POINTER_EVENTS, _hy_pointer_state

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

    def test_generated_whole_chart_requires_exact_profile_count_and_order(self):
        rows = [{"event": _EVENT, "t_us": 0, "fields": {
            "ordinal": i, "judge": "great", "points": 15 + 20 * i, "motion": "bounced",
            "key_mix": "present", "treble": "animated", "upper_art": "matched_samples"}}
                for i in range(1, 5)]
        packet = {"status": "observed", "rows": rows, "end": True}
        self.assertEqual(note_occurrence_rows(packet, visual=True, expected_count=4), (tuple(rows), None))
        for count in (True, 0, 2, 3, 5):
            self.assertEqual(note_occurrence_rows(packet, visual=True, expected_count=count), ((), "invalid"))
        for wrong in (rows[:3], rows[:3] + [rows[2]], [*rows[:2], rows[3], rows[2]]):
            self.assertEqual(note_occurrence_rows(dict(packet, rows=wrong), visual=True, expected_count=4),
                             ((), "invalid"))
        for layout in (13, 14, 15):
            with self.subTest(layout=layout), self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                with generated_port("hy_rhythm_notes", None, {}, layout, [], side="left", note_visual=True):
                    self.fail("a mutation must not open a reference child")

    def test_opaque_backing_absence_is_local_opt_in_not_a_legacy_note_verdict(self):
        rows = [{"event": _EVENT, "t_us": 0, "fields": {
            "ordinal": i, "judge": "great", "points": 15 + 20 * i, "motion": "absent_samples",
            "key_mix": "present", "treble": "animated", "upper_art": "matched_samples"}}
                for i in range(1, 5)]
        packet = {"status": "observed", "rows": rows, "end": True}
        self.assertEqual(note_occurrence_rows(packet, visual=True, expected_count=4, allow_absence=True),
                         (tuple(rows), None))
        self.assertEqual(note_occurrence_rows(packet, visual=True, expected_count=4), ((), "invalid"))
        self.assertEqual(note_occurrence_rows(packet, visual=True, partial_visual=True,
                                              expected_count=4, allow_absence=True), ((), "invalid"))
        for layout in (18, 19):
            with self.subTest(layout=layout), self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                with generated_port("hy_rhythm_notes", None, {}, layout, [], side="left", note_visual=True):
                    self.fail("an absence or cover mutation must not open a reference child")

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
    def walk(self, right, *, follow=False, left=0, visual=False, partial_visual=False,
             expected_points=(35, 55), **diagnostics):
        scope = "hy_generated_discovered_visuals" if visual else "hy_generated_discovered_notes"
        count = len(expected_points)
        if count != 2:
            scope += f"_authored_{count}"
        if left == 17:
            scope += "_opaque_sheet"
        profile = load_profile(_stream({
            "schema": 1, "id": scope,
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
            rows, reason = note_occurrence_rows(packet, visual=visual, partial_visual=partial_visual, expected_count=count)
            self.assertIsNone(reason)
            self.assertEqual([(r["fields"]["judge"], r["fields"]["points"]) for r in rows],
                             [("great", points) for points in expected_points])
            if visual:
                self.assertEqual([(r["fields"]["treble"], r["fields"]["upper_art"]) for r in rows],
                                 [("animated", "matched_samples")] * count)
            if count != 2:
                self.assertEqual([(r["fields"]["motion"], r["fields"]["key_mix"]) for r in rows],
                                 [("bounced", "present")] * count)
        return report, windows, children, packets

    def test_natural_return_reoffers_ordinary_selector_to_shared_explore(self):
        # A different generated chart layout/key pair on both sides; no live
        # game, prerecorded path, fake score, or authored route in Python.
        report, windows, children, packets = self.walk(4, left=4, follow=True)
        # If a strict replay diverges, retain the bounded, already admitted
        # synthetic note packets and child lifecycle. A report containing
        # only "replay_changed" cannot distinguish an incomplete observation
        # from a genuinely changed replay. No scoring or gate changes.
        evidence = {"report": report, "generated_packets": packets,
                    "children": {side: [{"history": child.history,
                                        "broken": child.broken,
                                        "close_only": child._close_only,
                                        "refusal": child._action_refusal_phase,
                                        "exit": child.proc.returncode}
                                       for child in children[side]] for side in ("left", "right")}}
        self.assertEqual(windows[("free_play", "play")]["status"], "pass", evidence)
        self.assertEqual(windows[("free_play", "play", "exit")]["status"], "pass", evidence)
        for side in ("left", "right"):
            self.assertTrue(any(child.history == ["free_play", "play", "exit"] for child in children[side]), evidence)
        self.assertEqual(packets["left"], packets["right"], evidence)

    def _check_whole_chart(self, variant, expected):
        report, windows, children, packets = self.walk(
            variant, left=variant, visual=True, follow=True, expected_points=expected)
        self.assertEqual(windows[("free_play", "play")]["status"], "pass", report)
        self.assertEqual(windows[("free_play", "play", "exit")]["status"], "pass", report)
        for side in ("left", "right"):
            self.assertTrue(any(c.history == ["free_play", "play", "exit"] for c in children[side]), report)
        self.assertEqual(packets["left"], packets["right"], report)

    def test_ordinary_play_discovers_every_occurrence_of_the_four_note_chart(self):
        self._check_whole_chart(12, (35, 55, 75, 95))

    def test_ordinary_play_discovers_every_occurrence_of_an_alternate_three_note_chart(self):
        self._check_whole_chart(16, (35, 55, 75))

    def test_fourth_motion_and_cue_differ_despite_same_prefix_and_natural_score(self):
        report, windows, _, packets = self.walk(
            13, left=12, visual=True, expected_points=(35, 55, 75, 95), follow=True,
            aligned_payload_keys={_EVENT: ("ordinal",)})
        play = windows[("free_play", "play")]
        self.assertEqual((report["status"], play["first"]), ("diff", {
            "kind": "wrong_payload", "step": 4, "event": _EVENT, "fields": ["key_mix", "motion"]}), report)
        for ref, candidate in zip(packets["left"], packets["right"], strict=True):
            self.assertEqual(candidate["rows"][:3], ref["rows"][:3], report)
            self.assertEqual(candidate["rows"][3]["fields"],
                             dict(ref["rows"][3]["fields"], key_mix="quiet", motion="stationary"), report)
        self.assertEqual(windows[("free_play", "exit")]["status"], "pass", report)
        self.assertEqual(windows[("free_play", "play", "exit")]["status"], "pass", report)

    def test_complete_chart_does_not_admit_lost_tail_or_an_ambiguous_source(self):
        for variant, reason in ((14, "post_hit_paint_gap"), (15, "note_overlap")):
            with self.subTest(variant=variant):
                report, windows, children, packets = self.walk(
                    variant, left=12, visual=True, expected_points=(35, 55, 75, 95), follow=True)
                self.assertEqual(windows[("free_play", "play")]["first"],
                                 {"kind": "adapter_unavailable", "side": "right"}, report)
                self.assertEqual(packets["right"], [{"status": "not_run", "reason": reason, "end": True}], report)
                self.assertEqual([c.history for c in children["right"] if "play" in c.history],
                                 [["free_play", "play"]], report)
                self.assertFalse(any(path[:2] == ("free_play", "play") and len(path) > 2 for path in windows), report)

    def test_actual_disappearing_fourth_note_is_different_over_known_opaque_sheet(self):
        report, windows, _, packets = self.walk(
            18, left=17, visual=True, expected_points=(35, 55, 75, 95), follow=True,
            aligned_payload_keys={_EVENT: ("ordinal",)})
        self.assertEqual(windows[("free_play", "play")]["first"], {
            "kind": "wrong_payload", "step": 4, "event": _EVENT, "fields": ["motion"]}, report)
        for healthy, absent in zip(packets["left"], packets["right"], strict=True):
            self.assertEqual(absent["rows"][:3], healthy["rows"][:3], report)
            self.assertEqual(absent["rows"][3]["fields"],
                             dict(healthy["rows"][3]["fields"], motion="absent_samples"), report)
        self.assertEqual(windows[("free_play", "play", "exit")]["status"], "pass", report)

    def test_actual_cover_matching_backing_is_not_known_glyph_absence(self):
        report, windows, children, packets = self.walk(
            19, left=17, visual=True, expected_points=(35, 55, 75, 95), follow=True)
        self.assertEqual(windows[("free_play", "play")]["first"],
                         {"kind": "adapter_unavailable", "side": "right"}, report)
        self.assertEqual(packets["right"], [{"status": "not_run", "reason": "unverified_note", "end": True}], report)
        self.assertEqual([c.history for c in children["right"] if "play" in c.history],
                         [["free_play", "play"]], report)
        self.assertFalse(any(path[:2] == ("free_play", "play") and len(path) > 2 for path in windows), report)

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
