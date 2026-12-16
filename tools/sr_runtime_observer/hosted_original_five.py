"""Protected original-only host shim. No new receiver, assets or exported media."""
import json
import os
import sys
from subprocess import SubprocessError
from tempfile import TemporaryFile

from hosted_original_five_rehearsal import Attempt, PLAN_LIMIT, vetted_plan
from opening_first_route import VirtualOpeningWindow
from opening_a01_original_five_diagnostic import admitted, fixed

MODE = "story-original-five-virtual"
PROFILE = "a01_original_five_nosync_v1"
NOT_RUN = frozenset(("worker_not_run", "plan_unverified", "owned_role_unverified",
                     "opening_prefix_unverified", "five_edges_unverified", "owned_teardown_unverified"))
_IO = (OSError, ValueError, RuntimeError, TypeError, AttributeError, SubprocessError)


def authorized_ci(env):
    owner = env.get("GITHUB_REPOSITORY_OWNER")
    return (env.get("GITHUB_REPOSITORY") == "SMlc666/urgal" and env.get("GITHUB_REF") == "refs/heads/main"
            and owner == "SMlc666" and owner == env.get("GITHUB_ACTOR") == env.get("GITHUB_TRIGGERING_ACTOR")
            and env.get("GITHUB_EVENT_NAME") == "workflow_dispatch")


def result(stage, diagnostic=None):
    if stage not in NOT_RUN and stage != "five_edges_observed":
        raise ValueError("invalid original five status")
    observed = stage == "five_edges_observed"
    if diagnostic is not None:
        diagnostic = admitted(diagnostic)
        if stage != "five_edges_unverified" or diagnostic is None:
            raise ValueError("invalid original five diagnostic")
    return {"profile":PROFILE,"role":"original","status":"OBSERVED" if observed else "NOT_RUN",
            "stage":stage,"coverage_credit":"NONE",**({"verified_pairs":5} if observed else {}),
            **({"diagnostic":diagnostic} if diagnostic is not None else {})}


def published(rc, path, read_report):
    if type(rc) is not int or rc != 2:
        return None
    try:
        with path.open("rb") as fp:
            row = read_report(fp)
        if type(row) is not dict or type(row.get("stage")) is not str:
            return None
        receipt = result(row["stage"],row.get("diagnostic"))
        if row == receipt and ("verified_pairs" not in row or type(row["verified_pairs"]) is int):
            return receipt
    except (OSError, ValueError, RecursionError, TypeError, KeyError, AttributeError):
        pass
    return None


def planner_output(h, obs, run, godot, game):
    scope = run/"original-five-planner"
    scope.mkdir(mode=0o700)
    env = h.env_for(scope)  # no DISPLAY, AUDIO server or Wine caller values
    command = [godot,"--headless","--audio-driver","Dummy","--path",str(h.ROOT),"--script",
               "res://tools/sr_runtime_observer/inventory_sr01_checkpoints.gd","--",
               str(game/"Script.pak"),"--a01-ordinary-batch-detail"]
    with TemporaryFile(dir=scope) as fp:
        rc = h.private_child(obs,command,env,25,stdout=fp)
        fp.seek(0)
        payload = fp.read(PLAN_LIMIT+1)
    vetted_plan(rc,payload)
    return rc,payload


def capture(h, obs, run, godot, game, common, report):
    """Call only after the protected calibration leg and final reviewed restore."""
    checkpoint = obs.STOP.checkpoint

    def finish(stage, diagnostic=None):
        checkpoint()
        h.reset_report(report)
        report.write(json.dumps(result(stage,diagnostic),allow_nan=False).encode("ascii"))
        return 2

    try:
        plan_rc, payload = planner_output(h,obs,run,godot,game)
    except _IO:
        return finish("plan_unverified")

    ready = None
    disposed = False
    attempt = row = None
    stage = "owned_role_unverified"
    body_complete = False

    def lease(live):
        nonlocal ready
        if ready is not None or not callable(live) or live() is not True:
            raise ValueError("unexpected display lease")
        ready = live

    def live():
        return ready is not None and ready() is True

    try:
        with h.owned_role(obs,run,"original","original",godot,game,common,
                          virtual=True,private_display_lease=lease) as (process,xid):
            try:
                if live() is not True:
                    raise ValueError("expected owned display")
                window = VirtualOpeningWindow(os.environ["DISPLAY"],int(xid),16,"original",process.pid)
                import native_opening_calibration as cal
                with cal.owned_wait(process.pid,game/"SR.exe") as vm_wait:
                    if vm_wait is None:
                        raise ValueError("native original opening unavailable")
                root,parent = window.desktop_binding
                env = dict(os.environ, SR_OPENING_WINDOW=str(xid), SR_OPENING_OWNER_PID=str(process.pid),
                           SR_OPENING_VIRTUAL_PAIR="1", SR_OPENING_VIRTUAL_ROOT=str(root),
                           SR_OPENING_VIRTUAL_PARENT=str(parent))
                stage = "opening_prefix_unverified"
                h.reset_report(report)
                rc = h.private_child(obs,[sys.executable,"-B",str(h.DRIVER),"capture","original"],
                                     env,70,stdout=report)
                if h.role_receipt(report,rc,"ORIGINAL_CAPTURE",capture_side="original") == 0:
                    stage = "five_edges_unverified"
                    attempt = Attempt(process,window,plan_rc,payload,fixture_live=live,disposed=lambda:disposed)
                    row = attempt.capture(obs,run,game)
            except (*_IO, KeyError):
                pass
            body_complete = True
        # Reusing a live fixture or bypassing its revoke cannot credit a result.
        disposed = ready is not None and ready() is False
    except _IO:
        return finish("owned_teardown_unverified" if body_complete else "owned_role_unverified")
    if not disposed:
        return finish("owned_teardown_unverified" if ready is not None else "owned_role_unverified")
    if stage != "five_edges_unverified":
        return finish(stage)
    if attempt is None:
        return finish(stage,fixed("arm_scope"))
    if attempt.after_teardown(row,checkpoint):
        return finish("five_edges_observed")
    return finish(stage,attempt.diagnostic(row))
