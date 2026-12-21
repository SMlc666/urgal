"""Exercise the real explorer and original session facade without stock assets."""
from contextlib import contextmanager
from queue import Queue
from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from compare import Refused, explore
import hy_title_explore as adapter
from native.hy_sr_title_pointer import run_title_action
from title_channel import scene_state


class RightTitle:
    def __init__(self, profile, enabled):
        self.header = {"schema": 1, **profile["right"], "status": "ready"}
        self.enabled = enabled
        self.never_send = Mock(side_effect=AssertionError("right gesture was not licensed"))
        self.actions = {"start": self.never_send, "free_play": self.never_send}

    def observe(self):
        return {"state": scene_state("title"), "enabled": self.enabled, "terminal": False}


class HyOriginalExplorerTests(unittest.TestCase):
    def setUp(self):
        self.profile = adapter.title_profile("1" * 40)
        self.diag = {"title_candidates": [], "unsupported_in_scope": [], "action": None,
                     "owned_close_completed": False}
        self.pids, self.closed, self.apis = [], [], []

    @contextmanager
    def owned(self, *_unused, **mode):
        self.assertTrue(mode["ui_only"] and mode["pointer_title"])
        pid = len(self.pids) + 91
        api = Mock()
        # Generation is own-session only, not replayed into the new process.
        api.title_offer.return_value = {"id": pid, "controls": ["start", "free_play"]}
        live = SimpleNamespace(pid=pid, ui=SimpleNamespace(exports_sync=api), inbox=Queue(),
                               overflow=Event(), detached=Event())
        self.pids.append(pid)
        self.apis.append(api)
        try:
            yield live
        finally:
            self.closed.append(pid)

    def run_integration(self, result, *, right_buttons=None):
        right = RightTitle(self.profile, ["start", "free_play"] if right_buttons is None else right_buttons)

        @contextmanager
        def open_right():
            yield right

        def produce(pid, api, action, *args, **scope):
            self.assertEqual(pid, 92)  # first fresh child only inventoried
            self.assertIs(api, self.apis[1])
            self.assertEqual((action, scope["expected_offer"]), ("free_play", 92))
            return result

        with patch.object(adapter, "verified_runtime", return_value=(object(), ".", "SR.exe", ())) as auth, \
                patch.object(adapter, "owned_hy_child", side_effect=self.owned), \
                patch.object(adapter, "run_title_action", side_effect=produce) as actual:
            result = explore(self.profile,
                             lambda: adapter.start_hy_original_title("staged", self.profile, self.diag, lambda _: None),
                             open_right, max_edges=1, max_depth=1)
        self.assertEqual((self.pids, self.closed), ([91, 92], [91, 92]))
        self.assertEqual(auth.call_count, 2)
        right.never_send.assert_not_called()
        self.assertEqual(actual.call_count, 1 if right_buttons is None else 0)
        return result

    def test_valid_initial_title_is_read_only_without_selection(self):
        with patch.object(adapter, "verified_runtime", return_value=(object(), ".", "SR.exe", ())), \
                patch.object(adapter, "owned_hy_child", side_effect=self.owned), \
                patch.object(adapter, "run_title_action") as consume:
            with adapter.start_hy_original_title("staged", self.profile, self.diag, lambda _: None) as session:
                self.assertEqual(session.observe()["enabled"], ["start", "free_play"])
                self.assertEqual(set(session.actions), {"free_play"})
                self.apis[0].arm_title_action.assert_not_called()
                self.apis[0].admit_title_down.assert_not_called()
            self.assertEqual(self.closed, [91])
            consume.assert_not_called()

    def test_actual_reference_chooses_only_bound_branch_but_never_fabricates_a_trace(self):
        packet = {"status": "native_observed", "action": "free_play",
                  "host_attributed": False, "selector_ready": True}
        result = self.run_integration((packet, None))
        self.assertEqual(result["status"], "not_run")
        self.assertEqual(result["results"], [{"path": (), "status": "pass", "first": None},
            {"path": ("free_play",), "status": "not_run",
             "first": {"kind": "explore_action_receipt", "side": "left"}}])
        self.assertIn({"at": (), "kind": "unsupported_action", "count": 1}, result["frontier"])
        self.assertEqual(self.diag["unsupported_in_scope"], ["start"])
        self.assertEqual(self.diag["action"], packet)
        self.assertEqual(adapter.smoke_exit(result, self.diag), 3)
        self.diag["owned_close_completed"] = False
        self.assertEqual(adapter.smoke_exit(result, self.diag), 2)

    def test_incomplete_sequel_remains_blocked_and_not_a_completed_smoke(self):
        packet = {"status": "native_observed", "action": "free_play",
                  "host_attributed": False, "selector_ready": False}
        result = self.run_integration((packet, None))
        self.assertEqual(self.diag["action"], packet)
        self.assertEqual(adapter.smoke_exit(result, self.diag), 2)

    def test_reference_offer_missing_in_port_is_not_acted_on(self):
        result = self.run_integration((None, None), right_buttons=["start"])
        self.assertEqual(result["results"][1]["first"], {"kind": "action_missing", "side": "right"})
        self.assertIsNone(self.diag["action"])
        self.assertEqual(adapter.smoke_exit(result, self.diag), 1)

    def test_raw_or_sender_claims_cannot_fill_a_comparable_window(self):
        packet = {"status": "native_observed", "action": "free_play", "host_attributed": True,
                  "selector_ready": True, "address": 1234}
        result = self.run_integration((packet, "arbitrary private message"))
        self.assertEqual(self.diag["action"], {"status": "unverified", "action": "free_play",
                                               "reason": "native_action_unavailable"})
        self.assertEqual(adapter.smoke_exit(result, self.diag), 2)

    def test_replaced_current_offer_fails_before_press_even_with_same_action_names(self):
        with self.owned(ui_only=True, pointer_title=True) as live:
            state = adapter.OriginalTitle(live, {"schema": 1, **adapter.LEFT, "status": "ready"}, self.diag,
                                          lambda _: None)
            live.ui.exports_sync.title_offer.return_value = {"id": 1, "controls": ["start", "free_play"]}
            with patch.object(adapter, "run_title_action") as actual:
                with self.assertRaisesRegex(Refused, "^explore_view$"):
                    state.actions["free_play"]()
                actual.assert_not_called()

    def test_host_rechecks_lease_again_when_requested_offer_rotates(self):
        api = Mock()
        api.title_offer.return_value = {"id": 2, "controls": ["start", "free_play"]}
        self.assertEqual(run_title_action(91, api, "free_play", 1, 1, lambda: True, lambda _: None,
                                         expected_offer=1), (None, "inline_title_offer_changed"))
        api.arm_title_action.assert_not_called()

    def test_unsupported_fingerprint_refuses_before_any_native_start(self):
        bad = {**self.profile, "left": {**adapter.LEFT, "fingerprint": "untrusted"}}
        with patch.object(adapter, "verified_runtime") as launch:
            with self.assertRaisesRegex(Refused, "^unsupported_fingerprint$"):
                with adapter.start_hy_original_title("staged", bad, self.diag, lambda _: None):
                    self.fail("wrong identity opened")
            launch.assert_not_called()
