"""Protected, bounded port-only five-edge graphical fixture."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

import hosted_opening_port_seed as seed
from opening_a01_port_five_diagnostic import MAX_REPORT, Detail, fixed, parse
from hosted_opening import ROOT, matrix_drain_adopted_children, matrix_has_no_children, private_child

MODE = "story-port-five-graphical-virtual"
FIXTURE = ROOT/"tools/sr_runtime_observer/check_a01_five_live_graphical.py"
SUCCESS = b"PORT_A01_FIVE_LIVE=OBSERVED PRESEED=MODELED ROLE=port PAIRS=5 TERMINAL_INPUT=NONE ORIGINAL=NOT_RUN\n"
STAGES = seed.STAGES | frozenset(("owned_children_unverified","editor_bootstrap_unverified",
                                 "five_edges_unverified","private_display_unverified","live_role_unverified",
                                 "input_or_transport_unverified","seed_or_target_unverified",
                                 "terminal_or_retirement_unverified","app_route_refused"))


def verify_scope(env, args):
    seed.require(args==[MODE],"mode_refused")
    # Reuse the old seed's exact owner/main/cache-only/NoSync and no
    # locator checks. Here the caller's actual mode was bound above.
    seed.verify_scope(env,[seed.MODE])
    # This role does not accept a native/original, unrelated readback,
    # fallback, or injected test fixture even if a valid cache is present.
    private_prefix = ("URGAL_TEST_","URGAL_SYNTH_","SR_PRIVATE_","SR_NATIVE_","SR_SEED_PART_","WINE")
    seed.require(not any(k.startswith(private_prefix) for k in env),"extra_scope_refused")


def verified_result(rc, report):
    if type(rc) is not int or type(report) is not bytes or len(report)>MAX_REPORT:
        return "five_edges_unverified"
    if rc==0 and report==SUCCESS:
        return "five_edges_observed"
    row = parse(report) if rc==2 else None
    if row is None:
        return "five_edges_unverified"
    tag,detail = row
    stage = stage_for(tag)
    return (stage,detail) if detail is not None else stage


def stage_for(tag):
    tag = tag.encode("ascii")
    if tag in {b"fixture_x_start",b"fixture_x_owner",b"fixture_x_display_occupied",b"fixture_x_empty_cookie"}:
        return "private_display_unverified"
    if tag in {b"live_setup_owner",b"live_setup_window",b"port_batch_setup_scope",b"port_batch_setup_server",
               b"port_batch_owner",b"port_batch_role",b"batch_trace_fixture",b"batch_trace_receiver"}:
        return "live_role_unverified"
    if tag in {b"port_batch_hold_stale",b"port_batch_pair",b"port_batch_tape",b"port_batch_arm_echo",
               b"port_batch_order",b"port_batch_channel",b"port_batch_marker_identity",
               b"batch_trace_not_ready",b"batch_trace_unexpected",b"batch_trace_end",b"batch_trace_late",
               b"batch_trace_order",b"batch_trace_tick_barrier_unobserved",b"batch_trace_tick_barrier_dispatch",
               b"batch_trace_tick_barrier_early_delivery",b"batch_trace_tick_barrier_stale_delivery"}:
        return "input_or_transport_unverified"
    if tag in {b"port_batch_source",b"port_batch_source_changed",b"port_batch_pending",b"port_batch_target",
               b"port_batch_target_lost",b"port_batch_target_unobserved",b"port_batch_target_packet",
               b"port_batch_settled_echo",b"port_live_torn",b"port_live_drawable"}:
        return "seed_or_target_unverified"
    if tag in {b"port_batch_retirement",b"port_batch_owned_cleanup",b"port_batch_process_exit",
               b"port_batch_process_tail",b"port_batch_ledger"}:
        return "terminal_or_retirement_unverified"
    if tag == b"port_batch_app_refused":
        return "app_route_refused"
    return "five_edges_unverified"


def run_owned(run, game, godot, obs):
    # Authenticate disposal independently from a successful marker. The
    # child fixture supervises its own Godot + Xvfb and asset-only planner;
    # this worker is also a subreaper for any orphan after child teardown.
    obs.enable_subreaper()
    if not matrix_has_no_children():
        return "owned_children_unverified"
    env = seed.private_env(run)
    editor = [str(godot),"--headless","--audio-driver","Dummy","--path",str(ROOT),"--editor","--import"]
    argv = ["/bin/sh","-c",'exec "$@" 2>&1',"port-five-graphical",sys.executable,"-B",str(FIXTURE),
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
            rc = private_child(obs,argv,env,240,stdout=report)
        finally:
            clean = matrix_drain_adopted_children()
        if clean!="confirmed":
            return "owned_children_unverified"
        obs.STOP.checkpoint()
        report.seek(0)
        return verified_result(rc,report.read(MAX_REPORT+1))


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
    with tempfile.TemporaryDirectory(prefix="urgal-port-five-",dir=temp) as folder:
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
    detail = None
    if type(stage) is tuple:
        band, row = stage
        if (type(row) is Detail and fixed(row.tag,row.phase,row.edge,row.reason)==row
                and band==stage_for(row.tag) and band in STAGES):
            stage,detail = band,row
        else:
            stage = "five_edges_unverified"
    success = stage=="five_edges_observed"
    print("OPENING_STORY_PORT_FIVE="+("OBSERVED" if success else "NOT_RUN")+" STAGE="+stage
          +(" PRESEED=MODELED PORT_GRAPHICAL=OBSERVED VERIFIED_PAIRS=5 TERMINAL_INPUT=NONE" if success
            else " PRESEED=NOT_RUN PORT_GRAPHICAL=NOT_RUN")
          +" ORIGINAL_PAIR=NOT_RUN"
          +(detail.fields(lambda key:"DETAIL_"+key.upper()) if detail is not None else ""),flush=True)
    return 0 if success else 2


if __name__=="__main__":
    raise SystemExit(main())
