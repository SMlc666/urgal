"""The real passive collector with bounded generated X-like receipts, no launch."""
from contextlib import contextmanager
from dataclasses import replace
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from PIL import Image, ImageDraw

import opening_a01_env12 as env
import opening_a01_first_actor as actor
import opening_live_actor_cadence as live
import opening_native_actor_passive as passive
import opening_port_actor_route as port
from opening_actor_cadence import MODE
from opening_actor_effects import MS, NATIVE_WAIT, WAIT
from opening_escape_stable import Interval
from test_opening_actor_cadence import PICTURES


class Clock:
    now=30*MS
    def __call__(self):
        return self.now


def capture(clock,role,slot,*,scope=None,dwell=500*MS,ready=True,post=True,source="fresh",port_clock=None):
    start=clock()
    expected=NATIVE_WAIT if role=="original" else WAIT
    phase=187*MS if role=="port" else 89*MS
    scope=object() if scope is None else scope
    anchor=passive.Endpoint(scope,Interval(start-MS,start))
    events=[]
    index=0

    def sample():
        nonlocal index
        lo=clock()
        n=index
        index+=1
        t=lo-start+phase
        i=int(t%(2*dwell)>=dwell//2) if source=="uneven" else t//dwell%2
        frame=Image.new("RGB",(640,480))
        for j,box in enumerate(passive.REGIONS):
            x,y,r,b=box
            crop=PICTURES[j][i if j==3 and source!="stale" else 0]
            frame.paste(Image.frombytes("RGB",(r-x,b-y),crop),(x,y))
        clock.now+=(1+n%4)*MS
        return env.Sample(object() if source=="wrong_scope" and n==4 else scope,
                          Interval(lo,clock()),expected,
                          None if source=="wrong_stamp" and n==4 else expected,frame)

    def verify(e):
        assert e is anchor
        events.append("finished" if index else "entered")
        return post or not index

    def check_ready():
        assert events==["entered","finished"]
        return ready

    def sleep(_):
        clock.now+=25*MS+((index%3)*MS if source=="jitter" else 0)

    out=passive.passive(anchor,sample,verify,lambda:None,clock=clock if port_clock is None else port_clock,
                        sleep=sleep,role=role,classify_static=role=="port",
                        cadence=slot,cadence_ready=check_ready)
    return {"status":"OBSERVED","stage":actor.SUCCESS,"effects":out}


class LiveCadence(unittest.TestCase):
    def make_pair(self,**opts):
        clock=Clock()
        return clock,live.ColonSession(clock=clock,**({"mode":MODE,"quantum_ns":MS}|opts))

    def side(self,clock,pair,role,*,route=True,exited=True,**opts):
        with pair.role(role) as slot:
            row=capture(clock,role,slot,**opts)
            if route:
                live._after_recorder(slot)  # Model clean generated-recorder destruction.
                live._route(slot,row)  # Exact route wrapper handoff.
            self.assertEqual(pair.summary()["colon"]["comparison"],"UNKNOWN")
        pair.complete(slot,row,exited=exited)
        return row

    def test_real_capture_collects_bounded_jitter_and_detects_known_negative(self):
        for speed,expected,direction in ((500,"COMPATIBLE_IN_APERTURE",None),
                (250,"DIFFERENT_IN_APERTURE","PORT_SHORTER_IN_APERTURE"),
                (1000,"DIFFERENT_IN_APERTURE","ORIGINAL_SHORTER_IN_APERTURE")):
            with self.subTest(speed=speed):
                clock,pair=self.make_pair()
                orig=self.side(clock,pair,"original",source="jitter")
                clock.now+=17_231*MS  # Neither epochs nor first edges must align.
                self.side(clock,pair,"port",dwell=speed*MS)
                out=pair.summary()
                self.assertEqual(out,{"profile":live.PROFILE,"colon":{"comparison":expected,
                                  "original":"QUALIFIED","port":"QUALIFIED",
                                  **({"direction":direction} if direction is not None else {})}})
                self.assertEqual(orig["effects"]["effects"]["colon"],"OBSERVED")
                self.assertFalse(any(isinstance(v,(env.Sample,passive.Take)) for v in pair.__dict__.values()))

    def test_equal_mean_uneven_pixels_diagnosed_only_after_owned_teardown(self):
        from hosted_story_actor_colon import fixed, fallback
        from opening_actor_cadence import PERIOD_REFUSAL

        for exited in (True,False):
            with self.subTest(exited=exited):
                clock,pair=self.make_pair()
                a=self.side(clock,pair,"original",source="uneven",exited=exited)
                b=self.side(clock,pair,"port")
                q=pair.summary()["colon"]
                self.assertEqual(q["comparison"],"UNKNOWN")
                self.assertEqual(q["port"],"QUALIFIED")
                self.assertEqual(q["original"],PERIOD_REFUSAL if exited else live.MISSING)
                if exited:
                    self.assertEqual(q["period_refusals"],{"original":"NO_FEASIBLE_EQUAL_DWELL"})
                else:
                    self.assertNotIn("period_refusals",q)
                report=dict(fallback(),original=a,port=b,colon=q)
                self.assertEqual(fixed(report),report)

    def test_missing_liveness_or_failed_postcheck_does_not_export_take(self):
        for opts in ({"ready":False},{"post":False},{"source":"wrong_scope"},{"source":"wrong_stamp"},
                     {"source":"stale"},{"port_clock":lambda:0}):
            with self.subTest(opts=opts):
                clock,pair=self.make_pair()
                row=self.side(clock,pair,"original",**opts)
                self.side(clock,pair,"port")
                self.assertEqual(pair.summary()["colon"]["comparison"],"UNKNOWN")
                self.assertNotEqual(pair.summary()["colon"]["original"],"QUALIFIED")
                if opts=={"ready":False}:
                    self.assertEqual(row["effects"]["effects"]["colon"],"OBSERVED")

    def test_exact_take_callback_rejects_equal_but_forged_or_replayed_takes(self):
        clock,pair=self.make_pair()
        emit=live._verified
        seen=[]
        def replace_offer(ticket,endpoint,take,verify_exact):
            self.assertTrue(verify_exact(take))
            impostor=replace(take)
            self.assertEqual(impostor,take)
            self.assertIsNot(impostor,take)
            self.assertFalse(verify_exact(impostor))
            # New exact object would still fail after a forged one consumed
            # this lease. A replay cannot recover partial evidence later.
            emit(ticket,endpoint,impostor,verify_exact)
            seen.append((ticket,endpoint,take))
            emit(ticket,endpoint,take,verify_exact)
        with patch.object(live,"_verified",side_effect=replace_offer) as exported:
            self.side(clock,pair,"original")
            exported.assert_called_once()
        ticket,ep,take=seen[0]
        emit(ticket,ep,take,lambda _:True)  # expired role cannot publish
        self.side(clock,pair,"port")
        self.assertEqual(pair.summary()["colon"]["original"],live.MISSING)
        self.assertEqual(pair.summary()["colon"]["comparison"],"UNKNOWN")

    def test_session_requires_owned_exit_and_identical_route_not_json(self):
        for bad in ("route_missing","route_cloned","recorder_missing","teardown","replaced_worker","expired","shared_scope"):
            with self.subTest(bad=bad):
                clock,pair=self.make_pair()
                scope=object()
                with pair.role("original") as slot:
                    row=capture(clock,"original",slot,scope=scope)
                    if bad!="route_missing":
                        if bad!="recorder_missing":
                            live._after_recorder(slot)
                        live._route(slot,row)
                if bad=="expired":
                    clock.now+=live.EXPIRE
                if bad=="replaced_worker":
                    _,other=self.make_pair()
                    self.assertFalse(other.complete(slot,row,exited=True))
                done=pair.complete(slot,dict(row) if bad=="route_cloned" else row,
                                   exited=bad!="teardown")
                self.assertEqual(done,bad in ("shared_scope","replaced_worker","recorder_missing"))
                self.assertFalse(pair.complete(slot,row,exited=True))
                if bad=="expired":
                    with self.assertRaises(ValueError):
                        with pair.role("port"):
                            self.fail("expired pair")
                else:
                    self.side(clock,pair,"port",scope=scope if bad=="shared_scope" else None)
                self.assertEqual(pair.summary()["colon"]["comparison"],
                                 "COMPATIBLE_IN_APERTURE" if bad=="replaced_worker" else "UNKNOWN")

    def test_aborted_owned_scope_cannot_leave_a_pending_result(self):
        clock,pair=self.make_pair()
        with self.assertRaises(RuntimeError):
            with pair.role("original") as slot:
                row=capture(clock,"original",slot)
                live._after_recorder(slot)
                live._route(slot,row)
                raise RuntimeError("fixture cleanup failure")
        self.assertFalse(pair.complete(slot,row,exited=True))
        self.assertIsNone(slot.route)
        self.assertEqual(slot.result,(live.MISSING,None,None))
        self.side(clock,pair,"port")
        self.assertEqual(pair.summary()["colon"]["comparison"],"UNKNOWN")

    def test_both_fixed_x_adapters_bind_recorder_end_without_sending_input(self):
        import hosted_story_actor_motion as native_side
        import opening_port_actor_passive as port_side
        from test_opening_a01_room_ordinary import Model
        base=Model().pages[-1]

        class Receiver:
            xid=102
            desktop_binding=(100,101)

        cases=((False,None,None),(True,None,None),
               *((False,r,status) for r in live.ROLES for status in ("no_end","cleanup_error","held_context")))
        for frozen,bad_role,fault in cases:
            with self.subTest(native_book_frozen=frozen,bad_role=bad_role,fault=fault):
                clock,pair=self.make_pair()
                for role in live.ROLES:
                    window=Receiver()
                    owner=Mock(window=window)
                    process=Mock()
                    scope=object()
                    start=clock()
                    stage=env.Sample(scope,Interval(start-MS,start),1162,1162,base)
                    defect=fault if role==bad_role else None
                    listen=Mock(state="ready",context=88,error=False,pair=SimpleNamespace(invalid=False))
                    def finish():
                        if defect!="no_end":
                            listen.state="ended"
                    listen.finish.side_effect=finish
                    listen.pump.side_effect=lambda _:setattr(clock,"now",clock()+MS)

                    @contextmanager
                    def recorder(*_a,**_k):
                        try:
                            yield listen
                        finally:
                            listen.state="closing"
                            listen.context=88 if defect=="held_context" else 0
                            listen.error=defect=="cleanup_error"

                    verify=Mock()
                    def sleep(_):
                        clock.now+=25*MS
                    def frame():
                        image=base.copy()
                        x,y,r,b=passive.REGIONS[3]
                        n=(clock()-start)//MS
                        colon=int(n//500)%2
                        image.paste(Image.frombytes("RGB",(r-x,b-y),PICTURES[3][colon]),(x,y))
                        if role=="port" or not frozen:
                            pen=ImageDraw.Draw(image)
                            pen.rectangle((612,452,631,471),fill=(30,49,89))
                            x=614+int(n//100)%2
                            pen.rectangle((x,457,x+8,464),fill=(254,244,229))
                        return image
                    with pair.role(role) as slot:
                        if role=="original":
                            with patch.object(native_side,"VirtualOpeningWindow",Receiver), \
                                    patch.object(native_side,"recorder",recorder), \
                                    patch.object(native_side,"_bind"), \
                                    patch.object(native_side,"checked_hierarchy",return_value=False), \
                                    patch.object(native_side,"stable_native",return_value=(1,2,3,4)), \
                                    patch.object(native_side,"Display") as display:
                                display.return_value.grab.side_effect=lambda _:frame().tobytes()
                                effects=native_side.capture_motion(window,process,scope,stage,Mock(),verify,clock=clock,
                                                                   sleep=sleep,cadence=slot)
                        else:
                            with patch.object(port_side,"recorder",recorder), \
                                    patch.object(port_side,"checked_hierarchy",return_value=False), \
                                    patch.object(port_side,"_pixels",side_effect=lambda *_:frame()):
                                projection=Mock()
                                projection.read.return_value=1162
                                projection.read_actor_diagnostic.return_value=(1162,None)
                                effects=port_side.capture_motion(window,projection,owner,scope,stage,Mock(),verify,
                                                                 clock=clock,sleep=sleep,cadence=slot)
                        self.assertEqual(effects["effects"]["colon"],"OBSERVED")
                        row={"status":"OBSERVED","stage":actor.SUCCESS,"effects":effects}
                        live._route(slot,row)
                    pair.complete(slot,row,exited=True)
                    listen.finish.assert_called_once()
                    listen.send.assert_not_called()
                self.assertEqual(pair.summary()["colon"]["comparison"],
                                 "UNKNOWN" if frozen or fault is not None else "COMPATIBLE_IN_APERTURE")

    def test_mixed_tail_and_cadence_refuse_before_prior_route_or_recorder(self):
        import hosted_port_room_route as room
        import hosted_story_actor_motion as native_side
        import opening_port_actor_passive as port_side
        callback,owner,slot=Mock(),Mock(),object()
        with patch.object(env,"capture") as before_original, \
                patch.object(room,"capture_port") as before_port, \
                patch.object(native_side,"recorder") as before_native_recorder, \
                patch.object(port_side,"recorder") as before_port_recorder:
            with self.assertRaisesRegex(ValueError,"without actor tail"):
                actor.capture(None,None,None,None,None,effects=True,tail=callback,cadence=slot)
            with self.assertRaisesRegex(ValueError,"without actor tail"):
                port.capture_port(None,None,None,None,nonce="unused",tail=callback,cadence=slot)
            with self.assertRaisesRegex(ValueError,"without actor tail"):
                port.capture_after_ordinary(None,None,None,None,None,None,None,tail=callback,cadence=slot)
            with self.assertRaisesRegex(ValueError,"mutually exclusive"):
                native_side.capture_motion(None,None,None,None,None,owner,after_close=callback,cadence=slot)
            with self.assertRaisesRegex(ValueError,"mutually exclusive"):
                port_side.capture_motion(None,None,None,None,None,None,owner,after_close=callback,cadence=slot)
            with self.assertRaisesRegex(ValueError,"mutually exclusive"):
                port_side.capture_motion(None,None,None,None,None,None,owner,tail_diagnostic=callback,cadence=slot)
        for unused in (callback,owner,before_original,before_port,before_native_recorder,before_port_recorder):
            unused.assert_not_called()

    def test_explicit_profile_required_and_fixed_wrappers_never_launch(self):
        for opts in ({"mode":"full-normal"},{"mode":"nosync-simple"},{"quantum_ns":None},{"quantum_ns":3*MS}):
            _,pair=self.make_pair(**opts)
            with self.assertRaises(ValueError):
                with pair.role("original"):
                    self.fail("unqualified comparison mode or clock")
        _,pair=self.make_pair()
        with pair.role("original") as slot:
            with self.assertRaises(ValueError):
                actor.capture(None,Path("/unused"),None,None,None,cadence=slot)
            with patch.object(env,"capture",return_value={"status":"NOT_RUN","stage":"actor_scope"}) as prior, \
                    patch.object(live,"_route") as bridge:
                result=actor.capture(None,Path("/unused"),None,None,None,effects=True,cadence=slot)
                prior.assert_called_once()
                bridge.assert_called_once_with(slot,result)
        # Port uses its fixed passive callback whenever opt-in is set;
        # the caller cannot substitute some other capture for this profile.
        with self.assertRaises(ValueError):
            port.capture_port(None,Path("/unused"),None,None,nonce="unused",passive=Mock(),cadence=object())
        import hosted_port_room_route as room
        with patch.object(room,"capture_port",return_value={"status":"NOT_RUN","stage":"ordinary_scope"}) as prior, \
                patch.object(live,"_route") as bridge:
            result=port.capture_port(None,Path("/unused"),None,None,nonce="unused",cadence=object())
            prior.assert_called_once()
            self.assertIs(bridge.call_args.args[-1],result)
