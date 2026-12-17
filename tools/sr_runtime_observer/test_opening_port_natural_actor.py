"""Generated protocol and same-worker actor-extension custody controls."""
from contextlib import ExitStack, contextmanager
import os
from pathlib import Path
from types import SimpleNamespace
import tempfile
import unittest
from unittest.mock import Mock, patch

import hosted_opening as h
import hosted_port_room_route as route
import opening_a01_first_actor as actor
from opening_a01_env12 import ActionProof
import opening_a01_room_ordinary as ordinary
import opening_port_natural_actor as gate
import opening_port_natural_pc134 as pc134
from opening_escape_stable import Unobserved
from test_opening_port_natural_pc134 import GeneratedPause, NONCE


class NaturalActor(unittest.TestCase):
    def fixture(self,opt=True):
        f=GeneratedPause(self.enterContext(ExitStack()),retain_room=True,natural_actor=opt)
        start=f.start_pass()
        f.write()
        return f,f.observe(start)

    def invoke(self,f,pause,*,landmark=None):
        with (patch.object(pc134,"_owner_scope",side_effect=f.ownership),
              patch.object(pc134,"_same_window"),patch.object(pc134,"_app_image",side_effect=f.grab)):
            return f.gate._continue_to_room(pause,f.check,clock=f.clock,sleep=f.sleep,to_actor=True,
                                            landmark=landmark)

    def to_790(self,f,*,row="actor room 790",nonce=NONCE,reported=None):
        def drive(window,projection,checkpoint,**opts):
            self.assertIs(window,f.window)
            self.assertIs(opts["through_956"],False)
            self.assertIs(projection.natural_actor,True)
            f.seq+=1
            f.write(row,nonce=nonce)
            stamp=projection.read("handoff")
            if stamp==790 or reported:
                return {"status":"OBSERVED","stage":route.room.SUCCESS}
            return {"status":"NOT_RUN","stage":"room_wait_unobserved"}
        return drive

    def test_requires_same_stream_producer_ack_before_any_actor_leg(self):
        for row,nonce,stage in (("ordinary 790",NONCE,"ack"),
                                ("actor room 790","9"*32,"projection"),
                                ("actor room 812",NONCE,"ack")):
            with self.subTest(row=row,nonce=nonce):
                f,pause=self.fixture()
                with (patch.object(route,"_run",side_effect=self.to_790(f,row=row,nonce=nonce,reported=True)),
                      patch.object(ordinary,"_advance") as blocked):
                    with self.assertRaisesRegex(Unobserved,"natural_actor_"+stage):
                        self.invoke(f,pause)
                    blocked.assert_not_called()
                    with self.assertRaisesRegex(Unobserved,"natural_room_pause"):
                        self.invoke(f,pause)

    def test_only_new_plan_decodes_ack_and_loss_of_timeline_refuses(self):
        f,pause=self.fixture()
        previous=f.gate._room_ready[3]
        classic=route.RoomProjection(f.path,NONCE,wall=f.wall)
        f.seq+=1
        f.write("actor room 790")
        self.assertIsNone(classic.read("handoff"))
        self.assertEqual(previous.read("handoff"),790)
        self.assertEqual(previous.natural_room_ack,f.seq)
        f.seq-=1
        f.write("actor room 790")
        with self.assertRaisesRegex(Unobserved,"natural_actor_projection"):
            previous.read("ordinary")
        default,report=self.fixture(opt=False)
        with (patch.object(route,"_run") as run,self.assertRaisesRegex(Unobserved,"natural_room_pause")):
            self.invoke(default,report)
        run.assert_not_called()

    def test_positive_uses_same_window_projection_fresh_ordinary_and_ordered_guards(self):
        f,pause=self.fixture()
        projection=f.gate._room_ready[3]
        events=[]
        def advance(sample,*a,**kw):
            events.append("ordinary")
            frame=sample()
            self.assertEqual((frame.before,frame.after),(790,790))
            self.assertIsNotNone(frame.acquisition.image)
            f.seq+=1
            f.write("actor env pre")
            return {"status":"OBSERVED","stage":ordinary.SUCCESS}
        env_proof=None
        milestones=[]
        def env(prefix,scope,sample,*a,**kw):
            nonlocal env_proof
            env_proof=ActionProof(scope,None,None,None,None,None)
            events.append(("env",scope))
            frame=sample()
            self.assertIs(frame.scope,scope)
            self.assertEqual(frame.before,frame.after)
            self.assertIsNotNone(frame.image)
            f.seq+=1
            f.write("actor wait 1162")
            return env_proof
        def endpoint(proof,scope,sample,*a,**kw):
            events.append(("endpoint",scope))
            self.assertIs(proof,env_proof)
            self.assertEqual(kw["timer_role"],"port")
            self.assertNotIn("passive_effects",kw)
            frame=sample()
            self.assertEqual((frame.before,frame.after),(1162,1162))
            return {"status":"OBSERVED","stage":actor.SUCCESS,"effects":dict(actor.EFFECT_STATUS)}
        with (patch.object(route,"_run",side_effect=self.to_790(f)),
              patch.object(ordinary,"_advance",side_effect=advance),patch.object(gate,"observe_once",side_effect=env),
              patch.object(gate,"observe",side_effect=endpoint),patch.object(gate,"actuate") as sender):
            self.assertTrue(self.invoke(f,pause,landmark=milestones.append))
            sender.assert_not_called() # Controlled phase emissions, not live input.
        self.assertEqual(milestones,["pc134","pc790","pc956","env12","pc1162"])
        self.assertEqual(events[0],"ordinary")
        self.assertEqual([phase for phase,_ in events[1:]],["env","endpoint"])
        self.assertIs(events[1][1],events[2][1])
        self.assertEqual(projection.previous,f.seq)
        self.assertEqual(f.start.actuations,1)

    def test_partial_ordinary_partial_env_and_lost_owner_never_claim_endpoint(self):
        for stopped in ("ordinary","env","ownership","partial_actor"):
            with self.subTest(stopped=stopped):
                f,pause=self.fixture()
                prefix={"status":"OBSERVED","stage":ordinary.SUCCESS}
                milestones=[]
                def env(prefix,scope,*a,**kw):
                    if stopped=="env":
                        raise Unobserved("env_timer_unobserved")
                    if stopped=="ownership":
                        f.start.verifier.return_value=object()
                    return ActionProof(scope,None,None,None,None,None)
                with (patch.object(route,"_run",side_effect=self.to_790(f)),
                      patch.object(ordinary,"_advance",return_value=prefix if stopped!="ordinary" else {}),
                      patch.object(gate,"observe_once",side_effect=env) as env_step,
                      patch.object(gate,"observe",return_value={"status":"OBSERVED","stage":actor.SUCCESS}) as terminal):
                    if stopped in ("env","ownership"):
                        with self.assertRaises(Unobserved):
                            self.invoke(f,pause,landmark=milestones.append)
                    else:
                        self.assertFalse(self.invoke(f,pause,landmark=milestones.append))
                    self.assertNotIn("pc1162",milestones)
                    if stopped=="ordinary":
                        env_step.assert_not_called()
                    if stopped in ("ordinary","env","ownership"):
                        terminal.assert_not_called()


class LaunchFlags(unittest.TestCase):
    def test_natural_capability_requires_existing_lease_and_actor_isolation(self):
        for opts in ({"port_natural_actor_state":True},{"port_natural_actor_state":True,"port_actor_state":True},
                     {"port_natural_actor_state":True,"port_actor_state":True,"port_actor_tail_state":True,
                      "port_prefix_lease":Mock()},
                     {"port_actor_state":True,"port_prefix_lease":Mock()}):
            with (self.subTest(opts=opts),patch.object(h.subprocess,"Popen") as create,
                  self.assertRaisesRegex(ValueError,"wrong private")):
                with h.owned_role(Mock(),Path("/unused"),"port","port","godot",Path("/unused/game"),{},
                                  letter_state=True,port_room_state=True,clear_pair_nonce=NONCE,**opts):
                    self.fail("must reject")
            create.assert_not_called()

    def test_fixed_authorized_projection_flags_only_on_explicit_same_worker_plan(self):
        for enable in (False,True):
            with self.subTest(enable=enable),tempfile.TemporaryDirectory() as d:
                run=Path(d)
                @contextmanager
                def display(_,depth,**kw):
                    self.assertEqual(depth,24)
                    self.assertEqual(set(kw),{"port_private_lease"})
                    yield
                obs=SimpleNamespace(isolated_display=display,terminate=Mock())
                wanted=set(("SR_OPENING_PORT_ROOM_STATE",))
                if enable:
                    wanted.update(("SR_OPENING_PORT_ACTOR_STATE",h.PORT_NATURAL_ACTOR_STATE))
                def launch(argv,**opts):
                    self.assertIn("Dummy",argv)
                    relevant={k for k in os.environ if k in {"SR_OPENING_PORT_ROOM_STATE",
                                                            "SR_OPENING_PORT_ACTOR_STATE",
                                                            h.PORT_NATURAL_ACTOR_STATE}}
                    self.assertEqual(relevant,wanted)
                    return SimpleNamespace(pid=54)
                with (patch.dict(os.environ,{},clear=True),patch.object(h.subprocess,"Popen",side_effect=launch),
                      patch.object(h,"role_window",return_value="52")):
                    with h.owned_role(obs,run,"port","port","godot",run/"game",
                                      {h.PORT_NATURAL_ACTOR_STATE:"foreign"},
                                      letter_state=True,port_room_state=True,clear_pair_nonce=NONCE,
                                      port_prefix_lease=Mock(),port_actor_state=enable,
                                      port_natural_actor_state=enable) as (_,xid):
                        self.assertEqual(xid,"52")
