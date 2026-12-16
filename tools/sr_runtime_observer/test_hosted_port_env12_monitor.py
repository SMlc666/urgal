"""Generated port-only scope tests; no X11, Pulse or protected run."""
import contextlib
import hashlib
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, patch

import hosted_opening as host
import hosted_port_env12_monitor as port
from hosted_port_room_route import OwnedScope, RoomProjection
from opening_a01_env12 import Stamp
from opening_escape_stable import Interval
from opening_env12_audio_audit import SIGNAL, Verdict
from opening_first_route import OwnedOpeningWindow
from test_opening_env12_capture import BASE


class PortEnv12Monitor(unittest.TestCase):
    def setUp(self):
        self.run=Path(self.enterContext(TemporaryDirectory(prefix="urgal-opening-generated-")))
        folder=self.run/"game"
        folder.mkdir(mode=0o700)
        ini=folder/"SR.ini"
        ini.write_bytes(BASE)
        ini.chmod(0o600)
        with patch.object(host,"ORIGINAL_WINDOW_INI",hashlib.sha256(BASE).hexdigest()):
            self.profile=port.prepare_port_enabled(self.run)
        self.process=Mock(pid=30)
        self.process.poll.return_value=None
        self.window=object.__new__(OwnedOpeningWindow)
        self.window.role,self.window.depth="port",24
        self.window.expected_pid,self.window.exact_focus=30,True
        self.owner=object.__new__(OwnedScope)
        self.owner.window,self.owner.check=self.window,Mock()
        self.projection=RoomProjection(self.run/"port"/"letter-state","ab"*16,env12_enabled=True)
        self.projection.previous=4
        self.projection.read=Mock(return_value=Stamp.PRE_READY)
        self.obs=Mock()
        self.prefix={"status":"OBSERVED","stage":port.SUCCESS}

    def invoke(self):
        return port.capture_after_ordinary(self.obs,Mock(),self.run,self.process,self.run/"bin",
                                           self.profile,self.window,self.projection,self.owner,self.prefix)

    def test_pristine_profile_and_same_role_pre_cut_are_required(self):
        self.assertEqual(self.profile.profile.role,"port")
        self.assertIn(b"VolumeSE=100\r\n",self.profile.ini)
        for obj,key,bad in ((self.window,"expected_pid",31),(self.owner,"window",None),
                            (self.projection,"env12_enabled",False),(self.projection,"previous",0)):
            with self.subTest(key=key), patch.object(obj,key,bad), patch.object(port,"capture_arm") as capture:
                self.assertEqual(self.invoke(),port.REFUSAL)
                capture.assert_not_called()

    def test_recorder_only_receives_matching_scope_and_protected_action(self):
        def capture(*_,**kw):
            self.assertEqual(kw["sandbox"],self.run/"port")
            self.assertIs(kw["receiver"],self.process)
            self.assertIsNone(kw["read"])
            kw["verify_owner"]()
            kw["verify_port"](956)
            self.projection.read.return_value=Stamp.FINAL_SELECTED
            kw["verify_port"](994)
            self.assertEqual(kw["take_action"](kw["scope"],Mock(),Mock()),"action")
            return Verdict("enabled",self.profile.profile,kw["scope"],SIGNAL,1,())
        with patch.object(port,"capture_arm",capture), patch.object(port,"record_scope"), \
                patch.object(port,"observe_once",return_value="action") as run:
            self.assertEqual(self.invoke(),{"status":"OBSERVED","stage":"OWNED_MONITOR_SIGNAL",
                                           "role":"port","clock":"UNMAPPED"})
            self.assertTrue(callable(run.call_args.kwargs["approve_audio"]))
        self.projection.read.return_value=Stamp.FINAL_SELECTED
        with patch.object(port,"capture_arm",capture), patch.object(port,"record_scope"), \
                patch.object(port,"observe_once") as run:
            self.assertEqual(self.invoke(),port.REFUSAL)
            run.assert_not_called()

    def test_sample_is_freshly_role_bracketed_and_timer_uses_no_pixels(self):
        self.window.grab=Mock()
        self.projection.read.side_effect=(Stamp.TIMER_SELECTED,Stamp.TIMER_SELECTED)
        scope=object()
        result=port.acquire(self.window,self.projection,self.owner,scope,clock=Mock(side_effect=(5,10)))
        self.assertEqual((result.scope,result.interval,result.before,result.after,result.image),
                         (scope,Interval(5,10),Stamp.TIMER_SELECTED,Stamp.TIMER_SELECTED,None))
        self.assertEqual(self.owner.check.call_count,2)
        self.window.grab.assert_not_called()
        self.owner.check.side_effect=(None,ValueError("different owner"))
        self.projection.read.side_effect=(Stamp.PRE_READY,Stamp.FINAL_SELECTED)
        with self.assertRaises(ValueError):
            port.acquire(self.window,self.projection,self.owner,scope)

    def test_wrapper_requires_the_exact_callback_result_not_prior_room_success(self):
        import hosted_port_room_route as route
        monitor=self.run/"monitor"
        with patch.object(route,"capture_port",return_value=self.prefix) as capture:
            row=port.capture_port(self.obs,Mock(),self.run,self.process,"83",nonce="ab"*16,
                                  monitor=monitor,prepared=self.profile)
        self.assertEqual(row,port.REFUSAL)
        self.assertTrue(capture.call_args.kwargs["through_956"])
        self.assertTrue(callable(capture.call_args.kwargs["after_ordinary"]))

    def test_owned_player_pulseaudio_is_explicit_not_inherited(self):
        for enabled in (False,True):
            nonce="ab"*16
            case=self.run/("enabled" if enabled else "default")
            case.mkdir()
            obs=Mock()
            obs.isolated_display.return_value=contextlib.nullcontext()
            events=[]
            def launch(argv,*_args,**_kwargs):
                events.append((argv,list(os.environ.keys()),os.environ.get("SR_OPENING_PORT_ENV12_STATE")))
                return Mock()
            with patch.dict(os.environ,{"SR_OPENING_PORT_ENV12_STATE":"injected"}), \
                    patch.object(host,"native_null_sink",return_value=contextlib.nullcontext()) as sound, \
                    patch.object(host,"role_window",return_value="93"), patch.object(host.subprocess,"Popen",launch):
                with host.owned_role(obs,case,"port","port","godot",self.run/"game",
                                     {"SR_OPENING_PORT_ENV12_STATE":"injected"},letter_state=True,
                                     clear_pair_nonce=nonce,port_room_state=True,port_env12_state=enabled):
                    pass
            argv,env,expected=events[0]
            self.assertEqual(argv[argv.index("--audio-driver")+1],"PulseAudio" if enabled else "Dummy")
            self.assertEqual(expected,"1" if enabled else None)
            self.assertEqual(sound.call_count,int(enabled))
