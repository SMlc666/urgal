import contextlib
import io
import json
import re
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import capture_hy_rhythm_natural as host
from native.windows_game_input import _PassiveLaunch, _two_fixed_crops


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

        def install(exe, cfg, use_space=False):
            self.actions.append(("install", exe, nav, use_space))
            return nav and cfg == "SR01" or not nav and cfg["mode"] in ("natural", "predictive")
        return SimpleNamespace(exports_sync=SimpleNamespace(
            install=install, progress=lambda: self.phase,
            latest_target=lambda: next(self.snapshots, None)),
            on=self.on, load=lambda: None)

    def resume(self,pid): self.actions.append(("resume",pid))
    def kill(self,pid): self.actions.append(("kill",pid))
    def detach(self): self.actions.append(("detach",))


class HostTests(unittest.TestCase):
    def drive(self, targets=TARGETS, *, failure_edge=None, payload=MISS, early=False,
              bypass=False, coincident=False, final_stage="perform_verified",
              refused_before_hover=None, refused_after_hover=None,
              detach_before_hover=False, phase_before_press=None, hover_details=None,
              mode="natural", wire_event="hy.rhythm.judgment", late_selector_rpc=False,
              arm_selector=True, space_admission={"observation": 4, "window": 99, "worker": 17},
              passive=None, fixed_crops=None):
        device = Device(targets, final_stage)
        pressed, stages = [], []
        stamp = 1000
        original_create = device.create_script

        def create(text):
            script = original_create(text)
            if device.scripts == 1:
                def arm(x, y):
                    self.assertEqual((x,y), SELECTOR)
                    return arm_selector
                script.exports_sync.arm_selector_hover = arm
                script.exports_sync.admit_selector_space = lambda after, hwnd: space_admission if (after, hwnd) == (3,99) else None
                script.exports_sync.selector_hover_evidence = lambda: hover_details
                prior_target = script.exports_sync.latest_target
                def latest():
                    nonlocal tick
                    row = prior_target()
                    if late_selector_rpc and row and row["surface"] == "free_play_selector" and row["hovered"]:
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

        def tap(pid, *, point, size, before_press, recheck, expected_window, uncoalesced_move):
            self.assertIs(uncoalesced_move, point == SELECTOR)
            nonlocal stamp
            self.assertEqual((pid,size,recheck,expected_window),(41,(640,480),True,99))
            if point == SELECTOR:
                if refused_before_hover is not None:
                    return refused_before_hover
                if early:
                    notify(payload)
                if detach_before_hover:
                    device.handlers["detached"]("device-lost")
                if phase_before_press is not None:
                    device.phase = phase_before_press
            if bypass:
                return None
            if not before_press():
                return "native_input_unexpected_prior_event"
            if point == SELECTOR and refused_after_hover is not None:
                return refused_after_hover
            pressed.append(point)
            if point == SELECTOR:
                device.phase = device.final_stage
                # Model event ordering explicitly: real Windows counters can
                # return the same value for consecutive calls in this mock.
                if not coincident:
                    stamp += 100
                notify(payload)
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

        tick = 0
        def now():
            nonlocal tick
            tick += .2
            return tick

        def hold(pid, exe):
            self.assertEqual((pid, exe.name), (41, "SR.exe"))
            self.assertEqual(device.actions[-1][0], "spawn")  # still suspended
            device.actions.append(("held",))
            if passive == "launch":
                return None

            def bind(window):
                self.assertEqual(window, 99)
                self.assertEqual(pressed, [])
                device.actions.append(("bound_title",))
                return passive != "title"

            def revalidate():
                device.actions.append(("revalidate",))
                return passive != "terminal"

            def crop(library):
                self.assertEqual(library, fixed_crops)
                self.assertEqual(pressed, [TITLE, "space"])
                device.actions.append(("crop",))
                return passive != "crops"

            return SimpleNamespace(bind_title=bind, revalidate=revalidate, fixed_sr01_crops=crop,
                                   close=lambda: device.actions.append(("released",)))

        code = json.loads(host.PROFILE.read_text())["observer"]
        code["mode"] = mode
        with (patch.object(host, "tap_owned_client", side_effect=tap),
              patch.object(host, "press_owned_selector_space", side_effect=select_key),
              patch.object(host, "foreground_owned_client", return_value=99),
              patch.object(host._PassiveLaunch, "open", side_effect=hold) as opened,
              patch.object(host, "monotonic_ns", side_effect=now_ns)):
            value = host.observe(device, Path("/fixture"), Path("/fixture/SR.exe"), code, ValueError,
                                 progress=stages.append, now=now, wait=lambda _:None, timeout=5,
                                 hold_passive_window=passive is not None, fixed_crops=fixed_crops)
        if passive is None:
            opened.assert_not_called()
        else:
            opened.assert_called_once()
        if passive == "launch":
            self.assertEqual([a[0] for a in device.actions], ["spawn", "held", "kill"])
        else:
            self.assertIn(("install", str(Path("/fixture/SR.exe")), True, mode == "predictive"), device.actions)
            cleanup = [("kill",41),("detach",)] + ([("released",)] if passive is not None else [])
            self.assertEqual(device.actions[-len(cleanup):], cleanup)
        self.assertEqual(stages[-1], "closed")
        return value, pressed, stages

    def test_only_two_verified_clicks_before_native_timeout(self):
        (award, failure), pressed, stages = self.drive()
        self.assertEqual((award,failure,pressed),(MISS,None,[TITLE,SELECTOR]))
        self.assertEqual(stages,["attach","wait_title","wait_selector","wait_first_timeout","closed"])

    def test_opt_in_holds_before_resume_binds_verified_title_and_refuses_identity_loss(self):
        self.assertEqual(self.drive(passive="available")[:2], ((MISS, None), [TITLE, SELECTOR]))
        self.assertEqual(self.drive(passive="launch")[:2], ((None, "passive_launch_identity_unverified"), []))
        result, pressed, stages = self.drive(passive="title")
        self.assertEqual((result, pressed), ((None, "title_input_refused"), []))
        self.assertIn("title_input_passive_window_identity", stages)
        self.assertEqual(self.drive(passive="terminal")[:2],
                         ((None, "passive_window_identity_unverified"), [TITLE, SELECTOR]))

    def test_fixed_crops_only_after_independent_passive_receipt_and_no_note_action(self):
        args = dict(mode="predictive", wire_event="hy.rhythm.key-window", payload=PREDICTIVE,
                    fixed_crops="generated.dll")
        verdict, pressed, stages = self.drive(passive="available", **args)
        self.assertEqual((verdict, pressed), ((PREDICTIVE, None), [TITLE, "space"]))
        self.assertIn("passive_fixed_crops_two_frames", stages)
        verdict, pressed, stages = self.drive(passive="crops", **args)
        self.assertEqual((verdict, pressed), ((None, "passive_fixed_crops_unverified"), [TITLE, "space"]))
        self.assertNotIn("passive_fixed_crops_two_frames", stages)

    def test_selector_binding_refusal_never_taps_play(self):
        result, pressed, stages = self.drive(arm_selector=False)
        self.assertEqual((result, pressed), ((None, "free_play_selector_input_refused"), [TITLE]))
        self.assertIn("selector_input_hover_binding_unavailable", stages)
        self.assertNotIn("wait_first_timeout", stages)

    def test_late_selector_rpc_never_sends_play_even_with_valid_hover(self):
        result, pressed, stages = self.drive(late_selector_rpc=True)
        self.assertEqual((result, pressed), ((None, "free_play_selector_input_refused"), [TITLE]))
        self.assertNotIn("wait_first_timeout", stages)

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

    def test_main_serializes_only_validated_scalars(self):
        output = io.StringIO()
        with (patch.object(host,"capture",return_value=(MISS,None)),
              patch("sys.argv",["capture_hy_rhythm_natural.py","/fixture"]),
              contextlib.redirect_stdout(output)):
            self.assertEqual(host.main(),0)
        name, value = output.getvalue().split("=",1)
        self.assertEqual(name,"HY_RHYTHM_NATURAL")
        self.assertEqual(json.loads(value),MISS)


class FixedCropGates(unittest.TestCase):
    def test_exact_protected_lane_and_local_built_helper_only(self):
        repo = "SMlc666/urgal"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            helper = root / "urgal-native-generated" / "wgc" / "urgal_wgc_canary.dll"
            helper.parent.mkdir(parents=True)
            helper.touch()
            env = {
                "GITHUB_ACTIONS": "true", "GITHUB_EVENT_NAME": "workflow_dispatch",
                "GITHUB_REPOSITORY": repo, "GITHUB_REF": "refs/heads/main",
                "GITHUB_WORKFLOW_REF": repo + "/.github/workflows/native-runtime-profile.yml@refs/heads/main",
                "GITHUB_ACTOR": "SMlc666", "GITHUB_TRIGGERING_ACTOR": "SMlc666",
                "GAME_PROFILE": "hy-sr-rhythm-natural", "HY_RHYTHM_SOURCE": "cache",
                "HY_OBSERVE_FIRST_KEY_WINDOW": "true", "RUNNER_TEMP": str(root),
                "URGAL_FIXED_CROP_DLL": str(helper),
            }
            self.assertEqual(host._protected_fixed_crops(env), helper)
            for key in env:
                with self.subTest(key=key):
                    self.assertIsNone(host._protected_fixed_crops({**env, key: "unverified"}))

    def test_native_pin_is_the_already_verified_fixture_digest(self):
        native = Path(host.__file__).parents[1] / "hosted_windows_desktop" / "desktop_canary_wgc.cpp"
        text = native.read_text(encoding="utf-8")
        pin = text.split("constexpr unsigned char pin[] = {", 1)[1].split("};", 1)[0]
        self.assertEqual("".join(re.findall(r"0x([0-9a-f]{2})", pin)), host.rhythm.EXE_SHA256)

    def test_both_regions_in_two_advancing_compositor_frames_or_refuse(self):
        def verify(records):
            samples = iter(records)
            current = iter((0, .1, .2, .3, 2))
            return _two_fixed_crops(lambda: next(samples, (0, 0, 0)), 1000, 10_000_000, 1.6,
                                    now=lambda: next(current), wait=lambda _: None)
        self.assertTrue(verify([(7, 1002, 1004), (7, 1030, 1040)]))
        for records in (
            [(7, 1001, 1004), (7, 1030, 1040)],        # stale or quantization-edge source
            [(7, 1002, 1004), (7, 1002, 1040)],        # late read cannot freshen repeated source
            [(7, 1002, 1003), (7, 1030, 1040)],        # ambiguous read ordering
            [(3, 1002, 1004), (7, 1030, 1040)],        # only one frame has both regions
            [(7, 1002, 1004), (-1, 0, 0)],            # moved/lost window
            [(0, 0, 0)] * 4,                          # bounded wait with no frames
        ):
            with self.subTest(records=records):
                self.assertFalse(verify(records))


# Generated Win32 launch/foreground witness; no real Windows APIs.
IMAGE = r"D:\fixture\SR.exe"


class Win32:
    def __init__(self):
        self.process, self.pid, self.creation = 79, 41, 0x13500000123
        self.closed, self.opened = [], []
        self.live, self.foreground, self.image = True, 99, IMAGE
        self.window_pid, self.thread, self.focus = 41, 72, 99
        self.title, self.client, self.visible = "generated", (0, 0, 640, 480), True

    def OpenProcess(self, mode, inherit, pid):
        self.opened.append((mode, inherit, pid))
        return self.process

    def CloseHandle(self, handle):
        self.closed.append(handle)
        return 1

    def GetProcessId(self, _handle):
        return self.pid

    def GetProcessTimes(self, _handle, born, *_):
        born._obj.low = self.creation & 0xffffffff
        born._obj.high = self.creation >> 32
        return 1

    def QueryFullProcessImageNameW(self, _handle, flags, output, length):
        assert flags == 0
        output.value = self.image
        length._obj.value = len(self.image)
        return 1

    def WaitForSingleObject(self, _handle, millis):
        assert millis == 0
        return 258 if self.live else 0

    def GetForegroundWindow(self):
        return self.foreground

    def GetWindowThreadProcessId(self, _window, pid):
        pid._obj.value = self.window_pid
        return self.thread

    def GetAncestor(self, window, _flag):
        return window

    def IsWindowVisible(self, _window):
        return self.visible

    def IsIconic(self, _window):
        return 0

    def GetGUIThreadInfo(self, _tid, info):
        info._obj.active, info._obj.focus = self.foreground, self.focus
        return 1

    def GetClientRect(self, _window, rect):
        rect._obj.left, rect._obj.top, rect._obj.right, rect._obj.bottom = self.client
        return 1

    def GetWindowTextW(self, _window, title, length):
        title.value = self.title[:length - 1]
        return len(title.value)


class PassiveWindowsLaunchTests(unittest.TestCase):
    def test_minimum_read_only_access_checks_binding_and_closes_once(self):
        api = Win32()
        lease = _PassiveLaunch.open(41, IMAGE, apis=(api, api))
        self.assertEqual(api.opened, [(0x00101000, False, 41)])
        self.assertFalse(lease.revalidate())
        self.assertTrue(lease.bind_title(99))
        self.assertFalse(lease.bind_title(99))
        self.assertTrue(lease.revalidate())
        lease.close()
        lease.close()
        self.assertEqual(api.closed, [79])
        self.assertFalse(lease.revalidate())

    def test_failed_open_releases_every_acquired_handle(self):
        for field, value, closed in (
            ("process", None, []), ("pid", 42, [79]), ("live", False, [79]),
            ("creation", 0, [79]), ("image", r"D:\alt\SR.exe", [79]),
            ("image", r"D:\fixture\sr.exe", [79]),
        ):
            with self.subTest(field=field, value=value):
                api = Win32()
                setattr(api, field, value)
                self.assertIsNone(_PassiveLaunch.open(41, IMAGE, apis=(api, api)))
                self.assertEqual(api.closed, closed)

    def test_malformed_launch_never_opens_a_process(self):
        for pid, image in ((True, IMAGE), (0, IMAGE), (2**32, IMAGE),
                           (41, r"\fixture\SR.exe"), (41, r"D:\fixture\..\SR.exe"),
                           (41, r"D:\fixture\other.exe")):
            with self.subTest(pid=pid, image=image):
                api = Win32()
                self.assertIsNone(_PassiveLaunch.open(pid, image, apis=(api, api)))
                self.assertEqual(api.opened, [])

    def test_same_foreground_root_focus_and_size_are_required_at_binding(self):
        for field, value in (("foreground", 100), ("window_pid", 42), ("thread", 0),
                             ("focus", 100), ("visible", False), ("client", (0, 0, 639, 480)),
                             ("title", ""), ("title", "x" * 255)):
            with self.subTest(field=field):
                api = Win32()
                lease = _PassiveLaunch.open(41, IMAGE, apis=(api, api))
                self.addCleanup(lease.close)
                setattr(api, field, value)
                self.assertFalse(lease.bind_title(99))

    def test_revalidation_refuses_changed_lifetime_path_caption_geometry_or_gui_thread(self):
        for field, value in (
            ("pid", 42), ("live", False), ("creation", 0x13500000124),
            ("image", r"D:\mirror\SR.exe"), ("foreground", 100), ("window_pid", 42),
            ("focus", None), ("thread", 73), ("client", (0, 0, 640, 481)), ("title", "other"),
        ):
            with self.subTest(field=field):
                api = Win32()
                lease = _PassiveLaunch.open(41, IMAGE, apis=(api, api))
                self.addCleanup(lease.close)
                self.assertTrue(lease.bind_title(99))
                setattr(api, field, value)
                self.assertFalse(lease.revalidate())
