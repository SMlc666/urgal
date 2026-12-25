import contextlib
from copy import deepcopy
import io
import json
import os
import subprocess
import sys
import time
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

import capture_hy_rhythm_natural as host


MISS = dict(trigger="timeout", tier=0, score_before=0, score_after=0, motion="unresolved")
PREDICTIVE = dict(clock_source="stream", best_clean_candidate="good", interior_good_interval=True,
                  device_refused=False, timing="future_poll_unbounded")
TITLE, SELECTOR = (19, 48), (623, 412)  # generated; not game coordinates
def target(n, kind, p, hover):
    return dict(observation=n, surface=kind, point=list(p), hovered=hover)

TARGETS = [target(1, "title", TITLE, False), target(2, "title", TITLE, True),
           target(3, "free_play_selector", SELECTOR, False),
           target(4, "free_play_selector", SELECTOR, True)]


class Device:
    def __init__(self, targets, final_stage):
        self.actions, self.handlers = [], {}
        self.snapshots = iter(targets)
        self.phase = "waiting_free_play"
        self.final_stage = final_stage
        self.is_detached = False
        self.scripts = 0

    def spawn(self, argv, **kwargs):
        self.actions.append(("spawn", argv, kwargs))
        return 41

    def attach(self, pid):
        self.actions.append(("attach",pid))
        return self

    def on(self, event, handler):
        self.handlers[event] = handler

    def create_script(self, text):
        nav = self.scripts == 0
        self.scripts += 1

        def install(exe, cfg, use_space=False, *paired):
            self.actions.append(("install", exe, nav, use_space))
            if nav:
                self.paired = paired
            else:
                self.rhythm_options = (use_space, *paired)
            return nav and cfg == "SR01" or not nav and cfg["mode"] in ("natural", "predictive", "keyboard")
        return SimpleNamespace(exports_sync=SimpleNamespace(
            install=install, progress=lambda: self.phase,
            latest_target=lambda: next(self.snapshots, None)),
            on=self.on, load=lambda: None)

    def resume(self,pid): self.actions.append(("resume",pid))
    def kill(self,pid): self.actions.append(("kill",pid))
    def detach(self): self.actions.append(("detach",))

class RetainedNaturalTests(unittest.TestCase):
    def create(self, **changes):
        from native.hy_sr_title_pointer import ClosedOfferWaiter
        config = json.loads(host.PROFILE.read_text(encoding="utf-8"))["observer"]
        natural = host.RetainedNatural(config, host.canvas_wire.CanvasCollector())
        api, native = Mock(), Mock()
        natural.native = SimpleNamespace(exports_sync=native)
        native.progress.return_value = "waiting_free_play"
        api.await_closed_title_play.return_value = {
            **dict(status="ready", id=7, selection="SR01", worker=17, window=99, target=TARGETS[2]),
            **changes}
        api.arm_selector_hover.return_value = True
        api.latest_target.return_value = TARGETS[3]
        return natural, SimpleNamespace(pid=41, ui=SimpleNamespace(exports_sync=api)), ClosedOfferWaiter()

    @staticmethod
    def send(natural, event, fields, data=None):
        natural._receive({"type":"send","payload":{"schema":1,"event":event,"fields":fields}}, data)

    @staticmethod
    def send_canvas(natural):
        rows = [dict(kind="frame", seq=0, t_us=10),
                dict(kind="anchor", name="judgment", action_id="first_l", t_us=20, score_delta=0),
                dict(kind="frame", seq=1, t_us=30),
                dict(kind="anchor", name="window_end", action_id="first_l", t_us=30)]
        for row in rows:
            natural._receive({"type":"send","payload":{"schema":1,"event":"hy.canvas.record",
                                                       "record":row,"layout":None}},None)

    def test_same_owned_bootstrap_installs_existing_observers_before_resume(self):
        import capture_hy_inline as inline
        config = json.loads(host.PROFILE.read_text(encoding="utf-8"))["observer"]
        natural = host.RetainedNatural(config, host.canvas_wire.CanvasCollector())
        device, ui, native = Mock(), Mock(), Mock()
        device.spawn.return_value = 41
        session = device.attach.return_value
        session.is_detached = False
        session.create_script.side_effect = [ui, native]
        ui.exports_sync.install.return_value = native.exports_sync.install.return_value = True
        phases = []
        with inline.owned_hy_child(device, ".", Path("SR.exe"), ProcessLookupError,
                                   progress=phases.append, ui_only=True, pointer_title=True,
                                   natural=natural) as live:
            self.assertEqual(live.pid,41)
            self.assertLess(phases.index("install_rhythm"),phases.index("resume"))
            self.assertIs(natural.native,native)
            self.assertIn("hySrFreePlayProbe",session.create_script.call_args_list[0].args[0])
            self.assertIn("hySrCanvasTrace",session.create_script.call_args_list[1].args[0])
            ui.exports_sync.install.assert_called_once_with("SR.exe", "SR01", False, True, False, True)
            native.exports_sync.install.assert_called_once_with("SR.exe", config, True, False, False, False, True)
        device.spawn.assert_called_once()
        device.resume.assert_called_once_with(41)
        device.kill.assert_called_once_with(41)
        session.detach.assert_called_once()

    def test_optional_failed_provider_continues_title_only_after_confirmed_script_destroy(self):
        import capture_hy_inline as inline
        config = json.loads(host.PROFILE.read_text(encoding="utf-8"))["observer"]
        for safe in (True, False):
            with self.subTest(safe=safe):
                natural = host.RetainedNatural(config, host.canvas_wire.CanvasCollector())
                device, ui, native = Mock(), Mock(), Mock()
                device.spawn.return_value = 41
                session = device.attach.return_value
                session.is_detached = False
                session.create_script.side_effect = [ui,native]
                ui.exports_sync.install.return_value = True
                native.exports_sync.install.return_value = False
                native.exports_sync.install_status.return_value = "canvas_unlock_site"
                signals = {}
                native.on.side_effect = lambda name, callback: signals.update({name:callback})
                def unload():
                    if not safe:
                        raise PermissionError("private sentinel")
                    signals["destroyed"]()
                native.unload.side_effect = unload
                phases = []
                with contextlib.ExitStack() as stack:
                    if not safe:
                        stack.enter_context(self.assertRaises(inline.NativeLaunchRefused))
                    with inline.owned_hy_child(device,".",Path("SR.exe"),ProcessLookupError,
                            progress=phases.append,ui_only=True,pointer_title=True,natural=natural):
                        self.assertTrue(natural.disabled)
                        self.assertFalse(natural.prepare_play(None,0,None,lambda:True))
                self.assertIn("site_rhythm_canvas_unlock_site_unavailable",phases)
                self.assertEqual(natural.disabled,safe)
                self.assertEqual(device.resume.call_count,int(safe))
                native.unload.assert_called_once()
                device.kill.assert_called_once_with(41)
                session.detach.assert_called_once()
        api=Mock()
        api.install_status.return_value="/private/unknown"
        self.assertEqual(host.rhythm.install_failure(api),"site_rhythm_unavailable")

    def test_timed_out_optional_install_or_status_rpc_never_unloads_or_resumes_before_owned_close(self):
        import capture_hy_inline as inline
        from threading import Event
        config = json.loads(host.PROFILE.read_text(encoding="utf-8"))["observer"]
        for stage in ("install","status"):
            with self.subTest(stage=stage):
                natural = host.RetainedNatural(config,host.canvas_wire.CanvasCollector())
                device,ui,native=Mock(),Mock(),Mock()
                device.spawn.return_value=41
                session=device.attach.return_value
                session.is_detached=False
                session.create_script.side_effect=[ui,native]
                ui.exports_sync.install.return_value=True
                release,entered=Event(),Event()
                def blocked(*_):
                    entered.set()
                    release.wait(timeout=2)
                    return False
                if stage=="install":
                    native.exports_sync.install.side_effect=blocked
                else:
                    native.exports_sync.install.return_value=False
                    native.exports_sync.install_status.side_effect=blocked
                device.kill.side_effect=lambda _:release.set()
                phases=[]
                with patch.object(host,"NATURAL_INSTALL_SECONDS",.05), \
                        patch.object(host,"NATURAL_INSTALL_STATUS_SECONDS",.05):
                    with self.assertRaises(inline.NativeLaunchRefused):
                        with inline.owned_hy_child(device,".",Path("SR.exe"),ProcessLookupError,
                                progress=phases.append,ui_only=True,pointer_title=True,natural=natural):
                            self.fail("pending optional provider must never resume")
                self.assertTrue(entered.is_set())
                self.assertIn("site_rhythm_rpc_unavailable",phases)
                self.assertIn("rhythm_disable_unverified",phases)
                native.exports_sync.install.assert_called_once()
                self.assertEqual(native.exports_sync.install_status.call_count,int(stage=="status"))
                native.unload.assert_not_called()
                device.resume.assert_not_called()
                device.kill.assert_called_once_with(41)
                session.detach.assert_called_once()
                self.assertIsNone(natural.install_waiter.thread)
                self.assertFalse(natural.disabled)

    def test_prearm_or_equal_high_resolution_receipts_are_still_refused(self):
        for arm, stamp in ((None,1000),(1000,999),(1000,1000)):
            with self.subTest(arm=arm,stamp=stamp):
                natural,_,_=self.create()
                natural.armed_ns=arm
                with patch.object(host,"perf_counter_ns",return_value=stamp):
                    self.send(natural,"hy.rhythm.perform",dict(selection="SR01",phase=3,worker=17))
                self.assertTrue(natural.fault.is_set())
                self.assertTrue(natural.inbox.empty())

    def test_concurrent_submission_cannot_invent_or_retry_native_perform(self):
        from itertools import count
        for mode in ("submission_return", "retry_foreign", "tap_refused"):
            with self.subTest(mode=mode):
                natural, live, waiter = self.create()
                submitted = []
                def tap(_pid, **args):
                    self.assertTrue(args["before_press"]())
                    if mode == "tap_refused":
                        return "native_input_up_unverified"
                    if mode == "retry_foreign":
                        self.send(natural,"hy.rhythm.perform",dict(selection="SR01",phase=3,worker=18))
                        self.send(natural,"hy.rhythm.perform",dict(selection="SR01",phase=3,worker=17))
                def during(read_perform):
                    submitted.append(True)
                    if mode == "retry_foreign":
                        self.assertFalse(read_perform())
                        self.assertFalse(read_perform())  # Must not consume the later row.
                    return True  # A caller's success is not a source receipt.
                ticks=count(1_000_000_000,1000)
                with patch.object(host,"perf_counter_ns",side_effect=lambda:next(ticks)), \
                     patch.object(host,"foreground_owned_client",return_value=99), \
                     patch.object(host,"tap_owned_client",side_effect=tap):
                    self.assertTrue(natural.prepare_play(live,7,waiter,lambda:True))
                    result=natural.play(live,waiter,lambda:True,lambda _:None,observe_during=during)
                self.assertEqual(result,"free_play_selector_input_refused" if mode=="tap_refused" else "perform_unobserved")
                self.assertEqual(submitted,[] if mode=="tap_refused" else [True])
                self.assertIsNone(natural.perform_ns)
                if mode=="retry_foreign":
                    self.assertEqual(natural.inbox.qsize(),1)
                natural.close()
                self.assertIsNone(natural.sealed_result())
                self.assertTrue(waiter.reap_after_close())

    def test_real_host_gate_decodes_current_selected_offer_and_actual_native_events(self):
        from itertools import count
        for mode in ("good","foreign_worker","duplicate","wrong_chart","foreign_window","disabled","early"):
            with self.subTest(mode=mode):
                changes = {"selection":"SR02"} if mode=="wrong_chart" else {"window":101} if mode=="foreign_window" else {}
                natural, live, waiter = self.create(**changes)
                api = live.ui.exports_sync
                if mode=="disabled":
                    api.await_closed_title_play.return_value = {"status":"unavailable"}
                if mode=="early":
                    self.send(natural,"hy.rhythm.perform",dict(selection="SR01",phase=3,worker=17))
                def tap(pid, **args):
                    self.assertEqual(pid,41)
                    self.assertEqual(args["point"],SELECTOR)
                    self.assertTrue(args["recheck"] and args["uncoalesced_move"])
                    self.assertEqual(args["expected_window"],99)
                    self.assertTrue(args["before_press"]())
                    self.send(natural,"hy.rhythm.perform",dict(selection="SR01",phase=3,
                              worker=18 if mode=="foreign_worker" else 17))
                ticks=count(1_000_000_000,1000)
                # Windows CPython 3.12 may return the very same coarse tick
                # at arm and callback. Give the separate high-res clock
                # deterministic ordered arrivals; no sleeps or weakened gate.
                with patch.object(host,"monotonic_ns",return_value=1_000_000_000), \
                        patch.object(host,"perf_counter_ns",side_effect=lambda:next(ticks)), \
                        patch.object(host,"foreground_owned_client",return_value=99), \
                        patch.object(host,"tap_owned_client",side_effect=tap) as tapped:
                    offered = natural.prepare_play(live,7,waiter,lambda:True)
                    if mode in ("wrong_chart","foreign_window","disabled","early"):
                        self.assertFalse(offered)
                        tapped.assert_not_called()
                        continue
                    self.assertTrue(offered)
                    result = natural.play(live,waiter,lambda:True,lambda _:None)
                    tapped.assert_called_once()
                    if mode=="foreign_worker":
                        self.assertEqual(result,"perform_unobserved")
                        continue
                    self.assertEqual(result,"perform")
                    self.assertIsNone(natural.sealed_result())
                    self.send_canvas(natural)
                    self.send(natural,"hy.rhythm.judgment",MISS)
                    if mode=="duplicate":
                        self.send(natural,"hy.rhythm.judgment",MISS)
                        self.assertFalse(natural.finish(live,lambda:True))
                    else:
                        self.assertTrue(natural.finish(live,lambda:True))
                    self.assertIsNone(natural.sealed_result())  # No result before child cleanup.
                    natural.close()
                    sealed = natural.sealed_result()
                    if mode=="duplicate":
                        self.assertIsNone(sealed)
                    else:
                        self.assertEqual(sealed["receipt"],MISS)
                        self.assertEqual(sealed["trace"]["source"],"original")
                        self.assertEqual(sealed["trace"]["records"][-1]["name"],"window_end")
                        self.assertLess(*sealed["host_window"])
                        self.assertEqual(natural.play(live,waiter,lambda:True,lambda _:None),
                                         "free_play_selector_target_unavailable")
                    self.assertTrue(waiter.reap_after_close())


class HostTests(unittest.TestCase):
    def test_paired_keyed_ui_install_refusal_gets_typed_stage_without_resuming_child(self):
        config = json.loads(host.PROFILE.read_text(encoding="utf-8"))["observer"]
        config["mode"] = "keyboard"
        for status, throws, expected in (
                ("wrapper_site", False, "site_ui_wrapper_site_unavailable"),
                ("pump_attach", True, "site_ui_pump_attach_unavailable"),
                ("private sentinel", False, "site_ui_unavailable"),
                (RuntimeError("private status error"), True, "site_ui_unavailable")):
            with self.subTest(status=status, throws=throws):
                device, nav, native = Mock(), Mock(), Mock()
                device.spawn.return_value = 41
                session = device.attach.return_value
                session.is_detached = False
                session.create_script.side_effect = [nav,native]
                if throws:
                    nav.exports_sync.install.side_effect = RuntimeError("private install error")
                else:
                    nav.exports_sync.install.return_value = False
                if isinstance(status, Exception):
                    nav.exports_sync.install_status.side_effect = status
                else:
                    nav.exports_sync.install_status.return_value = status
                phases = []
                result = host.observe(device, ".", Path("SR.exe"), config, ProcessLookupError,
                                      progress=phases.append, paired_start=Mock(), own_child=lambda _: True,
                                      canvas=host.canvas_wire.CanvasCollector(), opportunity_clock=lambda:0,
                                      first_l_keyed_observation=True)
                self.assertEqual(result, (None,expected))
                self.assertEqual(phases, ["attach","closed"])
                nav.exports_sync.install.assert_called_once_with("SR.exe","SR01",False,True,False,False)
                nav.exports_sync.install_status.assert_called_once_with()
                native.exports_sync.install.assert_not_called()
                device.resume.assert_not_called()
                device.kill.assert_called_once_with(41)
                session.detach.assert_called_once()

    def drive(self, targets=TARGETS, *, failure_edge=None, payload=MISS, early=False,
              bypass=False, coincident=False, final_stage="perform_verified",
              refused_before_hover=None, refused_after_hover=None,
              detach_before_hover=False, phase_before_press=None, hover_details=None,
              mode="natural", wire_event="hy.rhythm.judgment", late_selector_rpc=False,
              arm_selector=True, space_admission={"observation": 4, "window": 99, "worker": 17},
              canvas=None, paired_hover_probe=None, hover_evidence_reads=None,
              ended_preview=False, owned_mouse=None, opportunity=None, keyed=False,
              key_dispatch=None, key_submission="unobserved", keyed_observation=False,
              canvas_judgment_delta=35, canvas_input_us=1013261, late_focus=False, before_key_offer=None,
              retain_observed_trace=None):
        device = Device(targets, final_stage)
        pressed, stages = [], []
        stamp, qpc_us = 1000, 900000
        original_create = device.create_script
        real_tap = host.tap_owned_client

        def create(text):
            script = original_create(text)
            if device.scripts == 1:
                def arm(x, y):
                    self.assertEqual((x,y), SELECTOR)
                    return arm_selector
                script.exports_sync.arm_selector_hover = arm
                script.exports_sync.admit_selector_space = lambda after, hwnd: space_admission if (after, hwnd) == (3,99) else None
                def evidence(*args):
                    if hover_evidence_reads is not None:
                        hover_evidence_reads.append(args)
                    if args == (True,):
                        if isinstance(paired_hover_probe, Exception):
                            raise paired_hover_probe
                        return {**(hover_details or {}), **(paired_hover_probe or {})}
                    return hover_details
                script.exports_sync.selector_hover_evidence = evidence
                prior_target = script.exports_sync.latest_target
                def latest():
                    nonlocal tick
                    row = prior_target()
                    if row and row["surface"] == "free_play_selector" and row["hovered"]:
                        if ended_preview and device.paired != (True, False, False):
                            return None  # Model the legacy refused receipt; JS tests exercise real probe logic.
                        if late_selector_rpc:
                            tick += 2
                    return row
                script.exports_sync.latest_target = latest
            return script

        device.create_script = create

        def now_ns():
            return stamp

        def notify(fields):
            if fields is None:
                return
            data = {"schema":1,"event":wire_event,"fields":fields} if isinstance(fields,dict) else fields
            device.handlers["message"]({"type":"send","payload":data}, None)

        def advance_qpc(us):
            nonlocal qpc_us
            qpc_us += us

        def offers(stage):
            nonlocal qpc_us
            if opportunity is None:
                return
            for when, age, fields in opportunity:
                if stage == when:
                    qpc_us = fields["sampled_us"] + age
                    if before_key_offer is not None:
                        before_key_offer(device.handlers["message"], advance_qpc)
                    device.handlers["message"]({"type":"send", "payload":{
                        "schema":1,"event":host.rhythm.OPPORTUNITY_EVENT,"fields":fields}}, None)

        def tap(pid, *, point, size, before_press, recheck, expected_window, uncoalesced_move):
            self.assertIs(uncoalesced_move, point == SELECTOR)
            nonlocal stamp
            self.assertEqual((pid,size,recheck,expected_window),(41,(640,480),True,99))
            if point == SELECTOR:
                if refused_before_hover is not None:
                    return refused_before_hover
                if early:
                    notify(payload)
                offers("before_play")
                if detach_before_hover:
                    device.handlers["detached"]("device-lost")
                if phase_before_press is not None:
                    device.phase = phase_before_press
            if bypass:
                return None
            if owned_mouse is None:
                if not before_press():
                    return "native_input_unexpected_prior_event"
            else:
                error = real_tap(pid, point=point, size=size, before_press=before_press, recheck=recheck,
                                 expected_window=expected_window, uncoalesced_move=uncoalesced_move,
                                 api=owned_mouse, sleep=lambda _: None)
                if error is not None:
                    return error
            if point == SELECTOR and refused_after_hover is not None:
                return refused_after_hover
            pressed.append(point)
            if point == SELECTOR:
                device.phase = device.final_stage
                # Model event ordering explicitly: real Windows counters can
                # return the same value for consecutive calls in this mock.
                if not coincident:
                    stamp += 100
                offers("before_timeout")
                notify(payload)
                offers("after_timeout")
                if canvas is not None and keyed:
                    canvas_event = lambda row: device.handlers["message"]({"type":"send","payload":{
                        "schema":1,"event":"hy.canvas.record","layout":None,"record":row}}, None)
                    if before_key_offer is None:
                        canvas_event(dict(kind="frame", seq=0, t_us=1000000))
                    canvas_event(dict(kind="anchor", name="input_received", action_id="first_l", t_us=canvas_input_us))
                    canvas_event(dict(kind="anchor", name="judgment", action_id="first_l",
                                      score_delta=canvas_judgment_delta, t_us=1013280))
                    canvas_event(dict(kind="frame", seq=1, t_us=1213280))
                    canvas_event(dict(kind="anchor", name="window_end", action_id="first_l", t_us=1213280))
                elif canvas is not None:
                    for record, layout, data in (
                        (dict(kind="frame",seq=0,t_us=5), "rgb565le", b"\x00" * 118 * 82 * 2),
                        (dict(kind="anchor",name="judgment",action_id="first_l",score_delta=0,t_us=10), None, None),
                        (dict(kind="frame",seq=1,t_us=200010), None, None),
                        (dict(kind="anchor",name="window_end",action_id="first_l",t_us=200010), None, None),
                    ):
                        device.handlers["message"]({"type":"send","payload":{"schema":1,
                            "event":"hy.canvas.record","layout":layout,"record":record}},data)
            return "native_input_up_unverified" if point == failure_edge else None

        def select_key(pid, *, expected_window, before_press):
            self.assertEqual((pid, expected_window), (41, 99))
            if early:
                notify(payload)
            provenance = before_press()
            if provenance is None:
                return "selector_key_native_refused"
            hwnd, worker = provenance
            self.assertEqual(hwnd, expected_window)
            if worker == 23:  # distinct native GUI thread in this fixture
                return "selector_key_worker_is_gui"
            pressed.append("space")
            device.phase = device.final_stage
            nonlocal stamp
            if not coincident:
                stamp += 100
            notify(payload)
            return "selector_key_pair_unverified" if failure_edge == "space" else None

        def own_l(pid, *, expected_window, before_press, qpc_us, event_tick, submission, observational):
            self.assertEqual((pid, expected_window, observational), (41,99,keyed_observation))
            self.assertIs(event_tick is None, observational)
            spent = False
            def act():
                nonlocal spent
                self.assertFalse(spent)
                spent = True
                witness = before_press()
                self.assertIsInstance(witness, host.FirstLWindow)
                self.assertEqual(witness.window, expected_window)
                self.assertGreater(qpc_us(), witness.sampled_us)
                pressed.append("L")
                submission.state = key_submission
                if isinstance(key_dispatch, Exception):
                    raise key_dispatch
                return key_dispatch
            return act

        tick = 0
        def now():
            nonlocal tick
            tick += .2
            return tick

        code = json.loads(host.PROFILE.read_text())["observer"]
        code["mode"] = mode
        with (patch.object(host, "tap_owned_client", side_effect=tap),
              patch.object(host, "press_owned_selector_space", side_effect=select_key),
              patch.object(host, "owned_first_l_once", side_effect=own_l),
              patch.object(host, "foreground_owned_client",
                           side_effect=lambda _: 90 if late_focus and "L" in pressed else 99),
              patch.object(host, "monotonic_ns", side_effect=now_ns)):
            paired = paired_hover_probe is not None or opportunity is not None
            value = host.observe(device, Path("/fixture"), Path("/fixture/SR.exe"), code, ValueError,
                                 progress=stages.append, now=now, wait=lambda _:None, timeout=5, canvas=canvas,
                                 paired_start=(lambda: True) if paired else None,
                                 own_child=(lambda pid: pid == 41) if opportunity is not None else None,
                                 opportunity_clock=(lambda: qpc_us) if opportunity is not None else None,
                                 keyed_event_clock=(lambda: 1003) if keyed and not keyed_observation else None,
                                 first_l_keyed_observation=keyed_observation,
                                 retain_observed_trace=retain_observed_trace)
        if canvas is not None:
            self.assertIn(("install",str(Path("/fixture/SR.exe")),False,True), device.actions)
        self.assertIn(("install", str(Path("/fixture/SR.exe")), True, mode == "predictive"), device.actions)
        self.assertEqual(device.paired, (paired, False, False))
        self.assertEqual(device.rhythm_options, (canvas is not None, opportunity is not None,
                                                keyed, keyed_observation, False))
        self.assertEqual(device.actions[-2:], [("kill",41),("detach",)])
        self.assertEqual(stages[-1], "closed")
        return value, pressed, stages

    def test_only_two_verified_clicks_before_native_timeout(self):
        (award, failure), pressed, stages = self.drive()
        self.assertEqual((award,failure,pressed),(MISS,None,[TITLE,SELECTOR]))
        self.assertEqual(stages,["attach","wait_title","wait_selector","wait_first_timeout","closed"])

    def test_opportunity_uses_local_qpc_boundary_without_an_input_or_score_claim(self):
        fields = dict(worker=11, sequence=20, sampled_us=1000000, previous=867795, current=868795)
        def offer(age=200, *, when="before_timeout", **changes):
            return when, age, {**fields, **changes}
        for source, offers, expected in (
            ("offered", (offer(0),), "delivered_fresh"),
            ("offered", (offer(8000),), "delivered_fresh"),
            ("offered", (offer(8001),), "stale"),
            ("offered", (offer(-1),), "refused"),
            ("offered", (offer(sampled_us=900000),), "refused"),
            ("offered", (offer(previous=867500),), "refused"),
            ("offered", (offer(worker=True),), "refused"),
            ("offered", (offer(when="before_play"),), "refused"),
            ("offered", (offer(when="after_timeout"),), "refused"),
            ("offered", (offer(), offer()), "refused"),
            ("offered", (), "transport_missing"),
            ("stale", (), "stale"),
            ("refused", (), "refused"),
            ("missing", (), "missing"),
            ("missing", (offer(),), "refused"),
            ("cadence_noncomparable", (), "cadence_noncomparable"),
            (["invalid source"], (), "refused"),
        ):
            with self.subTest(source=source, offers=offers):
                canvas = host.canvas_wire.CanvasCollector()
                (award, failure), pressed, _stages = self.drive(
                    payload={**MISS, "opportunity":source}, canvas=canvas, opportunity=offers)
                self.assertEqual((award,failure,pressed),
                    ({**MISS, "opportunity":expected}, None, [TITLE,SELECTOR]))
                self.assertEqual([r["name"] for r in canvas.packet()["records"] if "name" in r],
                                 ["judgment","window_end"])

    def test_owned_first_l_requires_window_provenance_dispatch_and_same_native_commit(self):
        offer = dict(worker=11, sequence=2, window=99, tick=1000, sampled_us=1000000,
                     previous=867795, current=868795)
        greatest = dict(trigger="buffered_edge", tier=3, score_before=0, score_after=35, motion="unresolved")
        down, up = [0x26, True, 1007, 70], [0x26, False, 1007, 72]
        receipt = dict(worker=11, window=99, input_us=1013261, judgment_us=1013280,
                       consumed=[3,0,0,down], polls=[[2,0,1000,1000000,[]],
                       [3,0,1013,1013250,[down,up]],[3,1,1013,1013300,[]]])
        dispatch = host.FirstLDispatch(1003250,1003500,1003)
        def drive(*, native=receipt, source=greatest, age=200, action=dispatch,
                  expected="first_l_receipt_unverified", spent=True, **options):
            canvas = host.canvas_wire.CanvasCollector()
            payload = {**source,"keyed_receipt":native} if type(source) is dict else source
            (award, failure), pressed, _ = self.drive(mode="keyboard", canvas=canvas, keyed=True,
                payload=payload, opportunity=(("before_timeout", age, offer),), key_dispatch=action, **options)
            self.assertEqual((award,failure,pressed),
                (greatest if expected is None else None, expected, [TITLE,SELECTOR] + (["L"] if spent else [])))
            self.assertNotIn("keyed_receipt", award or {})

        drive(expected=None)
        cue = ("before_timeout", 200, offer)
        (award, failure), pressed, stages = self.drive(mode="keyboard", keyed=True,
            canvas=host.canvas_wire.CanvasCollector(), payload={**greatest,"keyed_receipt":receipt},
            opportunity=(cue,cue), key_dispatch=dispatch)
        self.assertEqual((award,failure,pressed),(None,"first_l_receipt_unverified",[TITLE,SELECTOR,"L"]))
        self.assertIn("keyed_admission:duplicate_refused:unobserved:unobserved:submitted:returned_full", stages)
        drive(age=8001, expected="first_l_opportunity_unavailable", spent=False)
        drive(age=32_000_001, expected="first_l_opportunity_unavailable", spent=False)
        drive(action="first_l_pair_unverified", expected="first_l_dispatch_refused")
        drive(native=None)
        drive(source=MISS)
        drive(source={**greatest,"tier":1,"score_after":0})
        drive(source="context_unavailable")
        drive(canvas_judgment_delta=8)
        drive(canvas_input_us=1013260)
        drive(late_focus=True)
        for mutate in (
            lambda r: r["consumed"].__setitem__(2,1),
            lambda r: r["consumed"].__setitem__(3,[0x26,True,1007,71]),
            lambda r: r["polls"][1][4][0].__setitem__(2,1003),  # Same ms as our dispatch.
            lambda r: r["polls"][1].__setitem__(3,1003200),  # Already fetched before dispatch.
            lambda r: r["polls"][2].__setitem__(1,2),  # Missing re-poll.
            lambda r: r["polls"][1][4].append([0x26,True,1009,74]),
            lambda r: r["polls"].pop(),
            lambda r: r.__setitem__("worker",17),
            lambda r: r.__setitem__("window",90),
            lambda r: r.__setitem__("judgment_us",1055000),
        ):
            corrupt = deepcopy(receipt)
            mutate(corrupt)
            drive(native=corrupt)

    def test_capture_observation_does_not_load_host_winmm_or_fall_back_to_strict(self):
        fixture = Path("/fixture")
        fake_frida = SimpleNamespace(__version__=host.VERSION, get_local_device=lambda:object(),
                                     ProcessNotFoundError=ValueError)
        fake_os = SimpleNamespace(name="nt", environ={})
        with (patch.dict(sys.modules, {"frida":fake_frida}), patch.object(host, "os", fake_os),
              patch.object(host, "get_clock_info", return_value=SimpleNamespace(implementation="QueryPerformanceCounter()")),
              patch.object(host, "verified_game", return_value=(fixture,fixture/"SR.exe")),
              patch.object(host, "_profile", return_value={"mode":"natural"}),
              patch.object(host, "first_l_event_clock", side_effect=host.FirstLClockUnavailable(
                  "first_l_winmm_api_unavailable")) as host_clock,
              patch.object(host, "observe", return_value=(None,"generated_result")) as observe):
            opts = dict(first_l_keyed=True, canvas=host.canvas_wire.CanvasCollector(),
                        paired_start=lambda:True, own_child=lambda _:True)
            self.assertEqual(host.capture(fixture, lambda _:None, first_l_keyed_observation=True, **opts),
                             (None,"generated_result"))
            self.assertTrue(observe.call_args.kwargs["first_l_keyed_observation"])
            self.assertEqual(observe.call_args.args[3]["mode"],"keyboard")
            self.assertIsNone(observe.call_args.kwargs["keyed_event_clock"])
            host_clock.assert_not_called()
            self.assertEqual(host.capture(fixture, lambda _:None, **opts),
                             (None,"first_l_winmm_api_unavailable"))
            host_clock.assert_called_once_with()
            observe.assert_called_once()

    def test_scored_observation_is_never_a_strict_receipt_even_with_usable_motion(self):
        offer = dict(worker=11, sequence=2, window=99, tick=1000, clock="winmm", sampled_us=1000000,
                     previous=867795, current=868795)
        greatest = dict(trigger="buffered_edge", tier=3, score_before=0, score_after=35, motion="unresolved")
        # WinMM plateaus. DI can use a finer stamp without proving whether
        # the event was generated before or after the host submitted.
        down, up = [0x26, True, 1007, 70], [0x26, False, 1007, 72]
        receipt = dict(worker=11, window=99, input_us=1013261, judgment_us=1013280, clock="winmm",
                       consumed=[3,0,0,down], polls=[[2,0,1000,1000000,[]],
                       [3,0,1000,1013250,[down,up]],[3,1,1000,1013300,[]]])
        dispatch = host.FirstLObservedDispatch(1003250,1003500)
        row = host.Row(1,0,869395,6)

        def drive(*, native=receipt, cue=offer, action=dispatch, expected="motion_unverified",
                  frame_dy=None, join_stage="judgment_join_refused", clock_relation=None, **opts):
            canvas = host.canvas_wire.CanvasCollector()
            retained = []
            if frame_dy is not None:
                original = canvas.packet
                def packet(**scope):
                    packet = original(**scope)
                    anchors = [r for r in packet["records"] if r["kind"] == "anchor"]
                    frames = [dict(kind="frame",seq=i,t_us=t,note_dy=dy) for i,(t,dy)
                              in enumerate(zip((1000000,1033280,1063280,1103280,1143280,1183280,1213280),
                                               frame_dy, strict=True))]
                    return {**packet, "records":sorted(frames + anchors, key=lambda r:r["t_us"])}
                canvas.packet = packet
            (award, failure), pressed, stages = self.drive(mode="keyboard", keyed=True, keyed_observation=True,
                canvas=canvas, payload={**greatest,"keyed_receipt":native},
                opportunity=(("before_timeout",200,cue),), key_dispatch=action,
                retain_observed_trace=retained.append, **opts)
            self.assertEqual(len(retained), 0 if expected in (None, "canvas_unverified") else 1)
            if retained:
                self.assertEqual(retained[0], canvas.packet())
            self.assertEqual((award,failure,pressed),(None,"first_l_receipt_unverified",[TITLE,SELECTOR,"L"]))
            phase = host.rhythm.keyed_hit_phase({"payload":{"fields":{"keyed_receipt":native}}}) if expected == "bounce_observed" else None
            self.assertEqual([s for s in stages if s.startswith(host.rhythm.HIT_PHASE_PREFIX)], [phase] if phase else [])
            label = "unobserved:unobserved" if expected is None else "offered:unattributed_great_" + expected
            crumb = "keyed_admission:delivered_fresh:" + label + ":submitted:returned_full"
            if expected is None:
                crumb += ":" + ("post_join_scope_refused" if opts.get("late_focus") else join_stage)
            elif clock_relation is not None:
                crumb += ":" + clock_relation
                admission = host.rhythm.keyed_admission(crumb)
                self.assertEqual(admission["clock_relation"], clock_relation)
                self.assertIs(admission["host_attributed"], False)
            self.assertEqual([s for s in stages if s.startswith(host.rhythm.KEYED_ADMISSION_PREFIX)], [crumb])
            self.assertNotIn("returned_full:buffered_edge", repr(stages))

        drive()
        drive(frame_dy=[0,16,8,0,0,0,0], expected="bounce_observed")
        drive(frame_dy=[0,0,0,0,0,0,0], expected="flat_observed")
        drive(canvas_judgment_delta=8, expected="canvas_unverified")
        # Optional timing cannot change the strict host-attribution refusal.
        for phase in ([2,3], [True,3], [5,3], [2,0], [2,3,4], "foreign"):
            drive(native={**receipt, "hit_phase":phase}, frame_dy=[0,16,8,0,0,0,0], expected="bounce_observed")
        coarse_receipt = deepcopy(receipt)
        coarse_receipt["clock"] = "winmm_coarse"
        for row_value in coarse_receipt["polls"]:
            row_value.append(996)
        coarse_receipt["polls"][1][4][0][2] = coarse_receipt["consumed"][3][2] = 996
        coarse_receipt["polls"][1][4][1][2] = 996
        coarse_offer = {**offer,"coarse_tick":996,"clock":"winmm_coarse"}
        coarse_action = host.FirstLObservedDispatch(1003250,1003500,996,996)
        drive(native=coarse_receipt,cue=coarse_offer,action=coarse_action,
              frame_dy=[0,16,8,0,0,0,0],expected="bounce_observed",
              clock_relation="coarse_bucket_unattributed")
        # Coarse equality can refine only native observation, never the
        # strict key receipt, and a false source cannot borrow that sample.
        coarse_message={"type":"send","payload":{"schema":1,"event":"hy.rhythm.judgment",
            "fields":{**greatest,"keyed_receipt":coarse_receipt}}}
        with self.assertRaises(host.rhythm.RhythmUnavailable):
            host.rhythm.decode_keyed(coarse_message,None,target=row,offer=coarse_offer,dispatch=coarse_action)
        for before,after in ((None,996),(996,None),(995,996),(996,997)):
            drive(native=coarse_receipt,cue=coarse_offer,
                  action=host.FirstLObservedDispatch(1003250,1003500,before,after),
                  expected=None,join_stage="judgment_join_edge_tick_before_empty")
        for reason, mutate in (
            ("edge_tick_before_empty",lambda r:r["polls"][1].__setitem__(5,None)),
            ("edge_tick_before_empty",lambda r:r["polls"][1].__setitem__(3,1003300)),
            ("qpc_unverified",lambda r:r["polls"][1].__setitem__(3,1003200)),
            ("edge_tick_before_empty",lambda r:r["polls"][1][4][1].__setitem__(2,997)),
            ("buffer_unverified",lambda r:r["polls"][1][4][1].__setitem__(1,True)),
            ("edge_order_unverified",lambda r:r["polls"][1][4][1].__setitem__(3,70)),
            ("consumed_copy_unverified",lambda r:r["consumed"].__setitem__(2,1)),
            ("refused",lambda r:r.__setitem__("worker",17)),
            ("refused",lambda r:r["polls"][1][4][0].__setitem__(0,0x27)),
        ):
            corrupted=deepcopy(coarse_receipt); mutate(corrupted)
            drive(native=corrupted,cue=coarse_offer,action=coarse_action,expected=None,
                  join_stage="judgment_join_"+reason)
        # Same-ms DI can be observed without ever becoming an attributable key.
        same_ms = deepcopy(receipt)
        same_ms["polls"][1][4][0][2] = same_ms["consumed"][3][2] = 1000
        drive(native=same_ms)
        message = {"type":"send","payload":{"schema":1,"event":"hy.rhythm.judgment",
                   "fields":{**greatest,"keyed_receipt":same_ms}}}
        with self.assertRaises(host.rhythm.RhythmUnavailable):
            host.rhythm.decode_keyed(message, None, target=row, offer=offer, dispatch=dispatch)
        with self.assertRaises(host.rhythm.ObservationJoinRefused) as missing_dispatch:
            host.rhythm.decode_keyed_observation(message, None, target=row, offer=offer, dispatch=None)
        self.assertEqual(missing_dispatch.exception.stage, "judgment_join_dispatch_unavailable")
        # Same game-shaped judgment and immutable down copy in both cases:
        # an up at the next nonempty drain qualifies only the observation,
        # while an empty drain immediately after down never proves release.
        split = deepcopy(receipt)
        split_up = split["polls"][1][4].pop()
        split["polls"].insert(2, [3,1,1000,1013290,[split_up]])
        split["polls"][3][1] = 2
        drive(native=split)
        no_up = deepcopy(receipt)
        no_up["polls"][1][4].pop()
        drive(native=no_up, expected=None, join_stage="judgment_join_release_unobserved")
        def skip_frame(r):
            r["polls"][1][0] = r["polls"][2][0] = r["consumed"][0] = 4

        for reason, mutate in (
            ("qpc_unverified", lambda r: r["polls"][1].__setitem__(3,1003200)),
            ("qpc_unverified", lambda r: r.__setitem__("judgment_us",1053251)),
            ("buffer_unverified", skip_frame),
            ("buffer_unverified", lambda r: r["polls"][1][4][1].__setitem__(1,True)),
            ("edge_order_unverified", lambda r: r["polls"][1][4][1].__setitem__(3,70)),
            ("edge_tick_before_empty", lambda r: r["polls"][1][4][0].__setitem__(2,999)),
            ("consumed_copy_unverified", lambda r: r["consumed"].__setitem__(2,1)),
            ("refused", lambda r: r["polls"][1][4][0].__setitem__(0,0x27)),
            ("refused", lambda r: r.pop("clock")),
            ("refused", lambda r: r.pop("worker")),
            ("refused", lambda r: r.__setitem__("worker",17)),
        ):
            with self.subTest(reason=reason):
                corrupted = deepcopy(receipt)
                mutate(corrupted)
                drive(native=corrupted, expected=None, join_stage="judgment_join_" + reason)
        for stamp, reason in ((1065, "edge_tick_beyond_span"), (1000+0x80000000, "edge_tick_half_wrap")):
            bad = deepcopy(receipt)
            bad["polls"][1][4][0][2] = stamp
            bad["polls"][1][4][1][2] = stamp
            drive(native=bad, expected=None, join_stage="judgment_join_" + reason)
            wrong_copy = deepcopy(bad)
            wrong_copy["consumed"][3] = list(down)
            drive(native=wrong_copy, expected=None, join_stage="judgment_join_consumed_copy_unverified")
        drive(late_focus=True, expected=None)

        # Sample the existing host path without waiting for real inbox timeouts.
        # These all produced one identical refusal crumb before receipt_stage.
        from queue import Queue
        class ImmediateQueue(Queue):
            def get(self, *_args, **_kwargs):
                return super().get(block=False)
        unjoined = deepcopy(receipt)
        unjoined["polls"][1][3] = 1003200  # Real-shaped poll, but fetched before submission.
        for payload, producer, late, stage in (
            (None, "perform_verified", False, "terminal_not_read"),
            (None, "complete", False, "producer_complete_not_read"),
            ("test-only-private-text", "complete", False, "terminal_payload_refused"),
            ({**greatest,"keyed_receipt":unjoined}, "complete", False, "judgment_join_qpc_unverified"),
            ({**greatest,"keyed_receipt":receipt}, "complete", True, "post_join_scope_refused"),
        ):
            with self.subTest(stage=stage), patch.object(host, "Queue", ImmediateQueue):
                retained = []
                result, pressed, stages = self.drive(mode="keyboard", keyed=True, keyed_observation=True,
                    payload=payload, final_stage=producer, late_focus=late, canvas=host.canvas_wire.CanvasCollector(),
                    opportunity=(("before_timeout",200,offer),), key_dispatch=dispatch,
                    retain_observed_trace=retained.append)
                self.assertEqual((result,pressed,retained),
                                 ((None,"first_l_receipt_unverified"),[TITLE,SELECTOR,"L"],[]))
                self.assertIn("keyed_admission:delivered_fresh:unobserved:unobserved:submitted:returned_full:"
                              + stage, stages)
                self.assertNotIn("test-only-private-text", repr(stages))

        # Ordinary 32-bit rollover in the same clock, never a guessed offset.
        wrapped = deepcopy(receipt)
        wrapped["polls"][0][2] = 0xfffffff8
        wrapped["polls"][1][2], wrapped["polls"][2][2] = 1, 5
        wrapped["polls"][1][4][0][2] = wrapped["consumed"][3][2] = 0xffffffff
        wrapped["polls"][1][4][1][2] = 0
        drive(native=wrapped, cue={**offer,"tick":0xfffffff8},
              action=host.FirstLObservedDispatch(1003250,1003500))
        self.assertIsNone(host.rhythm.keyed_admission(
            "keyed_admission:delivered_fresh:offered:unattributed_great_bounce_observed:first_l_clock_refused:pre_submit"))

    def test_keyed_failure_keeps_host_admission_separate_from_typed_native_terminal(self):
        value = dict(worker=11, sequence=2, window=99, tick=1000, sampled_us=1000000,
                     previous=867795, current=868795)
        late = ("before_timeout", 8001, value)
        fresh = ("before_timeout", 200, value)
        for offers, source, expected, native in (
            ((), "offered", "no_callback", "native_timeout"),
            ((), "missing", "no_callback", "native_timeout"),
            ((), "cadence_noncomparable", "no_callback", "native_timeout"),
            ((), "stale", "no_callback", "native_timeout"),
            ((late,), "offered", "freshness_budget_exceeded", "native_timeout"),
            ((("before_timeout", -1, value),), "offered", "freshness_sample_ahead", "native_timeout"),
            ((("before_timeout", 201, {**value, "sampled_us":32_899_800}),), "offered",
             "freshness_trial_expired", "native_timeout"),
            ((("before_timeout", 200, {**value,"window":90}),), "offered", "state_refused", "native_timeout"),
            ((("before_timeout", 200, {**value,"worker":True}),), "offered", "decode_refused", "native_timeout"),
            ((("before_play", 200, value),), "offered", "arming_refused", "native_timeout"),
            ((late,fresh), "offered", "duplicate_refused", "native_timeout"),
            ((), "offered", "no_callback", "private invalid marker"),
            ((), "unobserved", "no_callback", "native_timeout"),
            ((), "missing", "no_callback", "context_unavailable"),
            ((), "offered", "no_callback", "first_l_observer_clock_unavailable"),
        ):
            with self.subTest(expected=expected, source=source, native=native):
                canvas = host.canvas_wire.CanvasCollector()
                (award,failure),pressed,stages = self.drive(mode="keyboard", canvas=canvas, keyed=True,
                    opportunity=offers, wire_event="hy.rhythm.keyed-terminal",
                    payload={"native":native,"source":source})
                self.assertEqual((award,failure,pressed),
                                 (None,"first_l_opportunity_unavailable",[TITLE,SELECTOR]))
                if native != "native_timeout" or source == "unobserved":
                    source = native = "unobserved"
                self.assertEqual([s for s in stages if s.startswith("keyed_admission:")],
                                 [f"keyed_admission:{expected}:{source}:{native}:not_requested:not_reached"])

        (award,failure),pressed,stages = self.drive(mode="keyboard", canvas=host.canvas_wire.CanvasCollector(),
            keyed=True, opportunity=(), payload="trial_mismatch")
        self.assertEqual((award,failure,pressed),(None,"first_l_opportunity_unavailable",[TITLE,SELECTOR]))
        self.assertIn("keyed_admission:no_callback:unobserved:unobserved:not_requested:not_reached", stages)

    def test_keyed_offer_uses_original_qpc_boundaries_and_fixed_refusal_names(self):
        classify = host.rhythm.keyed_offer_time_refusal
        for received, expected in (
            (None, "freshness_clock_unavailable"), (True, "freshness_clock_unavailable"),
            (-1, "freshness_clock_unavailable"), (2**53, "freshness_clock_unavailable"),
            (999999, "freshness_sample_ahead"), (1000000, None), (1008000, None),
            (1008001, "freshness_budget_exceeded"), (32900001, "freshness_trial_expired"),
        ):
            self.assertEqual(classify(900000,1000000,received), expected)
        self.assertIsNone(classify(900000,32899800,32900000))  # Exact trial deadline.
        for reason in host.rhythm.KEYED_FRESHNESS_REFUSALS:
            prefix = f"keyed_admission:{reason}:offered:context_unavailable:"
            self.assertIsNotNone(host.rhythm.keyed_admission(prefix + "not_requested:not_reached"))
            self.assertIsNone(host.rhythm.keyed_admission(prefix + "submitted:returned_full"))

    def test_deferred_optics_cannot_block_next_scalar_on_same_host_callback(self):
        # Deterministic callback-cost model: 6 ms transport + 3 ms synchronous
        # matching would exceed 8 ms. No wall-clock sleeps and no sent real key.
        from types import SimpleNamespace
        offer = dict(worker=11, sequence=2, window=99, tick=1000, clock="winmm",
                     sampled_us=1000000, previous=867795, current=868795)
        for deferred in (False, True):
            canvas = host.canvas_wire.CanvasCollector(defer_optics=deferred)
            matches = []
            def precede(deliver, advance):
                def displacement(_layout, _data, cursor):
                    matches.append(cursor)
                    advance(3000)
                    return 0
                canvas.optics = SimpleNamespace(displacement=displacement)
                deliver({"type":"send","payload":{"schema":1,"event":"hy.canvas.record","layout":"rgb565le",
                         "pcm_cursor":868000,"record":{"kind":"frame","seq":0,"t_us":999900}}},
                        b"\0" * host.canvas_wire.ROI_PIXELS * 2)
            (award, failure), requested, stages = self.drive(mode="keyboard", canvas=canvas, keyed=True,
                keyed_observation=True, before_key_offer=precede, opportunity=(("before_timeout",6000,offer),),
                wire_event="hy.rhythm.keyed-terminal", payload={"native":"context_unavailable","source":"offered"},
                key_dispatch="first_l_pair_unverified", key_submission="returned_zero")
            self.assertIsNone(award)
            if deferred:
                self.assertEqual((requested,failure),([TITLE,SELECTOR,"L"],"first_l_dispatch_refused"))
                self.assertIn("keyed_admission:delivered_fresh:offered:context_unavailable:"
                              "first_l_pair_unverified:returned_zero", stages)
                self.assertEqual(matches, [])  # No materialization on this failed trial.
                canvas.cancel_deferred_optics()
                self.assertIsNone(canvas.packet())
            else:
                self.assertEqual((requested,failure),([TITLE,SELECTOR],"first_l_opportunity_unavailable"))
                self.assertIn("keyed_admission:freshness_budget_exceeded:offered:context_unavailable:"
                              "not_requested:not_reached", stages)
                self.assertEqual(matches, [868000])

    def test_keyed_admission_keeps_dispatch_reason_and_os_return_orthogonal(self):
        offer = dict(worker=11,sequence=2,window=99,tick=1000,sampled_us=1000000,previous=867795,current=868795)
        for action, observed, reason, phase in (
            ("first_l_clock_refused", "unobserved", "first_l_clock_refused", "pre_submit"),
            ("first_l_opportunity_stale", "unobserved", "first_l_opportunity_stale", "pre_submit"),
            ("first_l_pair_unverified", "returned_zero", "first_l_pair_unverified", "returned_zero"),
            ("first_l_pair_unverified", "returned_partial", "first_l_pair_unverified", "returned_partial"),
            ("first_l_pair_unverified", "returned_full", "first_l_pair_unverified", "returned_full"),
            (OSError("private exception"), "returned_partial", "dispatch_unobserved", "returned_partial"),
            (OSError("private exception"), "unobserved", "dispatch_unobserved", "unobserved"),
            ("private exception", "unobserved", "dispatch_unobserved", "unobserved"),
        ):
            with self.subTest(reason=reason,phase=phase):
                canvas = host.canvas_wire.CanvasCollector()
                (award,failure),attempts,stages = self.drive(mode="keyboard", canvas=canvas, keyed=True,
                    opportunity=(("before_timeout",200,offer),), wire_event="hy.rhythm.keyed-terminal",
                    payload={"native":"context_unavailable","source":"offered"},
                    key_dispatch=action,key_submission=observed)
                self.assertEqual((award,failure,attempts),
                                 (None,"first_l_dispatch_refused",[TITLE,SELECTOR,"L"]))
                self.assertEqual([s for s in stages if s.startswith("keyed_admission:")],[
                    "keyed_admission:delivered_fresh:offered:context_unavailable:" + reason + ":" + phase])
                self.assertNotIn("private exception",repr(stages))

    def test_ended_preview_uses_only_the_paired_owned_click_before_deadline(self):
        from test_windows_game_input import UncoalescedMoveTests

        class Mouse(UncoalescedMoveTests.Motion):
            def __init__(self):
                super().__init__()
                self.foreground = 99

            def GetWindowThreadProcessId(self, window, result):
                result._obj.value = 41 if window in (99, 100) else 50
                return 1

            def GetClientRect(self, _window, rect):
                rect._obj.right, rect._obj.bottom = 640, 480
                return 1

            def WindowFromPoint(self, point):
                return 100 if -100 <= point.x < 540 and 40 <= point.y < 520 else 50

        for paired, late in ((False, False), (True, False), (True, True)):
            with self.subTest(paired=paired, late=late):
                mouse = Mouse()
                outcome, pressed, stages = self.drive(
                    ended_preview=True, paired_hover_probe={} if paired else None,
                    late_selector_rpc=late, owned_mouse=mouse)
                accepted = paired and not late
                self.assertEqual(mouse.flags, [2, 4, 0xe001] + ([2, 4] if accepted else []))
                self.assertEqual(pressed, [TITLE, SELECTOR] if accepted else [TITLE])
                self.assertEqual(outcome, (MISS, None) if accepted else (None, "free_play_selector_input_refused"))
                if late:
                    self.assertIn("selector_hover_probe:unknown:unknown:receipt_after_deadline", stages)

    def test_opt_in_final_canvas_is_local_and_does_not_send_a_rhythm_key(self):
        canvas = host.canvas_wire.CanvasCollector()
        (award, failure), pressed, _ = self.drive(canvas=canvas)
        self.assertEqual((award, failure, pressed), (MISS, None, [TITLE, SELECTOR]))
        self.assertEqual(canvas.summary()["fresh_crops"], 1)
        self.assertEqual(canvas.summary()["note"], "unidentified")
        self.assertEqual(canvas.packet()["records"][0], {"kind":"frame","seq":0,"t_us":5})

    def test_selector_binding_refusal_never_taps_play(self):
        result, pressed, stages = self.drive(arm_selector=False)
        self.assertEqual((result, pressed), ((None, "free_play_selector_input_refused"), [TITLE]))
        self.assertIn("selector_input_hover_binding_unavailable", stages)
        self.assertNotIn("wait_first_timeout", stages)

    def test_late_selector_rpc_never_sends_play_even_with_valid_hover(self):
        result, pressed, stages = self.drive(late_selector_rpc=True)
        self.assertEqual((result, pressed), ((None, "free_play_selector_input_refused"), [TITLE]))
        self.assertNotIn("wait_first_timeout", stages)

    def test_paired_hover_probe_classifies_only_bounded_failure_and_does_not_press(self):
        evidence = dict(cursor="point", route="target", queue="unobserved")
        for opts, native, classification in (
            (dict(late_selector_rpc=True), dict(probe="issued", hit="same_binding"),
             "issued:same_binding:receipt_after_deadline"),
            (dict(targets=TARGETS[:3]), dict(probe="pump_revoked", hit="different_binding"),
             "pump_revoked:different_binding:no_late_receipt"),
            (dict(targets=TARGETS[:3]), dict(probe="read_selector_preview", hit="same_binding"),
             "read_selector_preview:same_binding:no_late_receipt"),
            (dict(targets=TARGETS[:3]), dict(probe="read_flip_panel_capture", hit="same_binding"),
             "read_flip_panel_capture:same_binding:no_late_receipt"),
            (dict(targets=TARGETS[:3]), dict(probe="read_witness_changed", hit="same_binding"),
             "read_witness_changed:same_binding:no_late_receipt"),
            (dict(targets=TARGETS[:3]), dict(probe="read_unapproved_field", hit="same_binding"),
             "unknown:same_binding:no_late_receipt"),
            (dict(targets=TARGETS[:3]), dict(probe="raw:bad", hit=["not a category"]),
             "unknown:unknown:no_late_receipt"),
        ):
            with self.subTest(classification=classification):
                reads = []
                result, pressed, stages = self.drive(**opts, hover_details=evidence,
                                                    paired_hover_probe=native, hover_evidence_reads=reads)
                self.assertEqual(reads, [(True,)])
                self.assertEqual((result, pressed), ((None, "free_play_selector_input_refused"), [TITLE]))
                self.assertIn("selector_input_hover_missing", stages)
                self.assertIn("selector_hover_evidence:point:target:unobserved", stages)
                self.assertEqual([s for s in stages if s.startswith("selector_hover_probe:")],
                                 ["selector_hover_probe:" + classification])
        reads = []
        _, _, stages = self.drive(late_selector_rpc=True, hover_details=evidence, hover_evidence_reads=reads)
        self.assertEqual(reads, [()])
        self.assertFalse(any(s.startswith("selector_hover_probe:") for s in stages))

        reads.clear()
        result, pressed, stages = self.drive(targets=TARGETS[:3], paired_hover_probe=ValueError("mock"),
                                            hover_evidence_reads=reads)
        self.assertEqual(reads, [(True,)])
        self.assertEqual((result, pressed), ((None, "free_play_selector_input_refused"), [TITLE]))
        self.assertIn("selector_hover_evidence:unknown:unknown:unobserved", stages)
        self.assertIn("selector_hover_probe:unknown:unknown:no_late_receipt", stages)

        reads.clear()
        result, pressed, stages = self.drive(paired_hover_probe={}, hover_evidence_reads=reads)
        self.assertEqual((result, pressed, reads), ((MISS, None), [TITLE, SELECTOR], []))
        self.assertFalse(any(s.startswith("selector_hover_probe:") for s in stages))

    def test_predictive_stage_has_title_click_and_one_selector_space_but_no_note_key(self):
        args = dict(mode="predictive", wire_event="hy.rhythm.key-window")
        (award, failure), pressed, stages = self.drive(payload=PREDICTIVE, **args)
        self.assertEqual((award, failure, pressed), (PREDICTIVE, None, [TITLE, "space"]))
        self.assertIn("observe_first_key_window", stages)
        (award, failure), pressed, _ = self.drive(payload="predictive_input_seen", **args)
        self.assertEqual((award, failure, pressed), (None, "predictive_input_seen", [TITLE, "space"]))
        for bad_wire in (dict(timing="ready"), dict(interior_good_interval=1),
                         dict(best_clean_candidate="bad"), dict(clock_source="wall_clock"), dict(key_sent=1)):
            (award, failure), _, _ = self.drive(payload={**PREDICTIVE, **bad_wire}, **args)
            self.assertEqual((award, failure), (None, "observer_refused"))
        for mode, wire, wrong in (("natural", "hy.rhythm.key-window", PREDICTIVE),
                                  ("predictive", "hy.rhythm.judgment", MISS)):
            (award, failure), _, _ = self.drive(mode=mode, payload=wrong, wire_event=wire)
            self.assertEqual((award, failure), (None, "observer_refused"))

    def test_predictive_never_falls_back_to_pointer_or_credits_unverified_space(self):
        args = dict(mode="predictive", wire_event="hy.rhythm.key-window", payload=PREDICTIVE)
        for wrong, reason in (
            (None,"malformed_receipt"),
            ({"observation": 3, "window": 99, "worker": 17},"malformed_receipt"),
            ({"observation": 4, "window": 7, "worker": 17},"malformed_receipt"),
            ({"observation": 4, "window": 99, "worker": True},"malformed_receipt"),
            ({"observation": 4, "window": 99, "worker": 17, "raw": "private"},"malformed_receipt"),
            ({"refusal":"keyboard_handler"},"keyboard_handler"),
            ({"refusal":"private value"},"unconfirmed"),
        ):
            with self.subTest(wrong=wrong):
                result, pressed, stages = self.drive(**args, space_admission=wrong)
                self.assertEqual((result, pressed), ((None, "free_play_selector_input_refused"), [TITLE]))
                self.assertIn("selector_key_native_refused", stages)
                self.assertIn("selector_key_admission:" + reason, stages)
                self.assertNotIn("selector_key_admission:private value", stages)
        same_gui_worker = {"observation": 4, "window": 99, "worker": 23}
        result, pressed, stages = self.drive(**args, space_admission=same_gui_worker)
        self.assertEqual((result, pressed), ((None, "free_play_selector_input_refused"), [TITLE]))
        self.assertIn("selector_key_worker_is_gui", stages)
        for extra in (dict(early=True), dict(failure_edge="space"), dict(coincident=True)):
            self.assertIsNone(self.drive(**args, **extra)[0][0])

    def test_early_or_failed_release_prevents_receipt_credit(self):
        cases = (dict(early=True),dict(failure_edge=SELECTOR),dict(failure_edge=TITLE),dict(bypass=True))
        for args in cases:
            with self.subTest(args=args):
                (award, _), _, _ = self.drive(**args)
                self.assertIsNone(award)

    def test_refused_selector_tap_has_one_fixed_diagnostic_and_no_press(self):
        cases = (
            (dict(targets=TARGETS[:3]), "hover_missing"),
            (dict(targets=TARGETS[:3]+[target(3,"free_play_selector",SELECTOR,False)]), "hover_stale"),
            (dict(targets=TARGETS[:3]+[target(4,"free_play_selector",SELECTOR,False)]), "hover_not_target"),
            (dict(targets=TARGETS[:3]+[target(4,"free_play_selector",(620,410),True)]), "hover_geometry_changed"),
            (dict(early=True), "observer_pending"),
            (dict(detach_before_hover=True), "observer_unreadable"),
            (dict(phase_before_press="free_play_entered"), "observer_phase_changed"),
            (dict(refused_before_hover="native_input_geometry_refused"), "client_geometry"),
            (dict(refused_before_hover="native_input_foreground_refused"), "foreground_owner"),
            (dict(refused_before_hover="native_input_target_refused"), "cursor_placement"),
            (dict(refused_before_hover="native_input_move_refused"), "cursor_move"),
            (dict(refused_after_hover="native_input_target_refused"), "same_window_recheck"),
            (dict(refused_after_hover="native_input_down_refused"), "mouse_down"),
            (dict(refused_after_hover="unexpected internal text"), "other"),
        )
        for args, reason in cases:
            with self.subTest(reason=reason):
                (award, failure), pressed, stages = self.drive(**args)
                self.assertEqual((award, failure), (None, "free_play_selector_input_refused"))
                self.assertEqual(pressed, [TITLE])
                self.assertEqual([s for s in stages if s.startswith("selector_input_")],
                                 ["selector_input_" + reason])
                self.assertNotIn("wait_first_timeout", stages)

    def test_selector_hover_diagnostic_is_one_bounded_triplet_only(self):
        for evidence, expected in (
            (dict(cursor="point",route="selector_other",queue="exact"),
             "selector_hover_evidence:point:selector_other:exact"),
            (dict(cursor="point",route="target",queue="exact_drained"),
             "selector_hover_evidence:point:target:exact_drained"),
            (dict(cursor="raw",route="handle",queue="(x,y)"),
             "selector_hover_evidence:unknown:unknown:unobserved"),
            (None,"selector_hover_evidence:unknown:unknown:unobserved"),
        ):
            with self.subTest(expected=expected):
                result, pressed, stages = self.drive(
                    targets=TARGETS[:3]+[target(4,"free_play_selector",SELECTOR,False)],
                    hover_details=evidence,
                )
                self.assertEqual(result,(None,"free_play_selector_input_refused"))
                self.assertEqual(pressed,[TITLE])
                self.assertEqual([s for s in stages if s.startswith("selector_hover_evidence:")],
                                 [expected])

    def test_unverified_selector_release_cannot_credit_a_queued_receipt(self):
        (award, failure), pressed, stages = self.drive(failure_edge=SELECTOR)
        self.assertEqual((award, failure), (None, "free_play_selector_input_refused"))
        self.assertEqual(pressed, [TITLE, SELECTOR])
        self.assertEqual([s for s in stages if s.startswith("selector_input_")],
                         ["selector_input_mouse_up_or_focus"])
        self.assertNotIn("wait_first_timeout", stages)

    def test_same_clock_tick_does_not_prove_a_later_receipt(self):
        outcome, pressed, _ = self.drive(coincident=True)
        self.assertEqual(outcome, (None, "observer_refused"))
        self.assertEqual(pressed,[TITLE,SELECTOR])

    def test_missing_target_phase_and_observer_refusal_are_distinct(self):
        cases = [(dict(targets=[]),"title_target_unavailable"),
                 (dict(targets=TARGETS[:2]),"free_play_selector_target_unavailable"),
                 (dict(payload="phase_unobserved",final_stage="phase_unobserved"),"perform_not_reached"),
                 (dict(payload="trial_unobserved",final_stage="trial_unobserved"),"timeout_unobserved"),
                 (dict(payload="context_unavailable",final_stage="context_unavailable"),"observer_refused"),
                 (dict(payload=dict(MISS,motion="bounce")),"observer_refused")]
        for args, expected in cases:
            with self.subTest(args=args):
                self.assertEqual(self.drive(**args)[0],(None,expected))

    def test_title_wgc_native_diagnostics_are_bounded_categories(self):
        self.assertEqual([host._title_wgc_status(i) for i in range(0, -11, -1)], [
            "title_wgc_no_pair", "title_wgc_owner_unverified", "title_wgc_geometry_unverified",
            "title_wgc_winrt_unavailable", "title_wgc_capture_unavailable", "title_wgc_frame_unverified",
            "title_wgc_source_clock_unverified", "title_wgc_read_clock_unavailable",
            "title_wgc_internal_unverified", "title_wgc_read_clock_future",
            "title_wgc_read_clock_clearance_unverified",
        ])
        self.assertEqual(host._title_wgc_status(-0x1234567), "title_wgc_unverified")

    def test_title_only_route_binds_after_native_title_without_any_input(self):
        for native_frames in (2, 0, -1, -2, -3, -4, -5, -6, -7, -8, -9, -10, -99):
            with self.subTest(native_frames=native_frames):
                device = Device(TARGETS[:1], "waiting_free_play")
                def hold(pid, path):
                    self.assertEqual((pid, Path(path).name), (41, "SR.exe"))
                    self.assertEqual(device.actions[-1][0], "spawn")
                    return 7
                def frames(held, window):
                    self.assertEqual((held, window), (7, 99))
                    self.assertEqual(device.actions[-1], ("resume", 41))
                    self.assertEqual(device.scripts, 1)
                    return native_frames
                probe = SimpleNamespace(hold=hold, frames=frames,
                                        close=lambda h: device.actions.append(("close", h)))
                code = json.loads(host.PROFILE.read_text())["observer"]
                with (patch.object(host, "foreground_owned_client", return_value=99),
                      patch.object(host, "tap_owned_client", side_effect=AssertionError("input")),
                      patch.object(host, "press_owned_selector_space", side_effect=AssertionError("input"))):
                    result = host.observe(device, Path("/fixture"), Path("/fixture/SR.exe"), code,
                                          ValueError, progress=lambda _: None, title_wgc=probe, timeout=0.5)
                expected = ({"scope": "title_readiness", "fresh_frames": 2}, None) if native_frames == 2 else (
                    None, host._title_wgc_status(native_frames))
                self.assertEqual(result, expected)
                self.assertEqual(device.actions[-3:], [("kill", 41), ("detach",), ("close", 7)])

    def test_main_serializes_only_validated_scalars(self):
        output = io.StringIO()
        with (patch.object(host,"capture",return_value=(MISS,None)),
              patch("sys.argv",["capture_hy_rhythm_natural.py","/fixture"]),
              contextlib.redirect_stdout(output)):
            self.assertEqual(host.main(),0)
        name, value = output.getvalue().split("=",1)
        self.assertEqual(name,"HY_RHYTHM_NATURAL")
        self.assertEqual(json.loads(value),MISS)

@unittest.skipUnless(os.name == "nt" and os.environ.get("URGAL_GENERATED_TITLE_DLL")
                     and os.environ.get("URGAL_GENERATED_TITLE_EXE"), "native generated WGC lane only")
class GeneratedTitleWgc(unittest.TestCase):
    def test_owned_no_input_compositor_and_wrong_binding(self):
        exe = Path(os.environ["URGAL_GENERATED_TITLE_EXE"]).resolve(strict=True)
        probe = host._TitleWgc(Path(os.environ["URGAL_GENERATED_TITLE_DLL"]).resolve(strict=True))
        child = subprocess.Popen([str(exe)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        hold = None
        try:
            hold = probe.hold(child.pid, str(exe))
            self.assertTrue(hold is not None)
            self.assertIsNone(probe.hold(child.pid, str(exe.parent / "wrong-build" / exe.name)))
            deadline, window = time.monotonic() + 3, None
            while time.monotonic() < deadline and child.poll() is None:
                window = host.foreground_owned_client(child.pid)
                if window:
                    break
                time.sleep(.02)
            self.assertTrue(window is not None)
            self.assertEqual(probe.frames(hold, 0), -1)
            # Timer painting is local to the generated fixture; this driver sends nothing.
            result = probe.frames(hold, window)
            self.assertTrue(result == 2, host._title_wgc_status(result))
            child.terminate()
            child.wait(timeout=2)
            self.assertEqual(probe.frames(hold, window), -1)
            print("WINDOWS_TITLE_WGC=generated_two_fresh_frames controls_rejected=wrong_image,wrong_window,dead_child scope=title_readiness")
        finally:
            if child.poll() is None:
                child.terminate()
                child.wait(timeout=2)
            if hold:
                probe.close(hold)
