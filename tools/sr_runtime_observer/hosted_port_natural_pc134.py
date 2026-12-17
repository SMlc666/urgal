"""Protected port-only natural Start→PC134 worker, after existing calibration."""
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
STAGES = frozenset((
    "worker_not_run","source_unverified","unverified_calibration","owned_role_unverified",
    "opening_prefix_unverified","pc134_unverified","owned_teardown_unverified","private_cleanup_unverified",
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


def result(stage,*,room=False):
    success=ROOM_OBSERVED if room else OBSERVED
    valid_stages=STAGES | {"pc790_unverified"} if room else STAGES
    if stage != success and stage not in valid_stages:
        raise ValueError("invalid port pause status")
    row={"profile":ROOM_PROFILE if room else PROFILE,"role":"port",
         "status":"OBSERVED" if stage==success else "NOT_RUN",
         "stage":stage,"coverage_credit":"NONE"}
    if stage==success:
        row.update(start_pairs=1,terminal_input="NONE")
    return row


def published(rc,path,read_report,*,room=False):
    if type(rc) is not int or rc!=2:
        return None
    try:
        with path.open("rb") as stream:
            row=read_report(stream)
        if type(row) is not dict or type(row.get("stage")) is not str:
            return None
        checked=result(row["stage"],room=room)
        if row==checked and ("start_pairs" not in row or type(row["start_pairs"]) is int):
            return checked
    except _IO:
        pass
    return None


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


def capture_room(h,obs,run,godot,game,common,report):
    """Separate worker entry; no ordinary callback or report can invoke it.

    The caller retains exact owner/main, cache-only NoSync and private
    native reference calibration admission before entering it.
    """
    if not authorized_worker(os.environ):
        raise Unobserved("port_natural_room_scope")
    return _capture(h,obs,run,godot,game,common,report,to_room=True)


def _capture(h,obs,run,godot,game,common,report,*,to_room):
    checkpoint=obs.STOP.checkpoint

    def finish(stage):
        checkpoint()
        if os.path.lexists(run/".seal-enabled"):
            stage="private_cleanup_unverified"
        h.reset_report(report)
        report.write(json.dumps(result(stage,room=to_room),allow_nan=False).encode("ascii"))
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

    def observe_role():
        nonlocal process,exited_body,stage
        with h.owned_role(obs,run,"port","port",godot,game,common,
                          letter_state=True,clear_pair_nonce=nonce,port_room_state=True,
                          port_prefix_lease=bind_display) as (process,xid):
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
                                        **({"retain_room":True} if to_room else {}))
            stage="opening_prefix_unverified"
            start=hook.capture_opening(run/"pair",scope) # Same process, not the legacy capture child.
            stage="pc134_unverified"
            pause=first.observe(start,step)             # Passive: no PC134 click.
            if (type(pause) is not _FirstPause or pause.window is not start.window
                    or role(pause.window) is not epoch):
                raise Unobserved("port_natural_pause")
            if to_room:
                stage="pc790_unverified"
                if first.continue_to_room(pause,step) is not True or role(pause.window) is not epoch:
                    raise Unobserved("port_natural_room")
                stage=ROOM_OBSERVED
            else:
                stage=OBSERVED
            exited_body=True

    try:
        observe_role()
        if (display_live is None or display_live() is not False or process is None or process.poll() is None):
            stage="owned_teardown_unverified"
    except _IO:
        if exited_body:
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
