"""Generated exact X11 guard values, no connection to an original display."""
import ctypes as c
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import Mock, patch

import opening_letter_x11 as action
from opening_escape_stable import Unobserved


class PortReleaseScope(TestCase):
    def setUp(self):
        self.xid, self.root, self.pid, self.atom = 101, 10, 800, 302
        self.api = Mock()
        self.data = (c.c_ulong*1)(self.pid)
        self.window = SimpleNamespace(xid=self.xid,expected_pid=self.pid)
        self.mouse = SimpleNamespace(window=self.window,x11=self.api,ctrl=1,root=self.root,error=False)
        self.api.XInternAtom.return_value = self.atom
        self.focus = self.xid
        self.attr = dict(root=self.root,width=640,height=480,depth=24,window_class=1,map_state=2,
                         border_width=0,x=0,y=0)
        self.parent = self.root
        self.origin = (0,0)
        self.property = (6,32,1,0)
        self.api.XGetInputFocus.side_effect = self.get_focus
        self.api.XGetWindowAttributes.side_effect = self.get_attrs
        self.api.XTranslateCoordinates.side_effect = self.get_origin
        self.api.XQueryTree.side_effect = self.get_tree
        self.api.XGetWindowProperty.side_effect = self.get_property

    def get_focus(self, display, focus, revert):
        focus._obj.value = self.focus
        return 1

    def get_attrs(self, display, xid, out):
        for key,val in self.attr.items():
            setattr(out._obj,key,val)
        return 1

    def get_origin(self, display, xid, root, src_x, src_y, x, y, child):
        x._obj.value,y._obj.value = self.origin
        return 1

    def get_tree(self, display, xid, root, parent, children, count):
        root._obj.value,parent._obj.value = self.root,self.parent
        return 1

    def get_property(self, display, xid, atom, offset, length, delete, wanted, *out):
        self.assertEqual((display,xid,atom,offset,length,delete,wanted),(1,self.xid,self.atom,0,1,0,6))
        for item,value in zip(out,self.property):
            item._obj.value = value
        out[4]._obj.value = c.addressof(self.data)
        return 0

    def test_exact_qualified_window_costs_four_reads_no_new_connection_or_process(self):
        with patch.object(action,"record_authority") as cookie:
            scope = action._PortReleaseScope(self.mouse)
            self.assertEqual([item[0] for item in self.api.mock_calls],["XInternAtom"])
            self.api.reset_mock()
            scope.check()
            self.assertEqual([item[0] for item in self.api.mock_calls],
                             ["XGetInputFocus","XGetWindowAttributes","XTranslateCoordinates",
                              "XGetWindowProperty","XFree"])
            cookie.assert_called_once_with(self.window)

    def test_bordered_root_geometry_still_uses_xdotool_coordinate_semantics(self):
        self.attr["border_width"] = 1
        self.origin = (1,1)
        scope = action._PortReleaseScope(self.mouse)
        with patch.object(action,"record_authority"):
            scope.check()  # Direct root child: outer origin comes from attrs.
            self.parent = self.root+1
            with self.assertRaisesRegex(Unobserved,"input_scope"):
                scope.check()
            self.origin = (0,0)
            scope.check()

    def test_read_errors_or_wrong_identity_refuse_and_free_property_bytes(self):
        candidates = (
            ("focus",self.xid+1),("origin",(1,0)),("property",(6,32,1,4)),
            ("property",(4,32,1,0)),("property",(6,8,1,0)),("property",(6,32,0,0)),
            ("data",(c.c_ulong*1)(self.pid+1)),
        )
        with patch.object(action,"record_authority"):
            for key,wrong in candidates:
                with self.subTest(key=key,value=str(wrong)):
                    old = getattr(self,key)
                    setattr(self,key,wrong)
                    self.api.reset_mock()
                    with self.assertRaisesRegex(Unobserved,"input_scope"):
                        action._PortReleaseScope(self.mouse).check()
                    self.assertEqual(self.api.XFree.call_count,1 if key in ("property","data") else 0)
                    setattr(self,key,old)
            for key,wrong in (("root",self.root+1),("width",639),("height",479),("depth",16),
                              ("window_class",2),("map_state",1)):
                with self.subTest(key=key):
                    old,self.attr[key] = self.attr[key],wrong
                    with self.assertRaisesRegex(Unobserved,"input_scope"):
                        action._PortReleaseScope(self.mouse).check()
                    self.attr[key] = old
            scope = action._PortReleaseScope(self.mouse)
            def protocol_error(*args):
                self.mouse.error = True
                return self.get_property(*args)
            self.api.XGetWindowProperty.side_effect = protocol_error
            with self.assertRaisesRegex(Unobserved,"input_scope"):
                scope.check()

    def test_missing_atom_and_stale_cookie_fail_closed(self):
        self.api.XInternAtom.return_value = 0
        with self.assertRaisesRegex(Unobserved,"input_scope"):
            action._PortReleaseScope(self.mouse)
        self.api.XInternAtom.return_value = self.atom
        scope = action._PortReleaseScope(self.mouse)
        with patch.object(action,"record_authority",side_effect=Unobserved("input_scope")), \
                self.assertRaisesRegex(Unobserved,"input_scope"):
            scope.check()
        self.api.XGetInputFocus.assert_not_called()
