"""Fake transports only; this suite opens no X11 or game process."""
from contextlib import nullcontext
from types import SimpleNamespace
from unittest.mock import Mock, patch
import unittest

import opening_a01_actor_tail_x11 as x
from opening_escape_stable import Interval, NS_MS, Unobserved
from test_opening_a01_actor_tail import Generated
from xrecord_escape import KEY_PRESS, KEY_RELEASE


class Window:
    role, depth, exact_focus = "port", 24, True


class Delivery:
    def __init__(self,r, refuse=None):
        self.r, self.refuse = r,refuse
        self.state,self.context = "ready",1
        self.calls = []
        self.pair = SimpleNamespace(edges=[],expected=None,result=self.result)

    def result(self):
        return tuple(self.pair.edges) if len(self.pair.edges)==2 else None

    def pump(self, tick):
        self.r.now = max(self.r.now,tick)

    def check_clear(self, **_):
        pass

    def check_button(self, _):
        pass

    def check_held_focus(self):
        if self.refuse=="focus":
            raise Unobserved("input_scope")

    def seal(self):
        self.calls.append("seal")
        if self.refuse=="end":
            raise Unobserved("tail_input_audit")
        self.state = "tail_sealed"

    def send(self, kind):
        self.calls.append(kind)
        lo = self.r.now
        self.r.advance(2)
        self.pair.edges.append(Interval(lo,self.r.now))
        if kind==KEY_RELEASE:
            self.r.sent += 1
        return lo


class ActorTailDeliveryTests(unittest.TestCase):
    def test_source_to_target_and_end_share_same_fake_recorder(self):
        for refuse,expected,calls in (
            (None,None,[KEY_PRESS,KEY_RELEASE,"seal"]),
            ("end","tail_input_audit",[KEY_PRESS,KEY_RELEASE,"seal"]),
            ("focus","input_scope",[KEY_PRESS]),
        ):
            with self.subTest(refuse=refuse):
                r = Generated(role="port")
                fixture = Delivery(r,refuse)
                with (patch.object(x,"OwnedOpeningWindow",Window), patch.object(x,"record_scope"),
                      patch.object(x,"time",SimpleNamespace(monotonic_ns=lambda:r.now,sleep=r.sleep)),
                      patch.object(x,"recorder",return_value=nullcontext(fixture)) as factory):
                    if expected is None:
                        self.assertEqual(x.observe_owned(Window(),r.seed,r.sample,r.owner,lambda:None)["status"],"OBSERVED")
                    else:
                        with self.assertRaisesRegex(Unobserved,f"^{expected}$"):
                            x.observe_owned(Window(),r.seed,r.sample,r.owner,lambda:None)
                    self.assertEqual(factory.call_count,1)
                    self.assertIs(factory.call_args.kwargs["factory"],x.TailMouse)
                    self.assertEqual(fixture.calls,calls)

    def test_receiver_refuses_before_any_context(self):
        r=Generated(role="port")
        with patch.object(x,"recorder") as factory, self.assertRaisesRegex(Unobserved,"tail_scope"):
            x.observe_owned(Window(),r.seed,r.sample,r.owner,lambda:None)
        factory.assert_not_called()

    def test_record_end_is_required_and_competing_core_events_are_in_scope(self):
        m=object.__new__(x.TailMouse)
        m.error,m.state,m.context = False,"ready",1
        m.ctrl,m.pair = 2,Mock()
        m.pair.result.return_value=(Interval(1,2),Interval(3,4))
        m.xtst,m.x11 = Mock(),Mock()
        m.check_clear = Mock()
        r=Generated(role="port")
        def pump(tick):
            m.state="tail_sealed"
        m.pump = Mock(side_effect=pump)
        with patch.object(x,"time",SimpleNamespace(monotonic_ns=lambda:r.now)), \
                patch.object(x.Mouse,"close"):
            m.seal()
            self.assertEqual(m.delivered_types,(KEY_PRESS,6))
            m.xtst.XRecordDisableContext.assert_called_once_with(2,1)
            m.close()
            m.xtst.XRecordFreeContext.assert_called_once_with(2,1)
        m.state,m.context="ready",1
        def no_end(tick):
            r.now=max(r.now,tick)
        m.pump=Mock(side_effect=no_end)
        with patch.object(x,"time",SimpleNamespace(monotonic_ns=lambda:r.now)), \
                self.assertRaisesRegex(Unobserved,"tail_input_audit"):
            m.seal()
