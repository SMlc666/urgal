"""Natural port route from the same live ACKed PC790 to PC1162."""
from opening_a01_env12 import ActionProof, observe_once
from opening_a01_first_actor import EFFECT_STATUS, SUCCESS, observe
import opening_a01_room_ordinary as ordinary
from opening_escape_stable import Unobserved
from opening_letter_x11 import actuate
from opening_port_actor_route import acquire


def observe_after_room(window,projection,owner,checkpoint,*,clock,sleep,grab,phase_changed=None,landmark=None):
    """Called only inside the claimed natural FirstPause's retained role.

    The caller has just completed the exact room handoff and its settled wait.
    No caller-supplied row can substitute for the live preflight below.
    """
    from hosted_port_room_route import RoomProjection,_bracket

    if (type(projection) is not RoomProjection or projection.natural_actor is not True
            or not 0 < projection.natural_room_ack <= projection.previous):
        raise Unobserved("natural_actor_ack")
    owner.check()
    def observed(value):
        if landmark is not None:
            landmark(value) # In-memory diagnostics only.
    observed("pc790")
    # No new actuator. The fresh existing PC790 and PC956 cohorts still
    # bracket pixels, and each eligible transition owns one existing pair.
    def click(approve):
        owner.check()
        return actuate(window,approve,checkpoint)

    def phase(value):
        if phase_changed is not None:
            phase_changed(value)

    def frame():
        return _bracket(window,projection,"ordinary",clock=clock,owner=owner,grab=grab)

    phase("actor_ordinary")
    prefix=ordinary._advance(frame,click,checkpoint,clock=clock,sleep=sleep,diagnose_approval=True)
    if type(prefix) is not dict or prefix!={"status":"OBSERVED","stage":ordinary.SUCCESS}:
        return False
    owner.check()
    observed("pc956")
    scope=object()

    def sample(kind):
        return acquire(window,projection,owner,scope,kind,clock=clock,grab=grab)

    phase("actor_env")
    proof=observe_once(prefix,scope,lambda:sample("env12"),click,checkpoint,clock=clock,sleep=sleep)
    owner.check()
    if type(proof) is not ActionProof or proof.scope is not scope:
        return False
    observed("env12")
    phase("actor_endpoint")
    row=observe(proof,scope,lambda:sample("actor"),click,checkpoint,clock=clock,sleep=sleep,timer_role="port")
    owner.check()
    # No optional effects, recorder handoff, five or terminal gesture. The
    # authored actor validator obtains the continuous exact endpoint itself.
    if type(row) is not dict or row!={"status":"OBSERVED","stage":SUCCESS,"effects":dict(EFFECT_STATUS)}:
        return False
    observed("pc1162")
    return True
