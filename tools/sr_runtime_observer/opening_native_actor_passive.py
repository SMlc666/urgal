"""PC1162 passive crop adapter for a separately qualified desktop role."""
from dataclasses import dataclass

from opening_actor_effects import EFFECTS, Frame, MS, Take, NATIVE_WAIT, WAIT, evaluate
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


def passive(endpoint, sample, verify_lease, checkpoint, *, clock, sleep, role="original", classify_static=False,
            cadence=None, cadence_ready=None, sample_diagnostic=None, lease_diagnostic=None,
            verified_cohort=None):
    """Sample only under a caller-owned uninterrupted original acquisition lease.

    The callback returns Sample for the same role and independently
    verifies its ordinary Normal wait before and after that image. The
    adapter cannot attest a peer, a stage from screenshots, or no input by itself.
    The caller must also verify independent frame liveness before port static credit.
    """
    expected = NATIVE_WAIT if role == "original" else WAIT

    def refusal(reason):
        return {"status":"NOT_RUN", "scope":role, "coverage_credit":"NONE",
                "matrix":"NOT_RUN", "effects":dict.fromkeys(EFFECTS,"NOT_RUN"), "reason":reason}

    def sample_failure(detail):
        if sample_diagnostic is not None:
            sample_diagnostic(detail)
        return refusal("actor_effect_bracket")

    def lease_failure(reason,detail):
        if lease_diagnostic is not None:
            lease_diagnostic(detail)
        return refusal(reason)

    if (role not in ("original","port") or (classify_static and role != "port")
            or type(endpoint) is not Endpoint or endpoint.scope is None
            or not valid(endpoint.interval,55) or not callable(sample) or not callable(verify_lease)
            or (verified_cohort is not None and (role != "original" or not callable(verified_cohort)))):
        return lease_failure("actor_effect_endpoint","port_collect_endpoint")
    try:
        prior = endpoint.interval.end
        now = clock()
        if not 0 <= now-prior <= 80*MS or verify_lease(endpoint) is not True:
            return lease_failure("actor_effect_scope","port_collect_entry_lease")
        ticket = None
        if cadence is not None and callable(cadence_ready):
            from opening_live_actor_cadence import _bind
            ticket = _bind(cadence,endpoint,role,clock)
        frames = []
        deadline = now + 9_000*MS
        while len(frames) < 256 and clock() < deadline:
            checkpoint()
            row = sample()
            if type(row) is not Sample or row.scope is not endpoint.scope:
                return lease_failure("actor_effect_scope","port_collect_sample_scope")
            f = row.interval
            if not valid(f,55):
                return sample_failure("port_sample_width")
            if not 0 <= f.begin-prior <= 80*MS:
                return sample_failure("port_sample_cadence")
            if not 0 <= clock()-f.end <= 80*MS or f.end > deadline:
                return sample_failure("port_sample_delivery_age")
            if row.before != expected or row.after != expected:
                return sample_failure("port_sample_typed_bracket")
            if getattr(row.image,"mode",None) != "RGB" or row.image.size != (640,480):
                return sample_failure("port_sample_frame_shape")
            # Consume each image immediately; no public images, crops, or times.
            crops = tuple(row.image.crop(box).tobytes() for box in REGIONS)
            frames.append(Frame(f.begin,f.end,expected,expected,crops))
            prior = f.end
            if len(frames) >= 90 and f.end-frames[0].start_ns >= 6_500*MS:
                break
            sleep(.025)
        if verify_lease(endpoint) is not True:
            return lease_failure("actor_effect_scope","port_collect_final_lease")
        take = Take(role,expected,REGIONS,tuple(frames))
        if ticket is not None:
            # The Take was minted here after final recorder/scope checks,
            # not by a previous role, an earlier closure or report reader.
            from opening_live_actor_cadence import _verified
            try:
                if cadence_ready() is True:
                    _verified(ticket,endpoint,take,lambda exact: exact is take)
            except (OSError,ValueError,TypeError,RuntimeError,AttributeError):
                pass  # An optional cadence refusal cannot erase presence.
        result = evaluate(take,verify_take=lambda candidate: candidate is take,classify_static=classify_static)
        if verified_cohort is not None and result["status"] in ("OBSERVED","PARTIAL"):
            # Both statuses passed the Take time/shape/typed checks and
            # unchanged controls. Bind identity, not a status supplied by a caller.
            verified_cohort(endpoint,result)
        return result
    except (OSError, ValueError, TypeError, AttributeError, RuntimeError):
        return lease_failure("actor_effect_bracket","port_collect_exception")
