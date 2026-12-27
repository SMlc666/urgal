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
        self.assertEqual(action.observe_owned_window(33, size=None, api=f), "foreground_other")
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


class OwnedDialogTests(unittest.TestCase):
    def test_only_explicit_general_message_families_not_generic_license_inference(self):
        for text, reason in (
            ("Error", "unclassified"), ("Access denied", "environment"),
            ("reg.dat cannot be read", "configuration"), ("Gameexe.dat が見つかりません", "data_file_missing"),
            ("找不到文件", "file_missing"), ("无法打开文件", "file_read_error"),
            ("d3dx9.dll が見つかりません", "runtime_dependency"), ("DirectDraw initialization failed", "graphics"),
            ("DirectSound error", "audio"), ("Start.exe から起動", "launcher_or_installation"),
            ("正常にインストールされていません", "launcher_or_installation"),
            ("CD-ROM を挿入", "installation_media"), ("ディスク容量不足", "environment"),
            ("認証が必要", "authorization"),
            ("需要授权", "authorization"), ("", "text_unavailable"),
        ):
            with self.subTest(reason=reason):
                self.assertEqual(action._dialog_reason([text]), reason)

    class Dialog:
        tops = (8, 50)
        children = (9, 10, 11, 12, 13, 14, 15)
        text = "Gameexe.dat not found GeneratedPrivateCanary"
        fault = None

        def __init__(self):
            self.reads = []
            self.title_reads = []
            self.changed = False

        def EnumWindows(self, callback, data):
            return all(callback(w, data) for w in self.tops)

        def EnumChildWindows(self, dialog, callback, data):
            assert dialog == 8
            for w in self.children:
                if not callback(w, data):
                    break

        def GetWindowThreadProcessId(self, w, owner):
            owner._obj.value = 100 if w in (10, 50) or w == 9 and self.changed else 33
            return 1

        def IsWindowVisible(self, w):
            return w != 11

        def GetClassNameW(self, w, name, size):
            name.value = {8: "#32770", 50: "#32770", 18: "#32770", 12: "Edit", 13: "Button"}.get(w, "Static")
            return len(name.value)

        def GetAncestor(self, w, _flag):
            return 99 if w == 14 else 8

        def GetWindowLongW(self, w, _index):
            return 3 if w == 15 else 0  # icon, not text

        def GetWindowTextW(self, w, buffer, size):
            self.title_reads.append(w)
            buffer.value = "Error"
            return 5

        def SendMessageTimeoutW(self, w, message, capacity, pointer, flags, timeout, copied):
            self.reads.append(w)
            assert message == 0x000d and capacity == 1024 and flags == 0x23 and timeout == 80
            if self.fault == "timeout":
                return 0
            if self.fault == "truncated":
                copied._obj.value = 1023
                return 1
            value = C.create_unicode_buffer(self.text)
            C.memmove(pointer, value, C.sizeof(value))
            copied._obj.value = len(self.text)
            if self.fault == "stale":
                self.changed = True
            return 1

    def test_foreign_hidden_edit_button_icon_and_wrong_root_are_never_queried(self):
        f = self.Dialog()
        self.assertEqual(action.observe_owned_dialog_reason(33, api=f), "data_file_missing")
        self.assertEqual((f.title_reads, f.reads), ([8], [9]))

    def test_unknown_timeout_reused_owner_and_multiple_dialogs_fail_closed(self):
        for fault, reason in (("timeout", "text_unavailable"), ("stale", "text_unavailable"),
                              ("multiple", "multiple_dialogs"), ("unknown", "unclassified"),
                              ("truncated", "text_unavailable")):
            f = self.Dialog()
            f.fault = fault
            if fault == "multiple":
                f.tops = (8, 18, 50)
            if fault == "unknown":
                f.text = "GeneratedPrivateCanary"
            self.assertEqual(action.observe_owned_dialog_reason(33, api=f), reason)
            if fault == "multiple":
                self.assertEqual((f.title_reads, f.reads), ([], []))


    def test_static_label_read_count_is_bounded(self):
        f = self.Dialog()
        f.children = tuple(range(20, 35))
        self.assertEqual(action.observe_owned_dialog_reason(33, api=f), "data_file_missing")
        self.assertEqual(f.reads, list(range(20, 28)))


class OwnedReleaseWitnessTests(unittest.TestCase):
    class Mouse(WindowFixture):
        held = False

        def GetAsyncKeyState(self, vk):
            return -0x8000 if self.held and vk == 1 else 0

    def test_held_witness_only_after_local_down_and_always_releases_once(self):
        for accepted, focus_lost in ((True, False), (False, False), (True, True)):
            f = self.Mouse()

            def captured():
                self.assertEqual(f.flags, [2])
                if focus_lost:
                    f.foreground = 50
                return accepted

            error = action.tap_owned_client(33, size=(800, 600), point=(401, 336), api=f,
                                            before_press=lambda: True, before_release=captured,
                                            expected_window=8, recheck=True)
            self.assertEqual(f.flags, [2, 4])
            self.assertEqual(error, None if accepted and not focus_lost else "native_input_release_unverified")

    def test_no_down_if_left_already_held_or_release_gate_unscoped(self):
        f = self.Mouse()
        f.held = True
        for options, reason in (({}, "native_input_release_unverified"),
                                ({"expected_window": 8, "recheck": True}, "native_input_down_refused")):
            with self.subTest(options=options):
                held = Mock()
                self.assertEqual(action.tap_owned_client(33, size=(800, 600), point=(401, 336), api=f,
                                 before_press=lambda: True, before_release=held, **options), reason)
                held.assert_not_called()
                self.assertEqual(f.flags, [])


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

    class DragMotion(Motion):
        def GetAsyncKeyState(self, vk):
            return 0
        def WindowFromPoint(self, p):
            if (p.x,p.y)==(355,376):
                return 50 if self.fault=="drag_other" else 9
            return super().WindowFromPoint(p)

    def drag(self,f,pressed,moved):
        def hover():
            self.assertEqual((f.point,f.flags),((301,376),[0xe001]))
            return True
        return action.tap_owned_client(33,size=(800,600),point=(401,336),api=f,
            before_press=hover,recheck=True,expected_window=8,uncoalesced_move=True,
            sleep=lambda _:None,before_release=pressed,drag_point=(455,336),after_drag=moved)

    def test_one_held_motion_has_bounded_same_owner_phases_and_balanced_release(self):
        f=self.DragMotion()
        def pressed():
            self.assertEqual((f.point,f.flags),((301,376),[0xe001,2]))
            return True
        def moved():
            self.assertEqual((f.point,f.flags),((355,376),[0xe001,2,0xe001]))
            return True
        self.assertIsNone(self.drag(f,pressed,moved))
        self.assertEqual(f.flags,[0xe001,2,0xe001,4])
        self.assertEqual(f.moves,[])

    def test_drag_refuses_stale_capture_or_endpoint_and_always_balances_local_down(self):
        for fault in ("press_refused","lost_focus","drag_other","move_refused"):
            with self.subTest(fault=fault):
                f=self.DragMotion()
                if fault=="drag_other": f.fault=fault
                def pressed():
                    if fault=="lost_focus": f.foreground=50
                    return fault!="press_refused"
                moved=Mock(return_value=False)
                self.assertEqual(self.drag(f,pressed,moved),"native_input_release_unverified")
                if fault=="move_refused":
                    moved.assert_called_once()
                    self.assertEqual(f.flags,[0xe001,2,0xe001,4])
                else:
                    moved.assert_not_called()
                    self.assertEqual(f.flags,[0xe001,2,4])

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

    def test_pointer_receipt_splits_failures_without_changing_calls_or_sending_down(self):
        class Motion(self.Motion):
            def __init__(self, fault):
                super().__init__()
                self.fault, self.reads, self.trace = fault, 0, []
                if fault == "foreground":
                    self.foreground = 50
                if fault == "desktop":
                    self.desktop = (-300, 40, 65537, 900)
                if fault in {"stage_other", "stage_unconfirmed", "stationary"}:
                    self.point = (301, 376)

            def __getattribute__(self, name):
                fn = super().__getattribute__(name)
                if name.startswith(("Get", "Client", "Send", "WindowFrom", "Set")):
                    def observed(*args):
                        self.trace.append(name)
                        return fn(*args)
                    return observed
                return fn

            def GetClientRect(self, window, rect):
                if self.fault == "geometry" or (self.fault == "pre_recheck" and self.trace.count("GetClientRect") == 2):
                    return 0
                return super().GetClientRect(window, rect)

            def WindowFromPoint(self, p):
                return 50 if self.fault == "hit" else super().WindowFromPoint(p)

            def GetCursorPos(self, p):
                self.reads += 1
                if self.fault == "cursor" or (self.fault == "arrival_read" and self.reads == 2):
                    return 0
                if self.fault == "arrival_other" and self.reads == 2:
                    self.point = (51, 51)
                if self.fault == "post_recheck" and self.reads == 3:
                    self.foreground = 50
                return super().GetCursorPos(p)

            def SetCursorPos(self, x, y):
                return 0 if self.fault == "stage_unconfirmed" else super().SetCursorPos(x, y)

            def SendInput(self, n, input_ptr, size):
                result = super().SendInput(n, input_ptr, size)
                if self.fault == "down_rejected" and self.flags[-1] == 2:
                    return 0
                if self.fault in {"up_rejected", "both_refused"} and self.flags[-1] == 4:
                    return 0
                if self.fault == "up_rpc" and self.flags[-1] == 4:
                    raise OSError("fixture UP failed")
                return result

            def GetAsyncKeyState(self, _):
                return 0x8000 if self.fault == "held" else 0

        cases = (
            ("foreground", "foreground_window", "not_attempted", "not_attempted", []),
            ("geometry", "client_geometry", "not_attempted", "not_attempted", []),
            ("hit", "initial_hit_window", "not_attempted", "not_attempted", []),
            ("desktop", "desktop_mapping", "not_attempted", "not_attempted", []),
            ("cursor", "initial_cursor_read", "not_attempted", "not_attempted", []),
            ("stage_other", "staging_target", "not_attempted", "not_attempted", []),
            ("stage_unconfirmed", "staging_unconfirmed", "not_attempted", "attempted", []),
            ("pre_recheck", "pre_move_recheck", "not_attempted", "not_attempted", []),
            ("send", "move_submission", "submission_refused", "not_attempted", [0xe001]),
            ("arrival_read", "arrival_scope_or_read", "queued", "not_attempted", [0xe001]),
            ("arrival_other", "arrival_intervened", "queued", "not_attempted", [0xe001]),
            ("position", "arrival_not_seen", "queued", "not_attempted", [0xe001]),
            ("post_recheck", "post_move_recheck", "position_seen", "not_attempted", [0xe001]),
            ("hover", "native_hover_gate", "position_seen", "not_attempted", [0xe001]),
            ("before_down", "pre_down_recheck", "position_seen", "not_attempted", [0xe001]),
            ("held", "existing_button", "position_seen", "not_attempted", [0xe001]),
            ("down_rejected", "down_submission", "position_seen", "not_attempted", [0xe001, 2]),
            ("capture_refused", "native_capture_gate", "position_seen", "not_attempted", [0xe001, 2, 4]),
            ("capture_rpc", "native_capture_gate", "position_seen", "not_attempted", [0xe001, 2, 4]),
            ("post_capture", "post_capture_recheck", "position_seen", "not_attempted", [0xe001, 2, 4]),
            ("up_rpc", "release_submission_or_focus", "position_seen", "not_attempted", [0xe001, 2, 4]),
            ("up_rejected", "release_submission_or_focus", "position_seen", "not_attempted", [0xe001, 2, 4]),
            ("both_refused", "native_capture_gate", "position_seen", "not_attempted", [0xe001, 2, 4]),
            ("stationary", "completed", "position_seen", "position_seen", [0xe001, 2, 4]),
        )

        def run(fault, receipt):
            f = Motion(fault)

            def hover():
                f.trace.append("hover")
                if fault == "before_down":
                    f.foreground = 50
                return fault != "hover"

            def capture():
                f.trace.append("capture")
                if fault == "capture_rpc":
                    raise OSError("fixture capture RPC failed")
                if fault == "post_capture":
                    f.foreground = 50
                return fault not in {"capture_refused", "both_refused"}

            try:
                result = action.tap_owned_client(33, size=(800, 600), point=(401, 336), api=f,
                    before_press=hover, before_release=capture, recheck=True, expected_window=8,
                    uncoalesced_move=True, sleep=lambda secs: f.trace.append(secs), attempt=receipt)
            except OSError as exc:
                result = str(exc)
            return result, f.trace, f.flags, f.moves

        for fault, boundary, move, staging, flags in cases:
            with self.subTest(fault=fault):
                receipt = action.PointerAttempt()
                observed = run(fault, receipt)
                self.assertEqual(observed, run(fault, None))
                self.assertEqual((receipt.boundary, receipt.move, receipt.staging), (boundary, move, staging))
                self.assertEqual(observed[2], flags)
                if 2 not in flags:
                    self.assertEqual((receipt.down, receipt.up), ("not_attempted", "not_attempted"))
                elif 4 not in flags:
                    self.assertEqual((receipt.down, receipt.up), ("submission_refused", "not_attempted"))
                    self.assertNotIn("capture", observed[1])
                else:
                    up = "attempted" if fault == "up_rpc" else (
                        "submission_refused" if fault in {"up_rejected", "both_refused"} else "queued")
                    self.assertEqual((receipt.down, receipt.up), ("queued", up))
                    self.assertEqual((flags.count(2), flags.count(4)), (1, 1))
                    self.assertLess(observed[1].index("capture"), len(observed[1]) - 1)
                if fault == "position":
                    self.assertEqual(observed[1].count(.005), 4)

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


class SiglusEnterTests(unittest.TestCase):
    class Keyboard(SelectorSpaceTests.Keyboard):
        def SendInput(self,n,input_ptr,size):
            count=super().SendInput(n,input_ptr,size)
            key_array=C.cast(input_ptr,C.POINTER(action._KeyboardInput))
            self.flags[-1]=tuple((*row,key_array[i].payload.key.extra)
                                 for i,row in enumerate(self.flags[-1]))
            return count

    def execute(self,f,gate=lambda:(8,23),tags=(1234,5678)):
        return action.press_owned_siglus_enter(33,expected_window=8,before_press=gate,
                                                size=(800,600),tags=tags,api=f)

    def test_enter_two_distinct_tags_one_normal_send_input_pair(self):
        f=self.Keyboard()
        self.assertIsNone(self.execute(f))
        self.assertEqual((f.moves,f.flags),([], [((1,0x0d,0,1234),(1,0x0d,2,5678))]))

    def test_wrong_tags_native_thread_and_focus_refuse_before_send(self):
        for tags in ((0,2),(2,2),(True,2),(2,2**32),[1,2]):
            f=self.Keyboard()
            self.assertEqual(self.execute(f,tags=tags),"siglus_enter_tag_refused")
            self.assertEqual(f.flags,[])
        for gate in (lambda:None,lambda:(9,23),lambda:(8,17)):
            f=self.Keyboard()
            self.assertEqual(self.execute(f,gate),"siglus_enter_native_refused")
            self.assertEqual(f.flags,[])
        for defect,value in (("held",0x0d),("flags_state",4),("focus",9),("capture",8),
                             ("active",9),("hidden",True),("menu",8)):
            f=self.Keyboard();setattr(f,defect,value)
            self.assertEqual(self.execute(f),"siglus_enter_focus_refused")
            self.assertEqual(f.flags,[])

    def test_partial_or_focus_change_after_send_never_passes(self):
        f=self.Keyboard();f.accepted=1
        self.assertEqual(self.execute(f),"siglus_enter_pair_unverified")
        self.assertEqual(f.flags,[((1,0x0d,0,1234),(1,0x0d,2,5678)),((1,0x0d,2,5678),)])
        f=self.Keyboard();send=f.SendInput
        def change(*args):
            count=send(*args);f.focus=9;return count
        f.SendInput=change
        self.assertEqual(self.execute(f),"siglus_enter_pair_unverified")
        self.assertEqual(len(f.flags),1)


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
            assert all(inputs[i].payload.key.time == inputs[i].payload.key.extra == 0 for i in range(n))
            self.flags.append(tuple((inputs[i].type, inputs[i].payload.key.vk,
                                     inputs[i].payload.key.scan, inputs[i].payload.key.flags)
                                    for i in range(n)))
            return self.accepted if n == 2 else 1

    def bound(self, f, read=None, clock=lambda:104000, tick=None, submission=None, observational=False, coarse_clock=None):
        if tick is None and not observational:
            tick = lambda:1704
        return action.owned_first_l_once(33, expected_window=8, before_press=read or (lambda: self.sample),
                                         qpc_us=clock, event_tick=tick, size=(800, 600), api=f,
                                         submission=submission, observational=observational, coarse_clock=coarse_clock)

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

    def test_observational_dispatch_never_uses_host_winmm(self):
        # Native WinMM can be in a different bucket from a real host read.
        # In the same generated window, strict still refuses that mismatch.
        sample = replace(self.sample, tick=1710)
        for unavailable_or_unrelated in (None, 1700):
            f = self.Keyboard()
            self.assertEqual(self.bound(f, read=lambda:sample, tick=lambda:unavailable_or_unrelated)(),
                             "first_l_clock_refused")
            self.assertEqual(f.flags, [])

        f, reads = self.Keyboard(), []
        actual_send = f.SendInput
        qpc_values = iter((103900,104000,104125))
        f.SendInput = lambda *args: (reads.append("send"), actual_send(*args))[1]
        sub = action.FirstLSubmission()
        once = self.bound(f, read=lambda:sample,
            clock=lambda: (reads.append("qpc"), next(qpc_values))[1], observational=True, submission=sub)
        self.assertEqual(once(), action.FirstLObservedDispatch(104000,104125))
        self.assertEqual(reads, ["qpc","qpc","send","qpc"])
        self.assertEqual(once(), "first_l_attempt_used")
        self.assertEqual((len(f.flags),sub.state),(1,"returned_full"))
        with self.assertRaisesRegex(TypeError, "^first_l_clock_unavailable$"):
            self.bound(f, tick=lambda:1700, observational=True)

    def test_observational_dispatch_coarse_samples_bracket_the_actual_full_return(self):
        for a,b in ((1696,1696),(1696,1712),(True,1696),(None,1696)):
            f, order = self.Keyboard(), []
            actual = f.SendInput
            times, coarse = iter((103900,104000,104125)),iter((a,b))
            f.SendInput = lambda *args: (order.append("send"),actual(*args))[1]
            once = self.bound(f, clock=lambda:(order.append("qpc"),next(times))[1],
                             observational=True, coarse_clock=lambda:(order.append("coarse"),next(coarse))[1])
            got = once()
            self.assertEqual(got,action.FirstLObservedDispatch(104000,104125,
                a if type(a) is int else None,b))
            self.assertEqual(order,["qpc","coarse","qpc","send","qpc","coarse"])
            self.assertEqual(once(),"first_l_attempt_used")
        with self.assertRaisesRegex(TypeError,"^first_l_clock_unavailable$"):
            self.bound(self.Keyboard(),coarse_clock=lambda:1696)

    def test_observational_mode_still_refuses_stale_focus_and_unbounded_clock(self):
        for qpc, expected, os_count in (
            ((103900,108001), "first_l_opportunity_stale", 0),
            ((103900,99999), "first_l_opportunity_stale", 0),
            ((99999,104000), "first_l_clock_refused", 0),
            ((104001,104000), "first_l_clock_refused", 0),
            ((None,104000), "first_l_clock_refused", 0),
            ((103900,104000,112001), "first_l_pair_unverified", 1),
            ((103900,104000,103999), "first_l_pair_unverified", 1),
            ((103900,104000,None), "first_l_pair_unverified", 1),
        ):
            with self.subTest(qpc=qpc):
                f, sub = self.Keyboard(), action.FirstLSubmission()
                times = iter(qpc)
                attempt = self.bound(f, clock=lambda:next(times), submission=sub, observational=True)
                self.assertEqual(attempt(), expected)
                self.assertEqual((len(f.flags), sub.state),
                                 (os_count,"returned_full" if os_count else "unobserved"))
                self.assertEqual(attempt(), "first_l_attempt_used")
        f = self.Keyboard()
        def lose_focus():
            f.foreground = 90
            return 103900
        self.assertEqual(self.bound(f, clock=lose_focus, observational=True)(), "first_l_focus_refused")
        self.assertEqual(f.flags, [])

    def test_note_input_records_only_the_first_documented_return_even_on_post_submit_failure(self):
        for count, expected, calls in ((0,"returned_zero",1), (1,"returned_partial",2),
                                       (2,"returned_full",1), (3,"unobserved",1)):
            with self.subTest(count=count):
                f = self.Keyboard()
                f.accepted = count
                submission = action.FirstLSubmission()
                # Stretch only the mocked *post-call* clock, so all cases are
                # refused while the OS return evidence stays separate.
                clock = iter((104000,112001))
                once = self.bound(f, clock=lambda:next(clock), submission=submission)
                self.assertEqual(once(), "first_l_pair_unverified")
                self.assertEqual((submission.state,len(f.flags)), (expected,calls))
                self.assertEqual(once(), "first_l_attempt_used")
                self.assertEqual((submission.state,len(f.flags)), (expected,calls))

        submission = action.FirstLSubmission()
        f = self.Keyboard()
        self.assertEqual(self.bound(f,tick=lambda:None,submission=submission)(), "first_l_clock_refused")
        self.assertEqual((submission.state,f.flags), ("unobserved",[]))

        class ReleaseError(self.Keyboard):
            def SendInput(self, n, input_ptr, size):
                result = super().SendInput(n,input_ptr,size)
                if n == 1:
                    raise OSError("synthetic release error")
                return result
        f = ReleaseError()
        f.accepted = 1
        submission = action.FirstLSubmission()
        with self.assertRaises(OSError):
            self.bound(f,submission=submission)()
        self.assertEqual((submission.state,len(f.flags)), ("returned_partial",2))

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

class CrossBitnessClockContract(unittest.TestCase):
    """No game, device, focus or injection. Only measure source-to-host clocks."""

    @staticmethod
    def classify(sent, source, source_tick, source_end, received, host_tick, now):
        times = (sent, source, source_end, received, now)
        if (not all(type(t) is int and 0 <= t < 2**53 for t in times)
                or not sent <= source <= source_end <= received <= now
                or type(source_tick) is not int or not 0 <= source_tick < 2**32):
            return "qpc_unverified"
        if now - source > 8000:
            return "age_over"
        if type(host_tick) is not int or not 0 <= host_tick < 2**32:
            return "host_bracket_unverified"
        elapsed = (host_tick - source_tick) & 0xffffffff
        if elapsed == 0:
            return "same_bucket"
        if elapsed > 10:
            return "tick_interval_unverified"
        if abs(elapsed * 1000 - (now - source)) > 2500:
            return "elapsed_disagrees"
        return "qualified"

    def test_bucket_gate_has_independent_boundary_controls(self):
        good = [999, 1000, 43, 1004, 1100, 45, 3000]
        for index, value, expected in (
                (None, None, "qualified"), (0, 1001, "qpc_unverified"),
                (3, 1101, "qpc_unverified"), (6, 9001, "age_over"),
                (5, None, "host_bracket_unverified"), (5, True, "host_bracket_unverified"),
                (5, 43, "same_bucket"), (5, 42, "tick_interval_unverified"),
                (5, 54, "tick_interval_unverified"), (5, 48, "elapsed_disagrees")):
            row = list(good)
            if index is not None:
                row[index] = value
            with self.subTest(expected=expected, index=index):
                self.assertEqual(self.classify(*row), expected)
        self.assertEqual(self.classify(999, 1000, 0xffffffff, 1004, 1100, 1, 3000), "qualified")
        # Both WinMM and precise clocks return valid times but millisecond buckets disagree.
        self.assertIsNone(action._checked_first_l_tick(10070000, 1000, 10070020))

    @staticmethod
    def host_clock_shape(rows):
        """Summarize only read-only local bracket and adjacent-step evidence."""
        from collections import Counter

        counts, residuals = Counter(), Counter()
        buckets = set()
        previous = None
        for before, coarse, after in rows:
            if (not 0 < before <= after < 2**64 or not 0 <= coarse < 2**32):
                counts["invalid"] += 1
                previous = None
                continue
            if after - before > 10000:
                counts["wide"] += 1
                previous = None
                continue
            precise = after // 10000
            buckets.add(precise)
            if action._checked_first_l_tick(before, coarse, after) is not None:
                counts["within"] += 1
                residual = 0
            else:
                residual = ((coarse - precise + 2**31) & 0xffffffff) - 2**31
                counts["behind" if residual < 0 else "ahead"] += 1
            residuals[residual] += 1  # Keep residual values local; export concentration, not a correction.
            if previous is not None:
                interval = precise - previous[0]
                step = (coarse - previous[1]) & 0xffffffff
                if interval < 0 or step >= 2**31:
                    counts["regressed"] += 1
                elif interval > 2:
                    counts["sparse"] += 1
                elif interval > 0 and step == 0:
                    counts["plateau"] += 1
                elif interval > 0 and step > interval:
                    counts["step_ahead"] += 1
            previous = (precise, coarse)
        counts["precise_buckets"] = len(buckets)
        counts["residual_distinct"] = len(residuals)
        counts["residual_mode_count"] = max(residuals.values(), default=0)
        return counts

    def test_host_clock_shape_does_not_confuse_bias_quantization_or_sparse_samples(self):
        def triplet(ms, coarse, width=100):
            return ms * 10000 + 20, coarse, ms * 10000 + 20 + width

        constant = self.host_clock_shape(triplet(ms, ms - 7) for ms in range(100, 110))
        self.assertEqual((constant["behind"], constant["residual_distinct"],
                          constant["residual_mode_count"], constant["plateau"],
                          constant["step_ahead"]), (10, 1, 10, 0, 0))
        quantized = self.host_clock_shape(
            triplet(ms, 96 if ms < 105 else 104) for ms in range(100, 110))
        self.assertEqual((quantized["behind"], quantized["precise_buckets"], quantized["plateau"],
                          quantized["step_ahead"], quantized["residual_distinct"]), (10, 10, 8, 1, 8))
        sparse = self.host_clock_shape((triplet(100, 95), triplet(107, 95), triplet(110, 95),
                                        triplet(111, 111, 10001), (133001, 133, 133000),
                                        triplet(114, 115), triplet(115, 114)))
        self.assertEqual((sparse["sparse"], sparse["plateau"], sparse["wide"],
                          sparse["invalid"], sparse["ahead"], sparse["regressed"]), (2, 0, 1, 1, 1, 1))
        wrap = self.host_clock_shape((triplet(2**32 - 1, 0xffffffff), triplet(2**32, 0)))
        self.assertEqual((wrap["within"], wrap["regressed"], wrap["residual_distinct"]), (2, 0, 1))

    @unittest.skipUnless(os.name == "nt" and os.environ.get("URGAL_TEST_X86_CLOCK_PROBE"),
                         "ordinary native Windows clock contract")
    def test_x64_intra_host_clock_sample_shape(self):
        from time import perf_counter_ns

        precise, winmm = action._first_l_precise_clock(), action._first_l_legacy_clock()
        slot = C.c_uint64()
        rows = []
        target = perf_counter_ns()
        for i in range(128):
            # Spread reads across sub-ms phases without requesting timer resolution.
            target += (500000, 800000, 1100000, 1400000)[i % 4]
            while perf_counter_ns() < target:
                pass
            precise(C.byref(slot))
            before = slot.value
            coarse = winmm()
            precise(C.byref(slot))
            rows.append((before, coarse, slot.value))
        counts = self.host_clock_shape(rows)
        fields = ("invalid", "wide", "within", "behind", "ahead", "plateau", "step_ahead", "sparse",
                  "regressed", "precise_buckets", "residual_distinct", "residual_mode_count")
        print("HY_WINDOWS_CLOCK_HOST_SHAPE " + " ".join(f"{k}={counts[k]}" for k in fields), flush=True)
        self.assertEqual(sum(counts[k] for k in fields[:5]), 128)
        self.assertLess(counts["invalid"], 128, "no usable local clock response")
        # This observation never substitutes for live per-event qualification.

    @unittest.skipUnless(os.name == "nt" and os.environ.get("URGAL_TEST_X86_CLOCK_PROBE"),
                         "Win32 code-page runner supplies its generated executable")
    def test_x86_qpc_brackets_cross_to_x64_host_clock(self):
        from collections import Counter
        from pathlib import Path
        from queue import Empty, Queue
        import platform
        import re
        import subprocess
        from threading import Thread
        from time import get_clock_info, perf_counter_ns, sleep

        self.assertEqual(C.sizeof(C.c_void_p), 8, "host Python must be 64-bit")
        self.assertIn(platform.machine().lower(), ("amd64", "x86_64"), "ordinary runner must be x64")
        self.assertEqual(get_clock_info("perf_counter").implementation, "QueryPerformanceCounter()")
        source = Path(os.environ["URGAL_TEST_X86_CLOCK_PROBE"])
        self.assertTrue(source.is_absolute() and source.name == "codepage_probe.exe" and source.is_file())
        clock = action.first_l_event_clock()  # exact normal x64 bracket classifier
        us = lambda: perf_counter_ns() // 1000
        counts = Counter()
        samples = Queue(maxsize=66)
        try:
            with subprocess.Popen([str(source), "--private-clock-brackets"],
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL) as proc:
                def collect():
                    for _ in range(65):
                        line = proc.stdout.readline(96)
                        samples.put(line)
                        if not line:
                            return

                reader = Thread(target=collect, daemon=True)
                reader.start()
                try:
                    self.assertTrue(samples.get(timeout=2) in (b"ready\n", b"ready\r\n"),
                                    "x86 clock fixture start unverified")
                    for i in range(64):
                        sent = us()
                        proc.stdin.write(b"s\n")
                        proc.stdin.flush()
                        line = samples.get(timeout=.5)
                        received = us()
                        tick, now = clock(), us()
                        match = re.fullmatch(rb"([0-9]{1,16}) ([0-9]{1,10}) ([0-9]{1,16})\r?\n", line)
                        self.assertIsNotNone(match, "unverified x86 source protocol")
                        begin, source_tick, end = (int(value) for value in match.groups())
                        counts[self.classify(sent, begin, source_tick, end, received, tick, now)] += 1
                        # Vary clock phase outside the measured request, never the timer resolution.
                        sleep((i % 4 + 1) / 1000)
                    self.assertEqual(proc.wait(timeout=2), 0, "x86 clock fixture did not terminate successfully")
                finally:
                    if proc.poll() is None:
                        proc.kill()
                    proc.wait(timeout=2)
                    reader.join(timeout=1)
        except (Empty, OSError, subprocess.SubprocessError):
            self.fail("bounded x86/x64 clock fixture unavailable")
        bins = ("qpc_unverified", "age_over", "host_bracket_unverified", "same_bucket",
                "tick_interval_unverified", "elapsed_disagrees", "qualified")
        self.assertEqual(sum(counts.values()), 64)
        print("HY_WINDOWS_CLOCK_CROSS_BITNESS " + " ".join(f"{b}={counts[b]}" for b in bins), flush=True)
        # A coarse/noisy host can report zero qualified samples without
        # attesting the dispatch gate. This CI measurement never opens it.
        self.assertLess(counts["qpc_unverified"], 64, "no bracketed cross-bitness QPC sample")
