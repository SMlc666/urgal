"""Private protected-port-only seed proof. Fixed cache and process, no original role."""
import contextlib
import os
from pathlib import Path
import re
import signal
import stat
import subprocess
import sys
import tempfile

from hosted_opening import (
    ROOT, MAX_ZIP, CACHE_ONLY_NAME, NOSYNC_NAME, SourceFailure, check_game,
    diagnostic_nosync_ini, env_for, pins, private_child, set_diagnostic_nosync, unpack,
)
from hosted_free_play_pair import fresh_game
from opening_evidence import KEY_NAME
from opening_zip_cache import MODE_NAME, OriginalCache

MODE = "story-port-seed-graphical-virtual"
GITHUB_SCOPE = {
    "GITHUB_ACTIONS": "true", "GITHUB_EVENT_NAME": "workflow_dispatch",
    "GITHUB_REPOSITORY": "SMlc666/urgal", "GITHUB_REPOSITORY_OWNER": "SMlc666",
    "GITHUB_REF": "refs/heads/main",
    "GITHUB_WORKFLOW_REF": "SMlc666/urgal/.github/workflows/manual-opening-draft.yml@refs/heads/main",
    "GITHUB_ACTOR": "SMlc666", "GITHUB_TRIGGERING_ACTOR": "SMlc666",
    "RUNNER_ENVIRONMENT": "github-hosted", "RUNNER_OS": "Linux", "RUNNER_ARCH": "X64",
}
FIXED_OPTIONS = {CACHE_ONLY_NAME: "1", NOSYNC_NAME: "1", MODE_NAME: "restore"}
AMBIENT = ("DISPLAY","XAUTHORITY","WAYLAND_DISPLAY","XENVIRONMENT","WINEPREFIX",
           "URGAL_SR_DIR","KOGADO_SR_DIR","YOSUGA_GAME_DIR","URGAL_TEST_SEED_PIPE_DIR",
           "URGAL_TEST_SEED_PIPE_NONCE")
FIXTURE = ROOT/"tools/sr_runtime_observer/check_a01_godot_seed_graphical.py"
GODOT_NAME = "Godot_v4.7-stable_linux.x86_64"
SUCCESS = b"PORT_A01_GODOT_GRAPHICAL=PASS case=positive stop=1162 post_seed_input=NONE original=NOT_RUN\n"
ROW = re.compile(rb"PORT_A01_GODOT_GRAPHICAL=NOT_RUN reason=([a-z0-9_]{1,65})\n")


class Refused(ValueError):
    pass


def require(condition, stage):
    if not condition:
        raise Refused(stage)


def verify_scope(env, args):
    # The job gate protects secrets. These checks also stop mixed local and
    # hosted modes, extra launch options, or a noncanonical environment.
    require(args == [MODE], "mode_refused")
    def correct(key, expected):
        actual = env.get(key)
        return (actual and actual.casefold() == expected.casefold()
                if key in {"GITHUB_ACTOR","GITHUB_TRIGGERING_ACTOR","GITHUB_REPOSITORY_OWNER",
                           "GITHUB_REPOSITORY","GITHUB_WORKFLOW_REF"} else actual == expected)
    require(all(correct(key,value) for key,value in GITHUB_SCOPE.items()), "owner_scope_refused")
    require(all(env.get(key)==value for key,value in FIXED_OPTIONS.items()), "cache_only_nosync_refused")
    require(not any(key in env for key in AMBIENT) and
            not any(key.startswith("SR_OPENING_") and key not in (*FIXED_OPTIONS,KEY_NAME) for key in env),
            "extra_scope_refused")


def private_env(run):
    env = env_for(run)
    return {key:value for key,value in env.items() if not key.startswith("WINE")}


def prepare(temp, run, env):
    expected = pins()["original_zip_sha256"]
    cache = OriginalCache(temp,expected,env.pop(KEY_NAME,""),env[MODE_NAME],MAX_ZIP)
    bundle,game = run/"original.zip",run/"game"
    require(cache.restore(bundle), "cache_unverified")
    try:
        unpack(bundle,game,expected)
        check_game(game) # Validate DFM source as data, never execute it.
        exe = (game/"SR.exe").lstat()
        require(stat.S_ISREG(exe.st_mode) and exe.st_uid==os.geteuid() and exe.st_nlink==1 and
                stat.S_IMODE(exe.st_mode)==0o600,"data_only_source_refused")
        set_diagnostic_nosync(game)
        fresh_game(game,diagnostic_nosync_ini) # No .sav files or symlinks.
    finally:
        bundle.unlink(missing_ok=True)
    return game


def verified_result(rc, payload):
    if rc==0 and payload==SUCCESS:
        return "seed_transferred"
    if rc!=1 or len(payload)>160:
        return "child_exit_or_report_unverified"
    row = ROW.fullmatch(payload)
    if row:
        kind = row.group(1)
        if kind in {b"fixture_x_start",b"fixture_x_display_occupied",b"fixture_x_owner",
                    b"fixture_x_empty_cookie"}:
            return "private_display_unverified"
        if kind in {b"graph_window_owner",b"graph_process_owner",b"graph_window_marker"}:
            return "role_owner_unverified"
        if kind in {b"graph_capture_span",b"graph_seed_changed",b"graph_scene",b"graph_typed_wait"}:
            return "seed_drawable_unverified"
        if kind in {b"graph_draw_marker",b"graph_request_progress",b"graph_eof_progress"}:
            return "draw_or_transport_unverified"
    return "child_exit_or_report_unverified"


@contextlib.contextmanager
def handle_cancel(obs):
    previous = {}
    def request(_number,_frame):
        obs.STOP.record("port seed cancelled")
    try:
        for number in (signal.SIGTERM,signal.SIGINT):
            previous[number] = signal.signal(number,request)
        yield
    finally:
        for number,callback in previous.items():
            signal.signal(number,callback)


def observe(run, game, godot):
    sys.path.insert(0,str(ROOT/"tools/hosted_synthetic"))
    import observe as obs
    obs.enable_subreaper()
    # A fixed argv only. Shell merges the already sanitized child stdout and
    # stderr into a temporary file; it never interpolates game paths or keys.
    argv = ["/bin/sh","-c",'exec "$@" 2>&1',"port-seed-graphical",sys.executable,"-B",str(FIXTURE),
            "--godot",str(godot),"--game",str(game),"--xvfb","/usr/bin/Xvfb"]
    env = private_env(run)
    with handle_cancel(obs),tempfile.TemporaryFile(dir=run) as out:
        # Cold checkouts need imported script classes/assets. This Godot
        # editor process is asset-free (no game path/env) and drained before
        # the single graphical child is permitted.
        editor = [str(godot),"--headless","--audio-driver","Dummy","--path",str(ROOT),"--editor","--import"]
        if private_child(obs,editor,env,80) != 0:
            return "editor_bootstrap_unverified"
        rc = private_child(obs,argv,env,155,stdout=out)
        obs.STOP.checkpoint()
        out.seek(0)
        verdict = verified_result(rc,out.read(161))
    return verdict


def run(env, args):
    verify_scope(env,args)
    path = env.pop("GODOT_BIN","")
    temp = Path(env["RUNNER_TEMP"]).resolve(strict=True)
    require(temp.is_dir() and not temp.is_relative_to(ROOT),"private_temp_refused")
    godot = temp/"yzk2godot-godot-4.7"/GODOT_NAME
    # Path is supplied only by the preceding exact-pin installer in this job.
    require(path==str(godot) and godot.resolve(strict=True)==godot and godot.is_file()
            and os.access(godot,os.X_OK),"pinned_godot_unverified")
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix="urgal-port-seed-",dir=temp) as folder:
        root = Path(folder)
        game = prepare(temp,root,env)
        return observe(root,game,godot)


STAGES = frozenset({"mode_refused","owner_scope_refused","cache_only_nosync_refused",
                    "extra_scope_refused","private_temp_refused","pinned_godot_unverified",
                    "cache_unverified","data_only_source_refused","source_or_cleanup_unverified"})


def main():
    try:
        stage = run(os.environ,sys.argv[1:])
    except Refused as exc:
        stage = str(exc) if str(exc) in STAGES else "source_or_cleanup_unverified"
    except (SourceFailure,OSError,KeyError,ValueError,RuntimeError,TypeError,subprocess.SubprocessError):
        stage = "source_or_cleanup_unverified"
    ok = stage=="seed_transferred"
    print("OPENING_STORY_PORT_SEED="+("PASS" if ok else "NOT_RUN")
          +" STAGE="+stage+" ORIGINAL_PAIR=NOT_RUN POST_SEED_INPUT=NONE",flush=True)
    return 0 if ok else 2


if __name__=="__main__":
    raise SystemExit(main())
