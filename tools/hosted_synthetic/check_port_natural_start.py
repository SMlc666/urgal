#!/usr/bin/env python3
"""Generated owned Godot X11 receiver for the additive natural Start reader."""
import argparse
from contextlib import ExitStack
import os
from pathlib import Path
import re
import secrets
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

from check_a01_seed_private_channel import _display, read_line, stop
from check_a01_godot_seed_process import owned
from check_godot_seed_drawable import DONT, focus
from hosted_port_room_route import _owner_scope
from opening_a01_port_first_graphical import inherited_pipe
from opening_escape_stable import Unobserved
from opening_first_route import PairedPortOpeningWindow
import opening_port_natural_start as start

HERE=Path(__file__).resolve().parent
BIND=rb"([0-9a-f]{32}) ([1-9][0-9]{0,9}) ([1-9][0-9]{0,9})"
READY=re.compile(rb"FX_PORT_START_READY "+BIND+rb"\n")
REPORT=re.compile(rb"FX_PORT_START_REPORT "+BIND+rb" (DU|DUDU|NONE)\n")
CASES=("pass","wrong_window","extra")


def need(value,label):
    if not value:
        raise Unobserved(label)


def cue(app,regex):
    until=time.monotonic_ns()+7_000_000_000
    for _ in range(25):
        raw=read_line(app.stdout.fileno(),until)
        if raw.startswith(b"FX_PORT_START_"):
            match=regex.fullmatch(raw)
            need(match is not None,"fixture_start_cue")
            return match
    raise Unobserved("fixture_start_cue")


def check_report(match,bind,case):
    expected={"pass":b"DU","wrong_window":b"NONE","extra":b"DUDU"}[case]
    need(match.groups()[:3]==bind and match[4]==expected,"fixture_start_app_edges")


def run(godot,xvfb,case):
    need(case in CASES,"fixture_start_case")
    with ExitStack() as stack:
        folder=Path(stack.enter_context(tempfile.TemporaryDirectory(prefix="urgal-stage1-x11-"))).resolve()
        p=folder/"project"
        p.mkdir(mode=0o700)
        (p/"project.godot").write_text('config_version=5\n[rendering]\nrendering_method="gl_compatibility"\n')
        (p/"start.gd").write_bytes((HERE/"godot_port_natural_start_fixture.gd").read_bytes())
        _,creds,server_owned=_display(stack,folder,xvfb)
        nonce=secrets.token_hex(16)
        env={"PATH":os.environ.get("PATH","/usr/bin:/bin"),"LC_ALL":"C.UTF-8","HOME":str(folder),
             "XDG_DATA_HOME":str(folder),"XDG_CONFIG_HOME":str(folder),"XDG_CACHE_HOME":str(folder),
             "LIBGL_ALWAYS_SOFTWARE":"1","URGAL_SYNTHETIC_PORT_START":nonce,**creds}
        app=subprocess.Popen([str(godot),"--display-driver","x11","--resolution","640x480","--position","0,0",
                              "--audio-driver","Dummy","--path",str(p),"--script","start.gd"],
                             stdout=subprocess.PIPE,stdin=subprocess.PIPE,stderr=subprocess.DEVNULL,
                             bufsize=0,env=env,umask=0o077)
        stack.callback(stop,app)
        ready=cue(app,READY)
        xid=int(ready[3])
        need(ready[1]==nonce.encode() and int(ready[2])==app.pid and 1<xid<=0x1fffffff
             and server_owned() and owned(app,godot) and inherited_pipe(app,app.stdin),"fixture_start_owner")
        for key,value in creds.items():
            stack.callback(os.environ.pop,key,None)
            os.environ[key]=value
        got=subprocess.check_output(["xdotool","getwindowpid",str(xid)],env=dict(os.environ,**creds),
                                    stderr=subprocess.DEVNULL,timeout=2).strip()
        need(got==str(app.pid).encode() and server_owned() and owned(app,godot),"fixture_start_owner")
        focus(creds,xid) # Administrative focus only on the verified generated child.
        epoch=object()

        def owner(window):
            if ((window.display,window.xid,window.expected_pid,window.env.get("XAUTHORITY"))
                    == (creds["DISPLAY"],xid,app.pid,creds["XAUTHORITY"])
                    and server_owned() and owned(app,godot) and inherited_pipe(app,app.stdin)):
                return epoch
            return None

        hook=start.PortNaturalStart(epoch,owner)
        window=hook._factory(creds["DISPLAY"],xid,24,"port",app.pid)
        window.prepare_press(time.monotonic_ns)
        along=[]
        finished=[]
        old_actuator=PairedPortOpeningWindow.click
        old_drainer=start.StartRecorder.drain_pair

        def click(w,point):
            need(w is window and point==start.START and owner(w) is epoch,
                 "fixture_start_owner")
            along.append(w)
            old_actuator(w,point)
            if case=="extra":
                # Deliberate fixture-only second gesture. This is confined to
                # the already pinned receiver/coordinates, never a fallback
                # for observable failure and never used by the adapter.
                need(owner(w) is epoch,"fixture_start_owner")
                w.check()
                w.command("mousedown","1")
                try:
                    w.check()
                finally:
                    w.command("mouseup","1")

        def drain(tap):
            ended=old_drainer(tap)
            need(ended is tap and tap.state=="ended" and tap.context and not tap.pair.invalid
                 and not tap.error,"fixture_start_end")
            finished.append(tap)
            return ended

        if case=="wrong_window":
            with _owner_scope(window) as same:
                foreign=same.root
                need(foreign!=xid and server_owned(),"fixture_start_owner")
            focus(creds,foreign) # Only private X-server root; no click there.
            got=subprocess.check_output(["xdotool","getwindowfocus","-f"],env=dict(os.environ,**creds),
                                        timeout=2,stderr=subprocess.DEVNULL).strip()
            need(got==str(foreign).encode(),"fixture_start_retarget")
        with patch.object(PairedPortOpeningWindow,"click",click),patch.object(start.StartRecorder,"drain_pair",drain):
            try:
                window.click(start.START)
            except (ValueError,subprocess.SubprocessError) as exc:
                if case=="pass":
                    raise
                allowed={"wrong_window":{"wrong_focus","input_scope"},
                         "extra":{"natural_port_start_delivery","actor_effect_input"}}
                need(str(exc) in allowed[case],"fixture_start_unrelated_refusal")
                need(hook._take(window) is None and not finished
                     and len(along)==(0 if case=="wrong_window" else 1),"fixture_start_false_credit")
            else:
                need(case=="pass" and len(along)==len(finished)==1 and finished[0].state=="closing"
                     and not finished[0].context and not finished[0].error and not finished[0].pair.invalid,
                     "fixture_start_false_credit")
                receipt=hook._take(window)
                need(receipt is not None and receipt.window is window and hook._take(window) is None,
                     "fixture_start_false_credit")
                try:
                    window.click(start.START)
                except Unobserved as exc:
                    need(str(exc)=="natural_port_start_scope" and len(along)==1,"fixture_start_duplicate")
                else:
                    raise Unobserved("fixture_start_duplicate")
        need(server_owned() and owned(app,godot) and inherited_pipe(app,app.stdin),
             "fixture_start_owner")
        need(os.write(app.stdin.fileno(),b"Q")==1,"fixture_start_pipe")
        check_report(cue(app,REPORT),ready.groups(),case)
        need(app.wait(timeout=3)==0 and server_owned(),"fixture_start_teardown")
        tail=app.stdout.read(2049)
        need(len(tail)<=2048 and b"FX_PORT_START_" not in tail,"fixture_start_duplicate")


class Tests(unittest.TestCase):
    def test_app_report_requires_both_identical_receiver_and_actual_right_action_count(self):
        root=b" "+b"1"*32+b" 123 456"
        ready=READY.fullmatch(b"FX_PORT_START_READY"+root+b"\n")
        for case in CASES:
            for count in ("DU","NONE","DUDU"):
                row=REPORT.fullmatch(b"FX_PORT_START_REPORT"+root+b" "+count.encode()+b"\n")
                if count=={"pass":"DU","wrong_window":"NONE","extra":"DUDU"}[case]:
                    self.assertIsNone(check_report(row,ready.groups(),case))
                else:
                    with self.assertRaisesRegex(Unobserved,"fixture_start_app_edges"):
                        check_report(row,ready.groups(),case)
        bad=REPORT.fullmatch(b"FX_PORT_START_REPORT"+root.replace(b" 456",b" 457")+b" DU\n")
        with self.assertRaisesRegex(Unobserved,"fixture_start_app_edges"):
            check_report(bad,ready.groups(),"pass")


def main():
    if sys.argv[1:]==["--self-test"]:
        unittest.main(argv=[sys.argv[0]])
        return
    parser=argparse.ArgumentParser(description=__doc__)
    for option in ("--godot","--xvfb"):
        parser.add_argument(option,required=True,type=Path)
    args=parser.parse_args()
    need(not any(os.environ.get(k) for k in DONT),"fixture_ambient")
    godot,xvfb=(p.resolve(strict=True) for p in (args.godot,args.xvfb))
    need(xvfb.name=="Xvfb","fixture_wrong_xvfb")
    for case in CASES:
        run(godot,xvfb,case)
    print("GENERATED_PORT_START_X11=PASS pairs=1 record_end=true wrong_window_refused=true extra_refused=true game=NOT_RUN")


if __name__=="__main__":
    try:
        main()
    except (OSError,ValueError,RuntimeError,TypeError,subprocess.SubprocessError) as exc:
        code=str(exc)
        print("GENERATED_PORT_START_X11=NOT_RUN reason="+
              (code if re.fullmatch(r"(?:fixture|natural_port_start|record)_[a-z0-9_]{2,70}",code)
               else "fixture_start_setup"),file=sys.stderr)
        raise SystemExit(1) from None
