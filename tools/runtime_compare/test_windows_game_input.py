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
            directsound = False

            def GetWindowTextW(self, _window, name, _size):
                name.value = "Error"
                return len(name.value)

            def EnumChildWindows(self, window, callback, data):
                return callback(9, data)

            def SendMessageTimeoutW(self, _, message, limit, address, flags, timeout, count):
                wanted = "DirectSound initialization failed" if self.directsound else "do not export me"
                assert message == 0xD and flags == 0x2 and timeout == 60 and len(wanted) < limit
                C.memmove(address, C.create_unicode_buffer(wanted), C.sizeof(C.create_unicode_buffer(wanted)))
                count._obj.value = len(wanted)
                return 1

            def EnumWindows(self, callback, data):
                return all(callback(window, data) for window in self.windows)

            def IsWindowVisible(self, _window):
                return self.visible

            def GetClassNameW(self, window, name, _size):
                name.value = "Static" if window == 9 else "#32770" if self.dialog else "GameSurface"
                return len(name.value)

        f = Windows()
        self.assertEqual(action.observe_owned_window(33, size=(800, 600), api=f), "foreground_expected")
        f.foreground = 50
        self.assertEqual(action.observe_owned_window(33, size=(640, 480), api=f), "background_other")
        f.dialog = True
        self.assertEqual(action.observe_owned_window(33, size=(800, 600), api=f), "dialog")
        f.directsound = True
        self.assertEqual(action.observe_owned_window(33, size=(800, 600), api=f), "dialog_directsound")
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
