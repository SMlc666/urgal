"""Synthetic profile, monitor lease, clock, and cleanup controls; no Pulse or game."""
from dataclasses import replace
import hashlib
import os
from pathlib import Path
import struct
import tempfile
import threading
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import hosted_opening as host
from hosted_title_mix import Refused
from native_opening_calibration import SNAP
from opening_a01_env12 import ActionProof
import native_story_trigger as native
import opening_a01_env12 as env
from opening_env12_audio_audit import Lease, Poll, SECOND, Verdict
import opening_env12_audio_capture as capture
import opening_env12_audio_profile as profile
from opening_escape_stable import Interval, NS_MS
from test_opening_env12_audio_audit import GAIN,tone
import test_native_story_trigger as fixture


BASE=(b"[SR]\r\nFPSMode=Full\r\nVolumeBGM=70\r\nVolumeVoice=45\r\n"
      b"VolumeSE=80\r\nVolumeRear=50\r\nOther=x\r\n")


def prepare(raw=BASE):
    with patch.object(host,"ORIGINAL_WINDOW_INI",hashlib.sha256(raw).hexdigest()):
        return profile.prepare(raw)


def span(ms):
    return Interval(ms*NS_MS,(ms+2)*NS_MS)


class ProfileTests(unittest.TestCase):
    def test_exact_profile_and_bad_private_copies_are_not_validated(self):
        arms=prepare()
        e,m=arms["enabled"],arms["muted"]
        self.assertEqual(e.ini,arms["idle"].ini)
        self.assertEqual(e.ini.replace(b"VolumeSE=100",b"VolumeSE=0"),m.ini)
        self.assertIn(b"Other=x\r\n",e.ini)
        self.assertIs(e.profile.family,m.profile.family)
        with TemporaryDirectory() as temp:
            run=Path(temp)
            game=run/"game"
            game.mkdir(mode=0o700)
            p=game/"SR.ini"
            p.write_bytes(e.ini)
            p.chmod(0o600)
            profile.check_private_copy(run,e)
            for bad in (m.ini,e.ini+b"\r\n",e.ini.replace(b"Other=x",b"Other=y")):
                p.write_bytes(bad)
                with self.assertRaisesRegex(Refused,"env_audio_profile_unverified"):
                    profile.check_private_copy(run,e)
            p.write_bytes(e.ini)
            p.chmod(0o644)
            with self.assertRaisesRegex(Refused,"env_audio_profile_unverified"):
                profile.check_private_copy(run,e)
            p.chmod(0o600)
            link=game/"alias"
            os.link(p,link)
            with self.assertRaisesRegex(Refused,"env_audio_profile_unverified"):
                profile.check_private_copy(run,e)
            p.unlink()
            p.symlink_to(link)
            with self.assertRaisesRegex(Refused,"env_audio_profile_unverified"):
                profile.check_private_copy(run,e)

    def test_byte_exact_ini_keys_are_independently_checked(self):
        for bad in (BASE+b" volumese=88\r\n",BASE.replace(b"VolumeVoice=45",b"VolumeVoice= 45"),
                    BASE.replace(b"VolumeRear=50\r\n",b""),BASE.replace(b"VolumeBGM=70",b"VolumeBGM=071"),
                    BASE+b"[other]\r\nVolumeSE=12\r\n"):
            with self.subTest(bad=bad):
                with self.assertRaisesRegex(Refused,"env_audio_profile_unverified"):
                    prepare(bad)

    def test_native_gains_and_zero_pending_and_active_coordinates_are_independent(self):
        form=0x743000
        for pc,kind in ((956,"enabled"),(994,"muted")):
            _,_,code,fields,pins=fixture.NativeStoryFixture().fixture(1,pc,1,0)
            prepared=prepare()[kind]
            def u(value):
                return struct.pack("<I",value)
            pair=SNAP+(profile.PENDING if pc==956 else profile.POSITION)
            fields.update({profile.FORM_REF:u(profile.FORM_SLOT),profile.FORM_SLOT:u(form),
                profile.FORM_CLASS:u(profile.FORM_VTABLE),form:u(profile.FORM_VTABLE),
                pair:bytes(8),SNAP+profile.ACTIVE:u(0xFFFFFFFF if pc==956 else 12),
                form+profile.ENV_PCT:u(100)})
            for k,v in zip(profile.MASTERS,(0,0,0,100 if kind=="enabled" else 0)):
                fields[form+k]=u(v)
            with patch.object(native,"CODE_PIN",pins):
                read=lambda a,_:fields.get(a,b"")
                profile.live_controls(read,prepared,pc)
                for addr,value in ((pair,struct.pack("<ii",0,1)),(form+profile.MASTERS[0],u(1)),
                                   (form+profile.ENV_PCT,u(99)),(form,u(0)),
                                   (SNAP+profile.ACTIVE,u(12 if pc==956 else 13))):
                    with self.subTest(pc=pc,addr=addr):
                        saved=fields[addr]
                        fields[addr]=value
                        with self.assertRaisesRegex(Refused,"env_audio_native_profile_unverified"):
                            profile.live_controls(read,prepared,pc)
                        fields[addr]=saved
                def torn(addr,_):
                    if addr==code:
                        fields[pair]=struct.pack("<ii",1,0)
                    return read(addr,_)
                with self.assertRaisesRegex(Refused,"env_audio_native_profile_unverified"):
                    profile.live_controls(torn,prepared,pc)


class PollerTests(unittest.TestCase):
    def test_transport_wait_cannot_block_a_game_health_check(self):
        entered,release=threading.Event(),threading.Event()
        def query():
            entered.set()
            release.wait(2)
            raise Refused("env_audio_synthetic_transport_error")
        p=capture._Poller(query,clock=lambda:0,deadline=NS_MS,admit=NS_MS//2)
        p.start()
        try:
            self.assertTrue(entered.wait(1))
            p.health()  # Does not wait for the blocked transport call.
            self.assertFalse(release.is_set())
        finally:
            release.set()
            p.close()
        with self.assertRaisesRegex(Refused,"env_audio_synthetic_transport_error"):
            p.health()

    def test_queries_share_one_deadline_instead_of_four_seconds_each(self):
        seq=iter((0,300*NS_MS,451*NS_MS))
        fixture=Mock()
        fixture.module_rows.return_value=[]
        q=capture.TimedPulse(fixture,{"PULSE_SERVER":"unix:/x"},450*NS_MS,lambda:next(seq))
        response=SimpleNamespace(returncode=0,stdout="[]")
        with patch.object(capture.subprocess,"run",return_value=response) as call:
            self.assertEqual(q.pactl("sinks"),[])
            self.assertEqual(q.modules(),[])
            with self.assertRaisesRegex(Refused,"env_audio_poll_deadline"):
                q.pactl("sources")
        self.assertEqual(call.call_count,2)
        self.assertAlmostEqual(call.call_args_list[0].kwargs["timeout"],.45)
        self.assertAlmostEqual(call.call_args_list[1].kwargs["timeout"],.15)


class Lifecycle:
    def __init__(self,run,kind,fault=None,*,role="original"):
        self.run,self.role=run,role
        self.box=run/role
        self.box.mkdir()
        (self.box/"tmp").mkdir(mode=0o700)
        self.monitor=run/"monitor"
        self.monitor.touch(mode=0o700)
        self.monitor.write_bytes(b"synthetic monitor token only")
        self.now=800*NS_MS
        self.scope=object()
        self.kind,self.fault=kind,fault
        self.halted=self.closed=False
        self.actions=0
        self.idle_polls=0
        self.applied=False
        self.receiver=object()
        self.recorder=SimpleNamespace(returncode=None)
        self.obs,self.fixture=Mock(),Mock()
        self.producer=(1,110,GAIN)
        self.lease=Lease(self.scope,(7,8),(5,6),self.producer,(2,305,GAIN))
        self.server="unix:"+str(self.box/"pulse"/"native")
        self.fixture.launch.side_effect=self.launch

    def clock(self):
        return self.now

    def launch(self,args,output):
        assert args == [str(self.monitor),"sr_probe.monitor"]
        final_extent=self.bytes_at(8100)
        if self.fault=="noisy-baseline":
            raw=tone(final_extent)
        else:
            raw=bytes(final_extent) if self.kind!="enabled" else bytes(self.bytes_at(2100))+tone(final_extent-self.bytes_at(2100))
        output.write(raw)
        output.flush()
        return self.recorder

    @staticmethod
    def bytes_at(ms):
        return int(ms*SECOND/4000)*4

    def sleep(self,seconds):
        self.now+=round(seconds*1000)*NS_MS

    def make_poller(self,*_,**__):
        m=self
        class Fake:
            def start(self): pass
            def close(self): m.closed=True
            def health(self):
                if m.fault=="poll-drop" and m.actions:
                    raise Refused("env_audio_monitor_exited")
                if m.fault=="late-producer":
                    raise Refused("env_audio_producer_missing")
            def polls(self):
                self.health()
                last = min(8100,int(m.now/NS_MS)-5)
                return tuple(Poll(span(ms),m.lease,m.bytes_at(ms)) for ms in range(100,last,100))
        return Fake()

    def action(self,scope,checkpoint,approval):
        assert scope is self.scope
        self.actions+=1
        self.now=1100*NS_MS
        checkpoint()
        if self.fault!="unapproved":
            approval()
        self.now=4100*NS_MS
        if self.fault=="poll-drop":
            checkpoint()
        return ActionProof(scope,span(1098),span(1108),span(1166),span(1510),span(4020))

    def idle(self):
        self.idle_polls+=1
        if self.fault=="idle-gap" and self.idle_polls==5:
            self.now+=460*NS_MS
        start=self.now
        self.now+=NS_MS
        return Interval(start,self.now)

    def cleanup(self,obs,rec):
        assert obs is self.obs and rec is self.recorder
        self.halted=True
        rec.returncode=12 if self.fault=="poll-drop" else 0


class CaptureTests(unittest.TestCase):
    def execute(self,scenario):
        m=scenario
        case=prepare()[m.kind]
        if m.role=="port":
            case=replace(case,profile=replace(case.profile,role="port"))
        read=object() if m.role=="original" else None
        check_port=Mock()
        if m.fault=="stale-port-endpoint":
            check_port.side_effect=(None,None,Refused("env_audio_scope"))
        preflight=Mock()
        preflight.pactl.side_effect=lambda field: [] if field=="source-outputs" else [{"fake":"producer"}]
        with patch.dict(os.environ,{"PULSE_SERVER":m.server}), \
             patch.object(capture,"owned_pulse_socket",return_value=(7,8)), \
             patch.object(capture,"TimedPulse",return_value=preflight), patch.object(capture,"graph",return_value=(5,6)), \
             patch.object(capture,"stream_token",return_value=m.producer), patch.object(capture,"live_controls") as live, \
             patch.object(capture,"check_private_copy"), patch.object(capture,"_Poller",side_effect=m.make_poller), \
             patch.object(capture,"stop_recorder",side_effect=m.cleanup):
            result=capture.capture_arm(m.obs,m.fixture,run=m.run,sandbox=m.box,monitor=m.monitor,
                receiver=m.receiver,scope=m.scope,read=read,
                prefix={"status":"OBSERVED","stage":capture.PREFIX},prepared=case,
                verify_port=check_port if m.role=="port" else None,
                verify_owner=lambda:None,verify_idle=m.idle if m.kind=="idle" else None,
                take_action=m.action if m.kind!="idle" else None,clock=m.clock,sleep=m.sleep)
        return result,check_port if m.role=="port" else live

    def test_generated_owned_port_signal_and_stale_terminal_refusal(self):
        with TemporaryDirectory() as temp:
            m=Lifecycle(Path(temp),"enabled",role="port")
            result,check=self.execute(m)
            self.assertEqual((result.signal,result.profile.role,m.actions),("SIGNAL","port",1))
            self.assertEqual([c.args[0] for c in check.call_args_list],[956,956,994,994])
            self.assertFalse(hasattr(result,"pcm"))
            self.assertTrue(m.closed and m.halted)
        with TemporaryDirectory() as temp:
            m=Lifecycle(Path(temp),"enabled","stale-port-endpoint",role="port")
            with self.assertRaisesRegex(Refused,"env_audio_scope"):
                self.execute(m)
            self.assertEqual(m.actions,1)
            self.assertTrue(m.closed and m.halted)
            self.assertEqual(list((m.box/"tmp").iterdir()),[])

    def test_owned_recorder_lead_and_tail_positive_verdict_retains_no_pcm(self):
        for kind,wanted in (("enabled","SIGNAL"),("muted","NEAR_QUIET"),("idle","NEAR_QUIET")):
            with self.subTest(kind=kind),TemporaryDirectory() as temp:
                m=Lifecycle(Path(temp),kind)
                result,live=self.execute(m)
                self.assertIs(type(result),Verdict)
                self.assertEqual(result.signal,wanted)
                self.assertFalse(hasattr(result,"pcm"))
                self.assertEqual(m.actions,0 if kind=="idle" else 1)
                self.assertTrue(m.closed and m.halted)
                pcs=[call.args[-1] for call in live.call_args_list]
                self.assertIn(956,pcs)
                self.assertEqual(994 in pcs,kind!="idle")
                self.assertEqual(list((m.box/"tmp").iterdir()),[])

    def test_control_quiet_is_not_credited_for_missing_producer_gap_or_noisy_lead(self):
        for kind,fault,reason in (
            ("idle","idle-gap","env_audio_idle_unverified"),
            ("idle","late-producer","env_audio_producer_missing"),
            ("muted","late-producer","env_audio_producer_missing"),
            ("idle","noisy-baseline","env_audio_background_lead"),
            ("muted","noisy-baseline","env_audio_background_lead"),
        ):
            with self.subTest(kind=kind,fault=fault),TemporaryDirectory() as temp:
                m=Lifecycle(Path(temp),kind,fault)
                with self.assertRaisesRegex(Refused,reason):
                    self.execute(m)
                self.assertTrue(m.closed and m.halted)
                self.assertEqual(m.actions,0)
                self.assertEqual(list((m.box/"tmp").iterdir()),[])

    def test_dropped_monitor_and_unapproved_action_both_clean_up_without_verdict(self):
        for fault,reason in (("unapproved","env_audio_action_unverified"),("poll-drop","monitor_bad_drop")):
            with self.subTest(fault=fault),TemporaryDirectory() as temp:
                m=Lifecycle(Path(temp),"enabled",fault)
                with self.assertRaisesRegex(Refused,reason):
                    self.execute(m)
                self.assertTrue(m.closed and m.halted)
                self.assertEqual(m.actions,1)


    def test_bad_disposable_copy_never_starts_recorder_or_actions(self):
        with TemporaryDirectory() as temp:
            m=Lifecycle(Path(temp),"enabled")
            with patch.dict(os.environ,{"PULSE_SERVER":m.server}), \
                 patch.object(capture,"owned_pulse_socket",return_value=(7,8)), \
                 patch.object(capture,"check_private_copy",side_effect=Refused("env_audio_profile_unverified")), \
                 patch.object(capture,"live_controls") as live:
                with self.assertRaisesRegex(Refused,"env_audio_profile_unverified"):
                    capture.capture_arm(m.obs,m.fixture,run=m.run,sandbox=m.box,monitor=m.monitor,
                        receiver=m.receiver,scope=m.scope,read=object(),
                        prefix={"status":"OBSERVED","stage":capture.PREFIX},prepared=prepare()["enabled"],
                        verify_owner=lambda:None,take_action=m.action,clock=m.clock,sleep=m.sleep)
            m.fixture.launch.assert_not_called()
            live.assert_not_called()
            self.assertEqual(m.actions,0)
