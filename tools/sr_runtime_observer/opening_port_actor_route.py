"""Source-scoped A01 port actor continuation, existing projection and X11 role only."""
from dataclasses import dataclass
import re
import subprocess
import time

import opening_a01_env12 as env
import opening_a01_first_actor as actor
from opening_a01_room_ordinary import SUCCESS
from opening_escape_stable import Interval, Unobserved
from opening_escape_x11 import record_scope
from opening_first_route import OwnedOpeningWindow
from opening_letter_x11 import actuate


@dataclass(frozen=True)
class PortTimer:
    # Private logical port TIMER countdown, not an original-native read.
    remaining: int


def decode(payload, phase):
    if phase == "env12":
        return {b"actor env pre":env.Stamp.PRE_READY, b"actor env timer":env.Stamp.TIMER_SELECTED,
                b"actor env final":env.Stamp.FINAL_SELECTED}.get(payload)
    if phase != "actor":
        return None
    if payload == b"actor env final":
        return actor.WAITS[0]
    wait = re.fullmatch(rb"actor wait ([0-9]{3,4})",payload)
    if wait:
        pc=int(wait[1])
        return pc if pc in actor.WAITS[1:] else None
    timer = re.fullmatch(rb"actor timer (0|[1-9][0-9]?)",payload)
    if timer:
        count=int(timer[1])
        return PortTimer(count) if count <= 45 else None
    return None


def acquire(window, projection, owner, scope, phase, *, clock, grab=None):
    lo=clock()
    owner.check()
    before=projection.read(phase)
    visible = (before in (env.Stamp.PRE_READY,env.Stamp.FINAL_SELECTED) if phase=="env12"
               else type(before) is int and before in actor.WAITS)
    image=(window.grab() if grab is None else grab()).convert("RGB") if visible else None
    after=projection.read(phase)
    owner.check()
    return env.Sample(scope,Interval(lo,clock()),before,after,image)


def capture_after_ordinary(obs, run, process, window, projection, owner, prefix, *, passive=None, tail=None, cadence=None):
    """Stay on the same already-owned port role from PC956 to PC1162."""
    if cadence is not None:
        if tail is not None or passive is not None:
            raise ValueError("colon cadence requires the fixed port passive callback without actor tail")
        from opening_port_actor_passive import capture_motion
        passive=capture_motion
    from hosted_port_room_route import RoomProjection, OwnedScope
    if (type(window) is not OwnedOpeningWindow or window.role != "port" or window.depth != 24
            or not window.exact_focus or window.expected_pid != process.pid
            or type(owner) is not OwnedScope or owner.window is not window
            or type(projection) is not RoomProjection or not projection.actor_motion
            or not projection.env12_enabled or projection.previous <= 0
            or projection.path != run/"port"/"letter-state" or
            prefix != {"status":"OBSERVED","stage":SUCCESS}
            or (passive is not None and not callable(passive))
            or ((tail is not None) != projection.actor_tail)
            or (tail is not None and (not callable(tail) or passive is None))
            or (run/".seal-enabled").exists() or (run/".seal-enabled").is_symlink()):
        return {"status":"NOT_RUN","stage":"port_actor_scope"}
    checkpoint, clock, sleep=obs.STOP.checkpoint,time.monotonic_ns,time.sleep
    scope=object()

    def verify_process():
        if not obs.owned_anchor(process) or process.poll() is not None:
            raise Unobserved("port_actor_scope")

    def verify():
        verify_process()
        record_scope(window)
        owner.check()

    def sample(phase):
        return acquire(window,projection,owner,scope,phase,clock=clock)

    def click(approve):
        return actuate(window,approve,checkpoint)

    def observed_terminal(terminal):
        options = {}
        if tail is not None:
            options["after_close"] = lambda closed:tail(closed,checkpoint,verify_process)
            note = getattr(tail,"note_passive",None)
            if note is not None:
                options["tail_diagnostic"] = note
        if cadence is not None:
            options["cadence"] = cadence
        return ({"status":"NOT_RUN","stage":"port_actor_motion_awaits_qualified_capture"}
                if passive is None else passive(window,projection,owner,scope,terminal,checkpoint,verify,**options))

    try:
        verify()
        proof=env.observe_once(prefix,scope,lambda:sample("env12"),click,checkpoint,clock=clock,sleep=sleep)
        return actor.observe(proof,scope,lambda:sample("actor"),click,checkpoint,clock=clock,sleep=sleep,
                             passive_effects=observed_terminal,timer_role="port")
    except (OSError,ValueError,RuntimeError,TypeError,subprocess.SubprocessError) as err:
        code=str(err) if isinstance(err,Unobserved) and str(err) in env.FAILURES | actor.FAILURES else "port_actor_scope"
        return {"status":"NOT_RUN","stage":code}


def capture_port(obs, run, process, xid, *, nonce, passive=None, tail=None, cadence=None):
    """Call only from an already launched explicit actor-projection port role."""
    if cadence is not None and (tail is not None or passive is not None):
        raise ValueError("colon cadence requires the fixed port passive callback without actor tail")
    from hosted_port_room_route import capture_port as room_route
    def continuation(window, projection, owner, prefix):
        return capture_after_ordinary(obs,run,process,window,projection,owner,prefix,passive=passive,
                                      **({"tail":tail} if tail is not None else {}),
                                      **({"cadence":cadence} if cadence is not None else {}))
    row=room_route(obs,run,"port",process,xid,nonce=nonce,through_956=True,
                   after_ordinary=continuation,actor_motion=True,
                   **({"actor_tail":True} if tail is not None else {}))
    if cadence is not None:
        from opening_live_actor_cadence import _route
        _route(cadence,row)
    return row
