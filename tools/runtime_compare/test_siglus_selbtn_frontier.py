"""Generated native selector frontier. No stock game or original adapter."""
from functools import partial
import os
from pathlib import Path
import unittest

from compare import Refused, explore, load_profile
from siglus_generated_frontier import (
    _generated_port, _selection_allowed, _selection_state,
    native_frontier_profile, selbtn_frontier_profile, walk_siglus_selbtn_frontier,
)
from title_channel import _stream


class SelectionPacket(unittest.TestCase):
    def test_sparse_original_slot_catalog_is_typed(self):
        offered = {"scene": "native_selbtn", "wait_sequence": 37, "offer_mask": 0, "choice_slots": "0,2"}
        self.assertEqual(_selection_allowed(offered), {"select_choice_0", "select_choice_2"})
        self.assertEqual(_selection_allowed({**offered, "choice_slots": ""}), set())
        for bad in ({}, {**offered, "choice_slots": "0,1,0"}, {**offered, "choice_slots": "2,0"},
                    {**offered, "choice_slots": "01"}, {**offered, "choice_slots": "16"},
                    {**offered, "choice_slots": [0,2]}, {**offered, "wait_sequence": False},
                    {**offered, "offer_mask": 1}, {**offered, "scene": "scope_unobserved"},
                    {**offered, "choice_slots": "0,2", "pixels": "foreign"}):
            with self.subTest(bad=bad), self.assertRaises(Refused):
                _selection_state(bad)
        self.assertNotEqual(selbtn_frontier_profile()["right"], native_frontier_profile()["right"])
        for profile, mode in ((selbtn_frontier_profile(), "siglus_observe_inputs"),
                              (native_frontier_profile(), "siglus_selbtn")):
            with self.assertRaises(Refused):
                with _generated_port(Path("/not-a-godot"), Path("/not-a-generator"), profile, mode):
                    self.fail("foreign profile launched")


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
                self.assertEqual(first["choice_slots"], "0,2")
                self.assertEqual((next_state["scene"], next_state["offer_mask"]), ("hard_decide", mask))
                self.assertEqual(last, {"scene": "scope_unobserved", "wait_sequence": 0,
                                        "offer_mask": 0, "choice_slots": ""})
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


if __name__ == "__main__":
    unittest.main()
