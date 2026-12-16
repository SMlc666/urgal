"""Generated-only private PC1162 clock/drawable discriminator; no native adapter."""
from dataclasses import dataclass
from itertools import pairwise

from opening_actor_cadence import DWELL, OwnedTake, _admit, _dwell_refusal, _edges, _fixed_dwell
from opening_actor_effects import EFFECTS, MS, _colon_ink, _states


UNRESOLVED = "UNRESOLVED"
CLOCK_DIVERGENCE = "IRREGULAR_CLOCK_AND_IMAGE_COMPATIBLE_IN_APERTURE"
IMAGE_DIVERGENCE = "REGULAR_CLOCK_IRREGULAR_IMAGE_AFTER_CLOCK_IN_APERTURE"


@dataclass(frozen=True)
class ClockRead:
    start_ns: int
    end_ns: int
    owner: object
    generation: int
    phase: int
    visible: bool


@dataclass(frozen=True)
class Aperture:
    arm: OwnedTake
    clock_owner: object
    reads: tuple  # exact tuple of (ClockRead, ClockRead), one pair per RGB frame


def _clock_reads(aperture):
    frames=aperture.arm.take.frames
    if type(aperture.reads) is not tuple or len(aperture.reads)!=len(frames):
        return None
    reads=[]
    for frame,pair in zip(frames,aperture.reads):
        if (type(pair) is not tuple or len(pair)!=2 or any(
                type(x) is not ClockRead or x.owner is not aperture.clock_owner
                or type(x.start_ns) is not int or type(x.end_ns) is not int
                or type(x.generation) is not int or not 0<=x.generation<1<<63
                or type(x.phase) is not int or not 0<=x.phase<30
                or type(x.visible) is not bool or x.visible!=(x.phase<15)
                for x in pair)):
            return None
        a,b=pair
        if (not 0<=a.start_ns<a.end_ns<=frame.start_ns<frame.end_ns<=b.start_ns<b.end_ns<1<<63
                or b.end_ns-a.start_ns>55*MS):
            return None
        reads.extend(pair)
    for a,b in pairwise(reads):
        delta=b.generation-a.generation
        # With a trusted unwrapped delivered generation, <15 logical steps
        # preclude a missing full visibility phase between these reads.
        # A modulo phase by itself is not that generation proof.
        if (not 0<=b.start_ns-a.end_ns<=80*MS or not 0<=delta<15
                or (a.phase+delta)%30!=b.phase):
            return None
    return reads


def diagnose(aperture, *, same_scope, verify_exact):
    """Return only a generated diagnostic label, not pixel or clock equality.

    A future trusted adapter would have to authenticate the entire exact
    lease (including each read generation, owner and no input through END,
    truthful enclosing acquisition clocks and owned teardown). This leaf
    does not collect those observations or introduce a public output.
    """
    try:
        if (type(aperture) is not Aperture or type(aperture.clock_owner) is not object
                or type(aperture.arm) is not OwnedTake or not callable(verify_exact)
                or _admit(aperture.arm,"original",same_scope,
                          lambda arm:arm is aperture.arm and verify_exact(aperture) is True) is not None):
            return UNRESOLVED
        reads=_clock_reads(aperture)
        if reads is None:
            return UNRESOLVED
        arm=aperture.arm
        frames=arm.take.frames
        q=arm.quantum_ns
        floor,ceiling=DWELL["colon"]
        if any(b.end_ns-a.start_ns+2*q>=floor for a,b in pairwise(frames)):
            return UNRESOLVED
        n=EFFECTS.index("colon")
        crops=tuple(f.crops[n] for f in frames)
        pose_indices=_states(crops)
        if (len(pose_indices)<6 or not _colon_ink(crops,pose_indices)
                or any(pose_indices==_states(tuple(f.crops[j] for f in frames))
                       for j in range(len(EFFECTS)) if j!=n)):
            return UNRESOLVED
        # Existing native colon uses bright overlaid ink. No color samples
        # or edge bounds are retained or returned by this reducer.
        ink=max(set(crops),key=lambda p:sum(min(p[i:i+3])>=180 for i in range(0,len(p),3)))
        optical=tuple(c==ink for c in crops)
        clock=tuple(c.visible for c in reads)
        ci=_states(clock)
        # Compare by polarity and ordinal only if both bounded cohorts saw
        # equal start/end polarity and the same complete edge sequence.
        if [optical[i] for i in pose_indices]!=[clock[i] for i in ci]:
            return UNRESOLVED
        cl=_edges(reads,ci,q)
        im=_edges(frames,pose_indices,q)
        clock_reason=_dwell_refusal(_fixed_dwell(cl),floor,ceiling)
        image_reason=_dwell_refusal(_fixed_dwell(im),floor,ceiling)
        if image_reason!="NO_FEASIBLE_EQUAL_DWELL":
            return UNRESOLVED
        earlier=sum(y<x for (_,y),(x,_) in zip(cl,im))
        later=sum(y<x for (_,y),(x,_) in zip(im,cl))
        if clock_reason is None and earlier>=2 and later==0:
            return IMAGE_DIVERGENCE
        if clock_reason=="NO_FEASIBLE_EQUAL_DWELL" and earlier==later==0:
            return CLOCK_DIVERGENCE
    except (TypeError,ValueError,AttributeError,KeyError,IndexError,OSError):
        pass
    return UNRESOLVED
