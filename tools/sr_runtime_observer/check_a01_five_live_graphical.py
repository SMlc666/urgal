#!/usr/bin/env python3
"""Explicit bounded port-only graphical batch; no protected selector."""
import argparse
from contextlib import ExitStack
import os
from pathlib import Path
import secrets
import select
import subprocess
import tempfile
import time

from check_a01_first_edge_pipe import AMBIENT
from check_a01_first_live_graphical import ROOT, activate_initial, window_marker, _display, stop, obs
from check_a01_godot_seed_process import owned
from hosted_opening_port_seed import handle_cancel
from hosted_original_five import planner_output
from hosted_original_five_rehearsal import vetted_plan
import hosted_opening as opening
from hosted_free_play_pair import fresh_game
from hosted_port_room_route import _owner_scope
from opening_a01_port_batch_wire import marker, need
from opening_a01_port_five_diagnostic import Failure, ERRORS
from opening_a01_port_five_graphical import Role, observe_owned_port_batch
from opening_first_route import OwnedOpeningWindow

SCRIPT=ROOT/"tests/kogado_hy/prove_hy_a01_five_live_graphical.gd"
RESULT={"status":"OBSERVED","stage":"port_five_retired","verified_pairs":5,"preseed":"MODELED"}


class Cues:
    def __init__(self,fd):
        self.fd=fd
        self.line=bytearray()
        self.total=0

    def next(self,seconds=0):
        end=time.monotonic()+seconds
        while self.total<16384:
            if not select.select([self.fd],[],[],max(0,end-time.monotonic()))[0]:
                return None
            char=os.read(self.fd,1)
            need(char,"port_batch_setup_eof")
            self.total+=1
            if char==b"\n":
                row=bytes(self.line)
                self.line.clear()
                if row.startswith((b"BA01 ",b"A01WIRE ")):
                    need(not row.startswith(b"BA01 REFUSED"),"port_batch_app_refused")
                    return row
            else:
                self.line.extend(char)
                need(len(self.line)<=768,"port_batch_cue_limit")
        raise ValueError("port_batch_cue_limit")


def run(godot,game,xvfb,*,failure):
    """Caller supplies the authorized, private pinned NoSync extraction."""
    need(not any(os.environ.get(k) for k in (*AMBIENT,"XENVIRONMENT")),"port_batch_ambient")
    need(all(isinstance(p,Path) and p.is_absolute() for p in (godot,game,xvfb))
         and xvfb.name=="Xvfb","port_batch_paths")
    with ExitStack() as stack, failure.remember():
        folder=Path(stack.enter_context(tempfile.TemporaryDirectory(prefix="urgal-first-edge-"))).resolve()
        err=stack.enter_context(tempfile.TemporaryFile(dir=folder))
        fresh_game(game,opening.diagnostic_nosync_ini)
        opening.check_game(game)
        obs.enable_subreaper()
        rc,payload=planner_output(opening,obs,folder,godot,game)
        plan=vetted_plan(rc,payload)
        obs.STOP.checkpoint()
        failure.at("display_start")
        _,creds,server_owned=_display(stack,folder,xvfb)
        challenge,nonce=[secrets.token_hex(16).encode("ascii") for _ in range(2)]
        env={"PATH":"/usr/bin:/bin","HOME":str(folder),"TMPDIR":str(folder),"LC_ALL":"C.UTF-8",
             "XDG_CONFIG_HOME":str(folder),"XDG_DATA_HOME":str(folder),"XDG_CACHE_HOME":str(folder),
             "LIBGL_ALWAYS_SOFTWARE":"1","URGAL_SR_DIR":str(game),"URGAL_TEST_FIRST_PIPE_DIR":str(folder),
             "URGAL_TEST_FIRST_PIPE_ROLE":"live-graphical","URGAL_TEST_FIRST_PIPE_BATCH":"five",
             "URGAL_TEST_FIRST_PIPE_NONCE":nonce.decode(),"URGAL_TEST_FIRST_PIPE_CHALLENGE":challenge.decode(),**creds}
        args=[str(godot),"--display-driver","x11","--rendering-method","gl_compatibility","--audio-driver","Dummy",
              "--resolution","640x480","--position","0,0","--path",str(ROOT),"--script",str(SCRIPT),
              "--","--actor-batch-writer"]
        failure.at("app_ready")
        app=subprocess.Popen(args,env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=err,bufsize=0,umask=0o077)
        stack.callback(stop,app)
        out=Cues(app.stdout.fileno())
        xid=window_marker(out.next(10),app.pid)
        for k,v in creds.items():
            stack.callback(os.environ.pop,k,None)
            os.environ[k]=v
        obs.STOP.checkpoint()
        activate_initial(app,godot,xid,creds,server_owned,env) # once, before READY only
        window=OwnedOpeningWindow(creds["DISPLAY"],xid,24,"port",app.pid,exact_focus=True)
        ready=out.next(120)
        binding,_=marker(ready,b"READY")
        need((binding.challenge,binding.nonce,binding.pid)==(challenge,nonce,app.pid),"port_batch_setup_scope")
        owner=stack.enter_context(_owner_scope(window))

        def verify_fixture(role):
            return server_owned() and role.window is window and role.owner is owner and role.app is app

        def verify_live(role):
            return role.ready is ready and role.godot==godot and role.game==game and owned(app,godot)

        def checkpoint():
            obs.STOP.checkpoint()
            need(server_owned(),"port_batch_setup_server")

        role=Role(window,owner,app,godot,game,folder/"letter-state",challenge,nonce,ready,verify_fixture,verify_live)
        result=observe_owned_port_batch(role,plan,lambda p:p is plan,lambda:out.next(.150),out.next,
                                        lambda:out.next(.095),checkpoint,failure=failure)
        failure.at("process_exit")
        checkpoint()
        need(result==RESULT and app.wait(timeout=4)==0,"port_batch_process_exit")
        err.seek(0)
        log=err.read(16385)
        tail=app.stdout.read(1281)
        need(len(log)<16385 and b"SCRIPT ERROR" not in log and b"ObjectDB instances" not in log
             and len(tail)<1281 and b"BA01 " not in tail,"port_batch_process_tail")
        failure.at("role_teardown")
    need(opening.matrix_drain_adopted_children()=="confirmed","port_batch_owned_cleanup")
    return result


def main(failure):
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("godot","game","xvfb"):
        p.add_argument("--"+name,required=True,type=Path)
    a=p.parse_args()
    with handle_cancel(obs):
        row=run(*(v.resolve(strict=True) for v in (a.godot,a.game,a.xvfb)),failure=failure)
        obs.STOP.checkpoint()
    need(row==RESULT,"port_batch_result")
    print("PORT_A01_FIVE_LIVE=OBSERVED PRESEED=MODELED ROLE=port PAIRS=5 TERMINAL_INPUT=NONE ORIGINAL=NOT_RUN")


if __name__=="__main__":
    failure=Failure()
    try:
        main(failure)
    except ERRORS as err:
        failure.record(err)
        print(failure.child_row())
        raise SystemExit(2) from None
