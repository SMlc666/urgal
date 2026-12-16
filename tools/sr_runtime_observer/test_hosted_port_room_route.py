import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

from opening_escape_stable import NS_MS
from opening_letter_route import State
import hosted_port_room_route as port


class StateProtocol(unittest.TestCase):
    def setUp(self):
        self.path = Path(self.enterContext(tempfile.TemporaryDirectory()))/"letter-state"
        self.nonce = "0123456789abcdef0123456789abcdef"
        self.wall = 10_000_000_000
        self.project = port.RoomProjection(self.path, self.nonce, wall=lambda: self.wall)

    def write(self, seq, value, *, age=0, nonce=None, mode=0o600):
        tmp = self.path.with_suffix(".next")
        tmp.write_text(f"{nonce or self.nonce} {seq} {value}", encoding="ascii")
        tmp.chmod(mode)
        at = self.wall-age*NS_MS
        os.utime(tmp, ns=(at, at))
        tmp.replace(self.path)

    def test_ordinary_state_is_narrow_role_bound_and_not_click_authority(self):
        for i, phase in enumerate((720,736,750,758), 1):
            self.write(i, f"room {phase}")
            self.assertEqual(self.project.read("handoff"), phase)
            self.assertIsNone(self.project.read("ordinary"))
        for i, pc in enumerate(port.ordinary.WAITS, 5):
            self.write(i, f"ordinary {pc}")
            self.assertEqual(self.project.read("ordinary"), pc)
            self.assertEqual(self.project.read("handoff"), 790 if pc == 790 else None)
        self.write(25, "ordinary 994")
        self.assertIsNone(self.project.read("ordinary"))

    def test_env12_requires_distinct_same_nonce_port_opt_in_tokens(self):
        from opening_a01_env12 import Stamp
        enabled=port.RoomProjection(self.path,self.nonce,wall=lambda:self.wall,env12_enabled=True)
        self.write(1,"ordinary 956")
        self.assertEqual(self.project.read("ordinary"),956)
        self.assertIsNone(enabled.read("ordinary"))
        self.assertIsNone(enabled.read("env12"))
        self.write(2,"env12 pre",nonce="f"*32)
        self.assertIsNone(enabled.read("env12"))
        for seq,value,stamp in ((2,"env12 pre",Stamp.PRE_READY),(3,"env12 timer",Stamp.TIMER_SELECTED),
                                (4,"env12 final",Stamp.FINAL_SELECTED)):
            self.write(seq,value)
            self.assertEqual(enabled.read("env12"),stamp)
            self.assertEqual(enabled.read("ordinary"),956 if seq==2 else None)
            self.assertIsNone(self.project.read("env12"))
        self.write(3,"env12 final")
        self.assertIsNone(enabled.read("env12"))

    def test_terminal_cannot_replay_an_earlier_generation_or_borrow_other_role(self):
        self.write(17,"ordinary 934")
        self.assertEqual(self.project.read("ordinary"),934)
        for seq,other in ((16,None),(17,None),(18,"f"*32)):
            self.write(seq,"ordinary 956",nonce=other)
            self.assertIsNone(self.project.read("ordinary"))
        self.write(18,"ordinary 956")
        self.assertEqual(self.project.read("ordinary"),956)
        self.write(19,"ordinary 994")
        self.assertIsNone(self.project.read("ordinary"))

    def test_old_novel_wait_and_transition_tokens_are_not_substitutable(self):
        cases = [(1,"wait 444 300 240","prefix",State(444,"wait",(300,240))),
                 (2,"clear","clear",port.erase.LABEL),
                 (3,"wait 536 280 192","last",State(536,"wait",(280,192))),
                 (4,"erase 536","erase",port.last.ERASES[536].label),
                 (5,"erase 648","erase",port.last.ERASES[648].label),
                 (6,"timer 698","timer",("timer",698)),
                 (7,"wait 718 160 120","source",State(718,"wait",(160,120)))]
        for i, text, phase, result in cases:
            self.write(i,text)
            self.assertEqual(self.project.read(phase),result)
            self.assertIsNone(self.project.read("ordinary"))
        self.write(8,"wait 790 160 120")
        self.assertIsNone(self.project.read("ordinary"))
        self.write(9,"ordinary 790")
        self.assertIsNone(self.project.read("source"))

    def test_stale_touched_duplicate_wrong_nonce_and_nonprivate_rows_fail(self):
        self.write(5,"ordinary 790",nonce="f"*32)
        self.assertIsNone(self.project.read("ordinary"))
        self.write(5,"ordinary 790",mode=0o644)
        self.assertIsNone(self.project.read("ordinary"))
        self.write(5,"ordinary 790")
        self.assertEqual(self.project.read("ordinary"),790)
        self.wall += 74*NS_MS
        self.assertIsNone(self.project.read("ordinary"))
        self.write(5,"ordinary 790")  # Touch/replay same sequence with fresh mtime.
        self.assertIsNone(self.project.read("ordinary"))
        self.write(4,"ordinary 790")
        self.assertIsNone(self.project.read("ordinary"))
        self.write(6,"ordinary 812",age=-1)
        self.assertIsNone(self.project.read("ordinary"))
        self.write(6,"ordinary 812")
        self.assertEqual(self.project.read("ordinary"),812)
        self.path.unlink()
        self.path.symlink_to("missing")
        self.assertIsNone(self.project.read("ordinary"))


class RouteSafety(unittest.TestCase):
    def test_only_after_all_prior_gates_and_no_advance_for_room_only(self):
        stages = []
        def step(tag, row):
            def run(*_args, **_kwargs):
                stages.append(tag)
                return row
            return run

        observation = lambda stage: {"status":"OBSERVED","stage":stage}
        with patch.object(port,"record_scope"), patch.object(port.Window,"command"), \
                patch.object(port.prefix,"_run",step("prefix",observation("a01_prefix_through_536"))), \
                patch.object(port.last,"run",step("last",observation(port.last.SUCCESS))), \
                patch.object(port.room,"_transition",step("handoff",observation(port.room.SUCCESS))), \
                patch.object(port.ordinary,"_settle",step("marker",None)), \
                patch.object(port.ordinary,"_advance",step("advance",observation(port.ordinary.SUCCESS))), \
                patch.object(port,"actuate") as act:
            self.assertEqual(port._run(Mock(),Mock(),Mock(),through_956=False,clock=lambda:3,sleep=Mock(),owner=Mock()),observation(port.room.SUCCESS))
            self.assertEqual(stages,["prefix","last","handoff","marker"])
            stages.clear()
            self.assertEqual(port._run(Mock(),Mock(),Mock(),through_956=True,clock=lambda:3,sleep=Mock(),owner=Mock()),observation(port.ordinary.SUCCESS))
            self.assertEqual(stages,["prefix","last","handoff","advance"])
            act.assert_not_called()  # These are adapter tests, not live input.

    def test_no_room_input_if_last_letter_failed(self):
        failed = {"status":"NOT_RUN","stage":"last_letter_timer_unobserved","expected_pc":718}
        with patch.object(port,"record_scope"), patch.object(port.Window,"command"), \
                patch.object(port.prefix,"_run",return_value={"status":"OBSERVED","stage":"a01_prefix_through_536"}), \
                patch.object(port.last,"run",return_value=failed), \
                patch.object(port.room,"_transition") as handoff:
            self.assertEqual(port._run(Mock(),Mock(),Mock(),through_956=True,clock=lambda:3,sleep=Mock(),owner=Mock()),failed)
            handoff.assert_not_called()

    def test_missing_prefix_or_wrong_role_sends_no_input(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        (root/"port").mkdir(mode=0o700)
        child = Mock()
        child.poll.return_value = None
        with patch.object(port,"opening_refs"), patch.object(port.opening_pair,"inspect",side_effect=ValueError("private")), \
                patch.object(port,"_run") as route:
            row = port.capture_port(Mock(),root,"port",child,"123",nonce="a"*32)
            wrong = port.capture_port(Mock(),root,"original",child,"123",nonce="a"*32)
        self.assertEqual(row,{"status":"NOT_RUN","stage":"story_prefix_opening"})
        self.assertEqual(wrong,{"status":"NOT_RUN","stage":"ordinary_scope"})
        route.assert_not_called()


class LauncherScope(unittest.TestCase):
    def test_room_opt_in_requires_the_existing_owned_port_projection(self):
        import hosted_opening as launch
        for name, role, kwargs in (
            ("port","port",{"port_room_state":True}),
            ("port","port",{"port_env12_state":True}),
            ("port","port",{"port_env12_state":1,"port_room_state":True,
                             "clear_pair_nonce":"a"*32,"letter_state":True}),
            ("original","original",{"port_env12_state":True,"port_room_state":True,
                                     "clear_pair_nonce":"a"*32,"letter_state":True}),
            ("port","port",{"port_room_state":1,"clear_pair_nonce":"a"*32,"letter_state":True}),
            ("original","original",{"port_room_state":True,"clear_pair_nonce":"a"*32,"letter_state":True}),
            ("port","port",{"port_room_state":True,"clear_pair_nonce":"q"*32,"letter_state":True}),
        ):
            with self.subTest(role=role,kwargs=kwargs), patch.object(launch,"env_for") as env:
                with self.assertRaises(ValueError):
                    with launch.owned_role(Mock(),Mock(),name,role,"godot",Mock(),{},**kwargs):
                        self.fail("unowned launch")
                env.assert_not_called()


class TimedScope(unittest.TestCase):
    def test_capture_bracket_cannot_credit_timer_or_handoff_after_losing_owned_window(self):
        for phase, token in (("timer",("timer",698)),("handoff",736),("handoff",750)):
            with self.subTest(phase=phase,token=token):
                window, projection, owner = Mock(), Mock(), Mock()
                projection.read.return_value = token
                owner.check.side_effect = [None, ValueError("wrong_window_owner")]
                expected = "last_letter_scope" if phase == "timer" else "room_scope"
                with self.assertRaisesRegex(ValueError,expected):
                    port._bracket(window, projection, phase, clock=lambda:20, owner=owner)
                self.assertEqual(owner.check.call_count,2)
                window.grab.assert_not_called()

                owner.reset_mock(side_effect=True)
                projection.reset_mock()
                start, stop = 100*NS_MS, 129*NS_MS
                frame = port._bracket(window, projection, phase, clock=Mock(side_effect=(start,stop)), owner=owner)
                self.assertEqual(frame.before,token)
                self.assertEqual(frame.after,token)
                self.assertEqual(frame.acquisition.interval.end-frame.acquisition.interval.begin,29*NS_MS)
                self.assertEqual(owner.check.call_count,2)
                window.grab.assert_not_called()
                self.assertEqual(projection.read.call_count,2)

    def test_lost_ownership_before_timer_reads_no_projection(self):
        window, projection, owner = Mock(), Mock(), Mock()
        owner.check.side_effect = ValueError("wrong_focus")
        with self.assertRaisesRegex(ValueError,"last_letter_scope"):
            port._bracket(window, projection, "timer", clock=lambda:9, owner=owner)
        projection.read.assert_not_called()


    def test_x11_owner_demands_exact_live_focus_geometry_and_cardinal_pid(self):
        import ctypes as c
        from types import SimpleNamespace
        api = Mock()
        api.XDefaultRootWindow.return_value = 1
        window = SimpleNamespace(xid=33,expected_pid=456)
        scope = port.OwnedScope(api,10,window,99)
        scope.view = Mock()
        attrs = dict(root=1,width=640,height=480,depth=24,window_class=1,map_state=2)
        scope.view.attrs.return_value = SimpleNamespace(**attrs)
        scope.view.origin.return_value = (0,0)
        observed = SimpleNamespace(focus=33,kind=6,fmt=32,count=1,left=0,pid=c.c_ulong(456))

        def focus(_display, xid, _revert):
            xid._obj.value = observed.focus
            return 1

        def card(*args):
            for ptr,value in zip(args[-5:],(observed.kind,observed.fmt,observed.count,
                                            observed.left,c.addressof(observed.pid))):
                ptr._obj.value = value
            return 0

        api.XGetInputFocus.side_effect = focus
        api.XGetWindowProperty.side_effect = card
        scope.check()
        api.XFree.assert_called_once()
        for key,value in (("focus",34),("kind",1),("fmt",8),("count",2),("left",4),("pid",c.c_ulong(457))):
            good = getattr(observed,key)
            setattr(observed,key,value)
            with self.subTest(field=key), self.assertRaisesRegex(ValueError,"ordinary_scope"):
                scope.check()
            setattr(observed,key,good)
        scope.view.attrs.return_value = SimpleNamespace(**dict(attrs,map_state=0))
        with self.assertRaisesRegex(ValueError,"ordinary_scope"):
            scope.check()
        scope.view.attrs.return_value = SimpleNamespace(**attrs)
        scope.view.origin.return_value = (1,0)
        with self.assertRaisesRegex(ValueError,"ordinary_scope"):
            scope.check()
