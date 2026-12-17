"""Private generated continuity controls; no real game, X11 or dispatch."""
from contextlib import ExitStack, contextmanager
import io
import json
import os
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import hosted_opening
import hosted_port_natural_pc134 as hosted
import hosted_port_room_route as route
import opening_port_natural_pc134 as pc134
from opening_escape_stable import Unobserved
from test_opening_port_natural_pc134 import GeneratedPause, NONCE, ROW


class RetainedRoom(unittest.TestCase):
    def fixture(self,*,retain=True):
        # Opt in before Start using the constructor, never from a public row.
        f=GeneratedPause(self.enterContext(ExitStack()),retain_room=retain)
        first=f.start_pass()
        f.write()
        return f,f.observe(first)

    def advance(self,f,pause):
        with (patch.object(pc134,"_owner_scope",side_effect=f.ownership),
              patch.object(pc134,"_same_window"),patch.object(pc134,"_app_image",side_effect=f.grab)):
            return f.gate._continue_to_room(pause,f.check,clock=f.clock,sleep=f.sleep)

    def test_same_receiver_same_projection_through_ordered_phase_to_terminal(self):
        f,pause=self.fixture()
        prior=f.gate._room_ready[3]
        seq=prior.previous
        phases=[]
        presses=[]

        def prefix(frame,actuate,checkpoint,**opts):
            phases.append("prefix")
            # Actual typed packet and direct image, not the old manifest.
            before=frame()
            self.assertEqual(before.before,before.after)
            self.assertEqual(before.before,pc134.MARKER)
            self.assertIsNotNone(before.acquisition.image)
            self.assertEqual(prior.previous,seq)
            actuate(frame)
            return {"status":"OBSERVED","stage":"a01_prefix_through_536"}

        def last(frame,erase,timer,actuate,checkpoint,**opts):
            phases.append("last")
            self.assertEqual(timer().before,("timer",698))
            self.assertIsNone(timer().acquisition.image)
            return {"status":"OBSERVED","stage":route.last.SUCCESS}

        def handoff(source,frame,actuate,checkpoint,**opts):
            phases.append("handoff")
            self.assertEqual(frame().before,route.room.ROOM_TIMER)
            self.assertIsNone(frame().acquisition.image)
            return {"status":"OBSERVED","stage":route.room.SUCCESS}

        def settled(frame,target,checkpoint,**opts):
            phases.append("settled")
            self.assertEqual(target,790)
            got=frame()
            self.assertEqual(got.before,790)
            self.assertEqual(got.after,790)
            self.assertIsNotNone(got.acquisition.image)

        def load(row):
            f.seq+=1
            f.write(row)

        def prefix_sender(window,approve,checkpoint,**opts):
            self.assertIs(window,f.window)
            self.assertEqual((f.start.tap.state,f.start.tap.context),("closing",0))
            self.assertEqual(approve().before.pc,134)
            presses.append(134)
            load("timer 698")

        with (patch.object(route,"record_scope"),patch.object(route.Window,"command"),
              patch.object(route.prefix,"_run",side_effect=prefix),
              patch.object(route.last,"run",side_effect=lambda *a,**kw:(last(*a,**kw),load("room 758"))[0]),
              patch.object(route.room,"_transition",side_effect=lambda *a,**kw:(handoff(*a,**kw),load("ordinary 790"))[0]),
              patch.object(route.ordinary,"_settle",side_effect=settled),
              patch.object(route.ordinary,"_advance") as beyond,
              patch.object(route,"actuate",side_effect=prefix_sender) as sender,
              patch.object(f.window,"grab",side_effect=AssertionError("root grab forbidden"))):
            self.assertTrue(self.advance(f,pause))
            sender.assert_called_once()
            beyond.assert_not_called()
        self.assertEqual(phases,["prefix","last","handoff","settled"])
        self.assertEqual(presses,[134])
        self.assertEqual(f.start.actuations,1)
        self.assertGreater(prior.previous,seq)
        with self.assertRaisesRegex(Unobserved,"natural_room_pause"):
            self.advance(f,pause)

    def test_summary_lookalike_or_default_pause_cannot_arm_route(self):
        for mode in ("summary","cloned","pc134_only"):
            with self.subTest(mode=mode),patch.object(route,"_run") as call:
                f,pause=self.fixture(retain=mode!="pc134_only")
                other=({"status":"OBSERVED","stage":"pc134_observed"} if mode=="summary"
                       else pc134._FirstPause(pause.window,pause.scope) if mode=="cloned" else pause)
                with self.assertRaisesRegex(Unobserved,"natural_room_pause"):
                    self.advance(f,other)
                call.assert_not_called()
                with self.assertRaisesRegex(Unobserved,"natural_room_pause"):
                    self.advance(f,pause)

    def test_late_changed_identity_foreign_or_rolled_back_packet_never_enters_route(self):
        for mode,reason in (("epoch","scope"),("window","scope"),("dir","directory"),
                            ("nonce","projection"),("rollback","projection"),
                            ("stale","projection"),("already_advanced","wait")):
            with self.subTest(mode=mode),patch.object(route,"_run") as call:
                f,pause=self.fixture()
                if mode=="epoch":
                    f.start.verifier.return_value=object()
                elif mode=="window":
                    f.window.xid+=1
                elif mode=="dir":
                    f.path.parent.rename(f.run/"old_port")
                    f.path.parent.mkdir(mode=0o700)
                    f.write()
                elif mode=="nonce":
                    f.seq+=1
                    f.write(nonce="a"*32)
                elif mode=="rollback":
                    f.seq-=1
                    f.write()
                elif mode=="stale":
                    f.write(age=73)
                else:
                    f.seq+=1
                    f.write("wait 174 520 240")
                with self.assertRaisesRegex(Unobserved,"natural_pc134_"+reason):
                    self.advance(f,pause)
                call.assert_not_called()

    def test_lost_epoch_inside_image_free_timer_cannot_continue_or_credit_room(self):
        f,pause=self.fixture()
        def enter(window,projection,checkpoint,*,owner,grab,clock,**opts):
            f.seq+=1
            f.write("timer 698")
            read=projection.read
            def lose(phase):
                value=read(phase)
                f.start.verifier.return_value=object()
                return value
            with patch.object(projection,"read",side_effect=lose),patch.object(pc134,"_app_image") as image:
                with self.assertRaisesRegex(Unobserved,"last_letter_scope"):
                    route._bracket(window,projection,"timer",clock=clock,owner=owner,grab=grab)
                image.assert_not_called()
            return {"status":"OBSERVED","stage":route.room.SUCCESS}
        with patch.object(route,"_run",side_effect=enter):
            with self.assertRaisesRegex(Unobserved,"natural_pc134_scope"):
                self.advance(f,pause)

    def test_wrong_or_partial_route_result_cannot_credit_room(self):
        for value in ({"status":"OBSERVED","stage":"a01_prefix_through_536"},
                      {"status":"OBSERVED","stage":route.room.SUCCESS,"raw":"forbidden"},
                      {"status":"NOT_RUN","stage":"room_scope"},True,None):
            with self.subTest(value=value),patch.object(route,"_run",return_value=value):
                f,pause=self.fixture()
                self.assertFalse(self.advance(f,pause))


class WorkerRoom(unittest.TestCase):
    def test_alternate_unwired_worker_remains_exact_and_passes_no_public_authority(self):
        run=Path("/private/run")
        godot="/private/godot"
        args=(None,None,run,godot,run/"game",{},None)
        env=hosted.seed.GITHUB_SCOPE
        with patch.object(hosted,"_capture") as execute:
            with patch.dict(os.environ,env,clear=True):
                with self.assertRaisesRegex(Unobserved,"port_natural_room_scope"):
                    hosted.capture_room(*args)
                admission=hosted.admit_room(os.environ,run,godot)
            with patch.dict(os.environ,{"DISPLAY":":9","XAUTHORITY":"/owned"},clear=True):
                self.assertFalse(hosted.authorized_worker(os.environ))
                with self.assertRaisesRegex(Unobserved,"port_natural_room_scope"):
                    hosted.admit_room(os.environ,run,godot)
                for rejected in (dict(stage=hosted.ROOM_OBSERVED),object(),
                                 hosted.admit_room(env,run/"other",godot),
                                 hosted.admit_room(env,run,godot+"-foreign")):
                    with self.assertRaisesRegex(Unobserved,"port_natural_room_scope"):
                        hosted.capture_room(*args,admission=rejected)
                execute.assert_not_called()
                hosted.capture_room(*args,admission=admission)
                execute.assert_called_once_with(*args,to_room=True)
                with self.assertRaisesRegex(Unobserved,"port_natural_room_scope"):
                    hosted.capture_room(*args,admission=admission)

    def test_room_and_pc134_public_reducers_do_not_cross_admit(self):
        node=Path(self.enterContext(tempfile.TemporaryDirectory()))/"report"
        for report,room_only,pc134_only in (
                (hosted.result(hosted.ROOM_OBSERVED,room=True),True,False),
                (hosted.result(hosted.OBSERVED),False,True),
                (dict(hosted.result(hosted.ROOM_OBSERVED,room=True),terminal_input="D"),False,False),
                (dict(hosted.result(hosted.ROOM_OBSERVED,room=True),coverage_credit="YES"),False,False)):
            node.write_text(json.dumps(report))
            self.assertEqual(hosted.published(2,node,json.load,room=True) is not None,room_only)
            self.assertEqual(hosted.published(2,node,json.load) is not None,pc134_only)

    def test_worker_continues_inside_owned_role_once_then_validates_teardown(self):
        for mode,stage in ((None,hosted.ROOM_OBSERVED),("refused","pc790_unverified"),
                           ("not_first_pause","pc134_unverified"),("lease","owned_teardown_unverified"),
                           ("bad_route","room_last_letter_unverified"),
                           ("actor_ok",hosted.ACTOR_OBSERVED),
                           ("actor_refused","actor_env_unverified"),
                           ("actor_lease","owned_teardown_unverified")):
            with self.subTest(mode=mode),tempfile.TemporaryDirectory() as scratch:
                run=Path(scratch).resolve()
                proc=Mock(pid=os.getpid())
                proc.poll.return_value=None
                win=SimpleNamespace(display=":903",expected_pid=proc.pid,xid=22,env={"XAUTHORITY":"/private/cookie"})
                actor=mode in ("actor_ok","actor_refused","actor_lease")
                real=pc134._FirstPause(win,object())
                seen=[]
                live=False
                def continuation(pause,checkpoint,*,phase_changed):
                    self.assertIs(pause,real)
                    self.assertTrue(live)
                    seen.append("continue")
                    checkpoint()
                    if mode=="bad_route":
                        phase_changed("last_letter")
                        raise IndexError("private arbitrary exception")
                    return mode!="refused"
                def actor_continuation(pause,checkpoint,*,phase_changed,landmark):
                    self.assertIs(pause,real)
                    self.assertTrue(live)
                    seen.append("continue")
                    checkpoint()
                    landmark("pc134")
                    phase_changed("settled_wait")
                    landmark("pc790")
                    phase_changed("actor_ordinary")
                    landmark("pc956")
                    phase_changed("actor_env")
                    if mode=="actor_refused":
                        return False
                    landmark("env12")
                    phase_changed("actor_endpoint")
                    landmark("pc1162")
                    return True
                @contextmanager
                def owned(*args,**kw):
                    nonlocal live
                    seen.append("launch")
                    for k in ("port_actor_state","port_natural_actor_state"):
                        self.assertIs(kw.get(k,False),actor)
                    live=True
                    kw["port_prefix_lease"](lambda:live)
                    try:
                        with patch.dict(os.environ,DISPLAY=win.display,XAUTHORITY=win.env["XAUTHORITY"]):
                            yield proc,str(win.xid)
                    finally:
                        if mode not in ("lease","actor_lease"):
                            live=False
                            proc.poll.return_value=0
                def start(*args,**kw):
                    seen.append("start")
                    return SimpleNamespace(window=win)
                def first(*args,retain_room,natural_actor=False):
                    self.assertTrue(retain_room)
                    self.assertIs(natural_actor,actor)
                    return SimpleNamespace(observe=lambda *a: None if mode=="not_first_pause" else real,
                                           continue_to_room=continuation,continue_to_actor=actor_continuation)
                h=SimpleNamespace(owned_role=owned,ROOT=run,matrix_drain_adopted_children=lambda:"confirmed",
                                  matrix_has_no_children=lambda:True,reset_report=hosted_opening.reset_report)
                obs=SimpleNamespace(STOP=SimpleNamespace(checkpoint=Mock()),owned_anchor=lambda p: p is proc)
                buf=io.BytesIO()
                with (patch.dict(os.environ,hosted.seed.GITHUB_SCOPE,clear=True),
                      patch.object(hosted,"_source"),patch.object(hosted,"_wipe_port_frames") as cleanup,
                      patch.object(hosted,"PortNaturalStart",return_value=SimpleNamespace(capture_opening=start)),
                      patch.object(hosted,"PortNaturalFirstPause",side_effect=first)):
                    godot=Path(sys.executable)
                    admission=hosted.admit_room(os.environ,run,godot,actor=actor)
                    self.assertEqual(hosted.capture_room(h,obs,run,godot,run/"game",{},buf,
                                                         admission=admission),2)
                self.assertEqual(seen,["launch","start"]+([] if mode=="not_first_pause" else ["continue"]))
                if actor:
                    milestones=hosted.ACTOR_LANDMARKS if mode=="actor_ok" else (
                        hosted.ACTOR_LANDMARKS[:3] if mode=="actor_refused" else ())
                    expected=hosted.actor_result(stage,milestones)
                else:
                    expected=hosted.result(stage,room=True)
                self.assertEqual(json.loads(buf.getvalue()),expected)
                self.assertNotIn(b"/private",buf.getvalue())
                self.assertNotIn(b"private arbitrary exception",buf.getvalue())
                cleanup.assert_called_once_with(run)
