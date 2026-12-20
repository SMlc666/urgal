import ctypes as C
from dataclasses import replace
import os
import unittest
from unittest.mock import Mock, patch
from native import windows_game_input as action


class WindowFixture:
    def __init__(self):
        self.foreground = 8
        self.point = (5, 5)
        self.moves = []
        self.flags = []
    def GetForegroundWindow(self): return self.foreground
    def GetWindowThreadProcessId(self, window, result):
        result._obj.value = 33 if window in (8, 9) else 100
        return 1
    def GetClientRect(self, _window, rect):
        rect._obj.right, rect._obj.bottom = 800, 600
        return 1
    def ClientToScreen(self, _window, p):
        p._obj.x -= 100
        p._obj.y += 40
        return 1
    def WindowFromPoint(self, p):
        return 9 if (p.x, p.y) == (301, 376) else 50
    def SetCursorPos(self, x, y):
        self.point = (x, y)
        self.moves.append(self.point)
        return 1
    def GetCursorPos(self, p):
        p._obj.x, p._obj.y = self.point
        return 1
    def SendInput(self, n, input_ptr, size):
        assert n == 1 and size == C.sizeof(action._Input)
        self.flags.append(input_ptr._obj.mouse.flags)
        return 1


class OwnedInputTests(unittest.TestCase):
    def test_passive_window_classes_do_not_send_input(self):
        class Windows(WindowFixture):
            windows = [8, 50]
            dialog = False
            visible = True

            def EnumWindows(self, callback, data):
                return all(callback(window, data) for window in self.windows)

            def IsWindowVisible(self, _window):
                return self.visible

            def GetClassNameW(self, _window, name, _size):
                name.value = "#32770" if self.dialog else "GameSurface"
                return len(name.value)

        f = Windows()
        self.assertEqual(action.observe_owned_window(33, size=(800, 600), api=f), "foreground_expected")
        f.foreground = 50
        self.assertEqual(action.observe_owned_window(33, size=(640, 480), api=f), "background_other")
        f.dialog = True
        self.assertEqual(action.observe_owned_window(33, size=(800, 600), api=f), "dialog")
        f.visible = False
        self.assertEqual(action.observe_owned_window(33, size=(800, 600), api=f), "hidden")
        self.assertEqual(action.observe_owned_window(1000, size=(800, 600), api=f), "absent")
        self.assertEqual((f.moves, f.flags), ([], []))

    def test_pair_targets_only_the_owned_expected_client(self):
        f = WindowFixture()
        self.assertIsNone(action.tap_owned_client(33,size=(800,600),point=(401,336),api=f,sleep=lambda _:None))
        self.assertEqual((f.moves, f.flags), ([(301,376)], [2,4]))
        if C.sizeof(C.c_void_p) == 8:
            self.assertEqual(C.sizeof(action._Input), 40)

    def test_reject_wrong_foreground_and_size_without_any_input(self):
        for foreground,size in ((44,(800,600)),(8,(640,480))):
            f=WindowFixture()
            f.foreground=foreground
            self.assertIsNotNone(action.tap_owned_client(33,size=size,point=(401,336),api=f,sleep=lambda _:None))
            self.assertEqual((f.moves,f.flags),([],[]))

    def test_refuses_window_or_pointer_moved_while_waiting_for_semantic_hover(self):
        for change in (lambda f:setattr(f,"foreground",9), lambda f:setattr(f,"point",(5,5))):
            f = WindowFixture()
            def before():
                change(f)
                return True
            with self.subTest(change=change):
                self.assertEqual(action.tap_owned_client(33,size=(800,600),point=(401,336),api=f,
                                 before_press=before,recheck=True,expected_window=8),
                                 "native_input_target_refused")
                self.assertEqual(f.flags,[])

    def test_same_child_does_not_authorize_switching_the_bound_window(self):
        f = WindowFixture()
        f.foreground = 9
        self.assertEqual(action.tap_owned_client(33,size=(800,600),point=(401,336),api=f,
                         recheck=True,expected_window=8), "native_input_foreground_refused")
        self.assertEqual((f.moves,f.flags),([],[]))


class UncoalescedMoveTests(unittest.TestCase):
    class Motion(WindowFixture):
        desktop = (-1920, -200, 3200, 1280)
        fault = None

        def GetSystemMetrics(self, metric):
            return self.desktop[metric - 76]

        def WindowFromPoint(self, p):
            if (p.x, p.y) == (300, 376):
                return 8 if self.fault == "stage_other" else 9
            return super().WindowFromPoint(p)

        def SendInput(self, n, input_ptr, size):
            result = super().SendInput(n, input_ptr, size)
            if self.flags[-1] == action._ABSOLUTE_UNCOALESCED_MOVE:
                if self.fault == "send":
                    return 0
                event = input_ptr._obj.mouse
                assert event.data == 0  # movement has no wheel or button payload
                vx, vy, vw, vh = self.desktop
                if self.fault != "position":
                    self.point = (vx + event.dx * vw // 65536, vy + event.dy * vh // 65536)
            return result

    def click(self, f, before):
        return action.tap_owned_client(33,size=(800,600),point=(401,336),api=f,
            before_press=before,recheck=True,expected_window=8,
            uncoalesced_move=True,sleep=lambda _:None)

    def test_move_on_negative_origin_enters_fresh_hover_before_any_down(self):
        f = self.Motion()
        def hover():
            self.assertEqual((f.point, f.flags), ((301,376), [0xe001]))
            return True
        self.assertIsNone(self.click(f,hover))
        self.assertEqual((f.moves, f.flags), ([], [0xe001,2,4]))

    def test_stationary_stages_one_owned_pixel_and_makes_one_exact_arrival(self):
        f = self.Motion()
        f.point = (301,376)
        self.assertIsNone(self.click(f,lambda: f.point == (301,376)))
        self.assertEqual((f.moves, f.flags), ([(300,376)], [0xe001,2,4]))

    def test_refuses_unsupported_mapping_wrong_stage_unaccepted_move_or_landing(self):
        for fault, expected, flags in (
            ("geometry","native_input_move_refused",[]),
            ("stage_other","native_input_move_refused",[]),
            ("send","native_input_move_refused",[0xe001]),
            ("position","native_input_target_refused",[0xe001]),
        ):
            with self.subTest(fault=fault):
                f = self.Motion()
                f.fault = fault
                if fault == "geometry": f.desktop = (-300,40,65537,900)
                if fault == "stage_other": f.point = (301,376)
                result = self.click(f,lambda: self.fail("hover guard called after failed move"))
                self.assertEqual((result, f.moves, f.flags), (expected, [], flags))

    def test_queued_move_must_land_before_hover_and_never_reissue(self):
        for late_event, accepted in (("lands", True), ("focus_lost", False),
                                     ("external_move", False), ("never_lands", False)):
            with self.subTest(event=late_event):
                f = self.Motion()
                f.fault = "position"  # accepted by SendInput, not yet dispatched
                checks = []

                def on_wait(seconds):
                    if seconds != .005:
                        return
                    checks.append(f.point)
                    if late_event == "focus_lost":
                        f.foreground = 50
                    if late_event == "external_move":
                        f.point = (42, 42)
                    if late_event == "lands" and len(checks) == 2:
                        f.point = (301, 376)

                def hover():
                    self.assertTrue(accepted)
                    self.assertEqual((f.point, f.flags), ((301, 376), [0xe001]))
                    return True

                result = action.tap_owned_client(33, size=(800, 600), point=(401, 336),
                    api=f, before_press=hover, recheck=True, expected_window=8,
                    uncoalesced_move=True, sleep=on_wait)
                self.assertEqual(result, None if accepted else "native_input_target_refused")
                self.assertEqual(f.flags, [0xe001, 2, 4] if accepted else [0xe001])
                self.assertGreaterEqual(len(checks), 1)
                self.assertLessEqual(len(checks), 4)

    def test_missing_hover_or_moved_window_after_hover_never_presses(self):
        for refuse, expected in ((True,"native_input_unexpected_prior_event"),
                                 (False,"native_input_target_refused")):
            f = self.Motion()
            def hover():
                if not refuse: f.foreground = 9
                return not refuse
            self.assertEqual(self.click(f,hover),expected)
            self.assertEqual(f.flags,[0xe001])

    def test_virtual_axis_endpoints_round_trip_and_outside_refuses(self):
        for extent in (1, 1920, 65536):
            for offset in (0, extent//2, extent-1):
                self.assertEqual(action._absolute_coordinate(offset-1900,-1900,extent)
                                 * extent // 65536,offset)
        self.assertIsNone(action._absolute_coordinate(-1901,-1900,1920))
        self.assertIsNone(action._absolute_coordinate(20,-1900,1920))


class SelectorSpaceTests(unittest.TestCase):
    class Keyboard(WindowFixture):
        thread = 23
        focus = 8
        active = 8
        hidden = False
        flags_state = 0
        capture = 0
        menu = 0
        held = 0
        accepted = 2

        def IsWindowVisible(self, window): return not self.hidden
        def GetWindowThreadProcessId(self, window, result):
            super().GetWindowThreadProcessId(window, result)
            return self.thread
        def GetGUIThreadInfo(self, thread, info):
            assert thread == self.thread
            g = info._obj
            assert g.size == C.sizeof(action._GuiThreadInfo)
            g.active, g.focus, g.flags, g.capture, g.menu = self.active, self.focus, self.flags_state, self.capture, self.menu
            return 1
        def GetAsyncKeyState(self, key): return 0x8000 if key == self.held else 0
        def SendInput(self, n, input_ptr, size):
            assert size == C.sizeof(action._Input) == C.sizeof(action._KeyboardInput)
            key_array = C.cast(input_ptr, C.POINTER(action._KeyboardInput))
            self.flags.append(tuple((key_array[i].type, key_array[i].payload.key.vk,
                                     key_array[i].payload.key.flags) for i in range(n)))
            return self.accepted if n == 2 else 1

    def execute(self, f, gate=lambda:(8,17)):
        return action.press_owned_selector_space(33,expected_window=8,before_press=gate,size=(800,600),api=f)

    def test_pair_is_one_atomic_unmodified_space_down_up_without_pointer(self):
        f = self.Keyboard()
        self.assertIsNone(self.execute(f))
        self.assertEqual((f.moves,f.flags),([], [((1,0x20,0),(1,0x20,2))]))

    def test_reject_os_menu_and_focus_changes_before_or_after_native_gate(self):
        for name, value in (("foreground", 9), ("foreground",50), ("focus",9), ("active",9),
                            ("hidden",True), ("flags_state",4), ("capture",8), ("menu",8),
                            ("held",0x20), ("held",0x11), ("held",0x12)):
            for late in (False, True):
                with self.subTest(name=name, value=value, late=late):
                    f = self.Keyboard()
                    if not late:
                        setattr(f,name,value)
                    def gate():
                        if late:
                            setattr(f,name,value)
                        return (8,17)
                    self.assertIsNotNone(self.execute(f,gate))
                    self.assertEqual((f.moves,f.flags),([],[]))

    def test_same_window_with_gui_thread_changed_during_native_gate_refuses(self):
        f = self.Keyboard()
        def gate():
            f.thread = 19
            return (8,17)
        self.assertEqual(self.execute(f,gate),"selector_key_focus_refused")
        self.assertEqual(f.flags,[])

    def test_no_wrong_native_thread_or_partial_pair_is_a_pass(self):
        f = self.Keyboard()
        for blocked in (False, None, 17, (9,17), (8,True), (8,0)):
            self.assertEqual(self.execute(f,lambda:blocked),"selector_key_native_refused")
        self.assertEqual(self.execute(f,lambda:(8,23)),"selector_key_worker_is_gui")
        self.assertEqual(f.flags,[])
        f.accepted = 1
        self.assertEqual(self.execute(f),"selector_key_pair_unverified")
        self.assertEqual(f.flags,[((1,0x20,0),(1,0x20,2)), ((1,0x20,2),)])


class FirstLOwnedPairTests(unittest.TestCase):
    sample = action.FirstLWindow(8, 17, 100000, 868600, 869300, 1700)

    class Keyboard(SelectorSpaceTests.Keyboard):
        layout = 5
        mapped = 0x4c

        def GetKeyboardLayout(self, thread):
            assert thread == self.thread
            return self.layout

        def MapVirtualKeyExW(self, scan, kind, layout):
            assert (scan, kind, layout) == (0x26, 3, self.layout)
            return self.mapped

        def SendInput(self, n, input_ptr, size):
            assert size == C.sizeof(action._Input) == C.sizeof(action._KeyboardInput)
            inputs = C.cast(input_ptr, C.POINTER(action._KeyboardInput))
            self.flags.append(tuple((inputs[i].type, inputs[i].payload.key.vk,
                                     inputs[i].payload.key.scan, inputs[i].payload.key.flags)
                                    for i in range(n)))
            return self.accepted if n == 2 else 1

    def bound(self, f, read=None, clock=lambda:104000, tick=lambda:1704):
        return action.owned_first_l_once(33, expected_window=8, before_press=read or (lambda: self.sample),
                                         qpc_us=clock, event_tick=tick, size=(800, 600), api=f)

    def test_dispatch_one_fixed_scan_pair_is_not_buffered_delivery(self):
        from hy_first_l_provenance import Attempt, Edge, NativeCommit, Poll, certify
        f = self.Keyboard()
        once = self.bound(f)
        self.assertEqual(once(), action.FirstLDispatch(104000, 104000, 1704))  # Fake Win32 only.
        self.assertEqual(once(), "first_l_attempt_used")
        self.assertEqual((f.moves, f.flags), ([], [((1, 0, 0x26, 8), (1, 0, 0x26, 10))]))

        # Independent generated poll and committed first-row receipts. A
        # native +35 with no attributed edge cannot prove our requested L.
        attempt = Attempt(9, 1010, 1040, True, True)
        down, up = Edge(0x26, True, 1012, 70), Edge(0x26, False, 1015, 71)
        pre = Poll(9, 21, 0, 1008, 0, ())
        active = Poll(9, 22, 0, 1020, 0, (down, up))
        empty = Poll(9, 22, 1, 1022, 0, ())
        commit = NativeCommit(9, 22, "buffered_edge", 3, 0, 35, 5, (0, 0, down))
        absent = certify(attempt, (pre, replace(active, edges=())), commit)
        self.assertEqual((absent.delivery, absent.score_after, absent.attributed_hit),
                         ("not_observed", 35, False))
        accepted = certify(attempt, (pre, active, empty), commit)
        self.assertEqual((accepted.delivery, accepted.score_after, accepted.attributed_hit, accepted.release_observed),
                         ("delivered", 35, True, True))
        self.assertFalse(certify(attempt, (pre, active, empty),
                                 replace(commit, consumed=(0, 1, down))).attributed_hit)

    def test_stale_or_noninterior_poll_cannot_send_and_is_not_retargeted(self):
        for sample, stamp in (
            (self.sample, 108001), (self.sample, 99999),
            (replace(self.sample, previous=867630), 104000),  # Coarse past lower bound.
            (replace(self.sample, current=869396), 104000),  # Already on the late side.
            (replace(self.sample, current=self.sample.previous), 104000),
            (replace(self.sample, window=9), 104000),
            (replace(self.sample, worker=23), 104000),
            (None, 104000),
        ):
            with self.subTest(sample=sample, stamp=stamp):
                f = self.Keyboard()
                once = self.bound(f, lambda:sample, lambda:stamp)
                self.assertIsNotNone(once())
                self.assertEqual(once(), "first_l_attempt_used")
                self.assertEqual(f.flags, [])
        for name, value in (("foreground", 9), ("focus", 9), ("thread", 24),
                            ("held", 0x4c), ("mapped", 0x51), ("layout", 0)):
            with self.subTest(name=name):
                f = self.Keyboard()
                def changed():
                    setattr(f, name, value)
                    return self.sample
                self.assertIsNotNone(self.bound(f, changed)())
                self.assertEqual(f.flags, [])

    def test_coarse_or_inconsistent_event_clock_cannot_send(self):
        for tick in (None, True, 1699, 1700, 1711, 1709):
            with self.subTest(tick=tick):
                f = self.Keyboard()
                self.assertEqual(self.bound(f, tick=lambda:tick)(), "first_l_clock_refused")
                self.assertEqual(f.flags, [])
        guard = action._checked_first_l_tick
        self.assertEqual(guard(123001, 12, 124999), 12)
        self.assertEqual(guard(129999, 13, 130001), 13)
        self.assertIsNone(guard(123000, 11, 123100))
        self.assertIsNone(guard(123002, 12, 123001))
        self.assertIsNone(guard(123000, 12, 133001))

    def test_partial_pair_can_only_release_its_own_down(self):
        f = self.Keyboard()
        f.accepted = 1
        once = self.bound(f)
        self.assertEqual(once(), "first_l_pair_unverified")
        self.assertEqual(once(), "first_l_attempt_used")
        self.assertEqual(f.flags, [((1, 0, 0x26, 8), (1, 0, 0x26, 10)), ((1, 0, 0x26, 10),)])



class FirstLClockContractTests(unittest.TestCase):
    def test_system_only_dll_and_symbol_failures_keep_distinct_labels(self):
        for binder, dll, symbol, label in (
            (action._first_l_precise_clock, "api-ms-win-core-realtime-l1-1-1.dll",
             "QueryInterruptTimePrecise", "first_l_realtime_api_unavailable"),
            (action._first_l_legacy_clock, "winmm.dll", "timeGetTime", "first_l_winmm_api_unavailable"),
        ):
            for load_error in (False, True):
                module = object() if not load_error else None  # no requested export
                with self.subTest(label=label, load_error=load_error), patch.object(
                        C, "WinDLL", create=True,
                        new=Mock(return_value=module, side_effect=OSError("private") if load_error else None)) as loader:
                    with self.assertRaisesRegex(action.FirstLClockUnavailable, "^" + label + "$"):
                        binder()
                    loader.assert_called_once_with(dll, winmode=0x800)
            export = Mock()
            with patch.object(C, "WinDLL", create=True, return_value=type("API", (), {symbol: export})()) as loader:
                self.assertIs(binder(), export)
                loader.assert_called_once_with(dll, winmode=0x800)

    @unittest.skipUnless(os.name == "nt", "real Windows API contract")
    def test_windows_realtime_api_set_can_write_non_regressing_uptime(self):
        # The old loader is only a control. It is not used by the pilot.
        try:
            kernel = C.WinDLL("kernel32.dll", winmode=0x800)
        except OSError:
            baseline = "module_unavailable"
        else:
            baseline = "present" if hasattr(kernel, "QueryInterruptTimePrecise") else "symbol_unavailable"
        print("HY_WINDOWS_CLOCK_HOST legacy_kernel32=" + baseline, flush=True)
        precise = action._first_l_precise_clock()
        first, second = C.c_uint64(), C.c_uint64()
        precise(C.byref(first))
        precise(C.byref(second))
        self.assertTrue(0 < first.value <= second.value, "precise uptime not written or regressed")
        print("HY_WINDOWS_CLOCK_HOST precise_read=verified", flush=True)

    @unittest.skipUnless(os.name == "nt", "real Windows API contract")
    def test_windows_winmm_tick_is_callable_and_non_regressing(self):
        winmm = action._first_l_legacy_clock()
        first, second = winmm(), winmm()
        self.assertTrue(((second - first) & 0xffffffff) < 0x80000000, "WinMM uptime regressed")
        print("HY_WINDOWS_CLOCK_HOST winmm_read=verified", flush=True)
        # A usable read is not necessarily a qualifying dispatch bracket.
        self.assertIn(type(action.first_l_event_clock()()), (int, type(None)))
