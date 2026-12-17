"""Protected port-only natural Start→PC134 worker, after existing calibration."""
import io
import json
import os
from pathlib import Path
import secrets
import shutil
import stat
from subprocess import SubprocessError

import hosted_opening_port_seed as seed
from hosted_free_play_pair import fresh_game
from opening_escape_stable import Unobserved
from opening_port_natural_pc134 import PortNaturalFirstPause, _FirstPause
from opening_port_natural_start import PortNaturalStart

MODE = "story-port-natural-pc134-virtual"
ROOM_MODE = "story-port-natural-pc790-virtual"
WORKER = "SR_OPENING_PORT_NATURAL_PC134_WORKER"
PROFILE = "a01_port_natural_pc134_nosync_v1"
OBSERVED = "pc134_observed"
ROOM_OBSERVED = "pc790_observed"
ROOM_PROFILE = "a01_port_natural_pc790_nosync_v1"
ACTOR_PROFILE = "a01_port_natural_pc1162_nosync_v1"
ACTOR_OBSERVED = "pc1162_observed"
ACTOR_LANDMARKS = ("pc134","pc790","pc956","env12","pc1162")
ACTOR_PHASES = {
    "actor_ordinary": "actor_ordinary_unverified",
    "actor_env": "actor_env_unverified",
    "actor_endpoint": "actor_endpoint_unverified",
}
NO_LANDMARK = {"worker_not_run","source_unverified","owned_role_unverified",
               "opening_prefix_unverified","pc134_unverified","owned_teardown_unverified",
               "private_cleanup_unverified"}
STAGES = frozenset((
    "worker_not_run","source_unverified","unverified_calibration","owned_role_unverified",
    "opening_prefix_unverified","pc134_unverified","owned_teardown_unverified","private_cleanup_unverified",
))
ROOM_ROUTE_FAILURES = {
    "prefix":"room_prefix_unverified", "last_letter":"room_last_letter_unverified",
    "transition":"room_transition_unverified", "settled_wait":"room_wait_unverified",
}
ROOM_WORKER_FAILURES = frozenset((
    "room_editor_unverified","room_calibration_unverified","room_restore_unverified",
    "room_worker_timeout","room_worker_untrusted_exit","room_worker_report_missing",
    "room_worker_report_invalid","room_worker_report_unavailable",
))
_IO = (OSError,ValueError,RuntimeError,TypeError,KeyError,AttributeError,SubprocessError)


def authorize_outer(env,args,*,room=False):
    seed.require(type(room) is bool and args==[ROOM_MODE if room else MODE],"mode_refused")
    # Exact owner/main/environment + cache restore/NoSync, no input locator,
    # ambient display or probe. This is not the modeled port seed mode.
    seed.verify_scope(env,[seed.MODE])


def authorized_worker(env):
    # The exact nonsecret owner scope is retained by the cache-only parent.
    # An environment marker is never the delivered Start or PC134 receipt.
    return (all(env.get(k)==v for k,v in seed.GITHUB_SCOPE.items())
            and not any(key in env for key in seed.AMBIENT)
            and not any(key.startswith(("URGAL_TEST_","URGAL_SYNTHETIC_")) for key in env)
            and not any(key in env for key in (
                seed.KEY_NAME,*seed.FIXED_OPTIONS,"SR_OPENING_DRIVE_FILE_ID",
                "SR_OPENING_EXPECTED_DRIVE_ID_SHA256","SR_OPENING_REFS_DRIVE_FILE_ID",
                "PULSE_SERVER","PULSE_SINK","PULSE_SOURCE")))


_ROOM_ADMISSION_KEY=object()


class _RoomAdmission:
    __slots__=("key","run","godot","used","actor")

    def __init__(self,run,godot,key,actor):
        self.key,self.run,self.godot,self.used,self.actor=key,run,godot,False,actor


def admit_room(env,run,godot,*,actor=False):
    """Mint only at the already qualified inner worker entry, before calibration."""
    if type(actor) is not bool or not authorized_worker(env):
        raise Unobserved("port_natural_room_scope")
    return _RoomAdmission(run,godot,_ROOM_ADMISSION_KEY,actor)


def valid_room_admission(admission,run,godot):
    return (type(admission) is _RoomAdmission and admission.key is _ROOM_ADMISSION_KEY
            and admission.run is run and admission.godot==godot and admission.used is False)


def result(stage,*,room=False):
    success=ROOM_OBSERVED if room else OBSERVED
    valid_stages=(STAGES | {"pc790_unverified"} | frozenset(ROOM_ROUTE_FAILURES.values())
                  | ROOM_WORKER_FAILURES) if room else STAGES
    if stage != success and stage not in valid_stages:
        raise ValueError("invalid port pause status")
    row={"profile":ROOM_PROFILE if room else PROFILE,"role":"port",
         "status":"OBSERVED" if stage==success else "NOT_RUN",
         "stage":stage,"coverage_credit":"NONE"}
    if stage==success:
        row.update(start_pairs=1,terminal_input="NONE")
    return row


def actor_result(stage,landmarks=()):
    """Only fixed milestones; refuse a receipt incompatible with its stage."""
    count=len(landmarks)
    if tuple(landmarks)!=ACTOR_LANDMARKS[:count]:
        raise ValueError("unordered natural landmarks")
    if stage==ACTOR_OBSERVED:
        allowed=(5,)
    elif stage in ROOM_WORKER_FAILURES or stage in NO_LANDMARK:
        allowed=(0,)
    elif stage=="pc790_unverified":
        allowed=(0,1)
    elif stage in ROOM_ROUTE_FAILURES.values():
        allowed=(1,)
    elif stage==ACTOR_PHASES["actor_ordinary"]:
        allowed=(2,)
    elif stage==ACTOR_PHASES["actor_env"]:
        allowed=(3,)
    elif stage==ACTOR_PHASES["actor_endpoint"]:
        allowed=(4,)
    else:
        raise ValueError("invalid natural actor status")
    if count not in allowed:
        raise ValueError("invalid natural actor landmarks")
    m={"profile":ACTOR_PROFILE,"role":"port",
       "status":"OBSERVED" if stage==ACTOR_OBSERVED else "NOT_RUN",
       "stage":stage,"coverage_credit":"NONE","landmarks":list(landmarks)}
    if stage==ACTOR_OBSERVED:
        m.update(start_pairs=1,terminal_input="NONE")
    return m


def published(rc,path,read_report,*,room=False):
    if type(rc) is not int or rc!=2:
        return None
    try:
        with path.open("rb") as stream:
            row=read_report(stream)
        return _published_row(row,room=room)
    except _IO:
        pass
    return None


def _published_row(row,*,room):
    if type(row) is not dict or type(row.get("stage")) is not str:
        return None
    checked=result(row["stage"],room=room)
    if row==checked and ("start_pairs" not in row or type(row["start_pairs"]) is int):
        return checked
    return None


def room_worker_result(rc,path,read_report,*,limit,actor=False):
    """Fixed room-only exit/receipt classification; never reads stderr."""
    fail=actor_result if actor else lambda reason: result(reason,room=True)
    if type(rc) is not int or rc!=2:
        return fail("room_worker_timeout" if type(rc) is int and rc==124 else "room_worker_untrusted_exit")
    try:
        flags=os.O_RDONLY | os.O_CLOEXEC | os.O_NOFOLLOW | os.O_NONBLOCK
        with os.fdopen(os.open(path,flags),"rb") as report:
            before=os.fstat(report.fileno())
            if (not stat.S_ISREG(before.st_mode) or before.st_uid!=os.geteuid()
                    or stat.S_IMODE(before.st_mode)!=0o600 or before.st_nlink!=1):
                return fail("room_worker_report_invalid")
            if before.st_size==0:
                return fail("room_worker_report_missing")
            if not 0 < before.st_size <= limit:
                return fail("room_worker_report_invalid")
            raw=report.read(limit+1)
            after=os.fstat(report.fileno())
            if (len(raw)!=before.st_size or before.st_size!=after.st_size
                    or (before.st_mtime_ns,before.st_ctime_ns)!=(after.st_mtime_ns,after.st_ctime_ns)):
                return fail("room_worker_report_invalid")
    except FileNotFoundError:
        return fail("room_worker_report_missing")
    except OSError:
        return fail("room_worker_report_unavailable")
    try:
        row=read_report(io.BytesIO(raw))
        # Compatibility for the existing worker's own startup/calibration/
        # restore envelopes. Only phase is disclosed, and no success is possible.
        if row=={"status":"NOT_RUN","first":"driver_startup"}:
            return fail("room_editor_unverified")
        if (type(row) is dict and set(row)=={"status","first","opening_phase"}
                and row["status"]=="NOT_RUN" and type(row["first"]) is str):
            if row["opening_phase"]=="CALIBRATION":
                from native_opening_calibration import TERMINALS as CAL_TERMINALS
                from wine_virtual_desktop import TERMINALS as VIRTUAL_TERMINALS
                if row["first"] in set(CAL_TERMINALS) | set(VIRTUAL_TERMINALS) | {
                        "driver_startup","opening_stage_failed","native_wait_invalid",
                        "opening_child_timeout","opening_child_signalled",
                        "native_calibration_start_hover_unverified"}:
                    return fail("room_calibration_unverified")
            if (row["opening_phase"]=="RESTORE_AFTER_CALIBRATION"
                    and row["first"] in {"opening_stage_failed","source_diagnostic_nosync_ini_unverified"}):
                return fail("room_restore_unverified")
        if actor:
            if (type(row) is not dict or type(row.get("stage")) is not str
                    or type(row.get("landmarks")) is not list
                    or len(row["landmarks"])>len(ACTOR_LANDMARKS)
                    or any(type(x) is not str for x in row["landmarks"])):
                return fail("room_worker_report_invalid")
            checked=actor_result(row["stage"],row["landmarks"])
            if row!=checked or ("start_pairs" in row and type(row["start_pairs"]) is not int):
                return fail("room_worker_report_invalid")
        else:
            checked=_published_row(row,room=True)
        if checked is not None and checked["stage"] not in ROOM_WORKER_FAILURES:
            return checked
    except _IO:
        pass
    return fail("room_worker_report_invalid")


def _private(path, *, dir=True):
    node=path.lstat()
    return (path.is_absolute() and path.resolve(strict=True)==path
            and (stat.S_ISDIR(node.st_mode) if dir else
                 stat.S_ISREG(node.st_mode) and node.st_nlink==1)
            and node.st_uid==os.geteuid()
            and stat.S_IMODE(node.st_mode)==(0o700 if dir else 0o600))


def _no_seal(run):
    if os.path.lexists(run/".seal-enabled"):
        raise Unobserved("port_natural_no_export")


def _source(h,run,game):
    _no_seal(run)
    if (game!=run/"game" or not all(_private(p) for p in (run,game,run/"pair",run/"pair"/"refs"))
            or not all(_private(run/"pair"/"refs"/(name+".png"),dir=False) for name in ("title","pause"))
            or not _private(game/"SR.exe",dir=False)
            or any(os.path.lexists(p) for p in (run/"port",run/"pair"/"opening"))):
        raise Unobserved("port_natural_source")
    h.check_game(game) # DFM data pin only. This worker does not execute the original.
    fresh_game(game,h.diagnostic_nosync_ini)


def _wipe_port_frames(run):
    # Only the new same-attempt local port capture, never the calibration
    # directory or a user path. No archive or public report can contain it.
    pair,opening=run/"pair",run/"pair"/"opening"
    if os.path.lexists(opening):
        if not (_private(run) and _private(pair) and _private(opening)
                and all(p.name=="port" for p in opening.iterdir())):
            raise Unobserved("port_natural_cleanup")
        path=opening/"port"
        if os.path.lexists(path):
            if not _private(path):
                raise Unobserved("port_natural_cleanup")
            shutil.rmtree(path)
        opening.rmdir()


def capture(h,obs,run,godot,game,common,report):
    """Called only by capture_roles after its real calibration + exact restore."""
    return _capture(h,obs,run,godot,game,common,report,to_room=False)


def capture_room(h,obs,run,godot,game,common,report,*,admission=None):
    """Separate worker entry; no ordinary callback or report can invoke it.

    The caller retains exact owner/main, cache-only NoSync and private
    native reference calibration admission before entering it.
    """
    # owned_role deliberately scrubs the host environment for calibration.
    # Do not restore those variables or allow ambient state to mint authority.
    if not valid_room_admission(admission,run,godot):
        raise Unobserved("port_natural_room_scope")
    admission.used=True
    return _capture(h,obs,run,godot,game,common,report,to_room=True,
                    **({"actor":True} if admission.actor else {}))


def _capture(h,obs,run,godot,game,common,report,*,to_room,actor=False):
    checkpoint=obs.STOP.checkpoint
    landmarks=[]

    def mark(value):
        if len(landmarks)>=len(ACTOR_LANDMARKS) or value!=ACTOR_LANDMARKS[len(landmarks)]:
            raise Unobserved("natural_actor_landmarks")
        landmarks.append(value)

    def finish(stage):
        checkpoint()
        if os.path.lexists(run/".seal-enabled"):
            stage="private_cleanup_unverified"
        h.reset_report(report)
        if actor:
            evidence=() if stage in NO_LANDMARK else landmarks
            row=actor_result(stage,evidence)
        else:
            row=result(stage,room=to_room)
        report.write(json.dumps(row,allow_nan=False).encode("ascii"))
        return 2 # Scoped observation only. Never an ORIGINAL_PAIR pass.

    try:
        _source(h,run,game)
    except _IO:
        return finish("source_unverified")
    if h.matrix_drain_adopted_children()!="confirmed" or not h.matrix_has_no_children():
        return finish("owned_teardown_unverified")

    nonce=secrets.token_hex(16)
    display_live=None
    process=None
    exited_body=False
    stage="owned_role_unverified"

    def bind_display(live):
        nonlocal display_live
        if display_live is not None or not callable(live) or live() is not True:
            raise Unobserved("port_natural_display")
        display_live=live

    def step():
        _no_seal(run)
        checkpoint()

    def route_phase(phase):
        nonlocal stage
        stage=(ROOM_ROUTE_FAILURES | ACTOR_PHASES)[phase] if actor else ROOM_ROUTE_FAILURES[phase]

    def observe_role():
        nonlocal process,exited_body,stage
        with h.owned_role(obs,run,"port","port",godot,game,common,
                          letter_state=True,clear_pair_nonce=nonce,port_room_state=True,
                          port_prefix_lease=bind_display,
                          **({"port_actor_state":True,"port_natural_actor_state":True} if actor else {})) as (process,xid):
            step()
            if display_live is None or display_live() is not True:
                raise Unobserved("port_natural_display")
            scope=dict(os.environ,SR_OPENING_WINDOW=str(xid),SR_OPENING_OWNER_PID=str(process.pid),
                       SR_OPENING_PORT_PROJECT=str(h.ROOT),SR_OPENING_VIRTUAL_PAIR="1")
            epoch=object()
            binding=(scope["DISPLAY"],int(str(xid),0),process.pid,scope["XAUTHORITY"])
            def role(window):
                step()
                if (display_live() is True and process.poll() is None and obs.owned_anchor(process)
                        and Path(f"/proc/{process.pid}/exe").resolve(strict=True)==Path(godot).resolve(strict=True)
                        and (window.display,window.xid,window.expected_pid,window.env.get("XAUTHORITY"))==binding):
                    return epoch
                return None

            hook=PortNaturalStart(epoch,role,checkpoint=step)
            first=PortNaturalFirstPause(hook,run,nonce,
                                        **({"retain_room":True} if to_room else {}),
                                        **({"natural_actor":True} if actor else {}))
            stage="opening_prefix_unverified"
            start=hook.capture_opening(run/"pair",scope) # Same process, not the legacy capture child.
            stage="pc134_unverified"
            pause=first.observe(start,step)             # Passive: no PC134 click.
            if (type(pause) is not _FirstPause or pause.window is not start.window
                    or role(pause.window) is not epoch):
                raise Unobserved("port_natural_pause")
            if to_room:
                stage="pc790_unverified"
                if actor:
                    continued=first.continue_to_actor(pause,step,phase_changed=route_phase,landmark=mark)
                    if continued is not True or tuple(landmarks)!=ACTOR_LANDMARKS:
                        raise Unobserved("port_natural_actor")
                    if role(pause.window) is not epoch:
                        stage="owned_role_unverified"
                        raise Unobserved("port_natural_actor")
                    stage=ACTOR_OBSERVED
                else:
                    if first.continue_to_room(pause,step,phase_changed=route_phase) is not True or role(pause.window) is not epoch:
                        raise Unobserved("port_natural_room")
                    stage=ROOM_OBSERVED
            else:
                stage=OBSERVED
            exited_body=True

    try:
        observe_role()
        if (display_live is None or display_live() is not False or process is None or process.poll() is None):
            stage="owned_teardown_unverified"
    except Exception as exc:
        if not to_room and not isinstance(exc,_IO):
            raise
        if exited_body or (to_room and process is not None and (
                process.poll() is None or display_live is None or display_live() is not False)):
            stage="owned_teardown_unverified"
    finally:
        # Preserve the actual first refusal unless teardown itself is
        # unverified; no private frames may survive a successful receipt.
        if h.matrix_drain_adopted_children()!="confirmed" or not h.matrix_has_no_children():
            stage="owned_teardown_unverified"
        try:
            _wipe_port_frames(run)
        except _IO:
            stage="private_cleanup_unverified"
    return finish(stage)
