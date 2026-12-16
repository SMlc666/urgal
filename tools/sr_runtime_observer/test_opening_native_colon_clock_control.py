"""Generated qualified optical/clock controls with independent samplers."""
from dataclasses import replace
import unittest

from opening_actor_cadence import MODE, OwnedTake, _admit, _band
from opening_actor_effects import Frame, MS, NATIVE_WAIT, Take
from opening_native_actor_passive import REGIONS
from opening_native_colon_clock_control import (
    Aperture, CLOCK_DIVERGENCE, ClockRead, IMAGE_DIVERGENCE, UNRESOLVED, diagnose)
from test_opening_actor_cadence import PICTURES


def elapsed(t, moving_clock):
    if not moving_clock:
        return t
    cycles,t=divmod(t,1000*MS)
    # Every cycle still lasts a second, but the two half-cycles are not
    # interchangeable: both streams below may follow these true edges.
    return cycles*1000*MS + (t*500//350 if t<350*MS else 500*MS+(t-350*MS)*500//650)


def fixture(*,moving_clock=False,image="regular",other_clock_controls=False):
    owner=object()
    scope=object()
    frames=[]
    from_clock=[]
    for k in range(254):
        t=k*26*MS
        # Separate timer for before/after; the image has its own midpoint.
        def logical(start):
            count=elapsed(start+121*MS,moving_clock)*30//(1000*MS)
            return ClockRead(start,start+400_000,owner,count,count%30,count%30<15)
        prev,next_=logical(t),logical(t+4*MS)
        from_clock.append((prev,next_))
        v=t+2*MS+121*MS
        if image=="late":
            # Delay only every other logical edge so the drawable still
            # changes both ways, with equal full-cycle mean yet irregular dwell.
            cycle,rem=divmod(v,1000*MS)
            visible=rem<630*MS
        elif image=="early":
            visible=v%(1000*MS)<370*MS
        elif image=="frozen":
            visible=True
        else:
            visible=(elapsed(v,image=="tracks_clock")*30//(1000*MS))%30<15
        pixels=tuple(PICTURES[j][int(visible and (j==3 or (j==4 and other_clock_controls)))]
                     for j in range(len(REGIONS)))
        if other_clock_controls and visible:
            raw=bytearray(pixels[4]); raw[0]^=1
            pixels=pixels[:4]+(bytes(raw),)+pixels[5:]
        frames.append(Frame(t+MS,t+3*MS,NATIVE_WAIT,NATIVE_WAIT,pixels))
    take=Take("original",NATIVE_WAIT,REGIONS,tuple(frames))
    return Aperture(OwnedTake(scope,object(),take,MODE,0),owner,tuple(from_clock))


def trusted(a):
    return diagnose(a,same_scope=a.arm.pair_scope,verify_exact=lambda x:x is a)


class NativeColonClockControl(unittest.TestCase):
    def test_distinguishes_late_drawable_vs_same_irregularity_already_in_clock(self):
        late=fixture(image="late")
        both=fixture(moving_clock=True,image="tracks_clock")
        for a in (late,both):
            self.assertIsNone(_admit(a.arm,"original",a.arm.pair_scope,lambda b:b is a.arm))
            self.assertEqual(_band(a.arm,"colon"),("NON_PERIODIC_OR_OUT_OF_RANGE",None))
        self.assertEqual(trusted(late),IMAGE_DIVERGENCE)
        self.assertEqual(trusted(both),CLOCK_DIVERGENCE)

    def test_regular_frozen_mixed_and_changed_apertures_are_unresolved(self):
        for knobs in ({},{"image":"frozen"},{"image":"early"},
                      {"moving_clock":True},{"image":"late","other_clock_controls":True}):
            with self.subTest(knobs=knobs):
                self.assertEqual(trusted(fixture(**knobs)),UNRESOLVED)

    def test_refuses_aliased_stale_or_unowned_clock_inputs(self):
        a=fixture(image="late")
        before,after=a.reads[5]
        for b in (replace(before,owner=object()),replace(before,visible=not before.visible),
                  replace(before,generation=before.generation+30),
                  replace(before,end_ns=after.end_ns),replace(before,generation=before.generation-1)):
            self.assertEqual(trusted(replace(a,reads=a.reads[:5]+((b,after),)+a.reads[6:])),UNRESOLVED)
        self.assertEqual(diagnose(a,same_scope=object(),verify_exact=lambda _:True),UNRESOLVED)
        self.assertEqual(diagnose(a,same_scope=a.arm.pair_scope,verify_exact=lambda _:False),UNRESOLVED)
        self.assertEqual(diagnose(a,same_scope=a.arm.pair_scope,verify_exact=lambda x:x is replace(a)),UNRESOLVED)
        self.assertEqual(trusted(replace(a,arm=replace(a.arm,mode="full-normal"))),UNRESOLVED)
