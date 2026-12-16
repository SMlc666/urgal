"""Generated-only leaf: compare sampled PC1162 phase cadence, not parity."""

from dataclasses import dataclass
from fractions import Fraction
from itertools import pairwise

from opening_actor_effects import EFFECTS, MS, _colon_ink, _feather, _states, _valid
from opening_native_actor_passive import REGIONS


MODE = "nosync-normal"
CHANNELS = ("colon","feather")
# Explicit comparison domain, not a live refresh-rate assertion. In the
# tested regime the fastest considered pose must outlast the worst possible
# interval between two actual reads; an undersampled take cannot be scored.
# Nominal: colon 500ms, feather 66.67ms. Include stable half/double speed.
DWELL = {"colon": (200*MS,1200*MS), "feather": (32*MS,160*MS)}
MAX_QUANTUM_NS = 2*MS


@dataclass(frozen=True)
class OwnedTake:
    # Construct only from a completed same-worker, independently owned
    # passive capture; never from a public receipt or previous job.
    pair_scope: object
    role_scope: object
    take: object
    mode: str
    quantum_ns: int   # Maximum error of each recorded acquisition bound.


def _admit(arm, role, scope, verify_owned):
    if (type(scope) is not object or type(arm) is not OwnedTake
            or arm.pair_scope is not scope or type(arm.role_scope) is not object
            or arm.mode != MODE or not callable(verify_owned) or type(arm.quantum_ns) is not int
            or not 0 <= arm.quantum_ns <= MAX_QUANTUM_NS):
        return "UNVERIFIED_LEASE"
    try:
        # _valid also checks typed wait, frame count/span, monotonic
        # bracketing, producer geometry and byte lengths. The verifier
        # independently binds role + no input + live capture to this take.
        if (not _valid(arm.take, lambda exact: exact is arm.take and verify_owned(arm) is True)
                or arm.take.role != role or arm.take.regions != REGIONS):
            return "UNVERIFIED_LEASE"
        f=arm.take.frames
        if any(q.crops[len(EFFECTS):]!=f[0].crops[len(EFFECTS):] for q in f[1:]):
            return "CONTROL_CHANGED"
    except (AttributeError,TypeError,ValueError,OSError):
        return "UNVERIFIED_LEASE"
    return None


def _pattern(channel,seq,indices):
    poses=tuple(seq[i] for i in indices)
    if channel=="colon":
        return 2 if _colon_ink(seq,indices) else None
    # Actor 90 uses 0→1→2→1. Test role-local equality only; the
    # symmetry of the two endpoint cells gives no common phase origin.
    if len(set(poses))!=3 or len(poses)<4:
        return None
    if len(set(poses[:4]))!=3 or (poses[0]==poses[2])==(poses[1]==poses[3]):
        return None
    return 4 if all(a==b for a,b in zip(poses,poses[4:])) else None


def _edges(frames,indices,error):
    # A sample represents one unknown instant in its closed acquisition
    # window. The edge is later than the previous old sample and no
    # later than the first new sample, hence these conservative bounds.
    return [(frames[i-1].start_ns-error,frames[i].end_ns+error) for i in indices[1:]]


def _fixed_dwell(edges):
    # Existence of some role-local origin + i*d is equivalent to all
    # pairwise origin intervals overlapping. Keep rational outward-safe
    # bounds; never choose center estimates or force clock alignment.
    lo,hi=Fraction(0),None
    for i,(a,b) in enumerate(edges):
        for j in range(i+1,len(edges)):
            c,d=edges[j]
            step=j-i
            lo=max(lo,Fraction(c-b,step))
            upper=Fraction(d-a,step)
            hi=upper if hi is None else min(hi,upper)
            if lo>hi:
                return None
    return None if hi is None else (lo,hi)


PERIOD_REFUSAL = "NON_PERIODIC_OR_OUT_OF_RANGE"
PERIOD_DETAILS = frozenset(("NO_FEASIBLE_EQUAL_DWELL", "DWELL_BAND_OUTSIDE_DOMAIN",
                            "DWELL_BAND_STRADDLES_DOMAIN"))


def _dwell_refusal(band, floor, ceiling):
    if band is None:
        return "NO_FEASIBLE_EQUAL_DWELL"
    lo,hi=band
    if floor<=lo<=hi<=ceiling:
        return None
    if hi<floor or ceiling<lo:
        return "DWELL_BAND_OUTSIDE_DOMAIN"
    return "DWELL_BAND_STRADDLES_DOMAIN"


def _band_with_detail(arm,channel):
    frames=arm.take.frames
    span_floor,span_ceiling=DWELL[channel]
    error=arm.quantum_ns
    # Max possible actual read-to-read spacing, not midpoints. Crossing
    # a whole candidate phase would make the apparent period ambiguous.
    if any(b.end_ns-a.start_ns+2*error>=span_floor for a,b in pairwise(frames)):
        return "CAPTURE_DENSITY",None,None
    n=EFFECTS.index(channel)
    seq=tuple(f.crops[n] for f in frames)
    indices=_states(seq)
    poses=_pattern(channel,seq,indices)
    if poses is None:
        return "PHASE_ORDER_OR_MORPHOLOGY",None,None
    if len(indices)-1 < 2*poses+1:
        return "TOO_FEW_CYCLES",None,None
    if channel=="feather" and not _feather(seq):
        return "PHASE_ORDER_OR_MORPHOLOGY",None,None
    # Exact coincident activity in any other effect is not independent.
    if any(indices==_states(tuple(f.crops[m] for f in frames))
           for m in range(len(EFFECTS)) if m!=n):
        return "PHASE_ORDER_OR_MORPHOLOGY",None,None
    dwell=_fixed_dwell(_edges(frames,indices,error))
    detail=_dwell_refusal(dwell,span_floor,span_ceiling)
    if detail is not None:
        return PERIOD_REFUSAL,None,detail
    return "QUALIFIED",tuple(x*poses for x in dwell),None


def _band(arm,channel):
    return _band_with_detail(arm,channel)[:2]

DIRECTIONS = frozenset(("ORIGINAL_SHORTER_IN_APERTURE", "PORT_SHORTER_IN_APERTURE"))


def band_comparison(original, port):
    """Return a verdict and the ordering of disjoint *sampled period* bands."""
    if original is None or port is None:
        return "UNKNOWN",None
    if original[1]<port[0]:
        return "DIFFERENT_IN_APERTURE","ORIGINAL_SHORTER_IN_APERTURE"
    if port[1]<original[0]:
        return "DIFFERENT_IN_APERTURE","PORT_SHORTER_IN_APERTURE"
    return "COMPATIBLE_IN_APERTURE",None


def compare(scope, *, original=None,port=None,verify_owned=None):
    """Compare independently bracketed period bands, not phase or onset."""
    arms={"original":original,"port":port}
    admission={r:_admit(a,r,scope,verify_owned) for r,a in arms.items()}
    if not any(admission.values()) and original.role_scope is port.role_scope:
        admission=dict.fromkeys(arms,"UNVERIFIED_LEASE")

    result={}
    for effect in CHANNELS:
        roles={}
        bands={}
        for r,arm in arms.items():
            roles[r],bands[r]=((admission[r],None) if admission[r] is not None else _band(arm,effect))
        verdict,_=band_comparison(bands["original"],bands["port"])
        result[effect]={"comparison":verdict,**roles}
    return result
