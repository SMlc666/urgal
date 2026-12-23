import os
import unittest
from copy import deepcopy
from pathlib import Path

from closed_audio_cues import BOUNDARY, compare_closed_audio_cues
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


@unittest.skipUnless(os.environ.get("URGAL_GENERATED_MENU_CUE_REPORT"), "requires the owned Hy mixer fixture")
class GeneratedMenuCueEpisode(unittest.TestCase):
    def test_actual_owned_menu_episode_reaches_compare_with_bgm_still_playing(self):
        with Path(os.environ["URGAL_GENERATED_MENU_CUE_REPORT"]).open("rb") as f:
            raw = f.read(4097)
        self.assertLessEqual(len(raw), 4096)
        episodes = _json(raw)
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
