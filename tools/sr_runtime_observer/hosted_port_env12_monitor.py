"""Port-only ENV12 monitor continuation for the live PC956 role.

The caller must launch the normal Player on owned PulseAudio, supply a
fresh private INI derived from the exact authored ZIP and opt in to
SR_OPENING_PORT_ENV12_STATE on its existing room state projection.
"""
import subprocess
import time

from hosted_port_room_route import OwnedScope, RoomProjection
from hosted_story_env12_monitor import prepare_arm
from hosted_title_mix import Refused
from opening_a01_env12 import (PRE_PC, TERMINAL_PC, Sample, Stamp, observe_once)
from opening_a01_room_ordinary import SUCCESS
from opening_env12_audio_audit import QUIET, SIGNAL, UNMAPPED, Verdict
from opening_env12_audio_capture import capture_arm
from opening_env12_audio_profile import Prepared
from opening_escape_stable import Interval, valid
from opening_escape_x11 import record_scope
from opening_first_route import OwnedOpeningWindow
from opening_letter_x11 import actuate

STAGES = {SIGNAL: "OWNED_MONITOR_SIGNAL", QUIET: "OWNED_MONITOR_NEAR_QUIET"}
REFUSAL = {"status":"NOT_RUN", "stage":"port_env12_monitor_unverified"}


def prepare_port_enabled(run):
    """Write only the exact private re-extracted authored SR.ini copy."""
    return prepare_arm(run,"enabled",role="port")


def acquire(window, projection, owner, scope, *, clock=time.monotonic_ns):
    begin = clock()
    owner.check()
    before = projection.read("env12")
    image = (window.grab().convert("RGB")
             if before in (Stamp.PRE_READY, Stamp.FINAL_SELECTED) else None)
    after = projection.read("env12")
    owner.check()
    return Sample(scope, Interval(begin,clock()), before, after, image)


def capture_after_ordinary(obs, fixture, run, process, monitor, prepared,
                           window, projection, owner, prefix):
    if (type(window) is not OwnedOpeningWindow or window.role != "port" or window.depth != 24
            or not window.exact_focus or window.expected_pid != process.pid
            or type(owner) is not OwnedScope or owner.window is not window
            or type(projection) is not RoomProjection or not projection.env12_enabled or projection.previous <= 0
            or projection.path != run/"port"/"letter-state"
            or type(prepared) is not Prepared or prepared.profile.role != "port"
            or prepared.kind != "enabled"
            or prefix != {"status":"OBSERVED","stage":SUCCESS}
            or (run/".seal-enabled").exists() or (run/".seal-enabled").is_symlink()):
        return REFUSAL.copy()

    scope = object()

    def verify():
        if not obs.owned_anchor(process) or process.poll() is not None:
            raise Refused("env_audio_scope")
        record_scope(window)
        owner.check()

    def sample():
        return acquire(window, projection, owner, scope)

    def verify_stage(pc):
        # Use the matching typed projection and receiver before/after. The
        # action primitive separately binds its optical approval and terminal
        # to the real click. This check does not query Pulse or capture again.
        allowed = {PRE_PC:Stamp.PRE_READY, TERMINAL_PC:Stamp.FINAL_SELECTED}
        begin = time.monotonic_ns()
        owner.check()
        before = projection.read("env12")
        after = projection.read("env12")
        owner.check()
        if (pc not in allowed or before is not allowed[pc] or after is not before
                or not valid(Interval(begin,time.monotonic_ns()),55)):
            raise Refused("env_audio_scope")

    def action(active, health, approve_audio):
        if active is not scope:
            raise Refused("env_audio_scope")
        verify()
        proof = observe_once(prefix,scope,sample,lambda approve:actuate(window,approve,health),
                             health,clock=time.monotonic_ns,sleep=time.sleep,approve_audio=approve_audio)
        verify()
        return proof

    try:
        result = capture_arm(obs,fixture,run=run,sandbox=run/"port",monitor=monitor,
                             receiver=process,scope=scope,read=None,prefix=prefix,prepared=prepared,
                             verify_owner=verify,verify_port=verify_stage,take_action=action)
        if (type(result) is not Verdict or result.scope is not scope or result.kind != "enabled"
                or result.profile is not prepared.profile or result.signal not in STAGES):
            return REFUSAL.copy()
        return {"status":"OBSERVED","stage":STAGES[result.signal],"role":"port","clock":UNMAPPED}
    except (OSError,ValueError,TypeError,RuntimeError,subprocess.SubprocessError):
        return REFUSAL.copy()


def capture_port(obs, fixture, run, process, xid, *, nonce, monitor, prepared):
    """Call only after a port_env12_state=True owned role is already running."""
    from hosted_port_room_route import capture_port as room_route

    def continuation(window, projection, owner, prefix):
        return capture_after_ordinary(obs,fixture,run,process,monitor,prepared,
                                      window,projection,owner,prefix)

    row = room_route(obs,run,"port",process,xid,nonce=nonce,through_956=True,
                     after_ordinary=continuation)
    return row if observed(row) else REFUSAL.copy()


def observed(row):
    return (type(row) is dict and set(row) == {"status","stage","role","clock"}
            and (row["status"],row["role"],row["clock"]) == ("OBSERVED","port",UNMAPPED)
            and row["stage"] in STAGES.values())


def published(rc, path, read_report):
    if rc == 2:
        try:
            with path.open("rb") as source:
                row = read_report(source)
            if observed(row):
                return row
        except (OSError,ValueError):
            pass
    return REFUSAL.copy()
