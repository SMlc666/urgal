"""Generated owner/XRecord controls; no X11 session, game or physical input."""
from contextlib import contextmanager
import sys
from pathlib import Path
import unittest
from unittest.mock import Mock, patch

from opening_escape_stable import Unobserved
from opening_escape_x11 import RECORD_END, RECORD_START
import opening_port_natural_start as s
from test_opening_a01_batch_pointer_trace import FakeServer


class GeneratedStart(FakeServer):
    def __init__(self,fault=None):
        super().__init__(fault)
        w=s._StartWindow.__new__(s._StartWindow)
        w.__dict__.update(self.window.__dict__)
        w._armed=True
        self.window=w
        self.epoch=object()
        self.verifier=Mock(return_value=self.epoch)
        self.hook=s.PortNaturalStart(self.epoch,self.verifier)
        self.hook._window=w
        w._hook=self.hook
        self.other_epoch=object()
        self.actuations=0
        self.x.XKeysymToKeycode.return_value=9

    def create(self,ctrl,flags,clients,count,ranges,range_count):
        assert flags==0 and count==range_count==1 and clients._obj.value==0x100000
        entry=ranges._obj.contents
        assert (entry.delivered.first,entry.delivered.last)==(2,10)
        assert (entry.requests.first,entry.requests.last)==(0,0)
        return self.ctrl_base|6

    def edge(self,kind,tick,*,xy=s.START,rxy=None,base=0x100000,mods=None,xid=None,
             event_type=None,child=0):
        press=kind==s.BUTTON_PRESS
        pack=s.PACKET[sys.byteorder=="big"]
        out=pack.pack(kind if event_type is None else event_type,1,0,tick,self.root,
                      self.window.xid if xid is None else xid,child,*(xy if rxy is None else rxy),*xy,
                      (0 if press else s.BUTTON1_MASK) if mods is None else mods,1,0)
        self.event(s.FROM_SERVER,client=base,raw=out)

    def end(self,*args):
        if self.fault=="late_extra":
            self.queue.append(lambda:self.edge(s.BUTTON_PRESS,460))
        if self.fault!="no_end":
            self.queue.append(lambda:self.event(RECORD_END,words=int(self.fault=="bad_end")))
        return 1

    def actuate(self,window,point):
        self.actuations+=1
        assert window is self.window and point==s.START and window._armed
        window._armed=False
        down=0xffffffd0 if self.fault=="wrapped" else 100
        up=(down+(10 if self.fault=="wrong_hold" else 350))&s.MASK32
        options={
            "wrong_root_xy":{"rxy":(80,49)}, "wrong_local_xy":{"xy":(81,48)},
            "foreign":{"base":0x200000},"other_window":{"xid":self.window.xid+1},
            "wrong_child":{"child":5},"modifier":{"mods":4},
            "synthetic":{"event_type":s.BUTTON_PRESS|128},
        }.get(self.fault,{})
        if self.fault=="scope_lost":
            self.verifier.return_value=self.other_epoch
        if self.fault=="before_press":
            self.queue.append(lambda:self.edge(s.BUTTON_RELEASE,up))
        self.queue.append(lambda:self.edge(s.BUTTON_PRESS,down,**options))
        self.queue.append(lambda:self.edge(s.BUTTON_RELEASE,up))
        if self.fault=="extra":
            self.queue.append(lambda:self.edge(s.BUTTON_PRESS,(up+1)&s.MASK32))

    @contextmanager
    def owner_context(self,window):
        assert window is self.window
        yield Mock()

    @contextmanager
    def run(self):
        with (patch.object(s,"record_scope"),patch.object(s,"_same_window"),
              patch.object(s,"_owner_scope",side_effect=self.owner_context),
              patch("opening_escape_x11.record_scope"),
              patch("opening_escape_x11.record_connection",side_effect=self.connection),
              patch.object(s.PairedPortOpeningWindow,"click",self.actuate)):
            yield self.window


class StartTests(unittest.TestCase):
    def test_valid_once_and_unsigned_tick_wrap(self):
        for fault in (None,"wrapped"):
            with self.subTest(fault=fault):
                f=GeneratedStart(fault)
                with f.run() as w:
                    w.click(s.START)
                    self.assertEqual((f.tap.state,f.tap.context,f.tap._ticks),("closing",0,[]))
                    self.assertIsNotNone(f.hook._take(w))
                    self.assertIsNone(f.hook._take(w))
                    with self.assertRaisesRegex(Unobserved,"natural_port_start_scope"):
                        w.click(s.START)
                self.assertEqual(f.actuations,1)
                f.xt.XTestFakeButtonEvent.assert_not_called()

    def test_bad_delivery_order_and_no_record_end_never_mint(self):
        for fault in ("wrong_root_xy","wrong_local_xy","foreign","other_window","wrong_child",
                      "modifier","synthetic","wrong_hold","before_press","extra","late_extra",
                      "no_end","bad_end","scope_lost"):
            with self.subTest(fault=fault):
                f=GeneratedStart(fault)
                with f.run() as w:
                    with self.assertRaises(Unobserved):
                        w.click(s.START)
                    self.assertIsNone(f.hook._take(w))
                    with self.assertRaises(Unobserved):
                        w.click(s.START)
                self.assertEqual(f.actuations,1)

    def test_only_same_attempt_qualified_visual_capture_can_return_delivery(self):
        root=Path("/private/generated")
        env={"SR_OPENING_VIRTUAL_PAIR":"1"}
        good={"status":"RECORDED_PRIVATE_VISUAL","side":"port"}
        for fault in (None,"result_only","inspection","visual_not_run"):
            with self.subTest(fault=fault):
                f=GeneratedStart()
                with f.run() as w:
                    f.hook._window=None
                    def capture(role_root,role,actual_env,*,paired_port_factory):
                        self.assertEqual((role_root,role,actual_env),(root,"port",env))
                        self.assertIs(paired_port_factory.__self__,f.hook)
                        if fault!="result_only":
                            f.hook._window=w
                            w.click(s.START)
                        return good if fault!="visual_not_run" else {"status":"NOT_RUN"}
                    inspect=Mock(side_effect=Unobserved("pause.lost") if fault=="inspection" else None)
                    with (patch.object(s.opening,"capture",side_effect=capture),
                          patch.object(s.opening,"opening_refs"),
                          patch.object(s.opening_pair,"inspect",inspect)):
                        if fault is None:
                            proof=f.hook.capture_opening(root,env)
                            self.assertIs(proof.window,w)
                            inspect.assert_called_once()
                        else:
                            with self.assertRaises(Unobserved):
                                f.hook.capture_opening(root,env)
                        self.assertIsNone(f.hook._take(w))
                        with self.assertRaises(Unobserved):
                            f.hook.capture_opening(root,env)

    def test_epoch_wrong_window_and_wrong_point_never_transfer(self):
        for change in ("before","after","window","point"):
            with self.subTest(change=change):
                f=GeneratedStart()
                with f.run() as w:
                    if change=="before":
                        f.verifier.return_value=True
                    if change in ("before","point"):
                        with self.assertRaisesRegex(Unobserved,"natural_port_start_scope"):
                            w.click((80,49) if change=="point" else s.START)
                        self.assertEqual(f.actuations,0)
                        self.assertIsNone(f.hook._take(w))
                        continue
                    w.click(s.START)
                    if change=="after":
                        f.verifier.return_value=f.other_epoch
                    self.assertIsNone(f.hook._take(object() if change=="window" else w))
                    self.assertIsNone(f.hook._take(w))

if __name__=="__main__":
    unittest.main()
