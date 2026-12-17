"""Explicit disposable graphical first-edge fixture, not wired to a workflow."""
from contextlib import ExitStack
import argparse
import os
from pathlib import Path
import re
import secrets
import select
import subprocess
import sys
import tempfile
import time

from check_a01_first_edge_pipe import AMBIENT
from check_a01_godot_seed_process import owned
import hosted_opening as opening
from hosted_free_play_pair import fresh_game
from hosted_original_five import planner_output
from hosted_original_five_rehearsal import vetted_plan
from hosted_opening_port_seed import handle_cancel
from hosted_port_room_route import _owner_scope
from opening_a01_port_first_graphical import Role, inherited_pipe, live_ready, observe_port_first
from opening_escape_stable import Unobserved
from opening_first_route import OwnedOpeningWindow
from opening_letter_route import TARGET

ROOT=Path(__file__).resolve().parents[2]
SCRIPT=ROOT/"tests/kogado_hy/prove_hy_a01_first_live_graphical.gd"
WINDOW=re.compile(rb"A01WIRE WINDOW ([1-9][0-9]{0,9}) ([1-9][0-9]{0,9})")
sys.path.insert(0,str(ROOT/"tools/hosted_synthetic"))
from check_a01_seed_private_channel import _display, stop
from check_godot_seed_drawable import focus
import observe as obs


def need(ok, stage):
    if not ok:
        raise Unobserved(stage)


class Cues:
    """Exact one-stream byte cursor; leaves following markers in the OS pipe."""
    def __init__(self,fd):
        self.fd=fd
        self.line=bytearray()
        self.total=0

    def next(self, seconds=0):
        end=time.monotonic()+seconds
        while self.total < 16384:
            pending=select.select([self.fd],[],[],max(0,end-time.monotonic()))[0]
            if not pending:
                return None
            char=os.read(self.fd,1)
            need(char,"live_setup_child_eof")
            self.total+=1
            if char==b"\n":
                line=bytes(self.line)
                self.line.clear()
                if line.startswith(b"A01WIRE "):
                    need(not line.startswith(b"A01WIRE REFUSED"),"live_setup_child_refused")
                    return line
            else:
                self.line.extend(char)
                need(len(self.line)<=768,"live_setup_marker_limit")
        raise Unobserved("live_setup_marker_limit")


def window_marker(raw,pid):
    row=WINDOW.fullmatch(raw or b"")
    need(row is not None and int(row[1])==pid and 1<int(row[2])<=0x1fffffff,"live_setup_window")
    return int(row[2])


def activate_initial(app,godot,xid,credentials,x_owned,env):
    # Exact owned process and window before one initial administrative focus
    # and pointer placement. No calls are reachable from after LIVE_READY.
    need(x_owned() and owned(app,godot) and inherited_pipe(app,app.stdin),"live_setup_owner")
    pid=subprocess.check_output(["/usr/bin/xdotool","getwindowpid",str(xid)],env=env,
                                timeout=2,stderr=subprocess.DEVNULL)
    need(pid.strip()==str(app.pid).encode() and x_owned() and owned(app,godot),"live_setup_window")
    focus(credentials,xid)
    need(x_owned() and owned(app,godot),"live_setup_owner")
    subprocess.run(["/usr/bin/xdotool","mousemove","--window",str(xid),str(TARGET[0]),str(TARGET[1])],
                   env=env,check=True,timeout=2,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)


def run(godot,game,xvfb):
    """Only call after an authorized, pinned source/planner and port setup.

    No cache, fetch, secrets, caller game input sequence or second attempt.
    Game is the fresh authorized NoSync extraction, not a mutable profile.
    """
    need(not any(os.environ.get(k) for k in (*AMBIENT,"XENVIRONMENT")),"live_setup_ambient")
    need(all(isinstance(p,Path) and p.is_absolute() for p in (godot,game,xvfb))
         and xvfb.name=="Xvfb","live_setup_paths")
    with ExitStack() as stack:
        folder=Path(stack.enter_context(tempfile.TemporaryDirectory(prefix="urgal-first-edge-"))).resolve()
        err=stack.enter_context(tempfile.TemporaryFile(dir=folder))
        # Use the existing exact authored planner in one asset-only
        # headless Godot process. Never load a caller's JSON as authority.
        fresh_game(game,opening.diagnostic_nosync_ini)
        opening.check_game(game)
        obs.enable_subreaper()
        plan_rc,payload=planner_output(opening,obs,folder,godot,game)
        plan=vetted_plan(plan_rc,payload)
        obs.STOP.checkpoint()
        _,credentials,x_owned=_display(stack,folder,xvfb)
        challenge,nonce=[secrets.token_hex(16).encode("ascii") for _ in range(2)]
        env={"PATH":"/usr/bin:/bin","HOME":str(folder),"TMPDIR":str(folder),
             "XDG_CONFIG_HOME":str(folder),"XDG_DATA_HOME":str(folder),"XDG_CACHE_HOME":str(folder),
             "LC_ALL":"C.UTF-8","LIBGL_ALWAYS_SOFTWARE":"1","URGAL_SR_DIR":str(game),
             "URGAL_TEST_FIRST_PIPE_DIR":str(folder),"URGAL_TEST_FIRST_PIPE_ROLE":"live-graphical",
             "URGAL_TEST_FIRST_PIPE_NONCE":nonce.decode(),"URGAL_TEST_FIRST_PIPE_CHALLENGE":challenge.decode(),
             **credentials}
        argv=[str(godot),"--display-driver","x11","--rendering-method","gl_compatibility","--audio-driver","Dummy",
              "--resolution","640x480","--position","0,0","--path",str(ROOT),"--script",str(SCRIPT),
              "--","--actor-batch-writer"]
        app=subprocess.Popen(argv,env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=err,bufsize=0,umask=0o077)
        stack.callback(stop,app)
        out=Cues(app.stdout.fileno())
        xid=window_marker(out.next(10),app.pid)
        # The shared scoped X11 readback helpers bind these exact local
        # credentials; never attach to an already configured display.
        for k,v in credentials.items():
            stack.callback(os.environ.pop,k,None)
            os.environ[k]=v
        obs.STOP.checkpoint()
        activate_initial(app,godot,xid,credentials,x_owned,env)
        window=OwnedOpeningWindow(credentials["DISPLAY"],xid,24,"port",app.pid,exact_focus=True)
        ready=out.next(120)
        live_ready(ready,challenge,nonce,app.pid)
        owner=stack.enter_context(_owner_scope(window))

        def verify_fixture(role):
            return x_owned() and role.window is window and role.owner is owner and role.app is app

        def verify_live(role):
            # The executable, fixed startup script/argv and process
            # originate from this launcher, never from a supplied XID.
            return role.ready is ready and role.godot==godot and role.game==game and owned(app,godot)

        role=Role(window,owner,app,godot,folder/"letter-state",game,ready,challenge,nonce,verify_live,verify_fixture)
        def checkpoint():
            obs.STOP.checkpoint()
            need(x_owned(),"live_setup_server")

        row=observe_port_first(role,plan,lambda p:p is plan,out.next,checkpoint)
        checkpoint()
        need(app.wait(timeout=4)==0,"live_setup_child_exit")
        err.seek(0)
        log=err.read(16385)
        need(len(log)<16385 and b"SCRIPT ERROR" not in log and b"ObjectDB instances" not in log
             and len(app.stdout.read(1281))<1281,"live_setup_child_tail")
    return {"status":row["status"],"stage":row["stage"],"preseed":"MODELED"}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot",required=True,type=Path)
    parser.add_argument("--game",required=True,type=Path)
    parser.add_argument("--xvfb",required=True,type=Path)
    args=parser.parse_args()
    with handle_cancel(obs):
        row=run(args.godot.resolve(strict=True),args.game.resolve(strict=True),args.xvfb.resolve(strict=True))
        obs.STOP.checkpoint()
    need(row=={"status":"OBSERVED","stage":"port_first_retired","preseed":"MODELED"},"live_setup_result")
    print("PORT_A01_FIRST_LIVE=OBSERVED PRESEED=MODELED ROLE=port EDGE=one ORIGINAL=NOT_RUN")


if __name__=="__main__":
    try:
        main()
    except (OSError,ValueError,TypeError,RuntimeError,subprocess.SubprocessError) as exc:
        why=str(exc)
        print("PORT_A01_FIRST_LIVE=NOT_RUN stage="+(why if re.fullmatch(r"[a-z_]{2,75}",why) else "live_setup"),
              file=sys.stderr)
        raise SystemExit(2) from None
