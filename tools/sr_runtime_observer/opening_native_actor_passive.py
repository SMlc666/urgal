"""Optional original-only PC1162 passive crop adapter; does not acquire or advance input."""
from dataclasses import dataclass

from opening_actor_effects import EFFECTS, Frame, MS, Take, NATIVE_WAIT, evaluate
from opening_a01_env12 import Sample
from opening_escape_stable import valid

# Derivation and source restrictions: OPENING_FIRST_ACTOR.md.
REGIONS = ((284,112,350,154), (238,199,394,242), (43,227,84,271), (594,2,605,23),
           (559,0,581,26), (618,0,640,26), (460,150,500,195), (300,259,314,271))


@dataclass(frozen=True)
class Endpoint:
    # To be constructed by the trusted same-role terminal callback, not a report.
    scope: object
    interval: object


def passive(endpoint, sample, verify_lease, checkpoint, *, clock, sleep):
    """Sample only under a caller-owned uninterrupted original acquisition lease.

    The callback returns Sample for the same original scope, with independently
    verified ordinary Normal native wait before and after that image; the
    adapter cannot attest a peer, a stage from screenshots, or no input by itself.
    The explicitly selected original-only workflow provides those checks.
    """
    def refusal(reason):
        return {"status":"NOT_RUN", "scope":"original", "coverage_credit":"NONE",
                "matrix":"NOT_RUN", "effects":dict.fromkeys(EFFECTS,"NOT_RUN"), "reason":reason}

    if (type(endpoint) is not Endpoint or endpoint.scope is None
            or not valid(endpoint.interval,55) or not callable(sample) or not callable(verify_lease)):
        return refusal("actor_effect_endpoint")
    try:
        prior = endpoint.interval.end
        now = clock()
        if not 0 <= now-prior <= 80*MS or verify_lease(endpoint) is not True:
            return refusal("actor_effect_scope")
        frames = []
        deadline = now + 9_000*MS
        while len(frames) < 256 and clock() < deadline:
            checkpoint()
            row = sample()
            if type(row) is not Sample or row.scope is not endpoint.scope:
                return refusal("actor_effect_scope")
            f = row.interval
            if (not valid(f,55) or not 0 <= f.begin-prior <= 80*MS
                    or not 0 <= clock()-f.end <= 80*MS or f.end > deadline
                    or row.before != NATIVE_WAIT or row.after != NATIVE_WAIT
                    or getattr(row.image,"mode",None) != "RGB" or row.image.size != (640,480)):
                return refusal("actor_effect_bracket")
            # Consume each image immediately; no public images, crops, or times.
            crops = tuple(row.image.crop(box).tobytes() for box in REGIONS)
            frames.append(Frame(f.begin,f.end,NATIVE_WAIT,NATIVE_WAIT,crops))
            prior = f.end
            if len(frames) >= 90 and f.end-frames[0].start_ns >= 6_500*MS:
                break
            sleep(.025)
        if verify_lease(endpoint) is not True:
            return refusal("actor_effect_scope")
        take = Take("original",NATIVE_WAIT,REGIONS,tuple(frames))
        return evaluate(take,verify_take=lambda candidate: candidate is take)
    except (OSError, ValueError, TypeError, AttributeError, RuntimeError):
        return refusal("actor_effect_bracket")
