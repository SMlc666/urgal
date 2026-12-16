"""Generated private files and callback controls; no game, Pulse, or job launch."""
import hashlib
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

import hosted_opening as host
import hosted_story_env12_monitor as mon
import opening_a01_room_ordinary as ordinary
from opening_env12_audio_audit import SIGNAL, Verdict
from test_opening_env12_capture import BASE


class EnabledMonitorTest(unittest.TestCase):
    def setUp(self):
        self.temp=Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.run=self.temp/"urgal-opening-generated"
        self.run.mkdir(mode=0o700)
        self.game=self.run/"game"
        self.game.mkdir(mode=0o700)
        self.ini=self.game/"SR.ini"
        self.ini.write_bytes(BASE)
        self.ini.chmod(0o600)
        self.enterContext(patch.object(host,"ORIGINAL_WINDOW_INI",hashlib.sha256(BASE).hexdigest()))

    def test_fixed_supported_profile_is_once_only_and_symlink_refused(self):
        expected=BASE.replace(b"FPSMode=Full",b"FPSMode=NoSync")
        for old,new in ((b"VolumeBGM=70",b"VolumeBGM=0"),(b"VolumeVoice=45",b"VolumeVoice=0"),
                        (b"VolumeRear=50",b"VolumeRear=0"),(b"VolumeSE=80",b"VolumeSE=100")):
            expected=expected.replace(old,new)
        enabled=mon.prepare_enabled(self.run)
        self.assertEqual((enabled.kind,enabled.ini,self.ini.read_bytes()),("enabled",expected,expected))
        self.assertEqual({p.name for p in self.game.iterdir()},{"SR.ini"})
        with self.assertRaisesRegex(ValueError,"env_audio_profile_unverified"):
            mon.prepare_enabled(self.run)
        private=self.temp/"never-open"
        private.write_bytes(BASE)
        self.ini.unlink()
        self.ini.symlink_to(private)
        with self.assertRaises((OSError,ValueError)):
            mon.prepare_enabled(self.run)
        self.assertEqual(private.read_bytes(),BASE)

    def test_fixed_staging_refuses_symlink_and_duplicate_target(self):
        target=self.temp/"fixture"
        target.write_bytes(b"generated-monitor-not-executed")
        target.chmod(0o700)
        source=self.temp/mon.INSTALLED
        source.symlink_to(target)
        with self.assertRaises(ValueError):
            mon.stage_monitor(self.temp,self.run)
        self.assertFalse((self.run/mon.PRIVATE).exists())
        source.unlink()
        target.rename(source)
        mon.stage_monitor(self.temp,self.run)
        with self.assertRaises(OSError):
            mon.stage_monitor(self.temp,self.run)
        self.assertEqual((self.run/mon.PRIVATE).read_bytes(),source.read_bytes())

    def test_worker12_cannot_adopt_incidental_scopes_before_boot(self):
        selected={host.STORY_PREFIX_WORKER:"12",host.MATCHED_NOSYNC_WORKER:"1","SR_OPENING_REAL_VIRTUAL":"1"}
        for bad in ({host.STORY_PREFIX_WORKER:"13"},{host.MATCHED_NOSYNC_WORKER:"0"},
                    {host.TITLE_MIX_WORKER:"injected"},{host.ALBUM_EXIT_WORKER:"1"},
                    {host.ESCAPE_PAIR_WORKER:"1"},{host.LETTER_PAIR_WORKER:"1"},
                    {host.STORY_PREFIX_WORKER:"9",host.ENV12_ARM_WORKER:"no-click"},
                    {host.ENV12_ARM_WORKER:"unexpected"},{host.ENV12_ARM_INPUT:"no-click"},
                    {"SR_OPENING_NATIVE_PRESENT_TRACE":"warnings"},
                    {"SR_OPENING_DRIVE_FILE_ID":"injected"},{"PULSE_SERVER":"injected"},{}):
            with self.subTest(bad=bad), patch.dict(os.environ,selected|bad,clear=True), \
                    patch.object(host,"pins",return_value={"reference_mode":"native-calibration"}), \
                    patch.object(host,"private_child") as child:
                # The empty override proves a missing staged binary refuses.
                with self.assertRaises((ValueError,FileNotFoundError)):
                    host.inner(self.run,"godot")
                child.assert_not_called()
        (self.run/".seal-enabled").symlink_to("absent")
        with patch.dict(os.environ,selected,clear=True), \
                patch.object(host,"pins",return_value={"reference_mode":"native-calibration"}):
            with self.assertRaisesRegex(ValueError,"invalid original monitor worker"):
                host.inner(self.run,"godot")

    def test_same_scope_enabled_callback_only_from_typed_prefix(self):
        enabled=mon.prepare_enabled(self.run)
        process=Mock(pid=21)
        obs=Mock()
        window=Mock(expected_pid=21,xid=53)
        native=Mock()
        checkpoint,health,approve=Mock(),Mock(),Mock()
        prefix={"status":"OBSERVED","stage":ordinary.SUCCESS}
        trace=[]
        def route(_obs,_run,_game,_process,_xid,*,after_ordinary):
            self.assertIs(_process,process)
            return after_ordinary(window,native,checkpoint,prefix)
        def action(window_arg,native_arg,prefix_arg,scope,check,*,approve_audio):
            self.assertEqual((window_arg,native_arg,prefix_arg,check,approve_audio),
                             (window,native,prefix,health,approve))
            trace.append(scope)
            return "existing proof"
        def capture(*_args,**kw):
            self.assertEqual((kw["receiver"],kw["prepared"],kw["prefix"]),(process,enabled,prefix))
            self.assertIs(kw["read"],native._read)
            kw["verify_owner"]()
            self.assertEqual(kw["take_action"](kw["scope"],health,approve),"existing proof")
            self.assertIs(kw["scope"],trace[-1])
            return Verdict("enabled",enabled.profile,kw["scope"],SIGNAL,1,())
        with patch.object(ordinary,"capture",route), patch.object(mon,"capture_arm",capture), \
                patch.object(mon,"record_scope") as record, patch.object(mon,"observe_owned_original",action):
            row=mon.capture(obs,Mock(),self.run,self.game,process,"53",enabled)
        record.assert_called_once_with(window)
        self.assertEqual(row,{"status":"OBSERVED","stage":"OWNED_MONITOR_SIGNAL","clock":"UNMAPPED"})
        with patch.object(ordinary,"capture",return_value={"status":"NOT_RUN","stage":"old-prefix"}), \
                patch.object(mon,"capture_arm") as recorder:
            self.assertEqual(mon.capture(obs,Mock(),self.run,self.game,process,"53",enabled),mon.REFUSAL)
            recorder.assert_not_called()
        with patch.object(ordinary,"capture",route), patch.object(mon,"capture_arm",capture), \
                patch.object(mon,"record_scope") as record, patch.object(mon,"observe_owned_original") as click:
            self.assertEqual(mon.capture(obs,Mock(),self.run,self.game,process,"54",enabled),mon.REFUSAL)
            record.assert_not_called()
            click.assert_not_called()

    def test_control_receipts_never_accept_default_or_other_arm(self):
        for arm in ("no-click","game-muted"):
            accepted={"status":"OBSERVED","stage":"OWNED_MONITOR_NEAR_QUIET","clock":"UNMAPPED","arm":arm}
            path=self.run/"report.json"
            path.write_text(json.dumps(accepted))
            self.assertEqual(mon.published(2,path,host.read_report,arm=arm),accepted)
            self.assertEqual(mon.published(2,path,host.read_report),mon.REFUSAL)
            self.assertEqual(mon.published(124,path,host.read_report,arm=arm),mon.refusal(arm))
            for bad in (dict(accepted, arm="enabled"), dict(accepted, stage="AUDIBLE"),
                        dict(accepted, sample="private"), {k:v for k,v in accepted.items() if k!="arm"}):
                path.write_text(json.dumps(bad))
                self.assertEqual(mon.published(2,path,host.read_report,arm=arm),mon.refusal(arm))

    def test_independent_muted_derivation_and_mislabeled_profile_never_launch(self):
        from opening_env12_audio_profile import prepare
        reference=prepare(BASE)["enabled"].ini
        muted=mon.prepare_arm(self.run,"game-muted")
        self.assertEqual(muted.kind,"muted")
        self.assertEqual(muted.ini,reference.replace(b"VolumeSE=100",b"VolumeSE=0"))
        self.assertEqual((muted.profile.bgm,muted.profile.voice,muted.profile.rear,muted.profile.se),(0,0,0,0))
        with patch.object(ordinary,"capture") as route:
            self.assertEqual(mon.capture(Mock(),Mock(),self.run,self.game,Mock(),"53",muted,
                                         arm="no-click"),mon.refusal("no-click"))
            route.assert_not_called()

    def test_no_click_provisions_only_passive_observer_and_rejects_delivered_input(self):
        from contextlib import nullcontext
        from opening_a01_env12 import Sample, Stamp
        from opening_escape_stable import Interval, Unobserved
        from test_opening_a01_room_ordinary import Model
        prepared=mon.prepare_arm(self.run,"no-click")
        self.assertIn(b"VolumeSE=100\r\n",prepared.ini)
        owner=Mock(pid=21)
        obs,native=Mock(),Mock()
        window=Mock(expected_pid=21,xid=53)
        listener=Mock()
        def route(*_args,after_ordinary):
            return after_ordinary(window,native,Mock(),{"status":"OBSERVED","stage":ordinary.SUCCESS})
        samples=[]
        scope=object()
        def frame(*args,**kwargs):
            samples.append(args[2])
            return Sample(scope,Interval(1,2),Stamp.PRE_READY,Stamp.PRE_READY,Model().pages[0])
        def capture(*_args,**kwargs):
            self.assertNotIn("take_action",kwargs)
            self.assertIs(kwargs["prepared"],prepared)
            self.assertEqual(kwargs["verify_idle"](),Interval(1,2))
            return Verdict("idle",prepared.profile,kwargs["scope"],"NEAR_QUIET",1,())
        with patch.object(ordinary,"capture",route), patch.object(mon,"capture_arm",capture), \
                patch.object(mon,"_sample_owned",frame), patch.object(mon,"record_scope"), \
                patch.object(mon,"recorder",return_value=nullcontext(listener)) as passive, \
                patch.object(mon,"observe_owned_original") as action:
            row=mon.capture(obs,Mock(),self.run,self.game,owner,"53",prepared,arm="no-click")
            passive.assert_called_once_with(window,factory=mon.PassiveInput)
            self.assertEqual(row,{"status":"OBSERVED","stage":"OWNED_MONITOR_NEAR_QUIET",
                                  "clock":"UNMAPPED","arm":"no-click"})
            action.assert_not_called()
            self.assertEqual(len(samples),3)
            self.assertTrue(all(s is samples[0] for s in samples))
            listener.pump.side_effect=Unobserved("env_audio_idle_input")
            refused=mon.capture(obs,Mock(),self.run,self.game,owner,"53",prepared,arm="no-click")
            self.assertEqual(refused,mon.refusal("no-click"))
            action.assert_not_called()
        self.assertEqual(mon.PassiveInput.delivered_types,(2,5))
        passive=object.__new__(mon.PassiveInput)
        self.assertEqual(passive.decode(None),(None,"env_audio_idle_input"))
        with self.assertRaises(Unobserved):
            passive.send(2)
