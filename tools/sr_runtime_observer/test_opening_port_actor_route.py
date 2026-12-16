"""Role-specific typed A01 port actor route; generated controls only."""
from dataclasses import replace
from unittest.mock import Mock
import unittest

import native_story_trigger as native
import opening_a01_first_actor as actor
from opening_a01_env12 import Stamp
from opening_escape_stable import Unobserved
from opening_port_actor_route import PortTimer, decode
from hosted_port_room_route import RoomProjection
from test_opening_a01_first_actor import Route


class PortActorRouteTests(unittest.TestCase):
    def test_projection_is_bounded_and_role_specific(self):
        for value, phase, want in (
            (b"actor env pre","env12",Stamp.PRE_READY),
            (b"actor env timer","env12",Stamp.TIMER_SELECTED),
            (b"actor env final","env12",Stamp.FINAL_SELECTED),
            (b"actor env final","actor",994),
            (b"actor wait 994","actor",None),
            (b"actor wait 1162","actor",1162),
            (b"actor wait 1796","actor",None),
            (b"actor timer 45","actor",PortTimer(45)),
            (b"actor timer 0","actor",PortTimer(0)),
            (b"actor timer 46","actor",None),
            (b"actor timer 09","actor",None),
            (b"actor timer -1","actor",None),
            (b"env12 final","actor",None),
            (b"actor wait 1162 surplus","actor",None),
        ):
            with self.subTest(value=value,phase=phase):
                self.assertEqual(decode(value,phase),want)

    def test_ordinary_projection_distinguishes_monitor_and_actor_leaf(self):
        for enabled,phase,payload,want in (
            (True,"ordinary",b"actor env pre",956),
            (True,"ordinary",b"env12 pre",None),
            (False,"ordinary",b"actor env pre",None),
            (False,"ordinary",b"env12 pre",956),
            (False,"actor",b"actor wait 1162",None),
            (True,"actor",b"actor wait 1162",1162),
            (True,"env12",b"env12 final",None),
            (False,"env12",b"env12 final",Stamp.FINAL_SELECTED),
        ):
            with self.subTest(enabled=enabled,phase=phase,payload=payload):
                proj=RoomProjection(None,"1"*32,env12_enabled=True,actor_motion=enabled)
                proj._payload=Mock(return_value=(1,payload))
                self.assertEqual(proj.read(phase),want)
        with self.assertRaises(ValueError):
            RoomProjection(None,"1"*32,actor_motion=True)

    def test_tail_scope_requires_opt_in_and_never_widens_ordinary_actor_protocol(self):
        for opt,phase,packet,want in (
            (False,"actor_tail",b"actor wait 1162",None),
            (False,"actor_tail",b"actor tail wait 1184",None),
            (True,"actor_tail",b"actor wait 1162",1162),
            (True,"actor_tail",b"actor tail wait 1184",1184),
            (True,"actor_tail",b"actor wait 1184",None),
            (True,"actor_tail",b"actor tail wait 1206",None),
            (True,"actor_tail",b"actor tail wait 1184 surplus",None),
            (True,"actor",b"actor tail wait 1184",None),
            (True,"actor",b"actor wait 1162",1162),
            (True,"ordinary",b"actor tail wait 1184",None),
        ):
            with self.subTest(opt=opt,phase=phase,packet=packet):
                proj = RoomProjection(None,"1"*32,env12_enabled=True,actor_motion=True,actor_tail=opt)
                proj._payload = Mock(return_value=(5,packet))
                self.assertEqual(proj.read(phase),want)
        for bad in (True,1):
            with self.assertRaises(ValueError):
                RoomProjection(None,"1"*32,env12_enabled=True,actor_motion=False,actor_tail=bad)

    def test_natural_timer_and_wait_gates_never_actuate_terminal(self):
        for profile,converted,expected in (("port",True,None),("port",False,"actor_timer_unobserved"),
                                           ("original",True,"actor_timer_unobserved")):
            r=Route()
            def sample():
                x=r.acquire()
                if converted and type(x.before) is native.ActorTimer and type(x.after) is native.ActorTimer:
                    return replace(x,before=PortTimer(x.before.remaining),after=PortTimer(x.after.remaining))
                return x
            callback=Mock(return_value={"status":"NOT_RUN"})
            def run():
                return actor.observe(r.proof,r.scope,sample,r.click,lambda:None,clock=lambda:r.now,sleep=r.sleep,
                                     passive_effects=callback,timer_role=profile)
            with self.subTest(profile=profile,converted=converted):
                if expected is None:
                    self.assertEqual(run()["stage"],actor.SUCCESS)
                    self.assertEqual(r.steps,list(actor.WAITS[:-1]))
                    callback.assert_called_once()
                else:
                    with self.assertRaisesRegex(Unobserved,expected):
                        run()
                    callback.assert_not_called()
                self.assertNotIn(actor.TIMER_PC,r.steps)
                self.assertNotIn(1162,r.steps)
