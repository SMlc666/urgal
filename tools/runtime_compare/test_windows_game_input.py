import ctypes as C
import unittest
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
