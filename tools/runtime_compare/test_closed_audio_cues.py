import os
import unittest
from copy import deepcopy
from pathlib import Path

from closed_audio_cues import (
    BOUNDARY, audio_cue_events, audio_cue_rows, compare_closed_audio_cues, compare_closed_audio_transport,
)
from compare import _json

_SCOPE = "fixture"
_STAGES = ("first", "spacing", "last")
_CUES = ("tap", "return")


def episode(*cues):
    return {"scope": _SCOPE, "status": "observed", "boundary": BOUNDARY, "end": True,
            "windows": [[name, cue] for name, cue in zip(_STAGES, cues)]}


class ClosedCueControls(unittest.TestCase):
    def check_candidate(self, candidate):
        return compare_closed_audio_cues(episode("tap", None, "return"), candidate,
                                         scope=_SCOPE, stages=_STAGES, cues=_CUES)

    def test_shared_cue_projection_preserves_invalid_vs_validated_gap(self):
        rows, err = audio_cue_rows(episode("tap", None, "return"), _SCOPE, _STAGES, _CUES)
        self.assertIsNone(err)
        self.assertEqual([row["event"] for row in rows], ["audio.first.cue", "audio.stage_done",
                         "audio.stage_done", "audio.last.cue", "audio.stage_done"])
        self.assertEqual(audio_cue_events(_STAGES)["audio.first.cue"], {"fields": {"cue": "str"}})
        gap = {"scope": _SCOPE, "status": "incomplete", "boundary": BOUNDARY, "end": True, "reason": "capture_gap"}
        self.assertEqual(audio_cue_rows(gap, _SCOPE, _STAGES, _CUES), (None, "capture_gap"))
        self.assertEqual(audio_cue_rows(dict(gap, end=False), _SCOPE, _STAGES, _CUES), (None, "invalid"))

    def test_closed_quiet_missing_wrong_and_extra_cue(self):
        for right, kind in ((episode("tap", None, "return"), None),
                            (episode(None, None, "return"), "missing_event"),
                            (episode("tap", None, "tap"), "wrong_payload"),
                            (episode("tap", "tap", "return"), "unexpected_event")):
            with self.subTest(right=right):
                report = self.check_candidate(right)
                self.assertEqual(report["status"], "pass" if kind is None else "diff")
                self.assertEqual(None if report["first"] is None else report["first"]["kind"], kind)

    def test_incomplete_is_never_quiet_or_a_matching_prefix(self):
        for reason in ("capture_gap", "source_unavailable", "receiver_unverified"):
            right = {"scope": _SCOPE, "status": "incomplete", "boundary": BOUNDARY, "end": True, "reason": reason}
            result = self.check_candidate(right)
            self.assertEqual(result["status"], "not_run")
            self.assertEqual(result["first"], {"kind": "cue_window_unverified", "side": "right", "reason": reason})

    def test_wrong_scope_missing_close_reordered_phases_and_mixed_domains_refused(self):
        good = episode("tap", None, "return")
        cases = {
            "foreign": lambda x: x.update(scope="foreign"),
            "different_boundary": lambda x: x.update(boundary="different"),
            "missing_end": lambda x: x.pop("end"),
            "partial": lambda x: x["windows"].pop(0),
            "reordered": lambda x: x["windows"].reverse(),
            "wrong_cue": lambda x: x["windows"][0].__setitem__(1, "other"),
            "nonquiet_mixed": lambda x: x.update(overall_nonquiet=True),
            "visual": lambda x: x.update(visual={}),
        }
        for tag, fault in cases.items():
            with self.subTest(tag=tag):
                right = deepcopy(good)
                fault(right)
                self.assertEqual(self.check_candidate(right)["status"], "not_run")


class ClosedTransportControls(unittest.TestCase):
    def test_a_closed_transport_state_is_required_for_each_phase(self):
        left = episode("playing", "playing", "playing")
        good = compare_closed_audio_transport(left, left, scope=_SCOPE, stages=_STAGES)
        self.assertEqual(good["status"], "pass")
        for value in ("quiet", "not_started", "stopped", "restarted"):
            with self.subTest(value=value):
                result = compare_closed_audio_transport(left, episode("playing", value, "playing"),
                                                        scope=_SCOPE, stages=_STAGES)
                self.assertEqual(result["status"], "diff")
                self.assertEqual((result["first"]["kind"], result["first"]["event"]),
                                 ("wrong_payload", "audio.spacing.transport"))
        for value in (None, True, "unverified", "tap", "jumped"):
            with self.subTest(value=value):
                result = compare_closed_audio_transport(left, episode("playing", value, "playing"),
                                                        scope=_SCOPE, stages=_STAGES)
                self.assertEqual(result["status"], "not_run")

    def test_a_changed_scope_or_incomplete_capture_cannot_prove_a_stop(self):
        left = episode("playing", "playing", "playing")
        for right in (dict(left, scope="legitimate_new_source"), dict(left, windows=left["windows"][:-1]),
                      {"scope": _SCOPE, "status": "incomplete", "boundary": BOUNDARY, "end": True,
                       "reason": "capture_gap"}):
            result = compare_closed_audio_transport(left, right, scope=_SCOPE, stages=_STAGES)
            self.assertEqual(result["status"], "not_run")


@unittest.skipUnless(os.environ.get("URGAL_GENERATED_MENU_CUE_REPORT"), "requires the owned Hy mixer fixture")
class GeneratedMenuCueEpisode(unittest.TestCase):
    def test_actual_owned_menu_episode_reaches_compare_with_bgm_still_playing(self):
        with Path(os.environ["URGAL_GENERATED_MENU_CUE_REPORT"]).open("rb") as f:
            raw = f.read(8193)
        self.assertLessEqual(len(raw), 8192)
        report = _json(raw)
        self.assertEqual(set(report), {"cues", "transport"})
        episodes = report["cues"]
        self.assertIs(type(episodes), dict)
        self.assertEqual(set(episodes), {"reference", "normal", "no_hover", "wrong_exit", "no_click", "gap"})
        options = dict(scope="hy_generated_menu_cues", cues=("hover", "activate", "exit"),
                       stages=("hover", "repeat", "press", "activate", "exit_press", "exit", "settled"))
        expected = {"normal": ("pass", None, None),
                    "no_hover": ("diff", "missing_event", "audio.hover.cue"),
                    "no_click": ("diff", "missing_event", "audio.activate.cue"),
                    "wrong_exit": ("diff", "wrong_payload", "audio.exit.cue")}
        reference = episodes["reference"]
        for name, (status, kind, event) in expected.items():
            with self.subTest(variant=name):
                result = compare_closed_audio_cues(reference, episodes[name], **options)
                first = result["first"] or {}
                self.assertEqual((result["status"], first.get("kind"), first.get("event")), (status, kind, event))
        gap = compare_closed_audio_cues(reference, episodes["gap"], **options)
        self.assertEqual((gap["status"], gap["first"]), ("not_run", {
            "kind": "cue_window_unverified", "side": "right", "reason": "capture_gap"}))
        transport = report["transport"]
        self.assertEqual(set(transport), {"reference", "normal", "quiet", "not_started", "stopped",
                                          "restarted", "seek", "gap", "unavailable"})
        options = dict(scope="hy_generated_retained_title_bgm", stages=("hover", "activate", "exit", "settled"))
        ref = transport["reference"]
        self.assertEqual(compare_closed_audio_transport(ref, transport["normal"], **options)["status"], "pass")
        for name, stage, state in (("quiet", "hover", "quiet"), ("not_started", "hover", "not_started"),
                                   ("stopped", "activate", "stopped"), ("restarted", "activate", "restarted"),
                                   ("seek", "activate", "restarted")):
            with self.subTest(variant=name):
                self.assertIn([stage, state], transport[name]["windows"])
                result = compare_closed_audio_transport(ref, transport[name], **options)
                first = result["first"] or {}
                self.assertEqual((result["status"], first.get("kind"), first.get("event")),
                                 ("diff", "wrong_payload", f"audio.{stage}.transport"))
        for name, reason in (("gap", "capture_gap"), ("unavailable", "source_unavailable")):
            with self.subTest(variant=name):
                result = compare_closed_audio_transport(ref, transport[name], **options)
                self.assertEqual((result["status"], result["first"]), ("not_run", {
                    "kind": "transport_window_unverified", "side": "right", "reason": reason}))
