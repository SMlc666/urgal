"""No-server ABI and stale-scope controls for the original-five Xlib path."""
import ctypes as c
import unittest
from unittest.mock import Mock, patch

from opening_a01_ordinary_batch_ledger import Lease
from opening_a01_original_five_scope import OriginalFiveScope, XA_WM_NAME, _TITLE_BYTES
from opening_escape_stable import Unobserved
from opening_first_route import VirtualOpeningWindow
from opening_x11_diagnostic import Display, ERROR_HANDLER
import opening_a01_original_five_scope as m


class Harness:
    def __init__(self):
        self.api=Mock()
        self.window=object.__new__(VirtualOpeningWindow)
        w=self.window
        w.role,w.depth,w.exact_focus="original",16,True
        w.xid,w.expected_pid,w.desktop_binding,w.display=30,99,(10,20),":91"
        w.env={"XAUTHORITY":"/generated-only/cookie"}
        self.lease=Lease("original",object(),w,object())
        self.view=Display(self.api,123)
        self.fixture=Mock(return_value=True)
        self.current_focus=30
        self.properties={
            (30,100):(6,32,0,(99,)),
            (20,200):(300,8,0,_TITLE_BYTES),
            (20,XA_WM_NAME):(31,8,0,_TITLE_BYTES),
        }
        self.memory=[]
        self.api.XDefaultRootWindow.return_value=10
        self.api.XInternAtom.side_effect=lambda d,atom,only: {
            b"_NET_WM_PID":100,b"_NET_WM_NAME":200,b"UTF8_STRING":300}[atom]
        self.api.XGetInputFocus.side_effect=lambda d,xid,revert:self._focus(xid)
        self.api.XGetWindowProperty.side_effect=self._property

    def _focus(self,xid):
        xid._obj.value=self.current_focus
        return 1

    def _property(self,d,xid,atom,offset,limit,delete,required,kind,fmt,count,left,data):
        assert d == 123 and not offset and not delete and limit in (1,16)
        assert required == (6 if atom == 100 else 0)
        k,f,remaining,payload=self.properties.get((xid,atom),(0,0,0,()))
        kind._obj.value,fmt._obj.value,count._obj.value,left._obj.value=k,f,len(payload),remaining
        if payload:
            t=c.c_ulong if f==32 else c.c_ubyte
            buf=(t*len(payload))(*payload)
            self.memory.append(buf)
            data._obj.value=c.cast(buf,c.c_void_p).value
        return 0


class OriginalFiveScopeTests(unittest.TestCase):
    def test_fresh_focus_cardinal_and_desktop_name_every_check(self):
        for fault in ("focus","owner","pid_unsigned","pid_many","pid_8","pid_type","pid_suffix","title","title_suffix",
                      "geometry","cover","parent","root","cookie","display_changed","lease","xerror"):
            h=Harness()
            with (self.subTest(fault=fault),patch.object(m,"record_authority") as authority,
                  patch.object(m,"checked_hierarchy",return_value=False) as hierarchy):
                s=OriginalFiveScope(h.view,h.window,h.lease,h.fixture)
                s.check()
                if fault=="focus":
                    h.current_focus=20
                elif fault=="owner":
                    h.properties[(30,100)]=(6,32,0,(123,))
                elif fault=="pid_unsigned":
                    h.properties[(30,100)]=(6,32,0,((1<<40)+99,))
                elif fault=="pid_many":
                    h.properties[(30,100)]=(6,32,0,(99,99))
                elif fault=="pid_8":
                    h.properties[(30,100)]=(6,8,0,(99,))
                elif fault=="pid_type":
                    h.properties[(30,100)]=(31,32,0,(99,))
                elif fault=="pid_suffix":
                    h.properties[(30,100)]=(6,32,4,(99,))
                elif fault=="title":
                    h.properties[(20,200)]=(300,8,0,b"Wrong Desktop")
                elif fault=="title_suffix":
                    h.properties[(20,200)]=(300,8,5,_TITLE_BYTES)
                elif fault in ("geometry","parent"):
                    hierarchy.side_effect=ValueError("synthetic hierarchy failure")
                elif fault=="cover":
                    hierarchy.return_value=True
                elif fault=="root":
                    h.api.XDefaultRootWindow.return_value=11
                elif fault=="cookie":
                    authority.side_effect=Unobserved("input_scope")
                elif fault=="display_changed":
                    h.window.display=":92"
                elif fault=="lease":
                    h.fixture.return_value=False
                else:
                    previous=h.api.XSetErrorHandler.call_args_list[-2].args[0]
                    def xerror(*args):
                        handler=h.api.XSetErrorHandler.call_args.args[0]
                        self.assertNotEqual(handler.value,previous.value)
                        ERROR_HANDLER(handler.value)(123,0)
                        return 0
                    h.api.XSync.side_effect=xerror
                with self.assertRaises(ValueError):
                    s.check()
                # Every request uses the independent existing drawable socket.
                self.assertTrue(all(call.args[0]==123 for call in h.api.XGetWindowProperty.call_args_list))
                self.assertTrue(all(call.args[0]==123 for call in h.api.XGetInputFocus.call_args_list))
                self.assertGreaterEqual(authority.call_count,2)

    def test_only_empty_preferred_falls_back_and_fast_scope_does_not_create_atoms(self):
        h=Harness()
        del h.properties[(20,200)]
        with (patch.object(m,"record_authority"),patch.object(m,"checked_hierarchy",return_value=False)):
            s=OriginalFiveScope(h.view,h.window,h.lease,h.fixture)
            s.check()
            self.assertTrue(any(call.args[2]==XA_WM_NAME for call in h.api.XGetWindowProperty.call_args_list))
            self.assertTrue(all(call.args[2]==1 for call in h.api.XInternAtom.call_args_list))
            h.properties[(20,200)]=(300,8,0,b"Misleading preferred")
            with self.assertRaises(Unobserved):
                s.check()


if __name__ == "__main__":
    unittest.main()
