"""Protected one-edge graphical port check; no original role or data export."""
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

import hosted_opening_port_seed as seed
from hosted_opening import ROOT, matrix_drain_adopted_children, matrix_has_no_children, private_child

MODE = "story-port-first-edge-graphical-virtual"
FIXTURE = ROOT/"tools/sr_runtime_observer/check_a01_first_live_graphical.py"
SUCCESS = b"PORT_A01_FIRST_LIVE=OBSERVED PRESEED=MODELED ROLE=port EDGE=one ORIGINAL=NOT_RUN\n"
ROW = re.compile(rb"PORT_A01_FIRST_LIVE=NOT_RUN stage=([a-z_]{2,75})\n")
STAGES = seed.STAGES | frozenset(("owned_children_unverified","editor_bootstrap_unverified",
                                 "first_edge_unverified","private_display_unverified","live_role_unverified",
                                 "input_or_transport_unverified","seed_or_target_unverified"))


def verify_scope(env, args):
    seed.require(args==[MODE],"mode_refused")
    # Reuse the old seed's exact owner/main/cache-only/NoSync and no
    # locator checks. Here the caller's actual mode was bound above.
    seed.verify_scope(env,[seed.MODE])
    seed.require(not any(k.startswith("URGAL_TEST_FIRST_PIPE_") for k in env),"extra_scope_refused")


def verified_result(rc, report):
    if type(rc) is not int or type(report) is not bytes or len(report)>160:
        return "first_edge_unverified"
    if rc==0 and report==SUCCESS:
        return "one_edge_observed"
    row = ROW.fullmatch(report) if rc==2 else None
    if row is None:
        return "first_edge_unverified"
    tag = row[1]
    if tag in {b"fixture_x_start",b"fixture_x_owner",b"fixture_x_display_occupied",b"fixture_x_empty_cookie"}:
        return "private_display_unverified"
    if tag in {b"live_setup_owner",b"live_setup_window",b"live_setup_server",b"port_live_owner",b"port_live_scope",
               b"port_first_owner",b"batch_trace_fixture",b"batch_trace_receiver"}:
        return "live_role_unverified"
    if tag in {b"port_live_hold_stale",b"port_live_down_stale",b"port_first_delivery",b"port_first_trace",
               b"port_live_child_finish",b"port_first_retire",b"wire_live_binding",b"wire_live_generation",
               b"batch_trace_not_ready",b"batch_trace_unexpected",b"batch_trace_end"}:
        return "input_or_transport_unverified"
    if tag in {b"port_live_seed",b"port_live_seed_cohort",b"port_live_torn",b"port_live_target",
               b"port_live_target_unobserved",b"port_first_pending",b"port_first_target_optics"}:
        return "seed_or_target_unverified"
    return "first_edge_unverified"


def run_owned(run, game, godot, obs):
    # Authenticate disposal independently from a successful marker. The
    # child fixture supervises its own Godot + Xvfb and asset-only planner;
    # this worker is also a subreaper for any orphan after child teardown.
    obs.enable_subreaper()
    if not matrix_has_no_children():
        return "owned_children_unverified"
    env = seed.private_env(run)
    editor = [str(godot),"--headless","--audio-driver","Dummy","--path",str(ROOT),"--editor","--import"]
    argv = ["/bin/sh","-c",'exec "$@" 2>&1',"port-first-edge-graphical",sys.executable,"-B",str(FIXTURE),
            "--godot",str(godot),"--game",str(game),"--xvfb","/usr/bin/Xvfb"]
    with seed.handle_cancel(obs), tempfile.TemporaryFile(dir=run) as report:
        try:
            status = private_child(obs,editor,env,80)
        finally:
            editor_clean = matrix_drain_adopted_children()
        if editor_clean!="confirmed":
            return "owned_children_unverified"
        if type(status) is not int or status!=0:
            return "editor_bootstrap_unverified"
        obs.STOP.checkpoint()
        try:
            rc = private_child(obs,argv,env,190,stdout=report)
        finally:
            clean = matrix_drain_adopted_children()
        if clean!="confirmed":
            return "owned_children_unverified"
        obs.STOP.checkpoint()
        report.seek(0)
        return verified_result(rc,report.read(161))


def run(env, args):
    verify_scope(env,args)
    path = env.pop("GODOT_BIN","")
    temp = Path(env["RUNNER_TEMP"]).resolve(strict=True)
    seed.require(temp.is_dir() and not temp.is_relative_to(ROOT),"private_temp_refused")
    godot = temp/"yzk2godot-godot-4.7"/seed.GODOT_NAME
    seed.require(path==str(godot) and godot.resolve(strict=True)==godot and godot.is_file()
                 and os.access(godot,os.X_OK),"pinned_godot_unverified")
    os.umask(0o077)
    sys.path.insert(0,str(ROOT/"tools/hosted_synthetic"))
    import observe as obs
    with tempfile.TemporaryDirectory(prefix="urgal-port-first-edge-",dir=temp) as folder:
        root = Path(folder)
        game = seed.prepare(temp,root,env)
        result = run_owned(root,game,godot,obs)
    # No claim can escape if private directory disposal raised.
    return result


def main():
    try:
        stage = run(os.environ,sys.argv[1:])
    except seed.Refused as exc:
        stage = str(exc) if str(exc) in STAGES else "source_or_cleanup_unverified"
    except (OSError,KeyError,ValueError,RuntimeError,TypeError,subprocess.SubprocessError):
        stage = "source_or_cleanup_unverified"
    success = stage=="one_edge_observed"
    print("OPENING_STORY_PORT_FIRST_EDGE="+("OBSERVED" if success else "NOT_RUN")
          +" STAGE="+stage+(" PRESEED=MODELED POST_SEED_GRAPHICAL=OBSERVED" if success
                            else " PRESEED=NOT_RUN POST_SEED_GRAPHICAL=NOT_RUN")
          +" ORIGINAL_PAIR=NOT_RUN",flush=True)
    return 0 if success else 2


if __name__=="__main__":
    raise SystemExit(main())
