"""Synthetic, independent phase samples; no game, screenshots or host launch."""
from dataclasses import replace
import unittest

from opening_actor_cadence import MODE, OwnedTake, _fixed_dwell, compare
from opening_actor_effects import EFFECTS, Frame, MS, NATIVE_WAIT, Take, WAIT
from opening_native_actor_passive import REGIONS


def make_pixels(channel,pose):
    x,y,r,b=REGIONS[channel]
    nw=r-x
    out=bytearray((40,50,60)*nw*(b-y))
    # The independent morphology classifier requires local changed pixels.
    if channel==1:
        positions=[(x+p,5+pose) for x in (3,20,43) for p in range(5)]
    elif channel==3 and pose:
        positions=[(x,y) for x in (3,4) for y in (2,3,12,13)]
    else:
        positions=[]
    for x,y in positions:
        i=3*(y*nw+x)
        out[i:i+3]=b"\xee\xee\xee"
    return bytes(out)


PICTURES=tuple(tuple(make_pixels(i,p) for p in range(3)) for i in range(len(REGIONS)))


def arm(scope,role,*,periods=(500*MS,66_666_667),phase=(17*MS,3*MS),rate=25*MS, ticks=256,
        quant=0,frozen=None,skip=False,stutter=None,origin=0):
    stage=NATIVE_WAIT if role=="original" else WAIT
    frames=[]
    for i in range(ticks):
        # Distinct rates, quantizers, start phases and epochs are legal.
        t=i*rate+(i%3)*410_000
        if quant:
            rounded=math_floor(t,quant)
        else:
            rounded=t
        modes=[0]*len(REGIONS)
        for which,j,pattern in (("colon",3,(0,1)),("feather",1,(0,1,2) if skip else (0,1,2,1))):
            k=0 if which=="colon" else 1
            elapsed=t
            if stutter==which:
                elapsed=t-max(0,min(350*MS,t-2850*MS))
            step=(elapsed+phase[k])//periods[k]
            modes[j]=0 if frozen==which else pattern[step%len(pattern)]
        frames.append(Frame(origin+rounded,origin+rounded+650_000,stage,stage,
                            tuple(PICTURES[j][p] for j,p in enumerate(modes))))
    return OwnedTake(scope,object(),Take(role,stage,REGIONS,tuple(frames)),MODE,quant)


def math_floor(value,step):
    return value//step*step


def both(scope,a,b):
    return compare(scope,original=a,port=b,verify_owned=lambda arm:arm is a or arm is b)


class Cadence(unittest.TestCase):
    def test_same_rate_with_different_phases_epochs_and_timestamp_quantizers(self):
        scope=object()
        a=arm(scope,"original",phase=(413*MS,57*MS),quant=400_000,origin=123*MS)
        b=arm(scope,"port",phase=(17*MS,34*MS),rate=25_191_777,quant=1_000_000,origin=900_000*MS)
        for effect,row in both(scope,a,b).items():
            self.assertEqual(row,{"comparison":"COMPATIBLE_IN_APERTURE","original":"QUALIFIED","port":"QUALIFIED"},effect)

    def test_disjoint_stable_twofold_rates_independent_of_other_effect(self):
        for slower in (False,True):
            for j,effect in enumerate(("colon","feather")):
                with self.subTest(effect=effect,slower=slower):
                    scope=object()
                    a=arm(scope,"original",quant=900_000)
                    periods=[500*MS,66_666_667]
                    periods[j]=2*periods[j] if slower else periods[j]//2
                    b=arm(scope,"port",periods=periods,phase=(31*MS,21*MS),quant=1_000_000,origin=30_000*MS)
                    out=both(scope,a,b)
                    self.assertEqual(out[effect],{"comparison":"DIFFERENT_IN_APERTURE",
                                                  "original":"QUALIFIED","port":"QUALIFIED"})
                    other=next(k for k in out if k!=effect)
                    self.assertEqual(out[other]["comparison"],"COMPATIBLE_IN_APERTURE")

    def test_skipped_phases_stall_stale_and_density_are_unknown(self):
        scope=object()
        a=arm(scope,"original")
        for knobs,effect,reason in (
            ({"skip":True},"feather","PHASE_ORDER_OR_MORPHOLOGY"),
            ({"stutter":"colon"},"colon","NON_PERIODIC_OR_OUT_OF_RANGE"),
            ({"stutter":"feather"},"feather","NON_PERIODIC_OR_OUT_OF_RANGE"),
            ({"frozen":"feather"},"feather","PHASE_ORDER_OR_MORPHOLOGY"),
            ({"frozen":"colon"},"colon","PHASE_ORDER_OR_MORPHOLOGY"),
            ({"periods":(2000*MS,66_666_667)},"colon","TOO_FEW_CYCLES"),
            ({"rate":36*MS,"ticks":178},"feather","CAPTURE_DENSITY"),
        ):
            with self.subTest(knobs=knobs):
                out=both(scope,a,arm(scope,"port",**knobs))
                self.assertEqual(out[effect]["comparison"],"UNKNOWN")
                self.assertEqual(out[effect]["port"],reason)
                other=next(k for k in out if k!=effect)
                self.assertEqual(out[other]["comparison"],"COMPATIBLE_IN_APERTURE")

    def test_reject_mismatched_ownership_clock_modes_stage_and_temporal_gap(self):
        scope=object()
        a,b=arm(scope,"original"),arm(scope,"port")
        t=b.take
        bad_at=replace(t.frames[100],after=NATIVE_WAIT)
        guard=t.frames[100].crops
        noisy=replace(t.frames[100],crops=guard[:-1]+(bytes(len(guard[-1])),))
        for bad in (
            replace(b,pair_scope=object()),replace(b,role_scope=a.role_scope),
            replace(b,mode="full-normal"),replace(b,mode="nosync-simple"),
            replace(b,quantum_ns=3*MS),
            replace(b,take=replace(t,role="original")),
            replace(b,take=replace(t,frames=t.frames[:100]+(bad_at,)+t.frames[101:])),
            replace(b,take=replace(t,frames=t.frames[:100]+t.frames[105:])),
            replace(b,take=replace(t,frames=t.frames[:100]+(noisy,)+t.frames[101:])),
        ):
            with self.subTest(bad=bad.mode):
                self.assertTrue(all(x["comparison"]=="UNKNOWN" for x in both(scope,a,bad).values()))
        self.assertTrue(all(x["comparison"]=="UNKNOWN" for x in
                            compare(scope,original=a,port=b).values()))

    def test_edge_brackets_are_not_midpoints_and_include_shared_bounds(self):
        # No shared origin need be guessed. Constant dwell 40 is possible
        # at the boundary even though center-to-center estimates differ.
        self.assertEqual(_fixed_dwell([(100,105),(136,140),(180,185)]),(40,40))
        self.assertIsNone(_fixed_dwell([(100,105),(136,139),(180,185)]))

    def test_dense_lost_samples_not_just_average_frame_rate(self):
        scope=object()
        a,b=arm(scope,"original"),arm(scope,"port")
        b=replace(b,take=replace(b.take,frames=b.take.frames[:100]+b.take.frames[101:]))
        out=both(scope,a,b)
        self.assertEqual(out["feather"],{"comparison":"UNKNOWN","original":"QUALIFIED","port":"CAPTURE_DENSITY"})
        self.assertEqual(out["colon"]["comparison"],"COMPATIBLE_IN_APERTURE")
