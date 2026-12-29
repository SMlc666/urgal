"""Exercise the real explorer and original session facade without stock assets."""
from contextlib import contextmanager
from functools import partial
from pathlib import Path
import json
import os
import shutil
import subprocess
import tempfile
from queue import Queue
from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from compare import Refused, explore, read_trace
import hy_title_explore as adapter
from native import hy_sr_title_pointer as native_pointer, windows_game_input
from native.hy_sr_title_pointer import run_title_action
from test_windows_game_input import UncoalescedMoveTests
import owned_explorer_pipe
from adapters import hy_port


class RightTitle:
    def __init__(self, profile, enabled):
        self.header = {"schema": 1, **profile["right"], "status": "ready"}
        self.enabled = enabled
        self.never_send = Mock(side_effect=AssertionError("right gesture was not licensed"))
        self.actions = {"start": self.never_send, "free_play": self.never_send}

    def observe(self):
        return {"state": {"event": "scene.ready", "t_us": 0, "fields": {"scene": "title", "selection": "none"}},
                "enabled": self.enabled, "terminal": False}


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
                             open_right, max_edges=1, max_depth=1, report_extra_actions=True)
        self.assertEqual((self.pids, self.closed), ([91, 92], [91, 92]))
        self.assertEqual(auth.call_count, 2)
        right.never_send.assert_not_called()
        self.assertEqual(actual.call_count, int("free_play" in right.enabled))
        return result

    def test_valid_initial_title_is_read_only_without_selection(self):
        with patch.object(adapter, "verified_runtime", return_value=(object(), ".", "SR.exe", ())), \
                patch.object(adapter, "owned_hy_child", side_effect=self.owned), \
                patch.object(adapter, "run_title_action") as consume:
            with adapter.start_hy_original_title("staged", self.profile, self.diag, lambda _: None) as session:
                self.assertEqual(session.observe()["enabled"], ["start", "free_play"])
                self.assertIs(session.observe()["catalog_complete"], False)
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
        partial = {"kind": "action_catalog_incomplete", "side": "left"}
        self.assertEqual(result["results"], [{"path": (), "status": "not_run", "first": partial,
            "extra_action_check": {"status": "not_run", "first": partial}},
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
    send("action",step,accepted="start" if mode=="bad_receipt" else "free_play",
         state=state,enabled=[] if mode=="wrong_story" else ["back"])
"""
        actual_popen = subprocess.Popen
        for mode in ("same", "wrong_story", "observed", "refused", "stale_right", "bad_receipt",
                     "before_unready", "after_unready", "left_cleanup", "right_cleanup"):
            with self.subTest(mode=mode):
                self.diag.clear()
                self.pids.clear()
                self.apis.clear()
                self.closed.clear()
                profile = adapter.title_profile("1"*40)
                pair, processes, original_processes, renewals, ports = {}, [], [], [], []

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
                        ports.append(pair["port"])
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
                        # Preserve the actual source reducer's observed, refused,
                        # and pending -> closed native-only cases on this retained pair.
                        baseline = {"id": live.pid, "release": "observed", "callback": "returned",
                                    "selector": "ready", "empty_closes": 0, "close_pending": False}
                        if mode == "observed":
                            api.title_action_result.return_value = {
                                "observed": True, "selector_ready": True, "refused": False, "audit": baseline}
                        elif mode == "refused":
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
                        def renew(generation, timeout):
                            self.assertEqual((generation, timeout), (91, 1500))
                            self.assertEqual(self.closed, [])
                            self.assertIsNone(proc.poll())
                            self.assertIsNone(original_proc.poll())
                            port = pair["port"]
                            self.assertIsInstance(port, OwnedPort)
                            renewals.append(list(port.history))
                            if mode == "stale_right" and len(renewals) == 1:
                                proc.kill()
                                proc.wait(timeout=2)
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
                        partial(adapter._retained_port,Path(adapter.__file__),profile,adapter.ROOT,
                            port_tree=profile["right"]["fingerprint"],project=adapter.ROOT,
                            diagnostics=self.diag,progress=lambda _:None,pair=pair),
                        max_edges=1,max_depth=1,prepare_right_first=True,continuous=True)
                self.assertEqual(self.pids, [91])
                self.assertEqual(self.closed, [91])
                self.assertEqual((len(processes), len(original_processes)), (1, 1))
                self.assertIsNotNone(processes[0].poll())
                self.assertEqual(original_processes[0].poll(), 0)
                self.assertEqual(pair, {})
                self.assertEqual(len(ports), 1)
                no_dispatch = mode in ("refused", "before_unready", "stale_right")
                self.assertEqual(ports[0].history, [] if no_dispatch else ["free_play"])
                expected_renewals = ([] if mode == "refused" else [[]]
                                     if mode in ("before_unready", "stale_right", "bad_receipt")
                                     else [[], ["free_play"]])
                self.assertEqual(renewals, expected_renewals)
                self.assertEqual(report["status"], "not_run")
                if mode in ("refused", "left_cleanup", "right_cleanup", "stale_right", "bad_receipt"):
                    self.assertNotIn("semantic_observation", self.diag)
                    if mode in ("right_cleanup", "stale_right", "bad_receipt"):
                        self.assertFalse(ports[0]._closed)
                else:
                    self.assertEqual(report["results"][1]["first"], {"kind":"explore_action_receipt","side":"left"})
                    observed=self.diag["semantic_observation"]
                    self.assertEqual((observed["strict_comparison"],observed["render_comparison"]),("not_run","not_run"))
                    self.assertIs(observed["original"]["host_attributed"],False)
                    self.assertEqual(observed["lifecycle"],"retained_pair")
                    if mode in ("same", "wrong_story", "observed"):
                        self.assertEqual(observed["status"], "different_semantic_destination" if mode=="wrong_story"
                                         else "same_semantic_destination")
                        self.assertIs(observed["original"]["selector_revalidated"],True)
                        self.assertEqual(observed["original"]["native_observation"],
                            "closed_native_release_callback" if mode=="observed" else "same_empty_pump_callback")
                    else:
                        self.assertEqual(observed["status"],"original_unverified")
                        self.assertIs(observed["original"]["selector_revalidated"],False)
                        self.assertEqual("port" in observed,mode=="after_unready")
                self.assertEqual(adapter.smoke_exit(report,self.diag),3 if mode=="observed" else 2)

    def test_retained_natural_continues_actual_generated_owned_pair_twice_then_seals(self):
        # The ordinary existing OwnedPort child protocol is real here. The
        # original process is a generated sentinel; its native producer is
        # independently tested in the JS memory fixtures, not run on stock.
        import sys
        from time import monotonic, perf_counter_ns, sleep
        from dataclasses import replace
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
        if mode=="right_refused":
            send("refused",step,phase="port_dispatch")
            sys.exit(2)
        if mode=="right_timeout":
            time.sleep(10)  # The host's existing bounded receive must retire this child.
        if mode not in ("score_diff","right_unobserved","right_trace_missing"):
            send("rhythm_natural_window",step,phase="open")
            if mode=="parallel":
                # A real child received P. It cannot produce its final reply
                # until the independent original perform has been consumed.
                directory=pathlib.Path(os.environ["TEMP"])
                (directory/"play-started").touch()
                end=time.monotonic()+2
                while not (directory/"source-read").exists() and time.monotonic()<end:
                    time.sleep(.001)
                if not (directory/"source-read").exists(): sys.exit(7)
            else:
                time.sleep(.20)
            send("rhythm_natural_window",step,phase="closed")
        send("action",step,accepted="play",state={"scene":"rhythm_ready","selection":"SR01"},
             enabled=[],post_action=json.loads(sidecar))
    else: sys.exit(2)
"""
        actual_popen = subprocess.Popen
        config = json.loads(PROFILE.read_text(encoding="utf-8"))["observer"]
        miss = {"trigger":"timeout","tier":0,"score_before":0,"score_after":0,"motion":"unresolved"}

        for mode in ("same","parallel","no_overlap","score_diff","right_unobserved","right_trace_missing","right_short",
                     "left_gap","left_incomplete","left_optics_missing","left_duplicate",
                     "wrong_chart","no_play","tap_refused","wrong_worker","left_timeout",
                     "right_stale","right_refused","right_timeout","cleanup"):
            with self.subTest(mode=mode):
                self.diag.clear(); self.pids.clear(); self.apis.clear(); self.closed.clear()
                profile=adapter.title_profile("1"*40)
                pair, right_children, original_children, ports, actions = {},[],[],[],[]
                submitted, child_temporaries, native_reads = [],[],[]
                class Optics:
                    def displacement(self, *_): return None if mode == "left_optics_missing" else 0  # generated pixels only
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
                    if mode == "left_incomplete":
                        records.pop()  # no final window-end marker
                    if mode == "left_gap":
                        records = records[:2] + [{"kind":"capture_gap", "t_us":records[1]["t_us"]}]
                    for row in records:
                        r={k:v for k,v in row.items() if k!="note_dy"}
                        frame=r["kind"]=="frame"
                        payload={"schema":1,"event":"hy.canvas.record","record":r,
                                 "layout":"rgb565le" if frame else None}
                        if frame: payload["pcm_cursor"]=r["seq"]
                        natural._receive({"type":"send","payload":payload},bytes(ROI_PIXELS*2) if frame else None)
                    wire("hy.rhythm.judgment",miss)
                    if mode == "left_duplicate":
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
                    if mode=="tap_refused":
                        actions.append("original_tap_refused")
                        return "native_input_up_unverified"
                    actions.append("original_play")
                    if mode not in ("parallel","left_timeout"):
                        wire("hy.rhythm.perform",{"selection":"SR01","phase":3,
                                                  "worker":18 if mode=="wrong_worker" else 17})
                    if mode=="right_stale":
                        ports[0].enabled=()  # expired parked right offer, before any Play
                        feed_natural()

                header, trace=build("godot",natural=True,shift=8000000,
                                    followup=100 if mode=="right_short" else 225)
                rhs={"status":"observed","receipt":dict(miss,tier=1,score_after=8) if mode=="score_diff" else miss,
                     "trace":None if mode in ("score_diff","right_trace_missing") else {**header,"records":trace}}
                if mode=="right_unobserved":
                    rhs={"status":"not_run","reason":"playback"}
                def launch(argv,**kw):
                    self.assertIn("--headless",argv)
                    nonce=argv[argv.index("--hy-pointer-rhythm-natural-diagnostic-v1")+1]
                    child_temporaries.append(Path(kw["env"]["TEMP"]))
                    proc=actual_popen([sys.executable,"-u","-c",child,nonce,mode,json.dumps(rhs)],**kw)
                    right_children.append(proc)
                    return proc

                @contextmanager
                def right_factory(godot,prof,game,*,port_tree,project,progress,**opts):
                    self.assertEqual(opts,{"diagnostic":True,"rhythm_entry":True,"natural_window":True})
                    # Real production scoped right factory, marker reader,
                    # receipt validator, EOF and save validation. Only the
                    # external Godot child is a generated protocol control.
                    with hy_port.start_hy_authored_pointer_port(godot,prof,game,port_tree=port_tree,
                            project=project,progress=progress,**opts) as port:
                        ports.append(port)
                        if mode=="right_timeout":
                            # Local generated-only deadline control, not a production setting.
                            port._action_window=replace(port._action_window,receive_seconds=.1)
                        original_act=port.act

                        @contextmanager
                        def joined(name, *,on_submitted=None):
                            if name != "play":
                                with original_act(name,on_submitted=on_submitted) as rows:
                                    yield rows
                                return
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
                            def after_write():
                                self.assertEqual(port.history,["free_play","play"])
                                self.assertIsNotNone(port._reply_deadline)
                                self.assertIsNone(port._action_window_value)
                                self.assertTrue(port.broken)
                                submitted.append(True)
                                if mode=="parallel":
                                    marker=child_temporaries[0]/"play-started"
                                    end=monotonic()+2
                                    while not marker.exists() and monotonic()<end:
                                        sleep(.001)
                                    self.assertTrue(marker.exists())  # actual child's receipt of P
                                    self.assertIsNone(right_children[0].poll())
                                    self.assertIsNone(original_children[0].poll())
                                    wire("hy.rhythm.perform",{"selection":"SR01","phase":3,"worker":17})
                                self.assertTrue(callable(on_submitted))
                                on_submitted()
                                native_reads.append(natural.perform_ns is not None)
                                if mode=="parallel":
                                    self.assertIsNotNone(natural.perform_ns)
                                    feed_natural()
                                    # The child is still blocked until this actual callback consumed
                                    # the source phase3, not a hypothetical future action.
                                    (child_temporaries[0]/"source-read").touch()
                                elif mode in ("right_refused","right_timeout"):
                                    feed_natural()
                            try:
                                with original_act(name,on_submitted=after_write) as rows:
                                    if mode not in ("same","cleanup","parallel","wrong_worker","left_timeout"):
                                        feed_natural()
                                    if worker is not None:
                                        worker.join(timeout=2)
                                        self.assertEqual(received,[True])
                                    yield rows
                            finally:
                                if worker is not None: worker.join(timeout=2)
                        port.act=joined
                        yield port

                def source_clock():
                    if mode=="left_timeout" and natural.armed_ns is not None and submitted:
                        # Reproducible expiration of the actual existing 32s window.
                        return natural.armed_ns+33_000_000_000
                    return perf_counter_ns()

                with patch.object(adapter,"verified_runtime",return_value=(None,)*4), \
                     patch.object(adapter,"owned_hy_child",side_effect=source), \
                     patch.object(adapter,"observe_owned_window",return_value="foreground_expected"), \
                     patch.object(adapter,"run_title_action",side_effect=original_title), \
                     patch.object(natural_host,"foreground_owned_client",return_value=99), \
                     patch.object(natural_host,"monotonic_ns",return_value=1_000_000_000), \
                     patch.object(natural_host,"perf_counter_ns",side_effect=source_clock), \
                     patch("time.monotonic_ns",return_value=1_000_000_000), \
                     patch.object(natural_host,"tap_owned_client",side_effect=tap), \
                     patch.object(adapter,"start_hy_authored_pointer_port",side_effect=right_factory), \
                     patch.object(subprocess,"Popen",side_effect=launch):
                    report=explore(profile,partial(adapter.start_hy_original_title,"staged",profile,self.diag,lambda _:None,
                        natural=natural,semantic_followup=partial(adapter._retained_followup,profile,self.diag,pair,
                                                                  lambda _:None,natural=natural)),
                        partial(adapter._retained_port,Path(adapter.__file__),profile,adapter.ROOT,
                            port_tree=profile["right"]["fingerprint"],project=adapter.ROOT,
                            diagnostics=self.diag,progress=lambda _:None,pair=pair,natural=natural),
                        max_edges=1,max_depth=1,prepare_right_first=True,continuous=True)
                self.assertEqual(report["status"],"not_run")
                self.assertEqual((len(right_children),len(original_children)),(1,1))
                self.assertEqual(original_children[0].poll(),0)
                self.assertIsNotNone(right_children[0].poll())
                self.assertEqual(pair,{})
                self.assertFalse(ports[0].receiver.is_alive())
                self.assertFalse(child_temporaries[0].exists())
                if mode in ("cleanup","right_refused","right_timeout"):
                    self.assertNotIn("rhythm_observation",self.diag)
                    self.assertFalse(ports[0]._closed)
                    self.assertEqual(actions,["original_play","port_play"])
                    self.assertEqual(submitted,[True])
                    self.assertEqual(native_reads,[True])
                    self.assertTrue(natural.closed and natural.complete)
                    continue
                observation=self.diag["rhythm_observation"]
                self.assertEqual(observation["strict_comparison"],"not_run")
                self.assertNotIn('"records"',json.dumps(observation))
                self.assertTrue(ports[0]._closed)
                if mode in ("wrong_chart","no_play","tap_refused","right_stale"):
                    self.assertEqual(ports[0].history,["free_play"])
                    self.assertEqual(actions,["original_tap_refused"] if mode=="tap_refused" else
                                     ["original_play"] if mode=="right_stale" else [])
                    self.assertEqual(submitted,[])
                    self.assertEqual(native_reads,[])
                    self.assertEqual(observation["judgment_comparison"],"not_run")
                    self.assertEqual(observation["render_comparison"],"not_run")
                    if mode=="right_stale":
                        self.assertTrue(observation["original"]["phase3_returned"])
                        self.assertTrue(observation["original"]["pointer_pair_submitted"])
                        self.assertEqual(observation["status"],"port_unverified")
                        self.assertNotIn("request_submitted",observation["port"])
                        self.assertEqual(observation["capture_validity"]["original"]["status"],"validated_trace")
                    else:
                        self.assertNotIn("pointer_pair_submitted",observation.get("original",{}))
                else:
                    self.assertEqual(ports[0].history,["free_play","play"])
                    self.assertEqual(actions,["original_play","port_play"])
                    self.assertEqual(submitted,[True])
                    self.assertTrue(observation["original"]["pointer_pair_submitted"])
                    self.assertTrue(observation["port"]["request_submitted"])
                    self.assertEqual(native_reads,[mode not in ("wrong_worker","left_timeout")])
                    if mode in ("wrong_worker","left_timeout"):
                        self.assertEqual(observation["status"],"original_unverified")
                        self.assertNotIn("phase3_returned",observation["original"])
                        self.assertNotIn("natural_judgment",observation["original"])
                        self.assertTrue(observation["port"]["action_accepted"])
                        self.assertEqual(observation["capture_validity"]["original"],
                                         {"status":"unknown","reason":"native_receipt_unverified"})
                        self.assertEqual(observation["capture_validity"]["godot"]["status"],"validated_trace")
                        self.assertNotIn("natural_canvas",observation)
                        self.assertEqual(observation["judgment_comparison"],"not_run")
                        self.assertEqual(observation["render_comparison"],"not_run")
                        continue
                    self.assertEqual(observation["status"],"original_unverified" if mode=="left_duplicate"
                                     else "same_semantic_destination")
                    self.assertIs(observation["original"]["host_attributed"],False)
                    validity=observation["capture_validity"]
                    self.assertEqual(set(validity),{"original","godot"})
                    def field_names(value):
                        return ({*value, *(name for child in value.values() for name in field_names(child))}
                                if type(value) is dict else set())
                    for forbidden in ("host_window", "t_us", "note_dy", "score_delta", "pcm_cursor", "window_end"):
                        self.assertNotIn(forbidden,field_names(validity))
                    coverage={"frames_before_judgment":2,"frames_at_or_after_judgment":8,
                        "identified_before_judgment":2,"identified_at_or_after_judgment":8,
                        "last_pre_to_judgment_us":15000,"judgment_to_first_post_us":10000,
                        "judgment_to_last_post_us":185000,"judgment_to_window_end_us":186000,"max_gap_us":25000}
                    flat={"status":"validated_trace","frames":10,"identified_frames":10,
                          "motion":"observed_flat","issues":[],"coverage":coverage}
                    if mode=="left_gap":
                        self.assertEqual(validity["original"],{"status":"unknown","reason":"canvas_gap",
                            "collector":{"state":"canvas_gap","handoffs":2,"fresh_crops":2,"identified_frames":2}})
                    elif mode=="left_incomplete":
                        self.assertEqual(validity["original"],{"status":"unknown","reason":"incomplete",
                            "collector":{"state":"incomplete","handoffs":10,"fresh_crops":10,"identified_frames":10}})
                    elif mode=="left_duplicate":
                        self.assertEqual(validity["original"],{"status":"unknown","reason":"native_receipt_unverified"})
                        self.assertEqual(validity["godot"],flat)
                        self.assertEqual(observation["judgment_comparison"],"not_run")
                        self.assertEqual(observation["render_comparison"],"not_run")
                        self.assertNotIn("natural_judgment",observation["original"])
                        continue
                    else:
                        ident=0 if mode=="left_optics_missing" else 10
                        expected={**flat,"identified_frames":ident,
                            "coverage":{**coverage,"judgment_to_window_end_us":185000,
                                "identified_before_judgment":2 if ident else 0,
                                "identified_at_or_after_judgment":8 if ident else 0},
                            "collector":{"state":"complete","handoffs":10,"fresh_crops":10,"identified_frames":ident}}
                        if not ident:
                            expected.update(motion="inconclusive",issues=["baseline_note_unverified"])
                        self.assertEqual(validity["original"],expected)
                    if mode=="right_unobserved":
                        self.assertEqual(validity["godot"],{"status":"unknown","reason":"playback"})
                        self.assertEqual(observation["port"]["natural_window"], rhs)
                        self.assertNotIn("natural_judgment", observation["port"])
                        self.assertEqual(observation["judgment_comparison"], "not_run")
                        self.assertEqual(observation["render_comparison"], "not_run")
                        self.assertNotIn("natural_canvas",observation)
                        continue
                    if mode in ("score_diff","right_trace_missing"):
                        self.assertEqual(validity["godot"],{"status":"unknown","reason":"trace_unavailable"})
                    elif mode=="right_short":
                        self.assertEqual(validity["godot"],{**flat,"frames":5,"identified_frames":5,
                            "coverage":{**coverage,"frames_at_or_after_judgment":3,
                                "identified_at_or_after_judgment":3,"judgment_to_last_post_us":60000,
                                "judgment_to_window_end_us":61000},
                            "motion":"inconclusive","issues":["flat_followup_short"]})
                    else:
                        self.assertEqual(validity["godot"],flat)
                    self.assertEqual(observation["judgment_comparison"],"diff" if mode=="score_diff" else "pass")
                    if mode in ("left_gap","left_incomplete","score_diff","right_trace_missing"):
                        self.assertNotIn("natural_canvas",observation)
                    if mode=="same":
                        self.assertGreater(observation["natural_canvas"]["host_receipt_overlap_us"],0)
                        timing=observation["natural_canvas"]["host_receipt_timing"]
                        self.assertEqual((timing["basis"],timing["relation"],timing["disjoint_gap_us"]),
                                         ("host_receipt_envelope","overlap",0))
                        self.assertEqual(observation["render_comparison"],"no_resolved_difference_observed")
                    elif mode=="parallel":
                        overlap=observation["natural_canvas"]["host_receipt_overlap_us"]
                        self.assertEqual(observation["render_comparison"],"no_resolved_difference_observed" if overlap else "not_run")
                    else:
                        self.assertEqual(observation["render_comparison"],"not_run")
                    if mode=="no_overlap":
                        self.assertEqual(observation["natural_canvas"]["host_receipt_overlap_us"],0)
                        timing=observation["natural_canvas"]["host_receipt_timing"]
                        self.assertEqual(timing["relation"],"disjoint")
                        self.assertLessEqual(timing["godot_minus_original_open_us"],0)
                        self.assertNotIn("t_us",field_names(timing))

    def test_closed_natural_refusal_exports_only_admitted_scalar_reason(self):
        miss = {"trigger":"timeout", "tier":0, "score_before":0, "score_after":0, "motion":"unresolved"}
        source = SimpleNamespace(sealed_result=lambda: {"receipt": miss})
        for sidecar, expected in (
                *[({"status": "not_run", "reason": reason}, {"status": "not_run", "reason": reason})
                  for reason in adapter._HY_NATURAL_WINDOW_REFUSALS],
                ({"status": "not_run", "reason": "/private/playback"}, None),
                ({"status": "not_run", "reason": "playback", "raw": "/private"}, None),
                ({"status": "not_run", "reason": ["playback"]}, None),
                ({"status":"observed", "receipt":miss, "trace":None, "raw":"/private"}, None),
                ({"status":"observed", "receipt":{**miss,"score_after":"/private"}, "trace":None}, None),
                ("invalid", None)):
            with self.subTest(sidecar=sidecar):
                result = {"status": "same_semantic_destination", "judgment_comparison": "not_run",
                          "render_comparison": "not_run", "original": {"phase3_returned": True},
                          "port": {"action_accepted": True}}
                sealed = adapter._seal_natural_observation(
                    result, source, SimpleNamespace(closed_action_window=sidecar))
                self.assertEqual(sealed["port"].get("natural_window"), expected)
                self.assertEqual(sealed["capture_validity"]["godot"],{"status":"unknown",
                    "reason":expected["reason"] if expected else "window_unavailable"})
                self.assertEqual(sealed["original"]["natural_judgment"], miss)
                self.assertNotIn("natural_judgment",sealed["port"])
                self.assertEqual(sealed["judgment_comparison"], "not_run")
                self.assertEqual(sealed["render_comparison"], "not_run")
                self.assertNotIn("/private", json.dumps(sealed))

    def test_capture_validity_refuses_malformed_scope_and_counts(self):
        from test_compare_hy_first_l_frames import build
        header, rows = build("original", natural=True)
        packet = {**header,"records":rows}
        summary = {"state":"complete","handoffs":10,"fresh_crops":10,
                   "identified_frames":10,"note":"identified"}
        unknown = {"status":"unknown","reason":"trace_unverified"}
        for broken in ({**packet,"source":"godot"}, {**packet,"clock":"utc_ms"}, {**packet,"records":"private"},
                       {**packet,"records":[*rows,{"private":"secret"}]},
                       {**packet,"records":[{**row,"note_dy":True} if row.get("seq")==1 else row for row in rows]}):
            self.assertEqual(adapter._capture_validity(broken,"original",0,summary),unknown)
        self.assertEqual(adapter._capture_validity(packet,"original",8,summary),unknown)
        self.assertEqual(adapter._capture_validity(packet,"original",0,{**summary,"handoffs":11}),unknown)
        for broken in ({**summary,"state":"/private/path"},{**summary,"fresh_crops":True},
                       {**summary,"handoffs":257},{**summary,"note":"unidentified"}, {**summary,"raw":"secret"}):
            self.assertEqual(adapter._capture_validity(packet,"original",0,broken),
                             {"status":"unknown","reason":"collector_unverified"})
        self.assertEqual(adapter._capture_validity(packet,"godot",0),unknown)
        header, rows = build("godot", natural=True, score=8)
        self.assertEqual(adapter._capture_validity({**header,"records":rows},"godot",8),
            {"status":"validated_trace","frames":10,"identified_frames":10,"motion":"inconclusive",
             "issues":["input_anchor_missing"],"coverage":{"frames_before_judgment":2,
                "frames_at_or_after_judgment":8,"identified_before_judgment":2,"identified_at_or_after_judgment":8,
                "last_pre_to_judgment_us":15000,"judgment_to_first_post_us":10000,
                "judgment_to_last_post_us":185000,"judgment_to_window_end_us":186000,"max_gap_us":None}})

    def test_original_optics_explains_unidentified_real_crops_without_inventing_absence(self):
        from native.hy_sr_canvas import CanvasCollector
        from test_hy_first_l_optics import LETTER, STEM, canvas, models, sample
        from test_hy_sr_canvas import anchor, message

        c = CanvasCollector(models(), optics_diagnostics=True, defer_optics=True)
        def frame(seq, t, x=None, draw=False):
            layout = "bgr24" if x is not None else None
            msg = message("frame", t, layout, seq=seq)
            if x is not None:
                msg["payload"]["pcm_cursor"] = sample(x)
            c.accept(msg, None if layout is None else canvas(layout, [(x, 0, LETTER, STEM)] if draw else []))

        frame(0, 60_000, 246, draw=True)
        frame(1, 100_000, 223)
        c.accept(anchor("judgment", 120_000, score_delta=0), None)
        frame(2, 140_000, 211)  # In the conservative clef overlap envelope; no proof of occlusion.
        frame(3, 180_000, 189)  # Outside the aperture, not a vanished note.
        frame(4, 220_000)
        c.accept(anchor("window_end", 220_000), None)

        packet = c.packet()
        optics = c.optics_diagnostic()
        self.assertIsNotNone(optics)
        got = adapter._capture_validity(packet, "original", 0, c.summary(), optics=optics)
        self.assertEqual(got["motion"], "inconclusive")
        self.assertEqual(got["issues"], ["baseline_note_unverified"])
        self.assertEqual(got["optics"], {"last_pre": "unmatched_clef_envelope", "post": {
            "unmatched_clef_envelope": 1, "left_of_aperture": 1, "no_crop": 1}})
        self.assertEqual(got["identified_frames"], 1)
        for bad in (
                {**optics, "raw": "private"}, {**optics, "last_pre": "matched_zero"},
                {**optics, "post_total": 4}, {**optics, "post": {"despawn": 3}},
                {**optics, "post": {"matched_zero": 3}}, {**optics, "post": {"no_crop": 3}},
                {**optics, "post": {"no_crop": True, "left_of_aperture": 2}}):
            with self.subTest(bad=bad):
                refused = adapter._capture_validity(packet, "original", 0, c.summary(), optics=bad)
                self.assertEqual(refused, {k: v for k, v in got.items() if k != "optics"})

    def test_capture_coverage_missing_baseline_or_post_remains_inconclusive(self):
        from test_compare_hy_first_l_frames import build
        header, rows=build("godot",natural=True)
        for side in ("pre","post"):
            with self.subTest(side=side):
                selected=[r for r in rows if r["kind"]!="frame" or (r["t_us"]<40000)==(side=="pre")]
                for i,row in enumerate(r for r in selected if r["kind"]=="frame"):
                    row["seq"]=i
                checked=adapter._capture_validity({**header,"records":selected},"godot",0)
                self.assertEqual(checked["motion"],"inconclusive")
                coverage=checked["coverage"]
                if side=="pre":
                    self.assertEqual(checked["issues"],["temporal_coverage_missing"])
                    self.assertEqual(coverage["frames_at_or_after_judgment"],0)
                    self.assertIsNone(coverage["judgment_to_first_post_us"])
                    self.assertIsNone(coverage["judgment_to_last_post_us"])
                else:
                    self.assertEqual(checked["issues"],["baseline_frame_missing"])
                    self.assertEqual(coverage["frames_before_judgment"],0)
                    self.assertIsNone(coverage["last_pre_to_judgment_us"])
                    self.assertIsNone(coverage["max_gap_us"])

    def test_host_receipt_envelopes_are_relative_and_refuse_missing_or_foreign_bounds(self):
        base={"basis":"host_receipt_envelope","original_span_us":200,"godot_span_us":250}
        self.assertEqual(adapter._host_receipt_timing((100000,300000),(250000,500000)),(50,
            {**base,"relation":"overlap","godot_minus_original_open_us":150,
             "godot_minus_original_close_us":200,"disjoint_gap_us":0}))
        self.assertEqual(adapter._host_receipt_timing((100000,300000),(400000,650000)),(0,
            {**base,"relation":"disjoint","godot_minus_original_open_us":300,
             "godot_minus_original_close_us":350,"disjoint_gap_us":100}))
        self.assertEqual(adapter._host_receipt_timing((400000,600000),(100000,350000)),(0,
            {**base,"relation":"disjoint","godot_minus_original_open_us":-300,
             "godot_minus_original_close_us":-250,"disjoint_gap_us":50}))
        self.assertEqual(adapter._host_receipt_timing((100000,300000),(300000,550000)),(0,
            {**base,"relation":"touching","godot_minus_original_open_us":200,
             "godot_minus_original_close_us":250,"disjoint_gap_us":0}))
        overlap,timing=adapter._host_receipt_timing((100000,200001),(200000,300000))
        self.assertEqual(overlap,0)  # Existing integer-us gate is unchanged, even with 1ns intersection.
        self.assertEqual((timing["relation"],timing["disjoint_gap_us"]),("overlap",0))
        for bad in (None,[100000,300000],("monotonic_us",100000,300000),(True,300000),
                    (-1,300000),(300000,100000),(100000,100000),(100000,300000.0)):
            self.assertEqual(adapter._host_receipt_timing(bad,(250000,500000)),(None,None))
            self.assertEqual(adapter._host_receipt_timing((100000,300000),bad),(None,None))

    def test_unpaired_or_wrong_clock_capture_never_claims_timing(self):
        from test_compare_hy_first_l_frames import build
        miss={"trigger":"timeout","tier":0,"score_before":0,"score_after":0,"motion":"unresolved"}
        left_header,left_rows=build("original",natural=True)
        right_header,right_rows=build("godot",natural=True)
        summary={"state":"complete","handoffs":10,"fresh_crops":10,"identified_frames":10,"note":"identified"}
        for mode in ("left_window_missing","right_window_missing","right_bad_clock"):
            with self.subTest(mode=mode):
                left={"receipt":miss,"trace":{**left_header,"records":left_rows},"canvas_summary":summary,
                      "host_window":None if mode=="left_window_missing" else (100000,300000)}
                right={"status":"observed","receipt":miss,"trace":{**right_header,"records":right_rows}}
                if mode=="right_bad_clock":
                    right["trace"]["clock"]="foreign_clock"
                observed=adapter._seal_natural_observation(
                    {"status":"same_semantic_destination","judgment_comparison":"not_run","render_comparison":"not_run",
                     "original":{"phase3_returned":True},"port":{"action_accepted":True}},
                    SimpleNamespace(sealed_result=lambda:left),SimpleNamespace(closed_action_window=right,
                        closed_natural_host_window=None if mode=="right_window_missing" else (250000,500000)))
                self.assertEqual(observed["capture_validity"]["original"]["status"],"validated_trace")
                self.assertEqual(observed["judgment_comparison"],"pass")
                self.assertEqual(observed["render_comparison"],"not_run")
                if mode=="right_bad_clock":
                    self.assertNotIn("natural_canvas",observed)
                    self.assertEqual(observed["capture_validity"]["godot"],{"status":"unknown","reason":"trace_unverified"})
                else:
                    self.assertIsNone(observed["natural_canvas"]["host_receipt_overlap_us"])
                    self.assertNotIn("host_receipt_timing",observed["natural_canvas"])
                    self.assertEqual(observed["capture_validity"]["godot"]["status"],"validated_trace")

    def test_semantic_followup_never_reuses_old_observation(self):
        # Even a structurally valid prior native observation must not launch
        # a port action in a new pair that has emitted no new source action.
        old = {"status": "native_observed", "action": "free_play", "selector_ready": True,
               "host_attributed": False, "pointer_audit": {"native": {
                   "status": "selector_ready", "release": "observed", "callback": "returned",
                   "selector": "ready", "empty_closes": 0, "close_pending": False}}}
        self.diag.update(action=old, owned_close_completed=True, title_candidates=["start", "free_play"])
        self.diag.update(semantic_observation=old, rhythm_observation=old)
        pair = {"advisory": old, "rhythm": old}
        right = RightTitle(self.profile, ["start", "free_play"])
        @contextmanager
        def factory(*args, **kwargs):
            yield right
        with patch.object(adapter, "start_hy_authored_pointer_port", side_effect=factory):
            with adapter._retained_port(Path(adapter.__file__), self.profile, adapter.ROOT,
                    port_tree=self.profile["right"]["fingerprint"], project=adapter.ROOT,
                    diagnostics=self.diag, progress=lambda _: None, pair=pair):
                self.assertEqual(adapter._native_semantic_destination(old), "closed_native_release_callback")
        right.never_send.assert_not_called()
        self.assertNotIn("semantic_observation", self.diag)
        self.assertNotIn("rhythm_observation", self.diag)
        self.assertEqual(pair, {})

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
        self.assertEqual(result["results"][1]["first"], {"kind": "action_catalog_incomplete", "side": "right"})
        self.assertIsNone(self.diag["action"])
        self.assertEqual(adapter.smoke_exit(result, self.diag), 2)

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"),
                         "opt-in live generated Godot title")
    def test_partial_native_root_does_not_dispatch_or_label_new_live_port_album(self):
        from test_compare import _stage_hy_fixture

        self.godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        ports = []
        native_observation = {"status": "native_observed", "action": "free_play",
                              "host_attributed": False, "selector_ready": True}
        with _stage_hy_fixture(self, album="open") as (project, game):
            @contextmanager
            def right():
                with hy_port.start_hy_authored_pointer_port(
                        self.godot, self.profile, game, project=project,
                        port_tree=self.profile["right"]["fingerprint"],
                        diagnostic=True, album_entry=True) as port:
                    ports.append(port)
                    self.assertIn("album", port.observe()["enabled"])
                    self.assertFalse(port.observe()["catalog_complete"])
                    yield port

            with patch.object(adapter, "verified_runtime", return_value=(object(), ".", "SR.exe", ())), \
                    patch.object(adapter, "owned_hy_child", side_effect=self.owned), \
                    patch.object(adapter, "run_title_action", return_value=(native_observation, None)) as source:
                result = explore(self.profile, lambda: adapter.start_hy_original_title(
                    "staged", self.profile, self.diag, lambda _: None), right,
                    max_edges=1, max_depth=1, report_extra_actions=True,
                    prepare_right_first=True, continuous=True)
            source.assert_called_once()
            self.assertEqual(source.call_args.args[2], "free_play")

        self.assertEqual(self.pids, [91])
        self.assertEqual(self.closed, [91])
        self.assertEqual(len(ports), 1)
        self.assertEqual(ports[0].history, [])
        self.assertEqual(ports[0].proc.returncode, 0)
        self.assertEqual(result["status"], "not_run", result)
        self.assertEqual(result["results"][0]["first"], {"kind": "action_catalog_incomplete", "side": "left"})
        self.assertEqual(len(result["results"]), 2, result)
        self.assertEqual(result["results"][1]["path"], ("free_play",))
        self.assertEqual(result["results"][1]["first"], {"kind": "explore_action_receipt", "side": "left"})
        self.assertIn({"at": (), "kind": "unsupported_action", "count": 1}, result["frontier"])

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
                    self.assertEqual(result["results"][1]["first"], {"kind": "explore_view", "side": "left", "replay_at": ()})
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


class HyMotionAdmissionReceiptTests(unittest.TestCase):
    def test_optional_install_outcome_is_actual_bounded_and_does_not_change_admission(self):
        import capture_hy_inline as capture
        cwd = Path("/fixture")
        exe = cwd / "SR.exe"
        device = Mock()
        child = Mock()
        device.attach.return_value = child
        child.is_detached = False
        script = child.create_script.return_value
        script.exports_sync.install_controls.return_value = True
        diagnostic, exposed = {}, []
        with patch.object(adapter, "verified_runtime", return_value=(device, cwd, exe, RuntimeError)), \
                patch.object(capture, "verified_game", return_value=(cwd, exe)), \
                patch.object(adapter, "OriginalControlCatalog") as catalog:
            for available in (True, False, False):
                script.exports_sync.enable_control_motion.return_value = available
                profile = adapter.title_profile("1"*40, control_identity=True, logical_motion=True)
                with adapter.start_hy_original_control(cwd, profile, lambda _:None, diagnostic,
                        control_identity=True, logical_motion=True) as session:
                    self.assertIs(session, catalog.return_value)
                    exposed.append(getattr(catalog.call_args.args[0], "logical_motion_available", None))
            self.assertEqual(exposed, [True, False, False])
            self.assertEqual(diagnostic["motion_observer_install_outcomes"],
                             {"available":1, "unavailable":2})
            self.assertEqual(script.exports_sync.enable_control_motion.call_count, 3)
            # An old profile cannot manufacture a new observation count.
            profile = adapter.title_profile("1"*40, control_identity=True)
            with adapter.start_hy_original_control(cwd, profile, lambda _:None, diagnostic,
                    control_identity=True):
                pass
            self.assertEqual(script.exports_sync.enable_control_motion.call_count, 3)
            self.assertEqual(diagnostic["motion_observer_install_outcomes"],
                             {"available":1, "unavailable":2})
            diagnostic["motion_observer_install_outcomes"]["available"] = 65535
            script.exports_sync.enable_control_motion.return_value = True
            profile = adapter.title_profile("1"*40, control_identity=True, logical_motion=True)
            with adapter.start_hy_original_control(cwd, profile, lambda _:None, diagnostic,
                    control_identity=True, logical_motion=True):
                pass
            self.assertEqual(diagnostic["motion_observer_install_outcomes"]["available"], 65535)
            # Each exact admitted child still resumes and closes normally.
            self.assertEqual((device.resume.call_count,device.kill.call_count,child.detach.call_count),(5,5,5))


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
            with self.subTest(phase=expected), tempfile.TemporaryDirectory() as outer:
                self.diagnostic.clear()
                temporary = tempfile.TemporaryDirectory(dir=outer)
                self.addCleanup(temporary.cleanup)
                wrapper = SimpleNamespace(name=temporary.name, cleanup=Mock(side_effect=temporary.cleanup))
                proc = Mock()
                proc.poll.return_value = proc.wait.return_value = 0
                def spawn(_argv, **options):
                    save = Path(options["env"]["URGAL_OWNED_EXPLORER_SAVE_DIR"])
                    (save / ("symphonic_rain-" + "0" * 32)).mkdir()
                    return proc
                with patch.object(owned_explorer_pipe, "TemporaryDirectory", return_value=wrapper), \
                        patch.object(owned_explorer_pipe.subprocess, "Popen", side_effect=spawn) as popen, \
                        patch.object(owned_explorer_pipe.OwnedPort, "_read_pipe", lambda _: None), \
                        patch.object(owned_explorer_pipe.OwnedPort, "_ready_reply") as offer, \
                        patch.object(owned_explorer_pipe.OwnedPort, "close") as close:
                    error = PermissionError("/private/message")
                    failure = {"port_spawn": popen, "port_offer": offer, "port_close": close,
                               "port_process_cleanup": proc.stdout.close, "port_temp_cleanup": wrapper.cleanup}
                    failure[expected].side_effect = error
                    with self.assertRaises(Refused), adapter._retained_port(
                            Path(adapter.__file__), self.profile, adapter.ROOT, port_tree=tree, project=adapter.ROOT,
                            diagnostics=self.diagnostic, progress=self.progress, pair={}):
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
            return b"HY_POINTER_CHANNEL_V1 " + json.dumps({"nonce": nonce, "step": 0, **fields}).encode() + b"\n"

        for failure in (None, "broken_x", "premature_exit", "forced_cleanup"):
            self.diagnostic.clear()
            self.progress.reset_mock()
            proc = Mock()
            output = Queue()
            output.put(row(kind="offer", state={"scene": "title"}, enabled=["start", "free_play"]))
            proc.poll.return_value = None
            proc.wait.return_value = 0 if failure is None else 2
            proc.stdout.readline.side_effect = lambda _: output.get(timeout=2)
            proc.stdin.write.return_value = len(nonce) + 4
            closed = [False]

            def finish():
                if closed[0]:
                    return
                closed[0] = True
                if failure is None:
                    output.put(row(kind="closed"))
                output.put(b"")
                proc.poll.return_value = proc.wait.return_value

            def kill():
                proc.poll.return_value = 2
                output.put(b"")

            proc.stdin.close.side_effect = finish
            proc.kill.side_effect = kill
            if failure in ("broken_x", "forced_cleanup"):
                proc.stdin.write.side_effect = BrokenPipeError("/private/pipe")
            if failure == "forced_cleanup":
                proc.stdout.close.side_effect = PermissionError("/private/cleanup")
            with self.subTest(failure=failure), \
                    patch.object(owned_explorer_pipe, "uuid4", return_value=SimpleNamespace(hex=nonce)), \
                    patch.object(owned_explorer_pipe.subprocess, "Popen", return_value=proc):
                report = explore(self.profile, reference, partial(
                    adapter._retained_port, Path(adapter.__file__), self.profile, adapter.ROOT,
                    port_tree=tree, project=adapter.ROOT, diagnostics=self.diagnostic, progress=self.progress, pair={}),
                    max_edges=1, max_depth=1, prepare_right_first=True, continuous=True)
            self.assertEqual(report["results"], [
                {"path": (), "status": "not_run", "first": {"kind": "explore_view"}}])
            proc.stdin.write.assert_called_once_with(nonce.encode() + b":0:X")
            if failure in ("broken_x", "forced_cleanup"):
                proc.kill.assert_called_once()
            else:
                proc.kill.assert_not_called()
            self.assertIn("port_abort_close", [call.args[0] for call in self.progress.call_args_list])
            if failure is None:
                self.assertEqual(self.diagnostic, {})
                self.assertIn("port_abort_closed", [call.args[0] for call in self.progress.call_args_list])
                self.assertEqual(proc.wait.call_count, 2)
            else:
                kind = "refused" if failure == "premature_exit" else "broken_pipe"
                note = self.diagnostic["port_abort_close_failure"]
                self.assertEqual((note["phase"], note["exception"]), ("port_abort_close", kind))
                if failure == "forced_cleanup":
                    self.assertEqual(self.diagnostic["port_failure"]["phase"], "port_process_cleanup")
                self.assertEqual(adapter.smoke_exit({"status": "diff"}, self.diagnostic), 2)
            self.assertNotIn("/private", json.dumps(self.diagnostic))


class HyExplorerBootstrapTests(unittest.TestCase):
    def outcome(self, *, invokes=(), explore=None, unlink=None, natural_reference=None, **options):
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
            return adapter.outcome(run / "game", godot, run, codec, root=root, natural_reference=natural_reference, **options)

    def test_expanded_config_audio_preserves_cold_pair_guard_and_independent_media_domains(self):
        ini=Mock()
        opened=[]
        def port_factory(*args,**kwargs):
            self.assertEqual(ini.ready.call_count,len(opened)+1)
            self.assertTrue(kwargs["audio_starts"])
            opened.append(kwargs)
            return "generated port factory"
        def compare(profile,left,right,**options):
            self.assertEqual(profile["events"],hy_port._HY_CONTROL_DRAG_AUDIO_EVENTS)
            self.assertIs(left.keywords["cold_ini"],ini)
            self.assertTrue(left.keywords["audio_starts"])
            self.assertTrue(left.keywords["opening_skip"])
            self.assertEqual(options["aligned_payload_keys"],{"hy.config.value":("phase","name"),
                                                            "hy.audio.started":("phase","channel")})
            self.assertEqual(options["optional_event_domains"],{"hy.audio.coverage":("hy.audio.started",)})
            self.assertEqual(options["ordered_event_domains"],("hy.audio.coverage",))
            self.assertEqual((options["max_edges"],options["max_depth"],options["time_budget_seconds"]),(64,8,1200))
            self.assertTrue(options["fair_branches"] and options["prepare_right_first"])
            # The existing guard is the only path to the fresh right factory.
            guard=right.args[0]
            self.assertEqual(guard(progress=lambda _:None),"generated port factory")
            ini.ready.side_effect=Refused("scope_unverified")
            with self.assertRaises(Refused):guard(progress=lambda _:None)
            self.assertEqual(len(opened),1)
            return {"status":"not_run","results":[]}
        with patch.object(adapter,"ColdReplayIni",return_value=ini), \
                patch.object(adapter,"start_hy_authored_control_identity_port",side_effect=port_factory):
            result,code=self.outcome(invokes=[(0,b"1"*40)]*4,explore=compare,
                control_identity=True,opening_skip=True,control_drag=True,audio_starts=True,expanded_exploration=True)
        self.assertNotIn("failure",result)
        self.assertEqual(code,2)
        self.assertEqual(len(opened),1)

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
                self.assertIs(kwargs["report_extra_actions"], True)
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


class GeneratedControlRPC:
    """Independent generated typed-control source; not a stock runtime."""
    def __init__(self, offers, *, fault=None):
        self.offers = offers
        self.state = ("title", "none")
        self.generation = 1
        self.armed = None
        self.clicked = None
        self.fault = fault
        self.clicks = []
        self.audio_packet = None

    def control_audio_result(self, generation, successor):
        return self.audio_packet

    def request_control_view(self, generation):
        if generation is not None and generation != self.generation:
            return False
        if generation is None:
            self.armed = self.clicked = None
        return True

    def control_view(self, diagnose=False):
        if self.state not in self.offers:
            return {"status": "unknown"}
        return {"generation": self.generation, "catalog_complete": False,
                "candidates": sorted(self.offers[self.state]),
                "state": dict(zip(("scene", "selection"), self.state))}

    def watch_control_click(self, generation, identity):
        if generation != self.generation or identity not in self.offers[self.state]:
            return False
        self.armed = (generation, identity)
        return True

    def control_point(self, generation, wait_ms=None):
        assert wait_ms is None or 1 <= wait_ms <= 1500
        # Runtime-provided candidate point deliberately differs per generation.
        return {"generation": generation, "point": [81 + generation, 44 + generation], "window": 99}

    def control_hit(self, generation, wait_ms=None):
        assert wait_ms is None or 1 <= wait_ms <= 1500
        return self.fault != "hit" and self.armed is not None and self.armed[0] == generation

    def control_click_result(self, diagnose=False):
        return self.clicked

    def tap(self, pid, *, size, point, expected_window, recheck, uncoalesced_move, before_press, before_release):
        assert pid == 91 and size == (640, 480) and point == (81 + self.generation, 44 + self.generation)
        assert expected_window == 99 and recheck and uncoalesced_move
        if not before_press() or not before_release():
            return "native_input_refused"
        generation, name = self.armed
        self.clicks.append(name)
        self.clicked = {"id": name if self.fault != "sender" else "ttitlemenu.btnstart", "generation": generation,
                        "status": "native_click_observed", "host_attributed": False, "successor": "unobserved"}
        if name in adapter._STORY_IDS and self.fault != "advance_callback_only":
            self.clicked.update(status="native_advance_observed", successor="observed")
        if self.fault == "receipt_generation":
            self.clicked["generation"] += 1
        self.state = self.offers[self.state][name] if self.fault != "unknown_successor" else ("unknown", "none")
        if self.fault != "stale_successor":
            self.generation += 1
        return None

    def live(self):
        return SimpleNamespace(pid=91, ui=SimpleNamespace(exports_sync=self), inbox=Queue(),
                               overflow=Event(), detached=Event())


class GeneratedDragRPC(GeneratedControlRPC):
    """Independent generated native action/value wire, not a stock run."""
    def __init__(self,values,ordinary=None):
        title,config=("title","none"),("config","none")
        self.values=values
        self.current={name: row["before"] for name,row in values.items()}
        self.ordinary=ordinary or {}
        self.stage=None
        super().__init__({title:{"ttitlemenu.btnconfig":config},
                          config:{**{name:config for name in values},**{name:config for name in self.ordinary},
                                  "tconfigmenu.btnexit":title}})

    def control_view(self,diagnose=False):
        view=super().control_view(diagnose)
        if self.state==("config","none"):
            if self.values:
                view["drags"]=sorted(self.values)
            view["config_values"]=[{"name": name, "value": self.current[name],
                "maximum":self.values[name]["maximum"], "inverse":self.values[name]["inverse"]}
                for name in sorted(self.values)]
        return view

    def control_point(self,generation,wait_ms=None):
        point=super().control_point(generation,wait_ms)
        if self.armed[1] in self.values:
            point["drag_point"]=[135+generation,44+generation]
        return point

    def control_drag_phase(self,generation,phase,wait_ms=None):
        return self.armed is not None and self.armed[0]==generation and self.stage==phase

    def tap(self,pid,*,size,point,expected_window,recheck,uncoalesced_move,before_press,before_release,
            drag_point=None,after_drag=None):
        generation,name=self.armed
        if name not in self.values:
            assert drag_point is None and after_drag is None
            result=super().tap(pid,size=size,point=point,expected_window=expected_window,recheck=recheck,
                               uncoalesced_move=uncoalesced_move,before_press=before_press,before_release=before_release)
            if result is None and name in self.ordinary:
                field,value=self.ordinary[name]
                self.current[field]=value
            return result
        assert pid==91 and size==(640,480) and expected_window==99 and recheck and uncoalesced_move
        assert point==(81+generation,44+generation) and drag_point==(135+generation,44+generation)
        if not before_press():
            return "native_input_refused"
        self.stage="pressed"
        if not before_release():
            return "native_input_refused"
        self.stage="moved"
        if not after_drag():
            return "native_input_refused"
        self.clicks.append(name)
        self.clicked={"id":name,"generation":generation,"status":"native_drag_observed","host_attributed":False,
                      "successor":"unobserved","values":{**self.values[name],"before":self.current[name]}}
        self.current[name]=self.values[name]["move"]
        self.stage=None
        self.generation+=1
        return None


class HyLiveControlAdmissionTests(unittest.TestCase):
    offers = {("title", "none"): {"ttitlemenu.btnalbum": ("album", "page_1"),
                                "ttitlemenu.btnfreeplay": ("song_select", "SR01"),
                                "ttitlemenu.newbutton": ("title", "none")},
              ("album", "page_1"): {"talbummenu.pagebtn2": ("album", "page_2")},
              ("album", "page_2"): {"talbummenu.exitbtn": ("title", "none")},
              ("song_select", "SR01"): {"tsongselectmenu.btnexit": ("title", "none")}}

    def setUp(self):
        self.profile = adapter.title_profile("1" * 40, control_catalog=True)

    @contextmanager
    def session(self, rpc, diagnostic=None):
        with patch.object(adapter, "foreground_owned_client", return_value=99), \
                patch.object(adapter, "tap_owned_client", side_effect=rpc.tap), \
                patch.object(adapter, "sleep", return_value=None):
            waiter = adapter.ClosedOfferWaiter()
            try:
                yield adapter.OriginalControlCatalog(rpc.live(), self.profile, waiter, diagnostic=diagnostic)
            finally:
                self.assertTrue(waiter.reap_after_close())

    def test_expanded_live_budget_is_opt_in_and_preserves_default(self):
        self.assertEqual(adapter._control_explore_budget(False), {"max_edges": 8, "max_depth": 3})
        self.assertEqual(adapter._control_explore_budget(True), {"max_edges": 64, "max_depth": 8,
                         "fair_branches": True, "time_budget_seconds": 1200})
        with self.assertRaises(Refused):
            adapter._control_explore_budget(1)

    def test_frontier_hints_are_only_expanded_priority_and_do_not_replace_budget(self):
        hints=(("open_a","inspect"),("open_b",))
        expected={**adapter._control_explore_budget(True),"frontier_hints":hints}
        self.assertEqual(adapter._control_explore_budget(True,hints),expected)
        for expanded, bad in ((False,hints),(True,[("open_a",)]),(True,(("bad/name",),)),
                              (True,(("same",),("same",))),(True,((False,),)),(True,((),))):
            with self.subTest(expanded=expanded,bad=bad), self.assertRaises(Refused):
                adapter._control_explore_budget(expanded,bad)

    def test_raw_profile_is_explicit_and_rejects_unmatched_adapter_or_media(self):
        raw = adapter.title_profile("1" * 40, control_identity=True)
        self.assertEqual(raw["left"], adapter.CONTROL_IDENTITY_LEFT)
        self.assertEqual(raw["right"]["adapter"], hy_port.HY_CONTROL_IDENTITY_ADAPTER)
        self.assertEqual(raw["events"], hy_port._HY_POINTER_EVENTS)
        for profile, mode in ((raw, False),
                              ({**raw, "right": {**raw["right"], "adapter": hy_port.HY_POINTER_ADAPTER}}, True),
                              ({**raw, "events": hy_port._HY_ACTION_EVENTS}, True)):
            with self.subTest(mode=mode), patch.object(adapter, "verified_runtime") as native:
                with self.assertRaises(Refused):
                    with adapter.start_hy_original_control("generated", profile, lambda _: None,
                                                           control_identity=mode):
                        self.fail("unmatched raw profile admitted")
                native.assert_not_called()

    def test_raw_audio_scope_is_explicit_and_fresh_native_receipt_only(self):
        self.profile=adapter.title_profile("1"*40,control_identity=True,audio_starts=True)
        self.assertEqual(self.profile["events"],hy_port._HY_AUDIO_START_EVENTS)
        self.assertEqual(self.profile["left"],adapter.CONTROL_IDENTITY_LEFT)
        with self.assertRaises(Refused): adapter.title_profile("1"*40,control_catalog=True,audio_starts=True)
        ordinary=adapter.title_profile("1"*40,control_identity=True)
        for profile,mode in ((self.profile,False),(ordinary,True)):
            with patch.object(adapter,"verified_runtime") as native, self.assertRaises(Refused):
                with adapter.start_hy_original_control("generated",profile,lambda _:None,
                        control_identity=True,audio_starts=mode): self.fail("wrong native media admission")
            native.assert_not_called()
        row={"channel":"ui_se","source":"syssefixture","phase":"before"}
        packet={"generation":1,"successor_generation":2,"status":"observed","starts":[row]}
        unknown={"generation":1,"successor_generation":2,"status":"unverified"}
        for variant in (packet,{**packet,"starts":[]},unknown,{**packet,"generation":9},
                        {**packet,"starts":[{**row,"source":"unsafe/path"}]},
                        {**unknown,"starts":[row]}, {"generation":1,"successor_generation":2,"status":"incomplete"}):
            with self.subTest(variant=variant):
                rpc=GeneratedControlRPC(self.offers);rpc.audio_packet=variant
                diag={}
                with self.session(rpc,diag) as left:
                    if variant in (packet,{**packet,"starts":[]},unknown):
                        with left.actions["ttitlemenu.btnalbum"]() as stream:
                            rows=read_trace(self.profile,"left",stream)
                        self.assertEqual([r["fields"] for r in rows[1:-2]],variant.get("starts",[]))
                        self.assertEqual(rows[-2], {"event":"hy.audio.coverage","t_us":0,
                                                    "fields":{"status":variant["status"]}})
                        self.assertEqual(diag["audio_windows_observed" if variant["status"]=="observed"
                                              else "audio_windows_unverified"],1)
                        self.assertFalse(left.spent)
                    else:
                        with self.assertRaisesRegex(Refused,"^explore_media_coverage$"), left.actions["ttitlemenu.btnalbum"]():
                            self.fail("Unknown native media became empty audio")
                        self.assertEqual(diag["audio_windows_incomplete"],1)
                        self.assertTrue(left.spent)

    def test_role_profile_requires_explicit_symbolic_scope_and_fresh_typed_receipts(self):
        for flags in ({"control_identity":True,"audio_roles":True},
                      {"control_catalog":True,"audio_starts":True,"audio_roles":True},
                      {"control_identity":True,"audio_starts":True,"audio_roles":1}):
            with self.subTest(flags=flags), self.assertRaises(Refused):
                adapter.title_profile("1"*40,**flags)
        self.profile=adapter.title_profile("1"*40,control_identity=True,audio_starts=True,audio_roles=True)
        old=adapter.title_profile("1"*40,control_identity=True,audio_starts=True)
        for profile,roles in ((self.profile,False),(old,True)):
            with patch.object(adapter,"verified_runtime") as native, self.assertRaises(Refused):
                with adapter.start_hy_original_control("generated",profile,lambda _:None,
                        control_identity=True,audio_starts=True,audio_roles=roles): self.fail("wrong role admission")
            native.assert_not_called()
            with patch.object(hy_port,"_prepared_authored_port") as port, self.assertRaises(Refused):
                hy_port.start_hy_authored_control_identity_port(None,profile,None,port_tree="1"*40,
                    dfm_source_sha="a"*64,audio_starts=True,audio_roles=roles)
            port.assert_not_called()
        starts=[{"channel":"voice","phase":"after"}]
        packet={"generation":1,"successor_generation":2,"status":"unverified",
                "roles":{"status":"observed","starts":starts}}
        variants=[packet,{**packet,"roles":{"status":"unverified"}},
                  {**packet,"successor_generation":3},{**packet,"roles":{"status":"observed","starts":[
                      {"channel":"voice","phase":"after","source":"unverified"}]}},
                  {key:value for key,value in packet.items() if key!="roles"}]
        for i,variant in enumerate(variants):
            with self.subTest(variant=i):
                rpc=GeneratedControlRPC(self.offers);rpc.audio_packet=variant;diag={}
                with self.session(rpc,diag) as left:
                    if i<2:
                        with left.actions["ttitlemenu.btnalbum"]() as stream:
                            rows=read_trace(self.profile,"left",stream)
                        self.assertEqual(rows[-2]["event"],"hy.audio.role_identity_coverage")
                        self.assertEqual(rows[-2]["fields"],{"status":"unverified"})
                        self.assertEqual(diag["role_windows_observed" if i==0 else "role_windows_unverified"],1)
                        self.assertFalse(left.spent)
                    else:
                        with self.assertRaisesRegex(Refused,"^explore_media_coverage$"), left.actions["ttitlemenu.btnalbum"]():
                            self.fail("Wrong role closure became observed silence")
                        self.assertTrue(left.spent)

    def test_current_bgm_profile_requires_independent_explicit_scope_and_same_generation(self):
        for flags in ({"control_identity":True,"audio_bgm_current":True},
                      {"control_catalog":True,"audio_starts":True,"audio_bgm_current":True},
                      {"control_identity":True,"audio_starts":True,"audio_bgm_current":1}):
            with self.subTest(flags=flags), self.assertRaises(Refused):
                adapter.title_profile("1"*40,**flags)
        self.profile=adapter.title_profile("1"*40,control_identity=True,audio_starts=True,audio_bgm_current=True)
        old=adapter.title_profile("1"*40,control_identity=True,audio_starts=True)
        self.assertTrue(self.profile["id"].endswith("_bgm_slot"))
        for drag in (False,True):
            for motion in (False,True):
                for roles in (False,True):
                    selected=adapter.title_profile("1"*40,control_identity=True,control_drag=drag,
                            audio_starts=True,logical_motion=motion,audio_roles=roles,audio_bgm_current=True)
                    self.assertTrue(selected["id"].endswith("_bgm_slot"))
                    self.assertLessEqual(len(selected["id"]),64)
        for profile,mode in ((self.profile,False),(old,True)):
            with patch.object(adapter,"verified_runtime") as native, self.assertRaises(Refused):
                with adapter.start_hy_original_control("generated",profile,lambda _:None,
                        control_identity=True,audio_starts=True,audio_bgm_current=mode): self.fail("wrong BGM admission")
            native.assert_not_called()
            with patch.object(hy_port,"_prepared_authored_port") as port, self.assertRaises(Refused):
                hy_port.start_hy_authored_control_identity_port(None,profile,None,port_tree="1"*40,
                    dfm_source_sha="a"*64,audio_starts=True,audio_bgm_current=mode)
            port.assert_not_called()
        base={"generation":1,"successor_generation":2,"status":"observed","starts":[]}
        for packet,expected in (({**base,"bgm_current":{"status":"observed","playing":True}},"playing"),
                                ({**base,"bgm_current":{"status":"unverified"}},None),
                                ({**base,"generation":9,"bgm_current":{"status":"observed","playing":True}},"refused"),
                                (base,"refused"),({**base,"bgm_current":{"status":"not_applicable"}},"refused")):
            rpc=GeneratedControlRPC(self.offers);rpc.audio_packet=packet;diag={}
            with self.session(rpc,diag) as left:
                if expected=="refused":
                    with self.assertRaisesRegex(Refused,"^explore_media_coverage$"), left.actions["ttitlemenu.btnalbum"]():
                        self.fail("Unclosed current slot became observed")
                else:
                    with left.actions["ttitlemenu.btnalbum"]() as stream:
                        rows=read_trace(self.profile,"left",stream)
                    self.assertEqual([r["fields"]["state"] for r in rows if r["event"]=="hy.audio.bgm_current"],
                                     [] if expected is None else [expected])
                    self.assertFalse(left.spent)

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_current_menu_bgm_actual_ordinary_launcher_detects_missing_retained_loop(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture, HyGeneratedPortChannelTests
        from test_hy_sr_ui_pump import HyStoryCatalogTests, _ctl_rpc, _ctl_pump, HYP, u32
        self.godot=Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile=adapter.title_profile("1"*40,control_identity=True,audio_starts=True,audio_bgm_current=True)
        entry="ttitlemenu.btnstart";state=("story_wait","none")
        offers={("title","none"):{entry:state},state:{"tsubwinunit.meswinmousedown":state}}
        starts=[{"channel":"ui_se","source":"sysserain02","phase":"before"},
                {"channel":"ui_se","source":"sysserain03","phase":"after"}]
        actual_native={}
        fixture=HyStoryCatalogTests()
        for mode in ("playing","stopped","unknown"):
            steps=list(fixture.title_to_story())
            if mode!="unknown":
                steps[4]=dict(steps[4],audioBefore=[{"currentStatus":{"bits":1 if mode=="playing" else 0,
                                                                   "retval":1 if mode=="playing" else 0}}])
            trace=fixture.run_catalog(*steps,_ctl_rpc('controlAudioResult',1,2),
                *fixture.watch_story(),fixture.release_dispatch(),_ctl_pump(),_ctl_rpc('controlClickResult'),
                _ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
                _ctl_rpc('controlAudioResult',2,3),audio_starts=True,audioBgmCurrent=True,
                rows=((HYP+0x3bc,u32(0)),(HYP+0x3b4,u32(14))))
            title_packet=next(r for r in trace['returns'] if type(r) is dict and r.get('successor_generation')==2)
            self.assertEqual(title_packet['starts'],[])
            self.assertEqual(trace['returns'][-1]['bgm_current'],{"status":"not_applicable"})
            actual_native[mode]=title_packet['bgm_current']
        self.assertEqual(actual_native,{"playing":{"status":"observed","playing":True},
            "stopped":{"status":"observed","playing":False},"unknown":{"status":"unverified"}})
        compare={"optional_event_domains":{**hy_port._HY_AUDIO_COVERAGE_COMPARE["optional_event_domains"],**hy_port._HY_BGM_CURRENT_DOMAIN},
                 "ordered_event_domains":(*hy_port._HY_AUDIO_COVERAGE_COMPARE["ordered_event_domains"],*hy_port._HY_BGM_CURRENT_DOMAIN)}
        for mode,missing_bgm,missing_cue in (("playing",False,False),("playing",True,False),
                ("stopped",True,False),("unknown",False,False),("unknown",False,True)):
            with self.subTest(mode=mode,missing_bgm=missing_bgm,missing_cue=missing_cue), \
                    _stage_hy_fixture(self,system="identity_story") as (project,game):
                HyGeneratedPortChannelTests._generated_action_cues(game)
                if missing_bgm: (game/"BGM/Track14.bgm").unlink()
                if missing_cue: (game/"SR/SysSERain03.adp").unlink()
                sha=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest();living=[]
                class NativeFixture(GeneratedControlRPC):
                    def control_audio_result(self,generation,successor):
                        return {"generation":generation,"successor_generation":successor,"status":"observed",
                            "starts":starts if generation==1 else [],"bgm_current":actual_native[mode] if generation==1
                            else {"status":"not_applicable"}}
                @contextmanager
                def left():
                    with self.session(NativeFixture(offers)) as session: yield session
                @contextmanager
                def right():
                    with hy_port.start_hy_authored_control_identity_port(self.godot,self.profile,game,
                        port_tree=self.profile["right"]["fingerprint"],dfm_source_sha=sha,project=project,
                        audio_starts=True,audio_bgm_current=True) as port:
                        living.append(port);yield port
                report=explore(self.profile,left,right,max_depth=2,max_edges=2,continuous=True,
                               report_extra_actions=True,prepare_right_first=True,report_event_counts=True,
                               prune_unpaired_actions=True,**compare)
                edge=next(r for r in report["results"] if r["path"]==(entry,))
                if mode=="playing" and missing_bgm:
                    self.assertEqual(edge["status"],"diff",report)
                    self.assertEqual(edge["first"]["event"],"hy.audio.bgm_current",report)
                elif missing_cue:
                    self.assertEqual(edge["status"],"diff",report)
                    self.assertEqual(edge["first"]["event"],"hy.audio.started",report)
                elif mode=="unknown":
                    self.assertIn({"event":"hy.audio.bgm_current_coverage","left":"unverified","right":"observed"},
                                  edge["domain_coverage"]["entries"],report)
                else:
                    self.assertEqual(edge.get("action_window_status"),"pass",report)
                if mode!="unknown" and not (mode=="playing" and missing_bgm):
                    advance=next(r for r in report["results"] if r["path"]==(entry,"advance"))
                    self.assertEqual(advance.get("action_window_status"),"pass",report)
                for port in living: port.verify_retained_close()

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_current_bgm_survives_real_retained_album_noop_and_ordinary_page_change(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture, HyGeneratedPortChannelTests
        self.godot=Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile=adapter.title_profile("1"*40,control_identity=True,audio_starts=True,audio_roles=True,audio_bgm_current=True)
        with _stage_hy_fixture(self,system="identity_full") as (project,game):
            HyGeneratedPortChannelTests._generated_action_cues(game)
            source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
            with hy_port.start_hy_authored_control_identity_port(self.godot,self.profile,game,
                    port_tree=self.profile["right"]["fingerprint"],dfm_source_sha=source,project=project,
                    audio_starts=True,audio_roles=True,audio_bgm_current=True) as port:
                for action,page in (("ttitlemenu.btnalbum","page_1"),("talbummenu.pagebtn1","page_1"),
                                    ("talbummenu.pagebtn2","page_2"),("talbummenu.pagebtn2","page_2")):
                    self.assertIn(action,port.observe()["enabled"])
                    with port.actions[action]() as stream:
                        rows=read_trace(self.profile,"right",stream)
                    self.assertEqual([r["fields"] for r in rows if r["event"]=="hy.audio.bgm_current"],[{"state":"playing"}])
                    self.assertEqual([r["fields"] for r in rows if r["event"]=="hy.audio.bgm_current_coverage"],[{"status":"observed"}])
                    self.assertFalse(any(r["event"]=="hy.audio.started" and r["fields"]["channel"]=="bgm" for r in rows))
                    self.assertEqual(rows[-1]["fields"],{"scene":"album","selection":page})
            port.verify_retained_close()

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_raw_audio_native_reference_finds_matching_missing_extra_and_unknown_cues(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture, HyGeneratedPortChannelTests
        self.godot=Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile=adapter.title_profile("1"*40,control_identity=True,audio_starts=True)
        entry="ttitlemenu.btnalbum"
        offers={("title","none"):{entry:("album","page_1")},("album","page_1"):{"talbummenu.pagebtn2":("album","page_2")}}
        # Independent authored symbolic expectation, never copied from port.
        expected=[{"channel":"ui_se","source":"sysserain02","phase":"before"},
                  {"channel":"ui_se","source":"sysserain03","phase":"after"}]
        with _stage_hy_fixture(self,system="identity_full") as (project,game), patch.object(adapter,"_CONTROL_NAMES",{}):
            source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
            for case in ("match","missing","extra","unverified"):
                with self.subTest(case=case):
                    HyGeneratedPortChannelTests._generated_action_cues(game)
                    if case=="missing": (game/"SR/SysSERain03.adp").unlink()
                    live=[];native=[]
                    @contextmanager
                    def left():
                        rpc=GeneratedControlRPC(offers);native.append(rpc)
                        rpc.audio_packet={"generation":1,"successor_generation":2,
                            **({"status":"incomplete"} if case=="unverified" else
                               {"status":"observed","starts":expected[:1] if case=="extra" else expected})}
                        with self.session(rpc) as session: yield session
                    @contextmanager
                    def right():
                        with hy_port.start_hy_authored_control_identity_port(self.godot,self.profile,game,
                            port_tree=self.profile["right"]["fingerprint"],dfm_source_sha=source,
                            project=project,audio_starts=True) as port:
                            live.append(port);yield port
                    report=explore(self.profile,left,right,max_depth=1,max_edges=1,continuous=True,
                                   prepare_right_first=True,report_extra_actions=True,report_event_counts=True,
                                   prune_unpaired_actions=True, **hy_port._HY_AUDIO_COVERAGE_COMPARE)
                    edge=next(r for r in report["results"] if r["path"]==(entry,))
                    if case=="match": self.assertEqual(edge.get("action_window_status"),"pass",report)
                    elif case in ("missing","extra"):
                        self.assertEqual(edge["status"],"diff",report)
                        self.assertIn({"event":"hy.audio.started","left":2 if case=="missing" else 1,
                                       "right":1 if case=="missing" else 2},edge["event_count_diffs"]["entries"],report)
                    else: self.assertEqual(edge["first"],{"kind":"explore_media_coverage","side":"left"},report)
                    self.assertEqual([name for rpc in native for name in rpc.clicks],[entry])
                    for port in live:
                        port.verify_retained_close();self.assertEqual(port.proc.returncode,0)

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_raw_wait_actual_numeric_bgm_start_matches_or_reports_missing(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture, HyGeneratedPortChannelTests
        self.godot=Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile=adapter.title_profile("1"*40,control_identity=True,audio_starts=True)
        entry="ttitlemenu.btnstart";state=("story_wait","none")
        offers={("title","none"):{entry:state},state:{"tsubwinunit.meswinmousedown":state}}
        starts=[{"channel":"ui_se","source":"sysserain02","phase":"before"},
                {"channel":"ui_se","source":"sysserain03","phase":"after"}]
        bgm=[{"channel":"bgm","source":"track15","phase":"after"}]
        class NativeFixture(GeneratedControlRPC):
            def control_audio_result(self,generation,successor):
                return {"generation":generation,"successor_generation":successor,"status":"observed",
                        "starts":starts if generation==1 else bgm}
        for missing in (False,True):
            with self.subTest(missing=missing), _stage_hy_fixture(self,system="identity_story_audio") as (project,game):
                HyGeneratedPortChannelTests._generated_action_cues(game)
                # The helper authored an arbitrary alternating non-musical PCM
                # fixture; copy only those generated bytes, no game music.
                if not missing:
                    (game/"BGM/Track15.bgm").write_bytes((game/"BGM/Track14.bgm").read_bytes())
                sha=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest();live=[]
                @contextmanager
                def left():
                    with self.session(NativeFixture(offers)) as session: yield session
                @contextmanager
                def right():
                    with hy_port.start_hy_authored_control_identity_port(self.godot,self.profile,game,
                        port_tree=self.profile["right"]["fingerprint"],dfm_source_sha=sha,project=project,
                        audio_starts=True) as port:
                        live.append(port);yield port
                report=explore(self.profile,left,right,max_depth=2,max_edges=2,continuous=True,
                               report_extra_actions=True,prepare_right_first=True,report_event_counts=True,
                               prune_unpaired_actions=True, **hy_port._HY_AUDIO_COVERAGE_COMPARE)
                edge=next(r for r in report["results"] if r["path"]==(entry,"advance"))
                if missing:
                    self.assertEqual(edge["first"]["kind"],"missing_event",report)
                    self.assertIn({"event":"hy.audio.started","left":1,"right":0},edge["event_count_diffs"]["entries"],report)
                else: self.assertEqual(edge.get("action_window_status"),"pass",report)
                self.assertEqual(len(live),1,report)
                self.assertEqual(live[0].history,[entry,"advance"])
                live[0].verify_retained_close()

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_raw_wait_actual_role_start_differences_despite_unknown_identity(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture, HyGeneratedPortChannelTests
        from test_hy_sr_ui_pump import HyStoryCatalogTests, _ctl_rpc, _ctl_pump
        self.godot=Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile=adapter.title_profile("1"*40,control_identity=True,audio_starts=True,audio_roles=True)
        entry="ttitlemenu.btnstart";state=("story_wait","none")
        offers={("title","none"):{entry:state},state:{"tsubwinunit.meswinmousedown":state}}
        # The left role rows come from actual production native Play wrappers
        # inside a generated ordinary native story release + VM successor.
        fixture=HyStoryCatalogTests()
        trace=fixture.run_catalog(*fixture.title_to_story(),_ctl_rpc("controlAudioResult",1,2),
            *fixture.watch_story(),dict(fixture.release_dispatch(),audioAfter=[
                {"channel":"voice"},{"channel":"se"}]),_ctl_pump(),_ctl_rpc("controlClickResult"),
            _ctl_rpc("requestControlView"),_ctl_pump(),_ctl_rpc("controlView"),
            _ctl_rpc("controlAudioResult",2,3),audio_starts=True,audio_roles=True)
        native_roles=trace["returns"][-1]["roles"]
        self.assertEqual(native_roles,{"status":"observed","starts":[
            {"channel":"voice","phase":"after"},{"channel":"se","phase":"after"}]},trace)
        starts=[{"channel":"ui_se","source":"sysserain02","phase":"before"},
                {"channel":"ui_se","source":"sysserain03","phase":"after"}]
        class NativeFixture(GeneratedControlRPC):
            def control_audio_result(self,generation,successor):
                return {"generation":generation,"successor_generation":successor,"status":"observed",
                        "starts":starts if generation==1 else [],
                        "roles":{"status":"observed","starts":[]} if generation==1 else native_roles}
        for missing in (None,"Voice/srev001.PAK","EvSE.pak"):
            with self.subTest(missing=missing), _stage_hy_fixture(self,system="identity_story_roles") as (project,game):
                HyGeneratedPortChannelTests._generated_action_cues(game)
                if missing:
                    (game/missing).unlink() # Only the just-generated test signal.
                sha=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest();live=[]
                @contextmanager
                def left():
                    with self.session(NativeFixture(offers)) as session: yield session
                @contextmanager
                def right():
                    with hy_port.start_hy_authored_control_identity_port(self.godot,self.profile,game,
                        port_tree=self.profile["right"]["fingerprint"],dfm_source_sha=sha,project=project,
                        audio_starts=True,audio_roles=True) as port:
                        live.append(port);yield port
                report=explore(self.profile,left,right,max_depth=2,max_edges=2,continuous=True,
                               report_extra_actions=True,prepare_right_first=True,report_event_counts=True,
                               prune_unpaired_actions=True, **hy_port._HY_AUDIO_ROLE_COMPARE)
                edge=next(r for r in report["results"] if r["path"]==(entry,"advance"))
                if missing:
                    # Removing the first role shifts the remaining ordered
                    # row; removing the last role instead gives missing_event.
                    self.assertEqual(edge["first"]["kind"],
                                     "wrong_payload" if missing.startswith("Voice/") else "missing_event",report)
                    self.assertEqual(edge["first"]["event"],"hy.audio.role_started",report)
                    self.assertEqual(edge.get("action_window_status"),"diff",report)
                    self.assertIn({"event":"hy.audio.role_started","left":2,"right":1},edge["event_count_diffs"]["entries"],report)
                else:
                    self.assertEqual(edge["domain_coverage"],{"status":"partial","entries":[{
                        "event":"hy.audio.role_identity_coverage","left":"unverified","right":"unverified"}]},report)
                    self.assertNotEqual(edge.get("action_window_status"),"pass",report)
                self.assertEqual(len(live),1,report)
                self.assertEqual(live[0].history,[entry,"advance"],report)
                live[0].verify_retained_close()

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_raw_role_owner_scope_actual_godot(self):
        from test_compare import ROOT, _HY_CHANNEL
        project=ROOT.parent.parent
        godot=Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        result=subprocess.run([str(godot),"--headless","--audio-driver","Dummy","--path",str(project),
                               "--script","res://"+_HY_CHANNEL.script,"--","--test-owned-role-coverage"],
                              cwd=project,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT,timeout=40)
        self.assertEqual(result.returncode,0,result.stdout[-4000:])
        self.assertIn(b"HY_OWNED_ROLE_SCOPE=PASS cases=8",result.stdout)

    def test_raw_native_current_identity_policy_and_story_remain_partial(self):
        self.profile = adapter.title_profile("1" * 40, control_identity=True)
        title, config, story = ("title", "none"), ("config", "none"), ("story_wait", "none")
        fields = {title: {"ttitlemenu.btnconfig": config, "ttitlemenu.btnexit": title,
                          "ttitlemenu.btnnetranking": title, "ttitlemenu.btnstart": story},
                  config: {"tconfigmenu.bgmvbtnl": config, "tconfigmenu.voicevbtnr": config,
                           "tconfigmenu.dispfullbtn": config, "tconfigmenu.dispwindowbtn": config,
                           "tconfigmenu.btnexit": title},
                  story: {"tsubwinunit.meswinmousedown": story}}
        rpc = GeneratedControlRPC(fields)
        # The raw lane does not depend on the old per-action semantic aliases.
        with patch.object(adapter, "_CONTROL_NAMES", {}), self.session(rpc) as left:
            self.assertEqual(left.observe()["enabled"], sorted(fields[title]))
            self.assertNotIn("ttitlemenu.btnexit", left.actions)
            self.assertNotIn("ttitlemenu.btnnetranking", left.actions)
            with left.actions["ttitlemenu.btnconfig"]():
                self.assertEqual(left.observe()["enabled"], sorted(fields[config]))
                self.assertNotIn("tconfigmenu.dispfullbtn", left.actions)
                self.assertNotIn("tconfigmenu.dispwindowbtn", left.actions)
                old = left.actions["tconfigmenu.bgmvbtnl"]
            with old():
                pass
            with self.assertRaises(Refused), old():
                self.fail("old native raw generation retargeted a new occurrence")
            with left.actions["tconfigmenu.voicevbtnr"]():
                pass
            with left.actions["tconfigmenu.btnexit"]():
                pass
            with left.actions["ttitlemenu.btnstart"]():
                self.assertEqual(left.observe()["enabled"], ["advance"])
                self.assertEqual(set(left.actions), {"advance"})
                self.assertFalse(left.observe()["catalog_complete"])
                advance = left.actions["advance"]
            with advance():
                self.assertEqual(left.observe()["enabled"], ["advance"])
            with self.assertRaises(Refused), advance():
                self.fail("stale manual-wait action retargeted a later occurrence")
        self.assertEqual(rpc.clicks, ["ttitlemenu.btnconfig", "tconfigmenu.bgmvbtnl",
                                      "tconfigmenu.voicevbtnr", "tconfigmenu.btnexit", "ttitlemenu.btnstart",
                                      "tsubwinunit.meswinmousedown"])

    def test_story_discovered_hud_is_visible_but_never_executable(self):
        self.profile=adapter.title_profile("1"*40,control_identity=True)
        wait=("story_wait","none")
        hud=("tsubwinunit.auxiliaryone","tsubwinunit.auxiliarytwo")
        manual="tsubwinunit.meswinmousedown"
        rpc=GeneratedControlRPC({wait:{manual:wait,**{k:wait for k in hud}}})
        rpc.state=wait
        diag={}
        with self.session(rpc,diag) as session:
            self.assertEqual(session.observe()["enabled"],sorted(["advance",*hud]))
            self.assertEqual(set(session.actions),{"advance"})
            with session.actions["advance"]():
                self.assertEqual(session.observe()["enabled"],sorted(["advance",*hud]))
        self.assertEqual(rpc.clicks,[manual])
        self.assertEqual(diag["catalog_max_unmapped"],2)
        # Two native advance aliases or no authentic manual offer still refuse.
        for ids in (list(hud),sorted([*hud,*adapter._STORY_IDS]),
                    sorted([manual,"ttitlemenu.btnstart"])):
            with self.assertRaises(Refused):
                adapter._control_offer(dict(generation=1,candidates=ids,catalog_complete=False,
                    state=dict(scene="story_wait",selection="none")))

    def test_raw_semantic_wait_advance_uses_both_native_handlers_and_requires_fresh_receipt(self):
        self.profile = adapter.title_profile("1" * 40, control_identity=True)
        story = ("story_wait", "none")
        for identity in sorted(adapter._STORY_IDS):
            for fault in (None, "advance_callback_only", "stale_successor"):
                with self.subTest(identity=identity,fault=fault):
                    rpc, diagnostic = GeneratedControlRPC({story:{identity:story}},fault=fault),{}
                    rpc.state = story
                    with patch.object(adapter,"_CONTROL_NAMES",{}), self.session(rpc,diagnostic) as left:
                        self.assertEqual(left.observe()["enabled"],["advance"])
                        self.assertEqual(set(left.actions),{"advance"})
                        if fault:
                            with self.assertRaises(Refused), left.actions["advance"]():
                                self.fail("unbound raw story receipt accepted")
                            self.assertEqual(diagnostic.get("fresh_successor_observed",0),0)
                        else:
                            with left.actions["advance"]():
                                self.assertEqual(left.observe()["state"]["fields"],
                                                 {"scene":"story_wait","selection":"none"})
                            self.assertEqual(diagnostic["native_advance_observed"],1)
                    self.assertEqual(rpc.clicks,[identity])
        for state, ids in (({"scene":"title","selection":"none"},["advance"]),
                           ({"scene":"story_wait","selection":"none"},["tsubwinunit.unknown"]),
                           ({"scene":"story_wait","selection":"none"},sorted(adapter._STORY_IDS))):
            with self.assertRaises(Refused):
                adapter._control_offer(dict(generation=1,candidates=ids,catalog_complete=False,state=state))

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT") and os.name == "posix",
                         "real generated Godot and POSIX console-wrapper control required")
    def test_raw_prepared_peer_refusal_closes_real_wrapped_godot(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture
        import signal
        self.godot=Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile=adapter.title_profile("1"*40,control_identity=True)

        def live_pid(pid):
            try:
                # Only the generated child created by this test is inspected.
                return Path(f"/proc/{pid}/stat").read_text().split(") ",1)[1][0]!="Z"
            except FileNotFoundError:
                return False

        with _stage_hy_fixture(self,system="identity_open") as (project,game), tempfile.TemporaryDirectory() as t:
            folder=Path(t)
            source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
            for corrected in (False,True):
                with self.subTest(corrected=corrected):
                    pidfile=folder/f"child-{corrected}"
                    wrapper=folder/f"wrapper-{corrected}"
                    wrapper.write_text("#!/usr/bin/env python3\nimport subprocess,sys,pathlib\n"
                        f"p=subprocess.Popen([{str(self.godot)!r},*sys.argv[1:]])\n"
                        f"pathlib.Path({str(pidfile)!r}).write_text(str(p.pid))\n"
                        "sys.exit(p.wait())\n")
                    wrapper.chmod(0o700)
                    sessions=[]; diagnostic={}; progress=[]
                    @contextmanager
                    def raw(progress=lambda _:None):
                        with hy_port.start_hy_authored_control_identity_port(wrapper,self.profile,game,
                            port_tree=self.profile["right"]["fingerprint"],dfm_source_sha=source,project=project,
                            progress=progress) as port:
                            sessions.append(port)
                            yield port
                    @contextmanager
                    def refused_left():
                        self.assertEqual(len(sessions),1) # Right was really parked first.
                        self.assertEqual(sessions[0].observe()["state"]["fields"],{"scene":"title","selection":"none"})
                        raise Refused("explore_action_receipt")
                        yield
                    factory=partial(adapter._guarded_port,raw,diagnostic,progress.append) if corrected else raw
                    child=None
                    try:
                        # A wrapper-only kill leaves its real child holding the
                        # ordinary pipe while it waits for X just like a Windows
                        # console launcher. Bound the known old cleanup failure.
                        with patch.object(owned_explorer_pipe,"TIMEOUT",.5):
                            report=explore(self.profile,refused_left,factory,max_edges=1,max_depth=1,
                                           prepare_right_first=True,continuous=True)
                        child=int(pidfile.read_text())
                        self.assertNotEqual(child,sessions[0].proc.pid)
                        self.assertEqual(sessions[0]._closed,corrected)
                        self.assertEqual(live_pid(child),not corrected)
                        if corrected:
                            self.assertEqual(report["results"],[{"path":(),"status":"not_run",
                                "first":{"kind":"explore_action_receipt"}}])
                            self.assertIn("port_abort_closed",progress)
                            self.assertNotIn("port_abort_close_failure",diagnostic)
                            self.assertEqual(sessions[0].proc.poll(),0)
                        else:
                            self.assertNotEqual(report.get("status"),"pass")
                    finally:
                        # Never leave the deliberately reproduced generated leak
                        # alive. No other process is enumerated or signaled.
                        if child is None and pidfile.exists():
                            child=int(pidfile.read_text())
                        if child is not None and live_pid(child):
                            os.kill(child,signal.SIGTERM)
                        if sessions:
                            proc=sessions[0].proc
                            if proc.poll() is None:proc.kill()
                            proc.wait(timeout=2)
                            sessions[0].receiver.join(timeout=3)
                            if not proc.stdin.closed:proc.stdin.close()
                            if not proc.stdout.closed:proc.stdout.close()
    def test_native_rhythm_view_only_empty_partial_catalog(self):
        ready = {"scene": "rhythm_ready", "selection": "SR02"}
        payload = dict(generation=2, candidates=[], catalog_complete=False, state=ready)
        self.assertEqual(adapter._control_offer(payload), payload)
        for bad in ({**payload, "catalog_complete": True},
                    {**payload, "candidates": ["tmusicunit.synthetic_key"]},
                    {**payload, "state": {"scene": "rhythm_ready", "selection": "none"}},
                    {**payload, "state": {"scene": "title", "selection": "none"}}):
            with self.subTest(bad=bad), self.assertRaises(Refused):
                adapter._control_offer(bad)

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT") and shutil.which("node"),
                         "generated live Godot and native callback fixture required")
    def test_raw_shared_explorer_ordinary_play_reaches_partial_rhythm(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture
        self.godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile = adapter.title_profile("1" * 40, control_identity=True)
        title, selector, playing = ("title", "none"), ("song_select", "SR01"), ("rhythm_ready", "SR01")
        free, play = "ttitlemenu.btnfreeplay", "tsongselectmenu.btnplay"
        # Generated native wire fixture, independent of the actual Godot
        # player's ordinary pointer, synthetic chart/audio and CPU submission.
        offers = {title: {free: selector}, selector: {play: playing}, playing: {}}
        native, ports, diagnostics = [], [], []
        from test_hy_sr_rhythm_view import HyRhythmViewTests
        wire=HyRhythmViewTests('test_retained_passive_rhythm_refresh_waits_for_a_new_genuine_pump').run_fixture(
            'catalog_queued_refresh_valid')
        class GeneratedRetainedRhythmRPC(GeneratedControlRPC):
            pending = ()
            refreshes = 0
            def request_control_view(self, generation):
                if self.state == playing and generation is not None:
                    if generation != self.generation or not wire['queued'] or self.pending:
                        return False
                    self.refreshes += 1
                    self.pending = (wire['during'],wire['afterCurrent'],wire['deferred'],wire['same'])
                    return True
                return super().request_control_view(generation)
            def control_view(self, diagnose=False):
                if self.state != playing:
                    return super().control_view(diagnose)
                if self.pending:
                    value,*rest=self.pending
                    self.pending=tuple(rest)
                else:
                    value=wire['initial']
                return {**value,'generation':self.generation} if value is not None else None
        @contextmanager
        def left():
            rpc = GeneratedRetainedRhythmRPC(offers)
            native.append(rpc)
            diagnostic={}; diagnostics.append(diagnostic)
            with self.session(rpc,diagnostic) as session:
                yield session
        with _stage_hy_fixture(self, system="identity_full") as (project, game):
            source = sha256((game / "FixtureRuntime.exe").read_bytes()).hexdigest()
            @contextmanager
            def right():
                with hy_port.start_hy_authored_control_identity_port(self.godot, self.profile, game,
                        port_tree=self.profile["right"]["fingerprint"], dfm_source_sha=source, project=project) as port:
                    ports.append(port)
                    yield port
            report = explore(self.profile, left, right, max_depth=2, max_edges=2,
                             prepare_right_first=True, continuous=True, report_extra_actions=True,
                             prune_unpaired_actions=True)
        self.assertEqual({edge["path"] for edge in report["results"] if edge.get("action_window_status") == "pass"},
                         {(free,), (free,play)}, (report,diagnostics))
        self.assertEqual(report["status"], "not_run", report)  # No playable-note catalog or visual parity assertion.
        self.assertIn([free,play], [rpc.clicks for rpc in native])
        self.assertTrue(any(rpc.refreshes >= 1 for rpc in native))
        self.assertFalse(any("control_refusals" in d for d in diagnostics),diagnostics)
        for port in ports:
            port.verify_retained_close()
            self.assertEqual(port.proc.returncode,0)

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT") and shutil.which("node"),
                         "generated live Godot and native callback fixture required")
    def test_raw_config_audio_profile_continues_into_independent_partial_rhythm(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture
        self.godot=Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile=adapter.title_profile("1"*40,control_identity=True,control_drag=True,audio_starts=True)
        title,selector,playing=("title","none"),("song_select","SR01"),("rhythm_ready","SR01")
        free,play="ttitlemenu.btnfreeplay","tsongselectmenu.btnplay"
        offers={title:{free:selector},selector:{play:playing},playing:{}}
        # The actual generated native callback fixture closes the ordinary
        # audio window, reaches a proven Perform, refreshes its empty lease,
        # and tries to retrieve the immutable receipt during the next pump.
        # Never substitute the later idle-only fallback for that RPC.
        from test_hy_sr_ui_pump import HyControlCatalogTests
        wire=HyControlCatalogTests().audio_passive_rhythm_episode('valid')
        passive_packet=wire['returns'][-3]
        seen,diagnostics=[],[]
        class Native(GeneratedControlRPC):
            def control_audio_result(self,generation,successor):
                if self.state==playing:
                    if passive_packet is None:return None
                    return {**passive_packet,"generation":generation,"successor_generation":successor}
                return {"generation":generation,"successor_generation":successor,"status":"unverified"}
        @contextmanager
        def left():
            rpc=Native(offers);seen.append(rpc)
            diagnostic={};diagnostics.append(diagnostic)
            with self.session(rpc,diagnostic) as session:yield session
        with _stage_hy_fixture(self,system="identity_full") as (project,game):
            source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
            right=partial(hy_port.start_hy_authored_control_identity_port,self.godot,self.profile,game,
                          port_tree=self.profile["right"]["fingerprint"],dfm_source_sha=source,project=project,audio_starts=True)
            options={**adapter._HY_CONTROL_VALUE_COMPARE,**hy_port._HY_AUDIO_COVERAGE_COMPARE}
            options["aligned_payload_keys"]={**options["aligned_payload_keys"],"hy.audio.started":("phase","channel")}
            report=explore(self.profile,left,right,max_depth=2,max_edges=2,prepare_right_first=True,
                           continuous=True,report_extra_actions=True,prune_unpaired_actions=True,**options)
        edges={row["path"]:row for row in report["results"]}
        self.assertIn((free,play),edges,report)
        self.assertEqual(edges[(free,play)].get("action_window_status"),"not_run",report)
        self.assertIn([free,play],[rpc.clicks for rpc in seen],report)
        self.assertEqual(report["status"],"not_run",report)
        self.assertTrue(any(d.get("audio_windows_observed",0)>=1 for d in diagnostics),(report,diagnostics))
        self.assertFalse(any(d.get("audio_windows_incomplete") for d in diagnostics),(report,diagnostics))

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_raw_shared_explorer_discovers_real_selected_album_callbacks(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture
        self.godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile = adapter.title_profile("1" * 40, control_identity=True)
        title = ("title", "none")
        page_one, page_two = ("album", "page_1"), ("album", "page_2")
        entry, one, two = "ttitlemenu.btnalbum", "talbummenu.pagebtn1", "talbummenu.pagebtn2"
        # Independent generated native contract: 452F50/452F64 selected
        # callbacks return without changing the page, but the real pump
        # still produces a new generation/closed click. No route is fed.
        offers = {title: {entry: page_one}, page_one: {one: page_one, two: page_two},
                  page_two: {two: page_two}}
        native, live = [], []
        @contextmanager
        def left():
            rpc = GeneratedControlRPC(offers)
            native.append(rpc)
            with self.session(rpc) as session:
                yield session
        with _stage_hy_fixture(self, system="identity_full") as (project, game):
            source = sha256((game / "FixtureRuntime.exe").read_bytes()).hexdigest()
            @contextmanager
            def right():
                with hy_port.start_hy_authored_control_identity_port(self.godot, self.profile, game,
                        port_tree=self.profile["right"]["fingerprint"], dfm_source_sha=source, project=project) as port:
                    live.append(port)
                    yield port
            report = explore(self.profile, left, right, max_depth=3, max_edges=6,
                             prepare_right_first=True, continuous=True, report_extra_actions=True,
                             prune_unpaired_actions=True)
        expected = {(entry,), (entry, one), (entry, two),
                    (entry, one, one), (entry, one, two), (entry, two, two)}
        passed = {edge["path"] for edge in report["results"]
                  if edge.get("action_window_status") == "pass"}
        self.assertEqual(passed, expected, report)
        self.assertEqual(report["status"], "not_run", report) # Still a partial catalog.
        self.assertIn([entry, one, one], [rpc.clicks for rpc in native], report)
        self.assertIn([entry, two, two], [rpc.clicks for rpc in native], report)
        for port in live:
            port.verify_retained_close()
            self.assertEqual(port.proc.returncode, 0)

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_raw_shared_explorer_native_contract_all_local_config_controls(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture
        self.godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile = adapter.title_profile("1" * 40, control_identity=True)
        title, config = ("title", "none"), ("config", "none")
        # Independent native wire fixture declarations. No list of product
        # dispatch methods and no right-side view copied as a reference.
        fields = """advbtnnormalset animeoff animeon askipbtnl askipbtnr autoadvoff autoadvon
        autofreeoff autofreeon bgmvbtnl bgmvbtnr btnexit effectnormal effectsimple fps30btn
        fpsfullbtn fpsnosyncbtn keyvbtnl keyvbtnr mainvbtnl mainvbtnr mesboxbtnl mesboxbtnr
        musicbtnnormalset placeoff placeon rankeasy rankhard ranknormal rearvbtnl rearvbtnr
        sevbtnl sevbtnr speedbtnl speedbtnr sysbtnnormalset timingsound timingtimer voicevbtnl
        voicevbtnr wordhiquality wordnormal wordoff dispfullbtn dispwindowbtn""".split()
        fields = {"tconfigmenu." + field: title if field == "btnexit" else config for field in fields}
        self.assertEqual(len(fields), 45)
        open_config = "ttitlemenu.btnconfig"
        unknown = "ttitlemenu.generatedunknown"
        unknown_cfg = "tconfigmenu.generatedunknown"
        offers = {title: {open_config: config, unknown: title, "ttitlemenu.btnexit": title,
                          "ttitlemenu.btnnetranking": title},
                  config: {**fields, unknown_cfg: config}}
        live, native = [], []
        @contextmanager
        def left():
            rpc = GeneratedControlRPC(offers)
            native.append(rpc)
            with self.session(rpc) as session:
                yield session
        with _stage_hy_fixture(self, system="identity_open") as (project, game), \
                patch.object(adapter, "_CONTROL_NAMES", {}):
            source = sha256((game / "FixtureRuntime.exe").read_bytes()).hexdigest()
            @contextmanager
            def right():
                with hy_port.start_hy_authored_control_identity_port(self.godot, self.profile, game,
                        port_tree=self.profile["right"]["fingerprint"], dfm_source_sha=source, project=project) as port:
                    live.append(port)
                    yield port
            report = explore(self.profile, left, right, max_depth=2, max_edges=44,
                             prepare_right_first=True, continuous=True, report_extra_actions=True,
                             prune_unpaired_actions=True)
        allowed = set(fields) - {"tconfigmenu.dispfullbtn", "tconfigmenu.dispwindowbtn"}
        expected = {(open_config,)} | {(open_config, name) for name in allowed}
        self.assertEqual({edge["path"] for edge in report["results"] if edge.get("action_window_status") == "pass"},
                         expected, report)
        self.assertEqual(report["status"], "not_run", report) # Neither partial catalog is complete.
        clicks = {name for rpc in native for name in rpc.clicks}
        self.assertEqual(clicks, allowed | {open_config})
        for path in ((unknown,), (open_config, unknown_cfg)):
            self.assertIn({"path": path, "kind": "unsupported_action", "side": "right"},
                          report["frontier"], report)
            self.assertFalse(any(edge["path"] == path for edge in report["results"]), report)
        for port in live:
            port.verify_retained_close()
            self.assertEqual(port.proc.returncode, 0)

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_raw_shared_explorer_does_not_guess_field_alias(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture
        self.godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile = adapter.title_profile("1" * 40, control_identity=True)
        title, config = ("title", "none"), ("config", "none")
        open_config, lower, voice = "ttitlemenu.btnconfig", "tconfigmenu.bgmvbtnl", "tconfigmenu.voicevbtnr"
        offers = {title: {open_config: config}, config: {lower: config, voice: config}}
        native = []
        @contextmanager
        def left():
            rpc = GeneratedControlRPC(offers)
            native.append(rpc)
            with self.session(rpc) as session:
                yield session
        with _stage_hy_fixture(self, system="identity_alias") as (project, game):
            source = sha256((game / "FixtureRuntime.exe").read_bytes()).hexdigest()
            right = partial(hy_port.start_hy_authored_control_identity_port, self.godot, self.profile, game,
                            port_tree=self.profile["right"]["fingerprint"], dfm_source_sha=source, project=project)
            report = explore(self.profile, left, right, max_depth=2, max_edges=2,
                             prepare_right_first=True, continuous=True, report_extra_actions=True,
                             prune_unpaired_actions=True)
        self.assertEqual({edge["path"] for edge in report["results"] if edge.get("action_window_status") == "pass"},
                         {(open_config,), (open_config, voice)}, report)
        self.assertIn({"path": (open_config, lower), "kind": "unsupported_action", "side": "right"},
                      report["frontier"], report)
        self.assertFalse(any(edge["path"] == (open_config, lower) for edge in report["results"]), report)
        self.assertNotIn(lower, [name for rpc in native for name in rpc.clicks])

    def test_raw_load_never_admits_slots_or_other_local_methods(self):
        self.profile = adapter.title_profile("1" * 40, control_identity=True)
        load = ("load", "none")
        title = ("title", "none")
        close = "tsavemenu.closebutton"
        fields = {close:title, "tsavemenu.loadbutton":title, "tsavemenu.savebutton":title,
                  "tsavemenu.savedata1":load, "tsavemenu.upbutton":load, "tsavemenu.downbutton":load,
                  "tsavemenu.generatedunknown":load}
        rpc = GeneratedControlRPC({load:fields,title:{"ttitlemenu.btnload": load}})
        rpc.state = load
        with patch.object(adapter,"_CONTROL_NAMES",{}), self.session(rpc) as left:
            self.assertEqual(left.observe()["enabled"], sorted(fields))
            self.assertEqual(set(left.actions),{close})
            with left.actions[close]():
                self.assertEqual(left.observe()["state"]["fields"],{"scene":"title","selection":"none"})
        self.assertEqual(rpc.clicks,[close])
        for scene,selection,ids in (("load","slot_1",[close]),("load","none",["ttitlemenu.btnload"])):
            with self.assertRaises(Refused):
                adapter._control_offer(dict(generation=1,candidates=ids,catalog_complete=False,
                                            state=dict(scene=scene,selection=selection)))

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_raw_shared_title_origin_load_close_no_slot_action(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture
        self.godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile = adapter.title_profile("1" * 40, control_identity=True)
        title,load = ("title","none"),("load","none")
        entry,close = "ttitlemenu.btnload","tsavemenu.closebutton"
        offers = {title:{entry:load},load:{close:title,"tsavemenu.loadbutton":title,
                                         "tsavemenu.savedata1":load}}
        native, ports = [], []
        @contextmanager
        def left():
            rpc = GeneratedControlRPC(offers)
            native.append(rpc)
            with self.session(rpc) as session:
                yield session
        with _stage_hy_fixture(self,system="identity_open") as (project,game), \
                patch.object(adapter,"_CONTROL_NAMES",{}):
            source = sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
            @contextmanager
            def right():
                with hy_port.start_hy_authored_control_identity_port(self.godot,self.profile,game,
                     port_tree=self.profile["right"]["fingerprint"],dfm_source_sha=source,project=project) as port:
                    ports.append(port)
                    yield port
            report=explore(self.profile,left,right,max_depth=2,max_edges=2,prepare_right_first=True,
                           continuous=True,report_extra_actions=True,prune_unpaired_actions=True)
        self.assertEqual({edge["path"] for edge in report["results"] if edge.get("action_window_status")=="pass"},
                         {(entry,),(entry,close)},report)
        self.assertEqual(report["status"],"not_run",report)
        self.assertIn([entry,close],[rpc.clicks for rpc in native])
        self.assertEqual({id for rpc in native for id in rpc.clicks},{entry,close})
        for port in ports:
            port.verify_retained_close()
            self.assertEqual(port.proc.returncode,0)

    def test_raw_ranking_checkpoint_validation(self):
        self.assertTrue(hy_port._ranking_selection("rank_1_page_0_of_0"))
        self.assertTrue(hy_port._ranking_selection("rank_2_page_25_of_26"))
        for malformed in ("rank_3_page_0_of_0", "rank_1_page_1_of_0", "rank_1_page_2_of_2",
                          "rank_1_page_0_of_27", "rank_01_page_0_of_0", "rank_1_page_00_of_0", None):
            self.assertFalse(hy_port._ranking_selection(malformed))
        state = dict(scene="ranking", selection="rank_2_page_1_of_2")
        with self.assertRaises(Refused):
            hy_port._hy_pointer_state(state, album_entry=True, rhythm_entry=True)
        self.assertEqual(hy_port._hy_pointer_state(state, control_identity=True)["fields"], state)
        self.assertEqual(hy_port.HyControlIdentityPort._FORMS["ranking"], "tsongrankingmenu")

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_raw_shared_ranking_empty_page_entry_and_exit(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture
        self.godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile = adapter.title_profile("1" * 40, control_identity=True)
        title, ranking = ("title", "none"), ("ranking", "rank_1_page_0_of_0")
        entry, exit_action = "ttitlemenu.btnranking", "tsongrankingmenu.btnexit"
        unknown = "tsongrankingmenu.generatedunknown"
        offers = {title: {entry: ranking}, ranking: {exit_action: title, unknown: ranking}}
        native = []
        @contextmanager
        def left():
            rpc = GeneratedControlRPC(offers)
            native.append(rpc)
            with self.session(rpc) as session:
                yield session
        with _stage_hy_fixture(self, system="identity_ranking") as (project, game):
            source = sha256((game / "FixtureRuntime.exe").read_bytes()).hexdigest()
            right = partial(hy_port.start_hy_authored_control_identity_port, self.godot, self.profile, game,
                            port_tree=self.profile["right"]["fingerprint"], dfm_source_sha=source, project=project)
            report = explore(self.profile, left, right, max_depth=2, max_edges=2,
                             prepare_right_first=True, continuous=True, report_extra_actions=True,
                             prune_unpaired_actions=True)
        self.assertEqual({edge["path"] for edge in report["results"] if edge.get("action_window_status") == "pass"},
                         {(entry,), (entry, exit_action)}, report)
        self.assertIn({"path": (entry, unknown), "kind": "unsupported_action", "side": "right"}, report["frontier"], report)
        self.assertNotIn(unknown, [name for rpc in native for name in rpc.clicks])
        self.assertEqual(report["status"], "not_run", report)

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_raw_ranking_generated_populated_pages_and_tabs(self):
        from test_compare import ROOT, _HY_CHANNEL
        self.godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        project = ROOT.parent.parent
        result = subprocess.run(
            [str(self.godot), "--headless", "--audio-driver", "Dummy", "--path", str(project), "--script",
             "res://" + _HY_CHANNEL.script, "--", "--test-owned-ranking-fields"],
            cwd=project, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=45)
        self.assertTrue(len(result.stdout) <= 8192 and result.returncode == 0
                        and result.stdout.splitlines().count(b"HY_OWNED_RANKING_FIELDS=PASS actions=7") == 1
                        and b"SCRIPT ERROR:" not in result.stdout and b"Parse Error:" not in result.stdout,
                        "Generated populated Ranking owned component release did not settle")

    def test_raw_drag_offer_is_typed_current_panel_subset_only(self):
        self.profile=adapter.title_profile("1"*40,control_identity=True,control_drag=True)
        drag="tconfigmenu.speedslider"
        offer={"generation":1,"catalog_complete":False,"candidates":[drag],
               "state":{"scene":"config","selection":"none"},"drags":[drag],
               "config_values":[{"name":drag,"value":37,"maximum":100,"inverse":True}]}
        self.assertEqual(adapter._control_offer(offer),offer)
        readback_only={k:v for k,v in offer.items() if k!="drags"}
        self.assertEqual(adapter._control_offer(readback_only),readback_only)
        self.assertFalse(adapter._raw_local_control(readback_only,drag))
        self.assertTrue(adapter._raw_local_control(offer,drag))
        for bad in ({"drags":[]},{"drags":[drag,drag]},{"drags":["tconfigmenu.unknown"]},
                    {"drags":"bad"},{"state":{"scene":"title","selection":"none"}},
                    {"config_values":[]},{"config_values":[{"name":drag,"value":101,"maximum":100,"inverse":True}]},
                    {"config_values":[{"name":"tconfigmenu.unknown","value":37,"maximum":100,"inverse":True}]}):
            with self.subTest(bad=bad),self.assertRaises(Refused):
                adapter._control_offer({**offer,**bad})
        with self.assertRaises(Refused):
            adapter.title_profile("1"*40,control_drag=True)

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT") and shutil.which("node"),
                         "generated live Godot and native callback fixture required")
    def test_raw_shared_drag_current_field_values_and_real_godot_difference(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture
        self.godot=Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile=adapter.title_profile("1"*40,control_identity=True,control_drag=True)
        initial={"bgmvslider":70,"voicevslider":100,"sevslider":100,"rearvslider":90,
                 "speedslider":100,"mesboxslider":25,"askipslider":2000,"mainvslider":100,"keyvslider":100}
        from test_hy_sr_ui_pump import HySliderCatalogTests, _SLIDER_SPECS
        fixture=HySliderCatalogTests()
        def native_values(i,field,move_value=None):
            # Read the actual production native root/leaf callback result
            # and fresh idle successor from generated memory/events. No
            # guessed port coordinates, action values or idle fallback.
            got=fixture.returned_pending_release(i,before=initial[field],move_value=move_value,supplemental_hover=True)
            self.assertEqual(got['returns'][4:7],[True,True,True],got)
            receipt=got['returns'][7]
            identity="tconfigmenu."+field
            self.assertEqual((receipt.get('status'),receipt.get('id')),("native_drag_observed",identity),got)
            self.assertIsNone(got['returns'][-2],got)
            settled=got['returns'][-1]
            self.assertEqual(settled['generation'],2,got)
            self.assertEqual(next(row['value'] for row in settled['config_values'] if row['name']==identity),
                             receipt['values']['move'],got)
            return receipt['values']
        values={"tconfigmenu."+spec[1].lower():native_values(i,spec[1].lower())
                for i,spec in enumerate(_SLIDER_SPECS)}
        opening="ttitlemenu.btnconfig"
        # First all nine ordinary authored panel gestures; then a genuine
        # differing native fixture readback (including direction/quantization)
        # must be detected, not rewritten to the port's expected value.
        for variant in ("all","different"):
            current=values if variant=="all" else {"tconfigmenu.speedslider":native_values(
                next(i for i,spec in enumerate(_SLIDER_SPECS) if spec[1]=="SpeedSlider"),"speedslider",26)}
            seen=[]
            @contextmanager
            def left():
                rpc=GeneratedDragRPC(current)
                seen.append(rpc)
                with self.session(rpc) as session:
                    yield session
            with _stage_hy_fixture(self,system="identity_open") as (project,game):
                source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
                right=partial(hy_port.start_hy_authored_control_identity_port,self.godot,self.profile,game,
                              port_tree=self.profile["right"]["fingerprint"],dfm_source_sha=source,project=project)
                report=explore(self.profile,left,right,max_depth=2,max_edges=len(current)+2,
                               prepare_right_first=True,continuous=True,report_extra_actions=True,
                               prune_unpaired_actions=True,**adapter._HY_CONTROL_VALUE_COMPARE)
            paths={(opening,)}|{(opening,name) for name in current}
            passing={edge["path"] for edge in report["results"] if edge.get("action_window_status")=="pass"}
            if variant=="all":
                self.assertTrue(paths<=passing,report)
            else:
                self.assertTrue(any(edge["path"]==(opening,) and edge.get("action_window_status")=="not_run"
                                    for edge in report["results"]),report)
                self.assertTrue(any(edge["path"]==(opening,"tconfigmenu.speedslider") and edge.get("action_window_status")=="diff"
                                    for edge in report["results"]),report)
            self.assertTrue(set(current)<=set(name for rpc in seen for name in rpc.clicks),report)

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_raw_config_readback_without_drag_keeps_ordinary_diff_and_visible_unsupported_track(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture
        self.godot=Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile=adapter.title_profile("1"*40,control_identity=True,control_drag=True)
        field,button="tconfigmenu.bgmvslider","tconfigmenu.bgmvbtnl"
        values={field:dict(kind="drag",before=70,down=25,move=75,maximum=100,inverse=False)}
        seen=[]
        class ReadbackOnly(GeneratedDragRPC):
            def control_view(self,diagnose=False):
                view=super().control_view(diagnose)
                view.pop("drags",None)
                return view
        @contextmanager
        def left():
            rpc=ReadbackOnly(values,ordinary={button:(field,68)})
            seen.append(rpc)
            with self.session(rpc) as session:
                yield session
        with _stage_hy_fixture(self,system="identity_open") as (project,game):
            source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
            right=partial(hy_port.start_hy_authored_control_identity_port,self.godot,self.profile,game,
                          port_tree=self.profile["right"]["fingerprint"],dfm_source_sha=source,project=project)
            report=explore(self.profile,left,right,max_depth=2,max_edges=2,prepare_right_first=True,
                           continuous=True,fair_branches=True,report_extra_actions=True,
                           prune_unpaired_actions=True,**adapter._HY_CONTROL_VALUE_COMPARE)
        config=("ttitlemenu.btnconfig",)
        self.assertTrue(any(row["path"]==config+(button,) and row.get("action_window_status")=="diff"
                            for row in report["results"]),report)
        self.assertTrue(any(row.get("at")==config and row.get("kind")=="unsupported_action"
                            and row.get("count",0)>=1 for row in report["frontier"]),report)
        self.assertNotIn(field,[name for rpc in seen for name in rpc.clicks])
        self.assertIn(button,[name for rpc in seen for name in rpc.clicks])

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_raw_config_known_arrow_difference_survives_unknown_other_values(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture
        self.godot=Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile=adapter.title_profile("1"*40,control_identity=True,control_drag=True)
        field="tconfigmenu.bgmvslider"
        button="tconfigmenu.bgmvbtnl"
        values={field:dict(kind="drag",before=70,down=25,move=75,maximum=100,inverse=False)}
        seen=[]
        @contextmanager
        def left():
            # A deliberately different actual generated native scalar
            # after a genuine ordinary button receipt, not a drag event.
            rpc=GeneratedDragRPC(values,ordinary={button:(field,68)})
            seen.append(rpc)
            with self.session(rpc) as session:
                yield session
        with _stage_hy_fixture(self,system="identity_open") as (project,game):
            source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
            right=partial(hy_port.start_hy_authored_control_identity_port,self.godot,self.profile,game,
                          port_tree=self.profile["right"]["fingerprint"],dfm_source_sha=source,project=project)
            report=explore(self.profile,left,right,max_depth=2,max_edges=2,prepare_right_first=True,
                           continuous=True,report_extra_actions=True,prune_unpaired_actions=True,
                           **adapter._HY_CONTROL_VALUE_COMPARE)
        edges={row["path"]:row for row in report["results"]}
        opening=("ttitlemenu.btnconfig",)
        self.assertEqual(edges[opening].get("action_window_status"),"not_run",report)
        result=edges[opening+(button,)]
        self.assertEqual(result.get("action_window_status",result["status"]),"diff",report)
        self.assertTrue(any(button in rpc.clicks for rpc in seen),report)

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_raw_config_and_audio_share_real_action_window_with_independent_unknown_domain(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture, HyGeneratedPortChannelTests
        self.godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile = adapter.title_profile("1"*40, control_identity=True, control_drag=True, audio_starts=True)
        self.assertEqual(self.profile["events"], hy_port._HY_CONTROL_DRAG_AUDIO_EVENTS)
        field, button, entry = "tconfigmenu.bgmvslider", "tconfigmenu.bgmvbtnl", "ttitlemenu.btnconfig"
        values = {field: dict(kind="drag",before=70,down=25,move=75,maximum=100,inverse=False)}
        cues = [{"channel":"ui_se","source":"sysserain02","phase":"before"},
                {"channel":"ui_se","source":"sysserain03","phase":"after"}]
        options={**adapter._HY_CONTROL_VALUE_COMPARE, **hy_port._HY_AUDIO_COVERAGE_COMPARE}
        options["aligned_payload_keys"]={**options["aligned_payload_keys"],"hy.audio.started":("phase","channel")}
        for case in ("config_diff", "config_unknown", "same_config"):
            with self.subTest(case=case), _stage_hy_fixture(self,system="identity_open") as (project,game):
                HyGeneratedPortChannelTests._generated_action_cues(game)
                if case == "config_unknown":
                    (game/"SR/SysSERain03.adp").unlink()
                source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
                class NativeFixture(GeneratedDragRPC):
                    def control_audio_result(self,generation,successor):
                        return {"generation":generation,"successor_generation":successor,
                                **({"status":"observed","starts":cues} if case=="config_unknown"
                                   else {"status":"unverified"})}
                native, live = [], []
                @contextmanager
                def left():
                    rpc=NativeFixture({} if case=="config_unknown" else values,
                                      ordinary={} if case=="config_unknown" else {button:(field,68 if case=="config_diff" else 69)})
                    native.append(rpc)
                    with self.session(rpc) as session:
                        yield session
                @contextmanager
                def right():
                    with hy_port.start_hy_authored_control_identity_port(self.godot,self.profile,game,
                            port_tree=self.profile["right"]["fingerprint"],dfm_source_sha=source,
                            project=project,audio_starts=True) as port:
                        live.append(port)
                        yield port
                report=explore(self.profile,left,right,max_edges=1 if case=="config_unknown" else 2,
                               max_depth=1 if case=="config_unknown" else 2,prepare_right_first=True,
                               continuous=True,report_extra_actions=True,prune_unpaired_actions=True,
                               report_event_counts=True,**options)
                target=(entry,) if case=="config_unknown" else (entry,button)
                edge=next(row for row in report["results"] if row["path"]==target)
                if case=="config_unknown":
                    self.assertEqual((edge["status"],edge["first"]["kind"],edge["first"]["event"]),
                                     ("diff","missing_event","hy.audio.started"),report)
                    self.assertIn({"event":"hy.audio.started","left":2,"right":1},edge["event_count_diffs"]["entries"],report)
                    self.assertNotIn("domain_coverage",edge)
                else:
                    self.assertEqual(edge["domain_coverage"], {"status":"partial","entries":[{
                        "event":"hy.audio.coverage","left":"unverified","right":"observed"}]},report)
                    self.assertNotIn("event_count_diffs",edge)
                    if case=="config_diff":
                        self.assertEqual((edge["status"],edge["first"]["kind"],edge["first"]["event"]),
                                         ("diff","wrong_payload","hy.config.value"),report)
                        self.assertIn("value",edge["first"]["fields"])
                    else:
                        self.assertEqual((edge["status"],edge["first"]["kind"]),("not_run","explore_media_coverage"),report)
                    self.assertTrue(any(button in rpc.clicks for rpc in native),report)
                self.assertTrue(any(tuple(port.history)==target for port in live),report)
                for port in live:
                    port.verify_retained_close()
                    self.assertEqual(port.proc.returncode,0)

    def test_fresh_click_and_successor_only_and_unknown_count(self):
        rpc, diagnostic = GeneratedControlRPC(self.offers), {}
        with self.session(rpc, diagnostic) as left:
            self.assertEqual(left.observe()["enabled"], ["album", "free_play", "unmapped_control_2"])
            self.assertNotIn("unmapped_control_2", left.actions)
            stale = left.actions["album"]
            with left.actions["album"]():
                self.assertEqual(left.observe()["state"]["fields"], {"scene": "album", "selection": "page_1"})
            with left.actions["album_page_two"]():
                self.assertEqual(left.observe()["state"]["fields"], {"scene": "album", "selection": "page_2"})
            with left.actions["album_exit"]():
                self.assertEqual(left.observe()["state"]["fields"], {"scene": "title", "selection": "none"})
            with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), stale():
                self.fail("retired generation sent input")
        self.assertEqual(rpc.clicks, ["ttitlemenu.btnalbum", "talbummenu.pagebtn2", "talbummenu.exitbtn"])
        self.assertEqual(diagnostic, {"catalog_max_candidates": 3, "catalog_max_unmapped": 1,
                                      "native_click_observed": 3, "fresh_successor_observed": 3})

    def test_wide_native_config_catalog_remains_partial_and_unknown_not_dispatched(self):
        state = ("config", "none")
        refs = {"tconfigmenu.bgmvbtnl": state, "tconfigmenu.bgmvbtnr": state,
                "tconfigmenu.btnexit": state,
                **{f"tconfigmenu.generated{i}": state for i in range(42)}}
        rpc = GeneratedControlRPC({state: refs})
        rpc.state = state
        @contextmanager
        def left():
            with self.session(rpc) as session:
                self.assertEqual(len(session.observe()["enabled"]), 45)
                yield session
        @contextmanager
        def right():
            yield SimpleNamespace(header={"schema": 1, **self.profile["right"], "status": "ready"},
                actions={}, observe=lambda: {
                    "state": {"event": "scene.ready", "t_us": 0,
                              "fields": {"scene": "config", "selection": "none"}},
                    "enabled": [], "terminal": False, "catalog_complete": False})
        report = explore(self.profile, left, right, max_edges=0, max_depth=1, report_extra_actions=True)
        self.assertEqual(report["status"], "not_run", report)
        self.assertIn({"at": (), "kind": "unsupported_action", "count": 42}, report["frontier"])
        self.assertEqual(rpc.clicks, [])

    def test_exit_and_external_ranking_are_discovered_not_automatically_activated(self):
        offers = {k: dict(v) for k, v in self.offers.items()}
        offers[("title", "none")].update({"ttitlemenu.btnnetranking": ("title", "none"),
                                          "ttitlemenu.btnexit": ("title", "none")})
        rpc = GeneratedControlRPC(offers)
        with self.session(rpc) as left:
            self.assertIn("internet_ranking", left.observe()["enabled"])
            self.assertIn("quit_game", left.observe()["enabled"])
            self.assertNotIn("internet_ranking", left.actions)
            self.assertNotIn("quit_game", left.actions)
        self.assertEqual(rpc.clicks, [])

    def test_raw_successor_pending_stage_never_becomes_an_offer_or_success(self):
        self.profile = adapter.title_profile("1" * 40, control_identity=True)
        rpc, diagnostic = GeneratedControlRPC(self.offers), {}
        with self.session(rpc, diagnostic) as left:
            with patch.object(rpc, "control_view", return_value="rhythm_update_closed") as poll:
                with self.assertRaisesRegex(Refused, "^explore_view$"):
                    left._read_offer(None, .1, successor=True)
                self.assertTrue(poll.called)
                self.assertTrue(all(c.args == (True,) for c in poll.call_args_list))
            self.assertEqual(diagnostic["control_refusals"], {"successor_view_timeout": 1,
                "successor_view_rhythm_update_closed": 1})
        # A real host deadline may leave the last RPC thread pending. A
        # successful new request belongs to a separately closed/reaped
        # owner scope, not that same timed-out worker.
        rpc, diagnostic = GeneratedControlRPC(self.offers), {}
        next_view = dict(generation=2, candidates=[], catalog_complete=False,
                         state=dict(scene="rhythm_ready", selection="SR01"))
        with self.session(rpc, diagnostic) as left:
            diagnostic.clear()
            with patch.object(rpc, "control_view", side_effect=["rhythm_owned", "rhythm_sheet_closed", next_view]):
                self.assertEqual(left._read_offer(None, 1, successor=True), next_view)
            self.assertEqual(diagnostic, {})
        rpc, diagnostic = GeneratedControlRPC(self.offers), {}
        with self.session(rpc, diagnostic) as left:
            with patch.object(rpc, "control_view", return_value="untrusted stage string"):
                with self.assertRaisesRegex(Refused, "^explore_view$"):
                    left._read_offer(None, 1, successor=True)
            self.assertEqual(diagnostic["control_refusals"], {"successor_view_invalid": 1})
        # Make the unsafe old test continuation deterministic: keep the
        # native RPC in flight past its host deadline, and prove a second
        # request is refused without invoking its provider. Session close
        # then releases and reaps the worker; no deadline is lengthened.
        rpc, diagnostic = GeneratedControlRPC(self.offers), {}
        entered, release = Event(), Event()
        def pending(*args):
            entered.set(); release.wait(2)
            return next_view
        with self.session(rpc, diagnostic) as left:
            try:
                with patch.object(rpc, "control_view", side_effect=pending):
                    with self.assertRaisesRegex(Refused, "^explore_view$"):
                        left._wait_rpc("control_view", True, timeout=.1, operation="successor_view")
                    self.assertTrue(entered.wait(1))
                    with patch.object(rpc, "request_control_view", wraps=rpc.request_control_view) as request:
                        with self.assertRaisesRegex(Refused, "^explore_view$"):
                            left._read_offer(None, 1, successor=True)
                        request.assert_not_called()
            finally:
                release.set()
            self.assertEqual(diagnostic["control_refusals"], {"successor_view_timeout": 1,
                "successor_request_timeout": 1})

    def test_pre_click_timeout_counts_identify_only_the_failed_operation(self):
        for operation, method, refused in (("refresh_request", "request_control_view", False),
                                            ("refresh_view", "control_view", None),
                                            ("watch_control_click", "watch_control_click", False),
                                            ("control_point", "control_point", None)):
            with self.subTest(operation=operation):
                rpc, diagnostic = GeneratedControlRPC(self.offers), {}
                with self.session(rpc, diagnostic) as left:
                    # Initial live discovery works, then exactly one current
                    # operation becomes unavailable. Same comparison status
                    # as before; importantly no pointer submission.
                    with patch.object(rpc, method, return_value=refused):
                        with self.assertRaisesRegex(Refused, "^explore_view$"), left.actions["album"]():
                            self.fail("unverified operation accepted")
                self.assertEqual(diagnostic["control_refusals"], {operation + "_timeout": 1})
                self.assertEqual(rpc.clicks, [])
                self.assertNotIn("native_click_observed", diagnostic)

    def test_pending_rpc_host_deadline_is_the_same_operation_timeout(self):
        for operation, method in (("refresh_request", "request_control_view"),
                                  ("refresh_view", "control_view"),
                                  ("watch_control_click", "watch_control_click"),
                                  ("control_point", "control_point")):
            for error, reason, suffix in ((adapter.TitleOfferHostDeadline("closed_title_host_deadline"),
                                          "explore_view", "timeout"),
                                         (RuntimeError("generated provider fault"),
                                          "explore_action_receipt", "rpc_refused")):
                with self.subTest(operation=operation, suffix=suffix):
                    rpc, diagnostic = GeneratedControlRPC(self.offers), {}
                    with self.session(rpc, diagnostic) as left:
                        original = left.waiter.request_call
                        calls = []
                        def fail_operation(provider, *args, **kwargs):
                            calls.append(provider.__name__)
                            if provider == getattr(rpc, method):
                                raise error
                            return original(provider, *args, **kwargs)
                        with patch.object(left.waiter, "request_call", side_effect=fail_operation):
                            with self.assertRaisesRegex(Refused, "^" + reason + "$"), left.actions["album"]():
                                self.fail("unverified synchronous RPC accepted")
                        self.assertEqual(calls[-1], method)
                        self.assertEqual(calls.count(method), 1)
                    self.assertEqual(diagnostic["control_refusals"], {operation + "_" + suffix: 1})
                    self.assertEqual(rpc.clicks, [])

    def test_control_point_terminal_refusals_are_generation_bound_and_never_send_input(self):
        valid = [{"generation": 1, "refused": reason}
                 for reason in sorted(adapter._CONTROL_POINT_REFUSALS)]
        invalid = [{"generation": 2, "refused": "scope_lost"},
                   {"generation": True, "refused": "scope_lost"},
                   {"generation": 1, "refused": "unknown"},
                   {"generation": 1, "refused": []},
                   {"generation": 1, "refused": "scope_lost", "point": [20, 20]},
                   {"refused": "scope_lost"}]
        for grant, accepted in ([(value, True) for value in valid] +
                                [(value, False) for value in invalid]):
            with self.subTest(grant=grant):
                rpc, diagnostic = GeneratedControlRPC(self.offers), {}
                with self.session(rpc, diagnostic) as left:
                    with patch.object(rpc, "control_point", return_value=grant) as point:
                        reason = "explore_view" if accepted else "explore_action_receipt"
                        with self.assertRaisesRegex(Refused, "^" + reason + "$"), left.actions["album"]():
                            self.fail("terminal refusal authorized a pointer")
                        point.assert_called_once_with(1, 1200)
                label = grant["refused"] if accepted else "invalid"
                self.assertEqual(diagnostic["control_refusals"], {"control_point_" + label: 1})
                self.assertEqual(rpc.clicks, [])
                self.assertNotIn("native_click_observed", diagnostic)

    def test_native_click_terminal_phases_are_generation_bound_and_never_count_as_click(self):
        reply = dict(id="ttitlemenu.btnalbum", generation=1, refused="watch_expired",
                     down="consumed",capture="flat",up="consumed",bridge="not_seen")
        cases = [reply] + [dict(reply, **mutation) for mutation in (
            {"generation": True},{"generation":2},{"id":"ttitlemenu.btnstart"},
            {"down":"native address"},{"capture":[]},{"up":"unknown"},
            {"bridge":"unknown"},{"refused":"other"},{"pointer":1234})]
        for index,value in enumerate(cases):
            with self.subTest(value=value):
                rpc, diagnostic=GeneratedControlRPC(self.offers), {}
                with self.session(rpc,diagnostic) as left, patch.object(
                        rpc,"control_click_result",side_effect=lambda diagnose=False: value if diagnose else None):
                    with self.assertRaisesRegex(Refused,"^"+("explore_view" if index==0 else "explore_action_receipt")+"$"), left.actions["album"]():
                        self.fail("native phase must not count as success")
                self.assertEqual(rpc.clicks,["ttitlemenu.btnalbum"])
                self.assertNotIn("native_click_observed",diagnostic)
                self.assertNotIn("fresh_successor_observed",diagnostic)
                self.assertEqual(diagnostic["control_refusals"],
                    {"control_click_result_"+("watch_expired" if index==0 else "invalid"):1})
                if index==0:
                    self.assertEqual(diagnostic["control_click_failures"],{
                        "ttitlemenu.btnalbum:watch_expired/consumed/flat/consumed/not_seen":1})
                else:
                    self.assertNotIn("control_click_failures",diagnostic)

    def test_story_failed_receipt_is_finite_generation_bound_and_not_an_advance(self):
        self.profile=adapter.title_profile("1"*40,control_identity=True)
        title,story=("title","none"),("story_wait","none")
        entry,identity="ttitlemenu.btnstart","tsubwinunit.meswinmousedown"
        valid={"generation":2,"id":identity,"refused":"story_release_entry_stack"}
        cases=[valid]+[{**valid,**mutation} for mutation in (
            {"generation":True},{"generation":1},{"id":"tsubwinunit.novelwinmousedown"},
            {"refused":"unknown"},{"refused":[]},{"stack":1234},{"status":"native_advance_observed"})]
        for index,packet in enumerate(cases):
            with self.subTest(index=index):
                rpc,diagnostic=GeneratedControlRPC({title:{entry:story},story:{identity:story}}),{}
                def response(diagnose=False):
                    if rpc.clicked and rpc.clicked["id"]==identity:
                        return packet if diagnose else None
                    return rpc.clicked
                with self.session(rpc,diagnostic) as left:
                    with left.actions[entry](): pass
                    with patch.object(rpc,"control_click_result",side_effect=response), \
                            patch.object(adapter,"WAIT_TIMEOUT",.1):
                        with self.assertRaisesRegex(Refused,"^"+("explore_view" if index==0 else "explore_action_receipt")+"$"), \
                                left.actions["advance"]():
                            self.fail("story refusal became an advance")
                self.assertEqual(rpc.clicks,[entry,identity])
                self.assertEqual(diagnostic.get("native_click_observed"),1)
                self.assertEqual(diagnostic.get("fresh_successor_observed"),1)
                self.assertNotIn("native_advance_observed",diagnostic)
                self.assertEqual(diagnostic["control_refusals"],{
                    "control_click_result_"+("story_release_entry_stack" if index==0 else "invalid"):1})
                if index==0:
                    self.assertEqual(diagnostic["control_click_failures"],{identity+":story_release_entry_stack":1})
                else:self.assertNotIn("control_click_failures",diagnostic)

    def test_drag_terminal_gate_is_finite_generation_bound_and_never_accepts_action(self):
        self.profile=adapter.title_profile("1"*40,control_identity=True,control_drag=True)
        field="tconfigmenu.bgmvslider"
        values={field:dict(kind="drag",before=70,down=25,move=75,maximum=100,inverse=False)}
        valid=dict(id=field,generation=2,refused="pump_unclosed",down="consumed",capture="flat",
                   up="consumed",bridge="not_applicable",drag_refusal="up_entry_input")
        valids=[valid, *({**valid,"drag_refusal":gate} for gate in (
            "move_entry_hover_caller", "move_entry_prior_up_returned",
            "move_entry_hover_after_leaf_up", "move_entry_hover_after_root_up",
            "move_entry_hover_during_leaf_up", "move_entry_hover_up_unqualified",
            "move_entry_prior_after_leaf_up_other_sender", "terminal_hover_entry_input",
            "terminal_hover_return_capture", "terminal_hover_unclosed"))]
        bad=[{**valid,**mutation} for mutation in ({"generation":1},{"generation":True},
            {"id":"tconfigmenu.keyvslider"},{"drag_refusal":"private/address/value"},
            {"drag_refusal":[]},{"drag_refusal":"unknown"},{"value":75},
            {"drag_refusal":"move_entry_4d83f8"},{"drag_refusal":"move_entry_prior_foreign_returned"},
            {"drag_refusal":"move_entry_hover_after_root_up_0x700000"},
            {"drag_refusal":"terminal_hover_entry_0x700000"})]
        bad.append({k:v for k,v in valid.items() if k!="drag_refusal"})
        for index,reply in enumerate([*valids,*bad]):
            with self.subTest(reply=reply):
                rpc,diagnostic=GeneratedDragRPC(values),{}
                with self.session(rpc,diagnostic) as left:
                    with left.actions["ttitlemenu.btnconfig"]() as stream:read_trace(self.profile,"left",stream)
                    with patch.object(rpc,"control_click_result",side_effect=lambda diagnose=False:reply if diagnose else None):
                        with self.assertRaisesRegex(Refused,"^"+("explore_view" if index<len(valids) else "explore_action_receipt")+"$"), left.actions[field]():
                            self.fail("failed native drag cannot become an action")
                self.assertNotIn("native_drag_observed",diagnostic)
                self.assertEqual(diagnostic.get("fresh_successor_observed"),1)
                self.assertEqual(diagnostic["control_refusals"],{"control_click_result_"+("pump_unclosed" if index<len(valids) else "invalid"):1})
                if index<len(valids):
                    self.assertEqual(diagnostic["control_drag_failures"],{field+":"+reply["drag_refusal"]:1})
                else:self.assertNotIn("control_drag_failures",diagnostic)

    def test_wrong_receipt_hit_or_unprojected_successor_never_accept(self):
        for fault in ("hit", "sender", "receipt_generation", "unknown_successor", "stale_successor"):
            with self.subTest(fault=fault):
                rpc, diagnostic = GeneratedControlRPC(self.offers, fault=fault), {}
                with self.session(rpc, diagnostic) as left:
                    with self.assertRaises(Refused), left.actions["album"]():
                        self.fail("unverified window yielded acceptance")
                self.assertEqual(diagnostic.get("fresh_successor_observed", 0), 0)
                if fault == "hit":
                    self.assertEqual(rpc.clicks, [])
                if fault in ("hit", "sender", "receipt_generation"):
                    self.assertEqual(diagnostic.get("native_click_observed", 0), 0)

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_shared_explorer_drives_actual_generated_right_from_native_contract(self):
        from test_compare import _stage_hy_fixture
        self.godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        # This test is host-native wire fixture + actual production Godot,
        # never a claim about a stock original process. No routes are fed to
        # explore; its own discovered current offers choose both siblings.
        offers = {k: dict(v) for k, v in self.offers.items()}
        offers[("song_select", "SR01")] = {"tsongselectmenu.btnexit": ("title", "none")}
        live, native = [], []
        @contextmanager
        def left():
            rpc = GeneratedControlRPC(offers)
            native.append(rpc)
            with self.session(rpc) as session:
                yield session
        with _stage_hy_fixture(self, rhythm="ready", album="open") as (project, game):
            @contextmanager
            def right():
                with hy_port.start_hy_authored_pointer_port(self.godot, self.profile, game,
                        port_tree=self.profile["right"]["fingerprint"], project=project,
                        diagnostic=True, album_entry=True, rhythm_entry=True) as port:
                    live.append(port)
                    yield port
            report = explore(self.profile, left, right, max_depth=2, max_edges=4,
                             prepare_right_first=True, continuous=True, report_extra_actions=True)
        expected = {("album",), ("album", "album_page_two"), ("free_play",), ("free_play", "exit")}
        self.assertEqual({edge["path"] for edge in report["results"] if edge.get("action_window_status") == "pass"},
                         expected, report)
        self.assertEqual(report["status"], "not_run", report)
        self.assertTrue(any(row.get("kind") == "unsupported_action" for row in report["frontier"]), report)
        for port in live:
            port.verify_retained_close()
            self.assertEqual(port.proc.returncode, 0)

    def test_story_wire_requires_typed_single_action_and_fresh_dispatch_receipt(self):
        title = ("title","none")
        story = ("story_wait","none")
        identity = "tsubwinunit.meswinmousedown"
        offers = {title:{"ttitlemenu.btnstart":story},story:{identity:story}}
        rpc, diagnostic = GeneratedControlRPC(offers), {}
        with self.session(rpc,diagnostic) as left:
            with left.actions["start"]():
                self.assertEqual(left.observe()["enabled"],["advance"])
            retired=left.actions["advance"]
            with retired():
                self.assertEqual(left.observe()["state"]["fields"],dict(scene="story_wait",selection="none"))
            with self.assertRaises(Refused), retired():
                self.fail("retired action consumed")
        self.assertEqual(diagnostic["native_advance_observed"],1)
        for fault in ("advance_callback_only","stale_successor","receipt_generation"):
            rpc, diagnostic=GeneratedControlRPC(offers,fault=fault),{}
            rpc.state=story
            with self.session(rpc,diagnostic) as left:
                with self.assertRaises(Refused), left.actions["advance"]():
                    self.fail("invalid story receipt accepted")
            self.assertEqual(diagnostic.get("fresh_successor_observed",0),0)
        for ids in (["tsubwinunit.unknown"],sorted(adapter._STORY_IDS)):
            with self.assertRaises(Refused):
                adapter._control_offer(dict(generation=1,candidates=ids,catalog_complete=False,
                    state=dict(scene="story_wait",selection="none")))

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_actual_generated_story_explorer_reports_discovered_hud_unverified_without_input(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture
        self.godot=Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile=adapter.title_profile("1"*40,control_identity=True)
        wait=("story_wait","none")
        hud=("tsubwinunit.auxiliaryone","tsubwinunit.auxiliarytwo")
        manual="tsubwinunit.meswinmousedown"
        offers={("title","none"):{"ttitlemenu.btnstart":wait},wait:{manual:wait,**{k:wait for k in hud}}}
        seen=[]
        @contextmanager
        def left():
            rpc=GeneratedControlRPC(offers);seen.append(rpc)
            with self.session(rpc) as session:
                yield session
        with _stage_hy_fixture(self,system="identity_story") as (project,game):
            source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
            right=partial(hy_port.start_hy_authored_control_identity_port,self.godot,self.profile,game,
                          port_tree="1"*40,dfm_source_sha=source,project=project)
            report=explore(self.profile,left,right,max_depth=3,max_edges=3,prepare_right_first=True,
                           continuous=True,report_extra_actions=True,prune_unpaired_actions=True)
        start=("ttitlemenu.btnstart",)
        self.assertEqual({r["path"] for r in report["results"] if r.get("action_window_status")=="pass"},
                         {start,start+("advance",),start+("advance","advance")},report)
        self.assertEqual(report["status"],"not_run",report)
        self.assertTrue(any(row.get("at")==start and row.get("kind")=="unsupported_action"
                            and row.get("count",0)>=2 for row in report["frontier"]),report)
        self.assertTrue(any(rpc.clicks==["ttitlemenu.btnstart",manual,manual] for rpc in seen),report)
        self.assertTrue(all(not any(name in hud for name in rpc.clicks) for rpc in seen),report)

    @unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT"), "generated live Godot required")
    def test_story_successor_explored_without_authored_route_on_actual_generated_port(self):
        from hashlib import sha256
        from test_compare import _stage_hy_fixture
        self.godot = Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        story=("story_wait","none")
        offers={("title","none"):{"ttitlemenu.btnstart":story},
                story:{"tsubwinunit.meswinmousedown":story}}
        for raw in (False, True):
            with self.subTest(raw_identity=raw):
                self.profile=adapter.title_profile("1"*40,control_catalog=not raw,control_identity=raw)
                live,native=[],[]
                @contextmanager
                def left():
                    rpc=GeneratedControlRPC(offers)
                    native.append(rpc)
                    with self.session(rpc) as session:
                        yield session
                fixture={"system":"identity_story"} if raw else {"story":"repeat"}
                with _stage_hy_fixture(self,**fixture) as (project,game):
                    @contextmanager
                    def right():
                        kwargs={"port_tree":self.profile["right"]["fingerprint"],"project":project}
                        if raw:
                            factory=hy_port.start_hy_authored_control_identity_port
                            kwargs["dfm_source_sha"]=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
                        else:
                            factory=hy_port.start_hy_authored_pointer_port
                            kwargs.update(diagnostic=True,album_entry=True,rhythm_entry=True)
                        with factory(self.godot,self.profile,game,**kwargs) as port:
                            live.append(port)
                            yield port
                    report=explore(self.profile,left,right,max_depth=3,max_edges=3,
                                   prepare_right_first=True,continuous=True,report_extra_actions=True,
                                   prune_unpaired_actions=raw)
                start="ttitlemenu.btnstart" if raw else "start"
                self.assertEqual({edge["path"] for edge in report["results"] if edge.get("action_window_status")=="pass"},
                                 {(start,),(start,"advance"),(start,"advance","advance")},report)
                self.assertEqual(report["status"],"not_run",report)
                self.assertIn(["ttitlemenu.btnstart","tsubwinunit.meswinmousedown","tsubwinunit.meswinmousedown"],
                              [rpc.clicks for rpc in native])
                for port in live:
                    port.verify_retained_close()
                    self.assertEqual(port.proc.returncode,0)
