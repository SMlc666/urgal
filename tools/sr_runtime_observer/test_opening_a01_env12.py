"""Generated causal-selection controls; no authorized live phase is launched."""
import json
from pathlib import Path
import struct
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from hosted_opening import read_report
from opening_escape_stable import Interval, NS_MS, Unobserved
import opening_a01_env12 as env
import native_story_trigger as native
from native_opening_calibration import SNAP
import test_native_story_trigger as fixture
from test_opening_a01_room_ordinary import Model as RoomModel


PREFIX = {"status":"OBSERVED","stage":"a01_ordinary_through_956"}


class Model:
    def __init__(self, fault=None):
        self.scope = object()
        self.now = 0
        self.fault = fault
        self.click_calls = 0
        self.edges = 0
        self.up = None
        self.images = RoomModel().pages

    def sleep(self,s):
        self.now += round(s*1000)*NS_MS

    def acquire(self):
        before = after = None
        image = None
        shift = 0
        scope = self.scope
        if self.up is None:
            before = after = env.Stamp.PRE_READY
            image = self.images[0]
            if self.fault == "preselected":
                before = after = env.Stamp.PRESELECTED
            if self.fault == "unbracketed-pre":
                after = None
            if self.fault == "missing-optics":
                image = None
        else:
            elapsed = (self.now-self.up)//NS_MS
            if elapsed < 900:
                before = after = env.Stamp.TIMER_SELECTED
                if self.fault == "wrong-id":
                    before = after = env.Stamp.TIMER_OTHER
                if self.fault == "wrong-route":
                    before = after = None
                if self.fault == "unbracketed-timer":
                    after = env.Stamp.TIMER_OTHER
                if self.fault == "stale":
                    shift = 500*NS_MS
                if self.fault == "other-owner":
                    scope = object()
            else:
                before = after = env.Stamp.FINAL_SELECTED
                image = self.images[1]
                if self.fault == "same-body":
                    image = self.images[0]
                if self.fault == "wrong-id-final":
                    before = after = env.Stamp.FINAL_OTHER
                if self.fault == "regression" and 928 <= elapsed <= 1000:
                    before = after = env.Stamp.TIMER_SELECTED
        start = self.now
        self.sleep(.003)
        return env.Sample(scope,Interval(start-shift,self.now-shift),before,after,image)

    def click(self,approve):
        self.click_calls += 1
        if self.fault == "unowned-callback":
            made_up = self.acquire()
            return made_up,(Interval(self.now,self.now+NS_MS),Interval(self.now+2*NS_MS,self.now+3*NS_MS)),()
        pre = approve()
        if self.fault == "missing-pair":
            return pre,None,()
        if self.fault == "repeated-approval":
            approve()
            raise AssertionError("second approval must refuse")
        d = Interval(self.now,self.now+2*NS_MS)
        self.sleep(.06)
        u = Interval(self.now,self.now+2*NS_MS)
        self.sleep(.003)
        self.edges += 1
        self.up = u.end
        return pre,(d,u),()

    def run(self,prefix=PREFIX):
        return env.observe_once(prefix,self.scope,self.acquire,self.click,lambda:None,clock=lambda:self.now,sleep=self.sleep)


class EnvTests(unittest.TestCase):
    def test_one_owned_pair_and_ordered_selection_not_audio(self):
        r=Model()
        proof=r.run()
        self.assertEqual((r.click_calls,r.edges),(1,1))
        self.assertIs(proof.scope,r.scope)
        self.assertLessEqual(proof.approval.end,proof.down.begin)
        self.assertLessEqual(proof.up.end,proof.timer.begin)
        self.assertLess(proof.timer.end,proof.terminal.begin)
        self.assertFalse(hasattr(proof,"audible"))

    def test_monitor_approval_is_inside_optical_approval_before_down(self):
        for fault, blocked, expected in ((None,False,(1,1)),(None,True,(1,0)),
                                         ("preselected",False,(0,0)),("repeated-approval",False,(1,0))):
            r=Model(fault)
            reviewed=[]
            def audio():
                reviewed.append(r.now)
                if blocked:
                    raise ValueError("fixed private control")
            if expected[1]:
                proof=env.observe_once(PREFIX,r.scope,r.acquire,r.click,lambda:None,
                                       clock=lambda:r.now,sleep=r.sleep,approve_audio=audio)
                self.assertEqual(reviewed,[proof.approval.end])
                self.assertLessEqual(reviewed[0],proof.down.begin)
            else:
                with self.assertRaises(Unobserved):
                    env.observe_once(PREFIX,r.scope,r.acquire,r.click,lambda:None,
                                     clock=lambda:r.now,sleep=r.sleep,approve_audio=audio)
            self.assertEqual((len(reviewed),r.edges),expected)

    def test_missing_optical_prefix_or_preselected_or_unbracketed_never_clicks(self):
        for fault,prefix,reason in (
            (None,{"status":"NOT_RUN","stage":"ordinary_marker_unobserved"},"env_prefix_unverified"),
            (None,{"status":"OBSERVED","stage":"a01_room_wait_790"},"env_prefix_unverified"),
            ("preselected",PREFIX,"env_preselected"),
            ("unbracketed-pre",PREFIX,"env_pre_unobserved"),
            ("missing-optics",PREFIX,"env_pre_unobserved"),
        ):
            with self.subTest(fault=fault,prefix=prefix):
                r=Model(fault)
                with self.assertRaisesRegex(Unobserved,"^"+reason+"$"):
                    r.run(prefix)
                self.assertEqual((r.click_calls,r.edges),(0,0))

    def test_wrong_selection_route_stale_torn_optics_or_absent_delivery_not_credited(self):
        for fault,reason,edges in (
            ("wrong-id","env_wrong_selection",1),("wrong-id-final","env_wrong_selection",1),
            ("wrong-route","env_timer_unobserved",1),
            ("unbracketed-timer","env_timer_unobserved",1),("stale","env_clock",1),
            ("other-owner","env_scope",1),("same-body","env_terminal_unobserved",1),
            ("regression","env_route_regressed",1),("missing-pair","env_input_unverified",0),
            ("unowned-callback","env_input_unverified",0),("repeated-approval","env_repeated_approval",0),
        ):
            with self.subTest(fault=fault):
                r=Model(fault)
                with self.assertRaisesRegex(Unobserved,"^"+reason+"$"):
                    r.run()
                self.assertEqual((r.click_calls,r.edges),(1,edges))

    def test_native_selector_is_bounded_and_rejects_wrong_code_or_torn_route(self):
        for sid,pc,kind,slot,expected in (
            (1,956,1,-1,env.Stamp.PRE_READY),(1,956,1,12,env.Stamp.PRESELECTED),
            (1,956,0,-1,None),(1,962,0,12,None),(1,964,0,12,None),
            (1,972,0,12,env.Stamp.TIMER_SELECTED),(1,972,0,11,env.Stamp.TIMER_OTHER),
            (1,994,1,12,env.Stamp.FINAL_SELECTED),(1,994,1,-1,env.Stamp.FINAL_OTHER),
            (1,996,1,12,None),(2,972,0,12,None),
        ):
            with self.subTest(sid=sid,pc=pc,kind=kind,slot=slot):
                _,vm,code,f,pins=fixture.NativeStoryFixture().fixture(sid,pc,kind,0)
                f[SNAP+env.ENV_SLOT_OFFSET]=struct.pack("<i",slot)
                read=lambda a,_:f.get(a,b"")
                with patch.object(native,"CODE_PIN",pins):
                    self.assertIs(env.native_stamp(read),expected)
                    blob=f[code]
                    f[code]=bytes(len(blob))
                    self.assertIsNone(env.native_stamp(read))
                    f[code]=blob
                    f[vm+0x68]=struct.pack("<I",pc+2)
                    self.assertIsNone(env.native_stamp(read))

    def test_native_env_slot_cannot_change_across_the_code_lease(self):
        _,_,code,f,pins=fixture.NativeStoryFixture().fixture(1,972,0,0)
        addr=SNAP+env.ENV_SLOT_OFFSET
        f[addr]=struct.pack("<i",12)
        def read(a,_):
            if a == code:
                f[addr]=struct.pack("<i",11)
            return f.get(a,b"")
        with patch.object(native,"CODE_PIN",pins):
            self.assertIsNone(env.native_stamp(read))
            f[addr]=b"\x0c"
            self.assertIsNone(env.native_stamp(lambda a,_:f.get(a,b"")))


    def test_typed_timer_samples_require_two_ordered_scope_checks_without_rgb(self):
        window=Mock()
        native=SimpleNamespace(_read=object())
        scope=object()
        order=[]
        def typed(_):
            order.append("typed")
            return env.Stamp.TIMER_SELECTED
        def verify(w):
            self.assertIs(w,window)
            order.append("scope")
        with patch.object(env,"native_stamp",side_effect=typed):
            result=env._sample_owned(window,native,scope,clock=iter((1,4)).__next__,verify=verify)
        self.assertEqual(order,["scope","typed","typed","scope"])
        self.assertIs(result.scope,scope)
        self.assertIs(result.before,env.Stamp.TIMER_SELECTED)
        self.assertIs(result.after,env.Stamp.TIMER_SELECTED)
        self.assertIsNone(result.image)
        window.grab.assert_not_called()
        for failed_check, reads in ((1,0),(2,2)):
            order=[]
            def reject(w):
                verify(w)
                if order.count("scope") == failed_check:
                    raise Unobserved("input_scope")
            with patch.object(env,"native_stamp",side_effect=typed):
                with self.assertRaisesRegex(Unobserved,"^input_scope$"):
                    env._sample_owned(window,native,scope,clock=iter((1,4)).__next__,verify=reject)
            self.assertEqual(order.count("typed"),reads)
        window.grab.assert_not_called()

    def test_actual_ordinary_wrapper_invokes_optional_continuation_only_after_success(self):
        import opening_a01_room_ordinary as ordinary
        import opening_a01_room_handoff as room
        w,n,check=object(),object(),object()
        body={"status":"NOT_RUN","stage":"ordinary_turnover_unobserved","expected_pc":956}
        def launch(_obs,_run,_game,_process,_xid,*,after_room):
            return after_room(w,n,check)
        continuation=Mock(return_value={"status":"OBSERVED","stage":env.SUCCESS})
        with patch.object(room,"capture",launch), patch.object(ordinary,"record_scope"), \
             patch.object(ordinary,"_advance",return_value=body):
            self.assertEqual(ordinary.capture(None,None,None,None,None,after_ordinary=continuation),body)
        continuation.assert_not_called()
        with patch.object(room,"capture",launch), patch.object(ordinary,"record_scope"), \
             patch.object(ordinary,"_advance",return_value=PREFIX):
            self.assertEqual(ordinary.capture(None,None,None,None,None,after_ordinary=continuation),continuation.return_value)
        continuation.assert_called_once_with(w,n,check,PREFIX)
        with patch.object(room,"capture",launch), patch.object(ordinary,"record_scope"), \
             patch.object(ordinary,"_advance",return_value=PREFIX):
            self.assertEqual(ordinary.capture(None,None,None,None,None),PREFIX)

    def test_same_caller_scope_is_required_and_publication_exports_only_fixed_stage(self):
        import opening_a01_room_ordinary as ordinary
        w,n,check=object(),object(),object()
        def launch(*_,after_ordinary):
            return after_ordinary(w,n,check,PREFIX)
        def proof(window,native,prefix,scope,checkpoint):
            self.assertEqual((window,native,prefix,checkpoint),(w,n,PREFIX,check))
            return SimpleNamespace(scope=scope)
        with patch.object(ordinary,"capture",launch),patch.object(env,"observe_owned_original",proof):
            self.assertEqual(env.capture(None,None,None,None,None),{"status":"OBSERVED","stage":env.SUCCESS})
        with patch.object(ordinary,"capture",launch), \
             patch.object(env,"observe_owned_original",return_value=SimpleNamespace(scope=object())):
            self.assertEqual(env.capture(None,None,None,None,None),{"status":"NOT_RUN","stage":"env_scope"})
        with TemporaryDirectory() as temp:
            p=Path(temp)/"report.json"
            good={"status":"OBSERVED","stage":env.SUCCESS}
            for row,okay in (
                (good,True),(dict(good,audible=True),False),(PREFIX,False),
                ({"status":"NOT_RUN","stage":"env_wrong_selection"},True),
                ({"status":"NOT_RUN","stage":"ordinary_marker_unobserved","expected_pc":956},True),
                ({"status":"NOT_RUN","stage":"env_scope","detail":"private"},False),
            ):
                p.write_text(json.dumps(row))
                self.assertEqual(env.published(2,p,read_report),row if okay else None)
                self.assertIsNone(env.published(0,p,read_report))


    def test_adapter_leases_full_scope_outside_timed_brackets(self):
        from native_opening_calibration import OwnedVmReader
        from opening_first_route import VirtualOpeningWindow
        from opening_letter_route import FRAME_MS

        window=Mock(spec=VirtualOpeningWindow)
        native=OwnedVmReader(lambda *_: b"")
        scope=object()
        clock=[NS_MS]
        strong,leased=[],[]
        def ancestry(w):
            self.assertIs(w,window)
            strong.append(clock[0])
            clock[0]+=80*NS_MS  # Deliberate simulated strong-guard overhead.
        def check():
            leased.append(clock[0])
            clock[0]+=12*NS_MS
        window.check.side_effect=check
        returned=object()
        def observe(prefix,token,sample,click,checkpoint,*,clock,sleep):
            self.assertEqual(prefix,PREFIX)
            self.assertIs(token,scope)
            self.assertEqual(len(strong),1)
            timer=sample()
            missing=sample()
            for row in (timer,missing):
                self.assertEqual(row.interval.end-row.interval.begin,24*NS_MS)
                self.assertLessEqual(row.interval.end-row.interval.begin,FRAME_MS*NS_MS)
            self.assertIs(timer.before,env.Stamp.TIMER_SELECTED)
            self.assertIsNone(missing.before)
            self.assertEqual(len(strong),1)
            return returned
        with patch.object(env,"record_scope",side_effect=ancestry), \
             patch.object(env,"native_stamp",side_effect=(env.Stamp.TIMER_SELECTED,env.Stamp.TIMER_SELECTED,None,None)), \
             patch.object(env.time,"monotonic_ns",side_effect=lambda:clock[0]),patch.object(env,"observe_once",side_effect=observe):
            self.assertIs(env.observe_owned_original(window,native,PREFIX,scope,lambda:None),returned)
        self.assertEqual(len(strong),2)
        self.assertEqual(len(leased),4)
        window.grab.assert_not_called()
