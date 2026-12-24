"""Exercise the real explorer and original session facade without stock assets."""
from contextlib import contextmanager
from functools import partial
from pathlib import Path
import json
import subprocess
from queue import Queue
from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from compare import Refused, explore
import hy_title_explore as adapter
from native import hy_sr_title_pointer as native_pointer, windows_game_input
from native.hy_sr_title_pointer import run_title_action
from test_windows_game_input import UncoalescedMoveTests
import title_channel
from title_channel import scene_state


class RightTitle:
    def __init__(self, profile, enabled):
        self.header = {"schema": 1, **profile["right"], "status": "ready"}
        self.enabled = enabled
        self.never_send = Mock(side_effect=AssertionError("right gesture was not licensed"))
        self.actions = {"start": self.never_send, "free_play": self.never_send}

    def observe(self):
        return {"state": scene_state("title"), "enabled": self.enabled, "terminal": False}


def generated_closed_rpc(api, expected, timeout):
    current = api.title_offer()
    if current is None:
        return {"status": "timeout"}
    if expected is not None and current["id"] != expected:
        return {"status": "changed"}
    return {"status": "ok", "offer": current}


class HyOriginalExplorerTests(unittest.TestCase):
    def setUp(self):
        self.profile = adapter.title_profile("1" * 40)
        self.diag = {"title_candidates": [], "unsupported_in_scope": [], "action": None,
                     "owned_close_completed": False}
        self.pids, self.closed, self.apis = [], [], []
        self.enterContext(patch.object(native_pointer, "_closed_offer_rpc", side_effect=generated_closed_rpc))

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
            self.assertIsInstance(scope["closed_offers"], adapter.ClosedOfferWaiter)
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

    def test_actual_explorer_closed_arm_keeps_host_dose_unattributed(self):
        for status, expected in (("armed", {"status": "native_observed", "action": "free_play",
                                             "selector_ready": True, "host_attributed": False}),
                                 ("release_refused", {"status": "unverified", "action": "free_play",
                                                      "reason": "inline_title_action_native_unverified"}),
                                 ("native_only", {"status": "unverified", "action": "free_play",
                                                  "reason": "inline_title_action_native_unverified"}),
                                 ("timeout", {"status": "unverified", "action": "free_play",
                                              "reason": "inline_title_action_arm_timeout"}),
                                 ("host_deadline", {"status": "unverified", "action": "free_play",
                                                    "reason": "inline_title_offer_host_deadline"})):
            with self.subTest(status=status):
                tapped = status in {"armed", "release_refused", "native_only"}
                self.pids.clear()
                self.closed.clear()
                self.apis.clear()
                self.diag["action"] = None
                right = RightTitle(self.profile, ["start", "free_play"])

                @contextmanager
                def open_right():
                    yield right

                @contextmanager
                def owned_with_arm(*args, **kwargs):
                    with self.owned(*args, **kwargs) as live:
                        api = live.ui.exports_sync
                        if tapped:
                            api.await_closed_title_arm.return_value = {"status": "armed", "id": live.pid,
                                                                      "point": [61, 212]}
                        elif status == "host_deadline":
                            api.await_closed_title_arm.side_effect = adapter.TitleOfferHostDeadline("fixture")
                        else:
                            api.await_closed_title_arm.return_value = {"status": "timeout"}
                        api.admit_title_down.return_value = {"id": live.pid, "admitted": True, "reason": "admitted",
                                                              "closes": 1, "matches": 1}
                        api.admit_title_up.return_value = {"id": live.pid, "admitted": True, "reason": "admitted",
                            "closes": 1, "matches": 1, "sample": "matched", "loss": "none", "current": None,
                            "shape": "flat"}
                        received = {"id": live.pid, "release": "observed", "callback": "returned",
                                    "selector": "ready", "empty_closes": 0, "close_pending": False}
                        api.title_action_result.return_value = {"observed": True, "selector_ready": True,
                                                                "refused": False, "audit": received}
                        if status == "release_refused":
                            opened = dict(received, release="queue_type", callback="none",
                                          selector="not_attempted", close_pending=True)
                            closed = dict(opened, callback="outside_scoped", close_pending=False)
                            api.title_action_result.side_effect = [
                                {"observed": False, "selector_ready": False, "refused": True, "audit": row}
                                for row in (opened, closed)]
                        if status == "native_only":
                            opened = dict(received, release="callback_outside", callback="outside_scoped",
                                          selector="not_attempted", close_pending=True)
                            rel = dict(opened, empty_closes=1, close_pending=False)
                            only = {"callback": "same_empty_pump_returned", "selector": "pending",
                                    "host_attributed": False}
                            api.title_action_result.side_effect = [
                                {"observed": False, "selector_ready": False, "refused": True, "audit": row}
                                for row in (opened, dict(rel, native_only=only),
                                            dict(rel, native_only={**only, "selector": "ready"}))]
                        yield live

                def scoped_pair(pid, **kw):
                    self.assertEqual((pid, kw["expected_window"], kw["point"]), (92, 8, (61, 212)))
                    self.assertTrue(kw["recheck"] and kw["uncoalesced_move"])
                    self.assertTrue(kw["before_press"]() and kw["before_release"]())

                with patch.object(adapter, "verified_runtime", return_value=(None,) * 4), \
                        patch.object(adapter, "owned_hy_child", side_effect=owned_with_arm), \
                        patch.object(native_pointer, "observe_owned_window", return_value="foreground_expected"), \
                        patch.object(native_pointer, "foreground_owned_client", return_value=8), \
                        patch.object(native_pointer, "tap_owned_client", side_effect=scoped_pair) as tap:
                    result = explore(self.profile, lambda: adapter.start_hy_original_title(
                        "staged", self.profile, self.diag, lambda _: None), open_right, max_edges=1, max_depth=1)
                self.assertEqual((self.pids, self.closed), ([91, 92], [91, 92]))
                self.apis[0].await_closed_title_arm.assert_not_called()
                branch = self.apis[1]
                branch.await_closed_title_arm.assert_called_once_with(92, "free_play", 8, 1500)
                branch.arm_title_action.assert_not_called()
                branch.title_arm_audit.assert_not_called()
                right.never_send.assert_not_called()
                self.assertEqual(tap.call_count, int(tapped))
                self.assertEqual(branch.title_action_result.call_count,
                                 {"armed": 1, "release_refused": 2, "native_only": 3}.get(status, 0))
                action = dict(self.diag["action"])
                if tapped:
                    branch.admit_title_up.assert_called_once_with(92, True, 1500)
                    native = action.pop("pointer_audit")["native"]
                    self.assertEqual(native, {"close_pending": False, "empty_closes": int(status == "native_only"), **(
                        {"release": "observed", "callback": "returned", "selector": "ready",
                         "status": "selector_ready"} if status == "armed" else
                        {"release": "callback_outside", "callback": "outside_scoped", "selector": "not_attempted",
                         "status": "refused", "native_only": {"callback": "same_empty_pump_returned",
                         "selector": "ready", "host_attributed": False}} if status == "native_only" else
                        {"release": "queue_type", "callback": "outside_scoped", "selector": "not_attempted",
                         "status": "refused"})})
                else:
                    branch.admit_title_up.assert_not_called()
                self.assertEqual(action, expected)
                self.assertEqual(result["status"], "not_run")
                self.assertEqual(result["results"][1]["first"], {"kind": "explore_action_receipt", "side": "left"})
                self.assertEqual(adapter.smoke_exit(result, self.diag), 3 if status == "armed" else 2)


    def test_historical_native_only_semantic_observation_not_a_host_receipt(self):
        # Public run 423, job 157271105281. No old record is ever sent to a player.
        native = {"status": "refused", "release": "callback_outside", "callback": "outside_scoped",
                  "selector": "not_attempted", "empty_closes": 1, "close_pending": False,
                  "native_only": {"callback": "same_empty_pump_returned", "selector": "ready",
                                  "host_attributed": False}}
        action = {"status": "unverified", "action": "free_play", "reason": "inline_title_action_native_unverified",
                  "pointer_audit": {"native": native}}
        self.assertEqual(adapter._native_semantic_destination(action), "same_empty_pump_callback")
        for delta in ({"close_pending": True}, {"empty_closes": 0}, {"callback": "outside_receiver"},
                      {"native_only": {**native["native_only"], "selector": "pending"}},
                      {"native_only": {**native["native_only"], "host_attributed": True}},
                      {"native_only": {**native["native_only"], "selector": "unverified"}}):
            state = {**action, "pointer_audit": {"native": {**native, **delta}}}
            self.assertIsNone(adapter._native_semantic_destination(state))
        self.assertIsNone(adapter._native_semantic_destination({**action, "action": "start"}))

    def test_semantic_advisory_uses_only_current_owned_native_observation_and_port_receipt(self):
        # The actual production OriginalTitle/run_title_action host reducer
        # observes generated provider replies. The real TitlePort protocol
        # consumes a generated child pipe. No stock assets or Godot launch.
        for native_kind, right_kind in (("native_only", "song_select"), ("native_only", "story_wait"),
                                        ("observed", "song_select"), ("refused", "song_select"),
                                        ("native_only", "stale"), ("native_only", "bad_receipt"),
                                        ("native_only", "cleanup"), ("native_only", "left_cleanup")):
            with self.subTest(native_kind=native_kind, right_kind=right_kind):
                self.diag.clear()
                self.pids.clear()
                self.apis.clear()
                self.closed.clear()
                ports, requests = [], []

                @contextmanager
                def owned_with_observation(*args, **kwargs):
                    with self.owned(*args, **kwargs) as live:
                        api = live.ui.exports_sync
                        api.await_closed_title_arm.return_value = {"status": "armed", "id": live.pid, "point": [61, 212]}
                        api.admit_title_down.return_value = {"id": live.pid, "admitted": True, "reason": "admitted",
                                                            "closes": 1, "matches": 1}
                        api.admit_title_up.return_value = {"id": live.pid, "admitted": True, "reason": "admitted",
                            "closes": 1, "matches": 1, "sample": "matched", "loss": "none", "current": None,
                            "shape": "flat"}
                        baseline = {"id": live.pid, "release": "observed", "callback": "returned",
                                    "selector": "ready", "empty_closes": 0, "close_pending": False}
                        if native_kind == "observed":
                            api.title_action_result.return_value = {
                                "observed": True, "selector_ready": True, "refused": False, "audit": baseline}
                        elif native_kind == "refused":
                            api.title_action_result.return_value = {"observed": False, "selector_ready": False,
                                "refused": True, "audit": dict(baseline, release="queue_type", callback="none",
                                                               selector="not_attempted")}
                        else:
                            opened = dict(baseline, release="callback_outside", callback="outside_scoped",
                                          selector="not_attempted", close_pending=True)
                            closed = dict(opened, empty_closes=1, close_pending=False)
                            only = {"callback": "same_empty_pump_returned", "selector": "pending",
                                    "host_attributed": False}
                            api.title_action_result.side_effect = [
                                {"observed": False, "selector_ready": False, "refused": True, "audit": row}
                                for row in (opened, dict(closed, native_only=only),
                                            dict(closed, native_only={**only, "selector": "ready"}))]
                        yield live
                    if live.pid == 92 and right_kind == "stale":
                        ports[-1].proc.poll.return_value = 0
                    if live.pid == 92 and right_kind == "left_cleanup":
                        raise PermissionError("/private/original_cleanup")

                @contextmanager
                def right_factory(*args, **kwargs):
                    nonce = str(len(ports)+1) * 32
                    proc = Mock()
                    proc.poll.return_value = None
                    proc.wait.return_value = 0
                    with patch.object(title_channel.TitlePort, "_read_pipe", lambda _port: None):
                        port = title_channel.TitlePort(proc, title_channel._HY_AUTHORED, nonce,
                                                     {"schema": 1, **self.profile["right"], "status": "ready"}, None)
                    ports.append(port)
                    def record(**fields):
                        port.output.put(json.dumps({"nonce": nonce, **fields}).encode())
                    record(kind="offer", enabled=["start", "free_play"])
                    port.read_offer()

                    def send(data):
                        requests.append(data)
                        # The original is closed before either ordinary port
                        # action or initial discovery-only close is issued.
                        self.assertEqual(self.closed, self.pids)
                        if data.endswith(b":X"):
                            record(kind="closed")
                        elif right_kind == "bad_receipt":
                            record(kind="action", accepted="start", scene="song_select")
                        else:
                            record(kind="action", accepted="free_play",
                                   scene="song_select" if right_kind == "cleanup" else right_kind)
                        port.output.put(None)
                        proc.poll.return_value = 0
                        return len(data)
                    proc.stdin.write.side_effect = send
                    yield port
                    port.close()
                    if len(ports) == 2 and right_kind == "cleanup":
                        kwargs["progress"]("port_process_cleanup")
                        raise PermissionError("/private/cleanup")

                def tap(pid, **kw):
                    self.assertEqual(pid, 92)
                    self.assertTrue(kw["before_press"]() and kw["before_release"]())

                with patch.object(adapter, "verified_runtime", return_value=(None,) * 4), \
                        patch.object(adapter, "owned_hy_child", side_effect=owned_with_observation), \
                        patch.object(native_pointer, "observe_owned_window", return_value="foreground_expected"), \
                        patch.object(native_pointer, "foreground_owned_client", return_value=8), \
                        patch.object(native_pointer, "tap_owned_client", side_effect=tap), \
                        patch.object(adapter, "start_hy_authored_title_port", side_effect=right_factory):
                    result = explore(self.profile, lambda: adapter.start_hy_original_title(
                        "staged", self.profile, self.diag, lambda _: None), partial(
                        adapter._observed_port, Path(adapter.__file__), self.profile, adapter.ROOT,
                        port_tree=self.profile["right"]["fingerprint"], project=adapter.ROOT,
                        diagnostics=self.diag, progress=lambda _: None, semantic_observation=True),
                        max_edges=1, max_depth=1, prepare_right_first=True)
                eligible = native_kind != "refused" and right_kind not in ("stale", "left_cleanup")
                self.assertEqual(requests, [b"1"*32+b":X", b"2"*32+(b":F" if eligible else b":X")])
                self.assertEqual(self.closed, [91, 92])
                self.assertEqual(result["status"], "not_run")
                if right_kind not in ("cleanup", "left_cleanup"):
                    self.assertEqual(result["results"][1]["first"], {"kind": "explore_action_receipt", "side": "left"})
                advisory = self.diag.get("semantic_observation")
                if native_kind == "refused" or right_kind in ("cleanup", "left_cleanup"):
                    self.assertIsNone(advisory)
                else:
                    self.assertEqual((advisory["strict_comparison"], advisory["render_comparison"]), ("not_run", "not_run"))
                    self.assertIs(advisory["original"]["host_attributed"], False)
                    if right_kind in ("stale", "bad_receipt"):
                        self.assertEqual(advisory["status"], "port_unverified")
                        self.assertNotIn("port", advisory)
                    else:
                        self.assertEqual(advisory["status"], "same_semantic_destination" if right_kind == "song_select"
                                         else "different_semantic_destination")
                        self.assertEqual(advisory["port"], {"action_accepted": True, "scene": right_kind,
                                                           "cpu_settled": True, "catalog_complete": False})
                self.assertEqual(adapter.smoke_exit(result, self.diag), 3 if native_kind == "observed" else 2)


    def test_retained_pair_is_one_owned_process_per_side_with_new_source_endpoint_checks(self):
        # Real ordinary OwnedPort child protocol and cleanup, using a tiny
        # generated child instead of a stock game/Godot executable.
        import sys
        from owned_explorer_pipe import OwnedPort
        child = r"""
import json, os, pathlib, sys
nonce, mode = sys.argv[1:]
(pathlib.Path(os.environ["URGAL_OWNED_EXPLORER_SAVE_DIR"])/("symphonic_rain-"+"0"*32)).mkdir()
def send(kind, step, **fields):
    print("HY_POINTER_CHANNEL_V1 "+json.dumps(dict(nonce=nonce,kind=kind,step=step,**fields)),flush=True)
send("offer",0,state={"scene":"title"},enabled=["start","free_play"])
step=0
while True:
    value=sys.stdin.buffer.read(len(nonce)+4)
    prefix=(nonce+":"+str(step)+":").encode()
    if value==prefix+b"X":
        send("closed",step)
        sys.exit(2 if mode=="right_cleanup" else 0)
    if step!=0 or value!=prefix+b"F": sys.exit(2)
    step+=1
    state={"scene":"story_wait"} if mode=="wrong_story" else {"scene":"song_select","selection":"SR01"}
    send("action",step,accepted="free_play",state=state,enabled=[] if mode=="wrong_story" else ["back"])
"""
        actual_popen = subprocess.Popen
        for mode in ("same", "wrong_story", "before_unready", "after_unready", "left_cleanup", "right_cleanup"):
            with self.subTest(mode=mode):
                self.diag.clear()
                self.pids.clear()
                self.apis.clear()
                self.closed.clear()
                profile = adapter.title_profile("1"*40, retained=True)
                pair, processes, original_processes, renewals = {}, [], [], []

                def launch(argv, **kwargs):
                    self.assertIn("--hy-pointer-channel-v1", argv)
                    self.assertIn("--headless", argv)  # Internal viewport input, no OS focus contention.
                    self.assertNotIn("--display-driver", argv)
                    self.assertEqual(self.pids, [])
                    nonce = argv[argv.index("--hy-pointer-channel-v1")+1]
                    proc = actual_popen([sys.executable, "-u", "-c", child, nonce, mode], **kwargs)
                    processes.append(proc)
                    return proc

                @contextmanager
                def source(*args, **kwargs):
                    with self.owned(*args, **kwargs) as live:
                        self.assertEqual(len(processes), 1)
                        proc = processes[0]
                        self.assertIsNone(proc.poll())
                        original_proc = actual_popen([sys.executable, "-u", "-c", "import sys; sys.stdin.buffer.read()"],
                                                      stdin=subprocess.PIPE, stdout=subprocess.DEVNULL)
                        original_processes.append(original_proc)
                        self.assertNotEqual(original_proc.pid, proc.pid)
                        api = live.ui.exports_sync
                        api.await_closed_title_arm.return_value = {"status": "armed", "id": live.pid, "point": [61,212]}
                        api.admit_title_down.return_value = {"id":live.pid, "admitted":True, "reason":"admitted",
                                                            "closes":1,"matches":1}
                        api.admit_title_up.return_value = {"id":live.pid, "admitted":True, "reason":"admitted",
                            "closes":1,"matches":1,"sample":"matched","loss":"none","current":None,"shape":"flat"}
                        audit = {"id":live.pid,"release":"callback_outside","callback":"outside_scoped",
                                 "selector":"not_attempted","empty_closes":1,"close_pending":False,
                                 "native_only":{"callback":"same_empty_pump_returned","selector":"ready",
                                                "host_attributed":False}}
                        api.title_action_result.return_value = {"observed":False,"selector_ready":False,
                                                                "refused":True,"audit":audit}
                        def renew(generation, timeout):
                            self.assertEqual((generation, timeout), (91, 1500))
                            self.assertEqual(self.closed, [])
                            self.assertIsNone(proc.poll())
                            self.assertIsNone(original_proc.poll())
                            port = pair["port"]
                            self.assertIsInstance(port, OwnedPort)
                            renewals.append(list(port.history))
                            if (mode=="before_unready" and len(renewals)==1
                                    or mode=="after_unready" and len(renewals)==2):
                                return {"status":"timeout"}
                            return {"status":"ready","id":generation}
                        api.await_closed_title_selector.side_effect = renew
                        try:
                            yield live
                        finally:
                            original_proc.stdin.close()
                            self.assertEqual(original_proc.wait(timeout=2), 0)
                    if mode=="left_cleanup":
                        raise PermissionError("/private/left_cleanup")

                def tap(pid, **kw):
                    self.assertEqual(pid, 91)
                    self.assertTrue(kw["before_press"]() and kw["before_release"]())

                with patch.object(adapter, "verified_runtime", return_value=(None,)*4), \
                        patch.object(adapter, "owned_hy_child", side_effect=source), \
                        patch.object(adapter, "observe_owned_window", return_value="foreground_expected"), \
                        patch.object(native_pointer, "observe_owned_window", return_value="foreground_expected"), \
                        patch.object(native_pointer, "foreground_owned_client", return_value=8), \
                        patch.object(native_pointer, "tap_owned_client", side_effect=tap), \
                        patch.object(subprocess, "Popen", side_effect=launch):
                    report = explore(profile, partial(adapter.start_hy_original_title, "staged", profile,
                        self.diag, lambda _:None, semantic_followup=partial(
                            adapter._retained_followup,profile,self.diag,pair,lambda _:None)),
                        partial(adapter._observed_port,Path(adapter.__file__),profile,adapter.ROOT,
                            port_tree=profile["right"]["fingerprint"],project=adapter.ROOT,
                            diagnostics=self.diag,progress=lambda _:None,retained=pair),
                        max_edges=1,max_depth=1,prepare_right_first=True,continuous=True)
                self.assertEqual(self.pids, [91])
                self.assertEqual(self.closed, [91])
                self.assertEqual((len(processes), len(original_processes)), (1, 1))
                self.assertIsNotNone(processes[0].poll())
                self.assertEqual(original_processes[0].poll(), 0)
                self.assertEqual(pair, {})
                self.assertEqual(renewals, [[]] if mode=="before_unready" else [[],["free_play"]])
                self.assertEqual(report["status"], "not_run")
                if mode not in ("left_cleanup", "right_cleanup"):
                    self.assertEqual(report["results"][1]["first"], {"kind":"explore_action_receipt","side":"left"})
                    observed=self.diag["semantic_observation"]
                    self.assertEqual((observed["strict_comparison"],observed["render_comparison"]),("not_run","not_run"))
                    self.assertIs(observed["original"]["host_attributed"],False)
                    self.assertEqual(observed["lifecycle"],"retained_pair")
                    if mode in ("same","wrong_story"):
                        self.assertEqual(observed["status"],"same_semantic_destination" if mode=="same"
                                         else "different_semantic_destination")
                        self.assertIs(observed["original"]["selector_revalidated"],True)
                    else:
                        self.assertEqual(observed["status"],"original_unverified")
                        self.assertIs(observed["original"]["selector_revalidated"],False)
                        self.assertEqual("port" in observed,mode=="after_unready")
                else:
                    self.assertNotIn("semantic_observation",self.diag)
                self.assertEqual(adapter.smoke_exit(report,self.diag),2)

    def test_retained_natural_continues_actual_generated_owned_pair_twice_then_seals(self):
        # The ordinary existing OwnedPort child protocol is real here. The
        # original process is a generated sentinel; its native producer is
        # independently tested in the JS memory fixtures, not run on stock.
        import sys
        from time import monotonic, sleep
        from threading import Thread
        from capture_hy_rhythm_natural import RetainedNatural, PROFILE
        from native.hy_sr_canvas import CanvasCollector, ROI_PIXELS
        from test_compare_hy_first_l_frames import build
        import capture_hy_rhythm_natural as natural_host

        child = r"""
import json,os,pathlib,sys,time
nonce, mode, sidecar = sys.argv[1:]
(pathlib.Path(os.environ["URGAL_OWNED_EXPLORER_SAVE_DIR"])/("symphonic_rain-"+"0"*32)).mkdir()
def send(kind,step,**fields):
    print("HY_POINTER_CHANNEL_V1 "+json.dumps(dict(nonce=nonce,kind=kind,step=step,**fields)),flush=True)
send("offer",0,state={"scene":"title"},enabled=["free_play","start"])
step=0
while True:
    value=sys.stdin.buffer.read(len(nonce)+4)
    prefix=(nonce+":"+str(step)+":").encode()
    if value==prefix+b"X":
        send("closed",step)
        sys.exit(2 if mode=="cleanup" else 0)
    if step==0 and value==prefix+b"F":
        step=1
        send("action",step,accepted="free_play",state={"scene":"song_select","selection":"SR01"},
             enabled=["back"] if mode=="no_play" else ["play"])
    elif step==1 and value==prefix+b"P":
        step=2
        if mode not in ("score_diff","right_unobserved"):
            send("rhythm_natural_window",step,phase="open")
            time.sleep(.20)
            send("rhythm_natural_window",step,phase="closed")
        send("action",step,accepted="play",state={"scene":"rhythm_ready","selection":"SR01"},
             enabled=[],post_action=json.loads(sidecar))
    else: sys.exit(2)
"""
        actual_popen = subprocess.Popen
        config = json.loads(PROFILE.read_text(encoding="utf-8"))["observer"]
        miss = {"trigger":"timeout","tier":0,"score_before":0,"score_after":0,"motion":"unresolved"}

        for mode in ("same","no_overlap","score_diff","right_unobserved","wrong_chart","no_play","wrong_worker","cleanup"):
            with self.subTest(mode=mode):
                self.diag.clear(); self.pids.clear(); self.apis.clear(); self.closed.clear()
                profile=adapter.title_profile("1"*40,retained=True)
                pair, right_children, original_children, ports, actions = {},[],[],[],[]
                class Optics:
                    def displacement(self, *_): return 0  # generated flat pixels only
                natural=RetainedNatural(config,CanvasCollector(Optics()))
                natural.native=SimpleNamespace(exports_sync=Mock())
                natural.native.exports_sync.progress.return_value="waiting_free_play"

                def wire(event,fields):
                    natural._receive({"type":"send","payload":{"schema":1,"event":event,"fields":fields}},None)

                def feed_natural():
                    # Generated real CanvasCollector transport; no original
                    # colors, media, or addresses. Relative clocks differ.
                    _, records=build(natural=True,shift=1000000)
                    records[-1]["t_us"]=records[-2]["t_us"]
                    for row in records:
                        r={k:v for k,v in row.items() if k!="note_dy"}
                        frame=r["kind"]=="frame"
                        payload={"schema":1,"event":"hy.canvas.record","record":r,
                                 "layout":"rgb565le" if frame else None}
                        if frame: payload["pcm_cursor"]=r["seq"]
                        natural._receive({"type":"send","payload":payload},bytes(ROI_PIXELS*2) if frame else None)
                    wire("hy.rhythm.judgment",miss)

                @contextmanager
                def source(*args,**kwargs):
                    with self.owned(*args,**kwargs) as live:
                        proc=actual_popen([sys.executable,"-u","-c","import sys;sys.stdin.buffer.read()"],
                                          stdin=subprocess.PIPE,stdout=subprocess.DEVNULL)
                        original_children.append(proc)
                        self.assertIsNone(right_children[0].poll())
                        api=live.ui.exports_sync
                        api.await_closed_title_selector.side_effect=lambda generation,_ms: {"status":"ready","id":generation}
                        api.await_closed_title_play.return_value={"status":"ready","id":live.pid,
                            "selection":"SR02" if mode=="wrong_chart" else "SR01","worker":17,"window":99,
                            "target":{"observation":1,"surface":"free_play_selector","point":[67,63],"hovered":False}}
                        api.arm_selector_hover.return_value=True
                        api.latest_target.return_value={"observation":2,"surface":"free_play_selector",
                                                        "point":[67,63],"hovered":True}
                        try: yield live
                        finally:
                            proc.stdin.close()
                            self.assertEqual(proc.wait(timeout=2),0)

                def original_title(_pid,_api,_name,*args,**kw):
                    kw["pointer_audit"]["native"]={"status":"refused","release":"callback_outside",
                        "callback":"outside_scoped","selector":"not_attempted","empty_closes":1,
                        "close_pending":False,"native_only":{"callback":"same_empty_pump_returned",
                            "selector":"ready","host_attributed":False}}
                    return None,"inline_title_action_native_unverified"

                def tap(_pid,**kw):
                    self.assertIsNone(original_children[0].poll())
                    self.assertIsNone(right_children[0].poll())
                    self.assertTrue(kw["before_press"]())
                    actions.append("original_play")
                    wire("hy.rhythm.perform",{"selection":"SR01","phase":3,
                                              "worker":18 if mode=="wrong_worker" else 17})

                header, trace=build("godot",natural=True,shift=8000000)
                rhs={"status":"observed","receipt":dict(miss,tier=1,score_after=8) if mode=="score_diff" else miss,
                     "trace":None if mode=="score_diff" else {**header,"records":trace}}
                if mode=="right_unobserved":
                    rhs={"status":"not_run","reason":"playback"}
                def launch(argv,**kw):
                    self.assertIn("--headless",argv)
                    nonce=argv[argv.index("--hy-pointer-rhythm-natural-diagnostic-v1")+1]
                    proc=actual_popen([sys.executable,"-u","-c",child,nonce,mode,json.dumps(rhs)],**kw)
                    right_children.append(proc)
                    return proc

                @contextmanager
                def right_factory(godot,prof,game,*,port_tree,project,progress,**opts):
                    self.assertEqual(opts,{"diagnostic":True,"rhythm_entry":True,"natural_window":True})
                    # Real production scoped right factory, marker reader,
                    # receipt validator, EOF and save validation. Only the
                    # external Godot child is a generated protocol control.
                    with title_channel.start_hy_authored_pointer_port(godot,prof,game,port_tree=port_tree,
                            project=project,progress=progress,**opts) as port:
                        ports.append(port)
                        original_play=port.actions["play"]

                        @contextmanager
                        def joined():
                            self.assertEqual(port.history,["free_play"])
                            self.assertIsNone(original_children[0].poll())
                            self.assertIsNone(right_children[0].poll())
                            actions.append("port_play")
                            received=[]
                            def while_open():
                                end=monotonic()+2
                                while not port._natural_host_window and monotonic()<end:
                                    sleep(.001)
                                if len(port._natural_host_window)==1:
                                    feed_natural()
                                    received.append(True)
                            worker=None
                            if mode in ("same","cleanup"):
                                worker=Thread(target=while_open,daemon=True)
                                worker.start()
                            try:
                                with original_play() as rows:
                                    if mode in ("no_overlap","score_diff","right_unobserved"):
                                        feed_natural()
                                    if worker is not None:
                                        worker.join(timeout=2)
                                        self.assertEqual(received,[True])
                                    yield rows
                            finally:
                                if worker is not None: worker.join(timeout=2)
                        port.actions["play"]=joined
                        yield port

                with patch.object(adapter,"verified_runtime",return_value=(None,)*4), \
                     patch.object(adapter,"owned_hy_child",side_effect=source), \
                     patch.object(adapter,"observe_owned_window",return_value="foreground_expected"), \
                     patch.object(adapter,"run_title_action",side_effect=original_title), \
                     patch.object(natural_host,"foreground_owned_client",return_value=99), \
                     patch.object(natural_host,"monotonic_ns",return_value=1_000_000_000), \
                     patch("time.monotonic_ns",return_value=1_000_000_000), \
                     patch.object(natural_host,"tap_owned_client",side_effect=tap), \
                     patch.object(adapter,"start_hy_authored_pointer_port",side_effect=right_factory), \
                     patch.object(subprocess,"Popen",side_effect=launch):
                    report=explore(profile,partial(adapter.start_hy_original_title,"staged",profile,self.diag,lambda _:None,
                        natural=natural,semantic_followup=partial(adapter._retained_followup,profile,self.diag,pair,
                                                                  lambda _:None,natural=natural)),
                        partial(adapter._observed_port,Path(adapter.__file__),profile,adapter.ROOT,
                            port_tree=profile["right"]["fingerprint"],project=adapter.ROOT,
                            diagnostics=self.diag,progress=lambda _:None,retained=pair,natural=natural),
                        max_edges=1,max_depth=1,prepare_right_first=True,continuous=True)
                self.assertEqual(report["status"],"not_run")
                self.assertEqual((len(right_children),len(original_children)),(1,1))
                self.assertEqual(original_children[0].poll(),0)
                self.assertIsNotNone(right_children[0].poll())
                self.assertEqual(pair,{})
                if mode=="cleanup":
                    self.assertNotIn("rhythm_observation",self.diag)
                    continue
                observation=self.diag["rhythm_observation"]
                self.assertEqual(observation["strict_comparison"],"not_run")
                self.assertNotIn('"records"',json.dumps(observation))
                if mode in ("wrong_chart","no_play","wrong_worker"):
                    self.assertEqual(ports[0].history,["free_play"])
                    self.assertEqual(actions,["original_play"] if mode=="wrong_worker" else [])
                    self.assertEqual(observation["judgment_comparison"],"not_run")
                    self.assertEqual(observation["render_comparison"],"not_run")
                else:
                    self.assertEqual(ports[0].history,["free_play","play"])
                    self.assertEqual(actions,["original_play","port_play"])
                    self.assertEqual(observation["status"],"same_semantic_destination")
                    self.assertIs(observation["original"]["host_attributed"],False)
                    if mode=="right_unobserved":
                        self.assertEqual(observation["port"]["natural_window"], rhs)
                        self.assertNotIn("natural_judgment", observation["port"])
                        self.assertEqual(observation["judgment_comparison"], "not_run")
                        self.assertEqual(observation["render_comparison"], "not_run")
                        continue
                    self.assertEqual(observation["judgment_comparison"],"diff" if mode=="score_diff" else "pass")
                    if mode=="same":
                        self.assertGreater(observation["natural_canvas"]["host_receipt_overlap_us"],0)
                        self.assertEqual(observation["render_comparison"],"no_resolved_difference_observed")
                    else:
                        self.assertEqual(observation["render_comparison"],"not_run")
                    if mode=="no_overlap":
                        self.assertEqual(observation["natural_canvas"]["host_receipt_overlap_us"],0)

    def test_closed_natural_refusal_exports_only_admitted_scalar_reason(self):
        miss = {"trigger":"timeout", "tier":0, "score_before":0, "score_after":0, "motion":"unresolved"}
        source = SimpleNamespace(sealed_result=lambda: {"receipt": miss})
        for sidecar, expected in (
                *[({"status": "not_run", "reason": reason}, {"status": "not_run", "reason": reason})
                  for reason in adapter._HY_NATURAL_WINDOW_REFUSALS],
                ({"status": "not_run", "reason": "/private/playback"}, None),
                ({"status": "not_run", "reason": "playback", "raw": "/private"}, None),
                ({"status": "not_run", "reason": ["playback"]}, None),
                ("invalid", None)):
            with self.subTest(sidecar=sidecar):
                result = {"status": "same_semantic_destination", "judgment_comparison": "not_run",
                          "render_comparison": "not_run", "original": {"phase3_returned": True},
                          "port": {"action_accepted": True}}
                sealed = adapter._seal_natural_observation(
                    result, source, SimpleNamespace(closed_action_window=sidecar))
                self.assertEqual(sealed["port"].get("natural_window"), expected)
                self.assertEqual(sealed["original"]["natural_judgment"], miss)
                self.assertEqual(sealed["judgment_comparison"], "not_run")
                self.assertEqual(sealed["render_comparison"], "not_run")
                self.assertNotIn("/private", json.dumps(sealed))

    def test_semantic_followup_never_reuses_old_observation(self):
        # Even a structurally valid prior native observation must not launch
        # a port action in a new pair that has emitted no new source action.
        old = {"status": "native_observed", "action": "free_play", "selector_ready": True,
               "host_attributed": False, "pointer_audit": {"native": {
                   "status": "selector_ready", "release": "observed", "callback": "returned",
                   "selector": "ready", "empty_closes": 0, "close_pending": False}}}
        self.diag.update(action=old, owned_close_completed=True, title_candidates=["start", "free_play"])
        right = RightTitle(self.profile, ["start", "free_play"])
        @contextmanager
        def factory(*args, **kwargs):
            yield right
        with patch.object(adapter, "start_hy_authored_title_port", side_effect=factory):
            with adapter._observed_port(Path(adapter.__file__), self.profile, adapter.ROOT,
                    port_tree=self.profile["right"]["fingerprint"], project=adapter.ROOT,
                    diagnostics=self.diag, progress=lambda _: None, semantic_observation=True):
                self.assertEqual(adapter._native_semantic_destination(old), "closed_native_release_callback")
        right.never_send.assert_not_called()
        self.assertNotIn("semantic_observation", self.diag)

    def test_real_host_failure_preserves_only_scoped_pointer_evidence(self):
        class Window(UncoalescedMoveTests.Motion):
            def GetClientRect(self, _, rect):
                rect._obj.right, rect._obj.bottom = 640, 480
                return 1

            def GetWindowThreadProcessId(self, window, result):
                result._obj.value = 92 if window in (8, 9) else 999
                return 1

            def GetAsyncKeyState(self, _):
                return 0

        for fault, boundary, move, kind in (
                ("send", "move_submission", "submission_refused", "inline_title_action_pointer_refused"),
                ("hover_rpc", "native_hover_gate", "position_seen", "native_action_unavailable"),
                ("held_rpc", "native_capture_gate", "position_seen", "native_action_unavailable")):
            self.pids.clear()
            self.closed.clear()
            self.apis.clear()
            self.diag.clear()
            win = Window()
            win.fault = fault
            right = RightTitle(self.profile, ["start", "free_play"])

            @contextmanager
            def open_right():
                yield right

            @contextmanager
            def own(*args, **kwargs):
                with self.owned(*args, **kwargs) as live:
                    api = live.ui.exports_sync
                    api.await_closed_title_arm.return_value = {"status": "armed", "id": live.pid,
                                                                  "point": [401, 336]}
                    if fault == "held_rpc":
                        api.admit_title_down.return_value = {"id": live.pid, "admitted": True, "reason": "admitted",
                                                             "closes": 1, "matches": 1}
                        api.admit_title_up.side_effect = OSError("private held details")
                    else:
                        api.admit_title_down.side_effect = OSError("private hover details")
                    yield live

            def tap(*args, **kwargs):
                return windows_game_input.tap_owned_client(*args, api=win, sleep=lambda _: None, **kwargs)

            with self.subTest(fault=fault), patch.object(adapter, "verified_runtime", return_value=(None,) * 4), \
                    patch.object(adapter, "owned_hy_child", side_effect=own), \
                    patch.object(native_pointer, "observe_owned_window", return_value="foreground_expected"), \
                    patch.object(native_pointer, "foreground_owned_client", return_value=8), \
                    patch.object(native_pointer, "tap_owned_client", side_effect=tap):
                result = explore(self.profile, lambda: adapter.start_hy_original_title(
                    "staged", self.profile, self.diag, lambda _: None), open_right, max_edges=1, max_depth=1)
            evidence = {"boundary": boundary, "move": move, "staging": "not_attempted"}
            if fault == "held_rpc":
                evidence.update(hover={"status": "admitted", "polls": {"admitted": 1}, "closes": 1, "matches": 1},
                    capture={"status": "rpc_error", "polls": {}, "closes": 0, "matches": 0,
                             "sample": "none", "loss": "none", "current": None, "shape": None},
                    down="queued", up="queued")
                self.apis[1].admit_title_down.assert_called_once_with(92, True, 1500)
                self.apis[1].admit_title_up.assert_called_once_with(92, True, 1500)
            else:
                if fault == "hover_rpc":
                    evidence["hover"] = {"status": "rpc_error", "polls": {}, "closes": 0, "matches": 0}
                    self.apis[1].admit_title_down.assert_called_once_with(92, True, 1500)
                else:
                    self.apis[1].admit_title_down.assert_not_called()
                self.apis[1].admit_title_up.assert_not_called()
            self.assertEqual(self.diag["action"], {"status": "unverified", "action": "free_play",
                                                   "reason": kind, "pointer_audit": evidence})
            self.assertNotIn("private", json.dumps(self.diag))
            flags = [0xe001, 2, 4] if fault == "held_rpc" else [0xe001]
            self.assertEqual((self.pids, self.closed, win.flags), ([91, 92], [91, 92], flags))
            self.apis[1].title_action_result.assert_not_called()
            right.never_send.assert_not_called()
            self.assertEqual(result["status"], "not_run")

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

    def test_actual_facade_reports_allowlisted_arm_failure_without_generating_an_accepted_action(self):
        audit = {"reason": "native_window_mismatch", "snapshot": None, "offer_audit": {
            "polls": 2, "resamples": 1, "reoffered": 1, "first_loss": "none",
            "poll_blocks": {"pump_busy": 1}, "pump_blocks": {}}}
        original = self.owned

        @contextmanager
        def owned_with_audit(*args, **kwargs):
            with original(*args, **kwargs) as live:
                live.ui.exports_sync.title_arm_audit.return_value = audit
                yield live

        with patch.object(self, "owned", side_effect=owned_with_audit):
            result = self.run_integration((None, "inline_title_action_arm_refused"))
        self.assertEqual(self.diag["action"], {"status": "unverified", "action": "free_play",
                                              "reason": "inline_title_action_arm_refused", "arm_audit": audit})
        self.assertEqual(result["results"][1]["first"], {"kind": "explore_action_receipt", "side": "left"})
        self.assertEqual(adapter.smoke_exit(result, self.diag), 2)

    def test_host_rechecks_lease_again_when_requested_offer_rotates(self):
        api = Mock()
        api.title_offer.return_value = {"id": 2, "controls": ["start", "free_play"]}
        with patch.object(native_pointer, "observe_owned_window", return_value="foreground_expected"), \
                patch.object(native_pointer, "foreground_owned_client", return_value=8):
            self.assertEqual(run_title_action(91, api, "free_play", 1, 1, lambda: True, lambda _: None,
                                             expected_offer=1), (None, "inline_title_offer_changed"))
        api.arm_title_action.assert_not_called()

    def test_park_before_live_offer_avoids_age_but_never_rebinds_a_rotated_offer(self):
        for right_first, rotates in ((False, False), (True, False), (True, True)):
            self.pids.clear()
            self.closed.clear()
            self.apis.clear()
            clock, turns = [0], []
            right = RightTitle(self.profile, ["start", "free_play"])

            @contextmanager
            def prepare_right():
                turns.append("right_open")
                clock[0] += 2  # Independent boot consumes the time of a prior offer.
                try:
                    yield right
                finally:
                    turns.append("right_close")

            @contextmanager
            def short_lived_offer(*args, **mode):
                turns.append("left_open")
                with self.owned(*args, **mode) as live:
                    issued, reads = clock[0], 0

                    def current():
                        nonlocal reads
                        reads += 1
                        if clock[0] > issued + 1:
                            return None
                        generation = live.pid + int(rotates and live.pid == 92 and reads > 1)
                        return {"id": generation, "controls": ["start", "free_play"]}

                    live.ui.exports_sync.title_offer.side_effect = current
                    try:
                        yield live
                    finally:
                        turns.append("left_close")

            native = {"status": "native_observed", "action": "free_play",
                      "selector_ready": True, "host_attributed": False}
            with self.subTest(right_first=right_first, rotated=rotates), \
                    patch.object(adapter, "verified_runtime", return_value=(None,) * 4), \
                    patch.object(adapter, "owned_hy_child", side_effect=short_lived_offer), \
                    patch.object(adapter, "run_title_action", return_value=(native, None)) as dispatch:
                result = explore(self.profile, lambda: adapter.start_hy_original_title(
                    "staged", self.profile, self.diag, lambda _: None), prepare_right,
                    max_edges=1, max_depth=1, prepare_right_first=right_first)
            if not right_first:
                self.assertEqual(turns, ["left_open", "right_open", "right_close", "left_close"])
                self.assertEqual(result["results"], [
                    {"path": (), "status": "not_run", "first": {"kind": "explore_view"}}])
                self.assertEqual(self.diag["original_failure"]["reason"], "offer_timeout")
                dispatch.assert_not_called()
            else:
                self.assertEqual(turns, ["right_open", "left_open", "left_close", "right_close"] * 2)
                self.assertEqual(result["results"][0], {"path": (), "status": "pass", "first": None})
                self.assertEqual(result["status"], "not_run")
                if rotates:
                    self.assertEqual(result["results"][1]["first"], {"kind": "explore_view"})
                    self.assertEqual(self.diag["original_failure"]["reason"], "offer_changed")
                    dispatch.assert_not_called()
                else:
                    dispatch.assert_called_once()
                    self.assertEqual((dispatch.call_args.args[0], dispatch.call_args.kwargs["expected_offer"]), (92, 92))
                    self.assertEqual(result["results"][1]["first"],
                                     {"kind": "explore_action_receipt", "side": "left"})
            right.never_send.assert_not_called()

    def test_unsupported_fingerprint_refuses_before_any_native_start(self):
        bad = {**self.profile, "left": {**adapter.LEFT, "fingerprint": "untrusted"}}
        with patch.object(adapter, "verified_runtime") as launch:
            with self.assertRaisesRegex(Refused, "^unsupported_fingerprint$"):
                with adapter.start_hy_original_title("staged", bad, self.diag, lambda _: None):
                    self.fail("wrong identity opened")
            launch.assert_not_called()


class HyExplorerFailureTests(unittest.TestCase):
    def setUp(self):
        self.profile = adapter.title_profile("1" * 40)
        self.diagnostic = {}
        self.progress = Mock()
        self.enterContext(patch.object(native_pointer, "_closed_offer_rpc", side_effect=generated_closed_rpc))

    def test_original_offer_refusal_does_not_erase_its_finished_close(self):
        live = SimpleNamespace(overflow=Event(), detached=Event(), inbox=Queue(),
                               ui=SimpleNamespace(exports_sync=Mock()))
        live.ui.exports_sync.progress.return_value = "title_verified"

        @contextmanager
        def owned(*args, progress, **kwargs):
            try:
                yield live
            finally:
                progress("stop_child")
                progress("closed")

        for stopped, status in [(False, "offer_timeout"), (True, "offer_detached")]:
            live.detached.set() if stopped else live.detached.clear()
            with self.subTest(stopped=stopped), \
                    patch.object(adapter, "verified_runtime", return_value=(None,) * 4), \
                    patch.object(adapter, "owned_hy_child", side_effect=owned), \
                    patch.object(adapter, "wait_closed_title_offer", return_value=None):
                with self.assertRaisesRegex(Refused, "^explore_unobserved_frontier$"), \
                        adapter.start_hy_original_title("staged", self.profile, self.diagnostic, self.progress):
                    self.fail("No original offer")
                self.assertIs(self.diagnostic["owned_close_completed"], True)
                error = self.diagnostic["original_failure"]
                self.assertEqual((error["phase"], error["reason"]), ("original_offer", status))
                self.assertEqual(error.get("pump"), None if stopped else "title_verified")

    def test_original_host_deadline_issues_no_further_rpc_and_reaps_after_owned_close(self):
        live = SimpleNamespace(overflow=Event(), detached=Event(), inbox=Queue(),
                               ui=SimpleNamespace(exports_sync=Mock()))
        sequence = []

        @contextmanager
        def owned(*args, progress, **kwargs):
            try:
                yield live
            finally:
                sequence.append("destroyed")
                progress("stop_child")
                progress("closed")

        def reap():
            sequence.append("reaped")
            return True

        waiter = Mock()
        waiter.request.side_effect = adapter.TitleOfferHostDeadline("closed_title_host_deadline")
        waiter.reap_after_close.side_effect = reap
        with patch.object(adapter, "verified_runtime", return_value=(None,) * 4), \
                patch.object(adapter, "owned_hy_child", side_effect=owned), \
                patch.object(adapter, "ClosedOfferWaiter", return_value=waiter):
            with self.assertRaisesRegex(Refused, "^explore_unobserved_frontier$"), \
                    adapter.start_hy_original_title("staged", self.profile, self.diagnostic, self.progress):
                self.fail("Timed-out reply cannot be observed")
        self.assertEqual(sequence, ["destroyed", "reaped"])
        self.assertEqual(self.diagnostic["original_failure"]["reason"], "offer_host_deadline")
        self.assertIs(self.diagnostic["owned_close_completed"], True)
        self.assertEqual(live.ui.exports_sync.mock_calls, [])
        waiter.request.assert_called_once()

    def test_original_provider_failure_is_distinct_from_owned_close_failure(self):
        with patch.object(adapter, "verified_runtime", side_effect=adapter.NativeLaunchRefused(
                "inline_dependency_unavailable")):
            with self.assertRaises(Refused), adapter.start_hy_original_title(
                    "staged", self.profile, self.diagnostic, self.progress):
                self.fail("Dependency unavailable")
        self.assertEqual(self.diagnostic["original_failure"],
                         {"phase": "original_verify", "reason": "inline_dependency_unavailable",
                          "exception": "native_launch_refused"})
        self.diagnostic.clear()
        api = Mock()
        api.title_offer.return_value = {"id": 1, "controls": ["start", "free_play"]}
        live = SimpleNamespace(ui=SimpleNamespace(exports_sync=api), overflow=Event(),
                               detached=Event(), inbox=Queue())

        @contextmanager
        def owned(*args, progress, **kwargs):
            yield live
            progress("stop_child")
            raise PermissionError("/private/original-cleanup")

        with patch.object(adapter, "verified_runtime", return_value=(None,) * 4), \
                patch.object(adapter, "owned_hy_child", side_effect=owned):
            with self.assertRaises(Refused), adapter.start_hy_original_title(
                    "staged", self.profile, self.diagnostic, self.progress):
                self.progress.assert_called_with("title_offer_ready")
        self.assertIs(self.diagnostic["owned_close_completed"], False)
        self.assertEqual(self.diagnostic["title_candidates"], ["start", "free_play"])
        self.assertEqual(self.diagnostic["original_cleanup_failure"]["phase"], "original_close")
        self.assertNotIn("/private", json.dumps(self.diagnostic))

    def test_actual_port_factory_distinguishes_spawn_offer_and_each_close_boundary(self):
        tree = self.profile["right"]["fingerprint"]
        for expected in ("port_spawn", "port_offer", "port_close", "port_process_cleanup", "port_temp_cleanup"):
            self.diagnostic.clear()
            temporary = Mock()
            temporary.name = "/private/temp"
            proc, port = Mock(), Mock()
            proc.poll.return_value = 0
            with self.subTest(phase=expected), patch.object(Path, "mkdir"), \
                    patch.object(title_channel.tempfile, "TemporaryDirectory", return_value=temporary), \
                    patch.object(title_channel.subprocess, "Popen", return_value=proc) as popen, \
                    patch.object(title_channel, "TitlePort", return_value=port):
                error = PermissionError("/private/message")
                failure = {"port_spawn": popen, "port_offer": port.read_offer, "port_close": port.close,
                           "port_process_cleanup": proc.stdout.close, "port_temp_cleanup": temporary.cleanup}
                failure[expected].side_effect = error
                with self.assertRaises(Refused), adapter._observed_port(
                        Path(adapter.__file__), self.profile, adapter.ROOT, port_tree=tree, project=adapter.ROOT,
                        diagnostics=self.diagnostic, progress=self.progress):
                    pass
                self.assertEqual(self.diagnostic["port_failure"], {"phase": expected,
                                 "reason": "unavailable", "exception": "permission_error"})
                self.assertNotIn("/private", json.dumps(self.diagnostic))


    def test_original_revalidation_distinguishes_changed_timeout_rpc_and_window(self):
        api = Mock()
        api.title_offer.return_value = {"id": 1, "controls": ["start", "free_play"]}
        api.progress.return_value = "wait_context"
        audit = {"polls": 2, "resamples": 0, "reoffered": 0, "first_loss": "none",
                 "poll_blocks": {"pump_busy": 2}, "pump_blocks": {}}
        api.title_offer_audit.return_value = audit
        live = SimpleNamespace(pid=9, ui=SimpleNamespace(exports_sync=api), overflow=Event(),
                               detached=Event(), inbox=Queue())
        state = adapter.OriginalTitle(live, {}, self.diagnostic, self.progress)
        self.assertEqual(state.observe()["state"]["fields"]["scene"], "title")
        self.progress.assert_called_with("title_revalidated")
        for status, result, window in [
                ("offer_changed", {"id": 2, "controls": ["start", "free_play"]}, "foreground_expected"),
                ("offer_timeout", None, "background_expected"),
                ("offer_detached", None, "absent"),
                ("offer_rpc", OSError("/private/rpc"), "/private/raw_window")]:
            with self.subTest(status=status), patch.object(adapter, "wait_closed_title_offer") as poll, \
                    patch.object(adapter, "observe_owned_window", return_value=window) as observe_window:
                live.detached.set() if status == "offer_detached" else live.detached.clear()
                if isinstance(result, Exception):
                    poll.side_effect = result
                else:
                    poll.return_value = result
                with self.assertRaisesRegex(Refused, "^explore_view$"):
                    state.actions["free_play"]()
                failure = self.diagnostic["original_failure"]
                self.assertEqual((failure["phase"], failure["reason"]), ("original_revalidate", status))
                if status == "offer_timeout":
                    self.assertEqual(failure["pump"], "wait_context")
                    self.assertEqual(failure["offer_audit"], audit)
                else:
                    self.assertNotIn("offer_audit", failure)
                if status == "offer_rpc":
                    self.assertEqual(failure["exception"], "os_error")
                    self.assertNotIn("window", failure)
                else:
                    self.assertEqual(failure["window"], window)
                observe_window.assert_called_once_with(9, size=(640, 480))
                self.assertNotIn("/private", json.dumps(self.diagnostic))
                self.assertEqual(poll.call_args.args[1], 1.5)  # No admission or timeout change.
                api.arm_title_action.assert_not_called()
        self.assertFalse(state.spent)

    def test_actual_comparator_refusal_uses_authenticated_right_abort_close(self):
        tree = self.profile["right"]["fingerprint"]
        nonce = "a" * 32
        left = Mock(header={"schema": 1, **self.profile["left"], "status": "ready"}, actions={})
        left.observe.side_effect = Refused("explore_view")

        @contextmanager
        def reference():
            yield left

        def row(**fields):
            return title_channel.HY_PREFIX + json.dumps({"nonce": nonce, **fields}).encode() + b"\n"

        for failure in (None, "broken_x", "premature_exit", "forced_cleanup"):
            self.diagnostic.clear()
            self.progress.reset_mock()
            temporary = Mock()
            temporary.name = "/private/temp"
            proc = Mock()
            proc.poll.return_value = proc.wait.return_value = 0 if failure is None else 2
            first = row(kind="offer", enabled=["start", "free_play"])
            last = row(kind="closed")
            proc.stdout.readline.side_effect = [first] + ([last] if failure is None else []) + [b""]
            if failure in ("broken_x", "forced_cleanup"):
                proc.stdin.write.side_effect = BrokenPipeError("/private/pipe")
            if failure == "forced_cleanup":
                proc.stdout.close.side_effect = PermissionError("/private/cleanup")
            proc.stdin.write.return_value = 34
            with self.subTest(failure=failure), patch.object(Path, "mkdir"), \
                    patch.object(title_channel.uuid, "uuid4", return_value=SimpleNamespace(hex=nonce)), \
                    patch.object(title_channel.tempfile, "TemporaryDirectory", return_value=temporary), \
                    patch.object(title_channel.subprocess, "Popen", return_value=proc):
                report = explore(self.profile, reference, partial(
                    adapter._observed_port, Path(adapter.__file__), self.profile, adapter.ROOT,
                    port_tree=tree, project=adapter.ROOT, diagnostics=self.diagnostic,
                    progress=self.progress), max_edges=1, max_depth=1, prepare_right_first=True)
            self.assertEqual(report["results"], [
                {"path": (), "status": "not_run", "first": {"kind": "explore_view"}}])
            proc.stdin.write.assert_called_once_with(nonce.encode() + b":X")
            proc.kill.assert_not_called()
            self.assertIn("port_abort_close", [call.args[0] for call in self.progress.call_args_list])
            if failure is None:
                self.assertEqual(self.diagnostic, {})
                self.assertIn("port_abort_closed", [call.args[0] for call in self.progress.call_args_list])
                self.assertEqual(proc.wait.call_count, 2)  # Receipt wait, then owned process cleanup.
            else:
                kind = "refused" if failure == "premature_exit" else "broken_pipe"
                note = self.diagnostic["port_abort_close_failure"]
                self.assertEqual((note["phase"], note["exception"]), ("port_abort_close", kind))
                if failure == "forced_cleanup":
                    self.assertEqual(self.diagnostic["port_failure"]["phase"], "port_process_cleanup")
                self.assertEqual(adapter.smoke_exit({"status": "diff"}, self.diagnostic), 2)
            self.assertNotIn("/private", json.dumps(self.diagnostic))


class HyExplorerBootstrapTests(unittest.TestCase):
    def outcome(self, *, invokes=(), explore=None, unlink=None, natural_reference=None):
        root = Path("/generated")
        temp = root / "temp"
        run = temp / "lane"
        codec = run / "urgal-native/Release/urgal_native.dll"
        godot = run / "godot/Godot_v4.7-stable_win64_console.exe"
        with patch.dict(adapter.os.environ, {"RUNNER_TEMP": str(temp)}), \
                patch.object(Path, "resolve", lambda path, strict: path), \
                patch.object(Path, "exists", return_value=False), patch.object(Path, "mkdir"), \
                patch.object(Path, "unlink", side_effect=unlink), \
                patch.object(adapter, "isolated_env", return_value={}), \
                patch.object(adapter, "invoke", side_effect=iter(invokes)), \
                patch.object(adapter.shutil, "copyfile"), patch.object(adapter, "explore", side_effect=explore):
            return adapter.outcome(run / "game", godot, run, codec, root=root, natural_reference=natural_reference)

    def test_bootstrap_import_timeout_retains_fixed_stage_and_class(self):
        receipt = (0, b"1" * 40)
        result, code = self.outcome(invokes=[receipt, (0, b""), (0, b""),
                                           subprocess.TimeoutExpired(["/private/arg"], 120)])
        self.assertEqual(code, 2)
        self.assertEqual(result["failure"], {"phase": "bootstrap_import", "reason": "unavailable",
                                             "exception": "process_timeout"})
        self.assertEqual(result["native"]["title_candidates"], [])
        self.assertNotIn("/private", json.dumps(result))

    def test_natural_reference_reader_must_be_this_runs_built_helper(self):
        expected=Path("/generated/temp/lane/urgal-native/Release/urgal_hy_first_l_refs.dll")
        natural=Mock()
        def explore_stub(_profile,left,right,**_):
            self.assertIs(left.keywords["natural"],natural)
            self.assertIs(right.keywords["natural"],natural)
            return {"status":"not_run","results":[]}
        with patch.object(adapter.RetainedNatural,"prepare",return_value=natural) as prepare:
            result,code=self.outcome(invokes=[(0,b"1"*40)]*4,explore=explore_stub,natural_reference=expected)
            self.assertNotIn("failure",result)
            prepare.assert_called_once_with(Path("/generated/temp/lane/game"),expected)
        for bad in (Path("/different/urgal_hy_first_l_refs.dll"),expected.with_name("urgal_native.dll")):
            with self.subTest(bad=bad),patch.object(adapter.RetainedNatural,"prepare") as prepare:
                result,code=self.outcome(invokes=[(0,b"1"*40)]*2,natural_reference=bad)
                self.assertEqual(code,2)
                self.assertEqual(result["failure"]["phase"],"bootstrap_natural")
                self.assertEqual(result["failure"]["reason"],"scope_unverified")
                prepare.assert_not_called()

    def test_optional_exact_natural_preparation_failure_keeps_title_only_explorer(self):
        expected=Path("/generated/temp/lane/urgal-native/Release/urgal_hy_first_l_refs.dll")
        called=[]
        def explore_stub(_profile,left,right,**_):
            called.append(True)
            self.assertNotIn("natural",left.keywords)
            self.assertNotIn("natural",right.keywords)
            self.assertIsNone(left.keywords["semantic_followup"].keywords["natural"])
            self.assertEqual(left.args[2]["rhythm_provider"],
                             {"status":"unavailable","reason":"natural_preparation_unavailable"})
            return {"status":"not_run","results":[]}
        for error in (OSError("/private/reader"),ValueError("/private/chart"),
                      KeyError("/private/profile"),AttributeError("/private/codec")):
            with self.subTest(error=type(error)), \
                    patch.object(adapter.RetainedNatural,"prepare",side_effect=error) as prepare:
                result,code=self.outcome(invokes=[(0,b"1"*40)]*4,explore=explore_stub,natural_reference=expected)
                self.assertNotIn("failure",result)
                self.assertEqual(code,2)
                self.assertNotIn("rhythm_observation",result["native"])
                self.assertEqual(result["native"]["rhythm_provider"],
                                 {"status":"unavailable","reason":"natural_preparation_unavailable"})
                self.assertNotIn("/private",json.dumps(result))
                prepare.assert_called_once_with(Path("/generated/temp/lane/game"),expected)
        self.assertEqual(len(called),4)

    def test_both_explorer_and_codec_cleanup_failures_preserve_native_evidence(self):
        permission = PermissionError("/private/locked")
        permission.winerror = 32
        deliberate = {"path": ("free_play",), "status": "not_run",
                      "first": {"kind": "explore_action_receipt", "side": "left"}}
        for raises in (False, True):
            def compare(*args, **kwargs):
                self.assertIs(kwargs["prepare_right_first"], True)
                args[1].args[2].update(title_candidates=["start", "free_play"], owned_close_completed=True,
                                       action={"status": "native_observed", "action": "free_play",
                                               "selector_ready": True, "host_attributed": False})
                if raises:
                    raise ValueError("/private/explore")
                return {"status": "not_run", "results": [deliberate]}

            with self.subTest(raises=raises):
                result, code = self.outcome(invokes=[(0, b"1" * 40)] * 4, explore=compare, unlink=permission)
                self.assertEqual(code, 2)  # Neither a pass nor the diagnostic-success exit.
                self.assertEqual(result["comparison"]["status"], "not_run")
                self.assertIs(result["native"]["action"]["host_attributed"], False)
                self.assertEqual(result["native"]["title_candidates"], ["start", "free_play"])
                self.assertEqual(result["cleanup_failure"], {"phase": "codec_cleanup",
                                 "reason": "sharing_violation", "exception": "permission_error"})
                self.assertEqual(raises, "failure" in result)
                if raises:
                    self.assertEqual(result["failure"]["phase"], "explore")
                    self.assertEqual(result["comparison"]["first"], {"kind": "smoke_unavailable"})
                else:
                    self.assertEqual(result["comparison"], {"status": "not_run", "results": [deliberate]})
                self.assertNotIn("/private", json.dumps(result))
