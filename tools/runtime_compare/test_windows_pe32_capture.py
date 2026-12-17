import ctypes as C
from types import SimpleNamespace
from unittest.mock import patch
import unittest

from native import windows_pe32_capture as win


class GeneratedWindowsEvents:
    """A protocol fixture, not an original-game or Windows runner test."""
    def __init__(self):
        self.base, self.site, self.pid, self.tid = 0x400000, 0x45BCC0, 13, 17
        self.header, self.events = b"MZ" + b"\0" * 510, [3, 0x80000003, 0x80000004, 0x80000004]
        self.context, self.continues = win._Context(), []
        self.context.esp, self.context.edi = 0x10100, 0x20200
    def WaitForDebugEvent(self, ptr, _ms):
        e = ptr._obj
        item = self.events.pop(0)
        if item == 0:
            return 0
        e.pid, e.tid, e.code = self.pid, self.tid, item if item == 3 else 1
        if item == 3:
            e.data.create.file, e.data.create.process, e.data.create.thread = 1, 2, 3
            e.data.create.base = self.base
        else:
            e.data.exception.first, e.data.exception.code = 1, item
            requested = self.context.dr0 or self.site
            e.data.exception.address = requested if item == 0x80000004 else requested - 1
            self.context.eip, self.context.dr6 = requested, 1
        return 1
    def ReadProcessMemory(self, _proc, addr, buf, n, count):
        assert addr == self.base and n == len(self.header)
        C.memmove(buf, self.header, n)
        count._obj.value = n
        return 1
    def CloseHandle(self, _):
        return 1
    def Wow64GetThreadContext(self, _thread, p):
        C.memmove(C.addressof(p._obj), C.addressof(self.context), C.sizeof(self.context))
        return 1
    def Wow64SetThreadContext(self, _thread, p):
        C.memmove(C.addressof(self.context), C.addressof(p._obj), C.sizeof(self.context))
        return 1
    def ContinueDebugEvent(self, pid, tid, code):
        self.continues.append((pid, tid, code))
        return 1


class WindowsCaptureTests(unittest.TestCase):
    def test_x64_debug_record_and_wow64_register_layout(self):
        self.assertEqual((C.sizeof(win._Context), win._Context.eip.offset, win._Context.esp.offset),
                         (716, 184, 196))
        if C.sizeof(C.c_void_p) == 8:
            self.assertEqual((win._Event.data.offset, C.sizeof(win._Event)), (16, 176))

    def test_skip_non_title_then_emit_once_and_retire_owned_register(self):
        k = GeneratedWindowsEvents()
        reads, captured = [], {"event": "scene.ready", "t_us": 0, "fields": {"scene": "title"}}

        def observe(read, *, base, eip, esp, edi):
            self.assertEqual((base, eip, esp, edi), (k.base, k.site, 0x10100, 0x20200))
            self.assertEqual(k.context.dr0, k.site)
            reads.append(read)
            return captured if len(reads) == 2 else None

        got = win._pump(k, SimpleNamespace(pid=k.pid), k.header, k.site - k.base, observe, 1)
        self.assertEqual(got, (captured, "observed"))
        self.assertEqual(len(k.continues), 4)
        self.assertEqual(k.context.dr0, 0)
        self.assertEqual(k.context.dr7 & 1, 0)
        self.assertNotEqual(k.context.eflags & (1 << 16), 0)
        with self.assertRaises(OSError):
            reads[-1](k.base, 4)

    def test_route_rearms_one_site_then_drives_once_after_resume(self):
        k = GeneratedWindowsEvents()
        title, scene = {"event":"scene.ready"}, {"event":"scene.entered"}
        new_site = k.site + 0x1000
        calls = []

        def drive(pid):
            self.assertEqual(pid,k.pid)
            self.assertEqual(len(k.continues),3)  # Native title thread has resumed.
            calls.append("input")
            return None

        def after(_read,*,base,eip,**_):
            self.assertEqual((base,eip),(k.base,new_site))
            self.assertEqual(calls,["input"])
            return scene

        got = win._pump(k, SimpleNamespace(pid=k.pid), k.header, k.site-k.base,
                        lambda *_a,**_k:title, 1, follow=win.Follow(new_site-k.base,after,drive))
        self.assertEqual(got,([title,scene],"observed"))
        self.assertEqual(len(k.continues),4)

    def test_persistent_wait_is_sampled_after_resumed_input_without_another_breakpoint(self):
        k = GeneratedWindowsEvents()
        k.events[-1] = 0
        visits = []
        title, wait = {"event": "scene.ready"}, {"event": "dialogue.waiting"}

        def drive(pid):
            self.assertEqual((pid,len(k.continues)),(k.pid,3))
            visits.append("start")

        def after(read, *, base):
            self.assertEqual(visits,["start"])
            self.assertEqual(k.context.dr0,0)
            return wait

        with patch.object(C,"get_last_error",return_value=121,create=True):
            got = win._pump(k,SimpleNamespace(pid=k.pid),k.header,k.site-k.base,
                            lambda *_a,**_k:title,1,follow=win.Follow(None,after,drive))
        self.assertEqual(got,([title,wait],"observed"))

    def test_wrong_live_module_never_arms_the_game_hook(self):
        k = GeneratedWindowsEvents()
        got = win._pump(k, SimpleNamespace(pid=k.pid), b"x" * len(k.header), k.site - k.base,
                        self.fail, 1)
        self.assertEqual(got, (None,"native_module_unverified"))
        self.assertEqual(k.context.dr0, 0)
        self.assertEqual(len(k.continues), 1)
