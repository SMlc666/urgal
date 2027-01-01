#!/usr/bin/env python3
"""Real generated X11 Start→PC134-only witness, never authored opening coverage."""
import argparse
from contextlib import ExitStack
import io
import os
from pathlib import Path
import re
import secrets
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

from check_a01_seed_private_channel import _display, stop
from check_a01_godot_seed_process import owned
from check_godot_seed_drawable import DONT, focus
from check_port_natural_start import READY, REPORT, check_report, cue, need
from opening_a01_port_first_graphical import inherited_pipe
from opening_escape_stable import Unobserved
import opening_port_natural_pc134 as pc134
import opening_port_natural_start as start
from test_opening_pair import PAUSE, REFS, REVEAL, TITLE

HERE=Path(__file__).resolve().parent
CASES={"pass":None,"typed_only":"natural_pc134_visual",
       "stale":"natural_pc134_projection","foreign":"natural_pc134_projection"}
PHASES=("setup","receiver_ready","start_delivery","projection_file","projection_observe","teardown")
FAILURES=(OSError,ValueError,RuntimeError,TypeError,subprocess.SubprocessError)
OUTPUT=("GENERATED_PORT_PC134_X11=PASS start_pairs=1 viewport=OBSERVED typed_wait=OBSERVED "
        "refused_controls=3 prelude=MODELED authored=NOT_RUN")


def generated_pause(case):
    if case != "typed_only":
        return PAUSE.copy()
    im=REVEAL.copy()
    book=(520,240,540,260)
    im.paste(PAUSE.crop(book),book)
    return im


def age_packet(path,case,check,*,clock=time.monotonic,wall=time.time_ns,sleep=time.sleep):
    """Fixture synchronization only, never a different opening timetable."""
    until=clock()+2.5
    while clock()<until:
        check()
        try:
            node=path.lstat()
        except FileNotFoundError:
            sleep(.01)
            continue
        need(stat.S_ISREG(node.st_mode) and node.st_nlink==1 and node.st_uid==os.getuid()
             and stat.S_IMODE(node.st_mode)==0o600 and 1<=node.st_size<=80,"fixture_pc134_file")
        age=wall()-node.st_mtime_ns
        if case=="stale" and age<85_000_000:
            sleep(.01)
            continue
        need(age>=0,"fixture_pc134_file")
        return
    raise Unobserved("fixture_pc134_file")


def verdict(case,attempt,window):
    expected=CASES[case]
    try:
        pause=attempt()
    except Unobserved as exc:
        if expected is None:
            raise
        need(str(exc)==expected,"fixture_pc134_unrelated_refusal")
        return
    need(expected is None and type(pause) is pc134._FirstPause and pause.window is window,
         "fixture_pc134_false_credit")


def run(godot,xvfb,case,mark):
    need(case in CASES,"fixture_pc134_mode")
    with ExitStack() as stack:
        run_dir=Path(stack.enter_context(tempfile.TemporaryDirectory(prefix="urgal-generated-pc134-"))).resolve()
        port,pair,proj=run_dir/"port",run_dir/"pair",run_dir/"project"
        for directory in (port,pair,proj,pair/"refs"):
            directory.mkdir(mode=0o700)
        packet=port/"letter-state"
        (proj/"project.godot").write_text('config_version=5\n[rendering]\nrendering_method="gl_compatibility"\n')
        for name,source in (("start.gd","godot_port_natural_start_fixture.gd"),("pc134.gd","godot_port_pc134_fixture.gd")):
            (proj/name).write_bytes((HERE/source).read_bytes())
        TITLE.save(proj/"title.png")
        generated_pause(case).save(proj/"pause.png")
        TITLE.save(pair/"refs"/"title.png")
        PAUSE.save(pair/"refs"/"pause.png")
        _,creds,server_owned=_display(stack,run_dir,xvfb)
        nonce,project_nonce=secrets.token_hex(16),secrets.token_hex(16)
        env={"PATH":os.environ.get("PATH","/usr/bin:/bin"),"LC_ALL":"C.UTF-8","HOME":str(run_dir),
             "XDG_DATA_HOME":str(run_dir),"XDG_CONFIG_HOME":str(run_dir),"XDG_CACHE_HOME":str(run_dir),
             "LIBGL_ALWAYS_SOFTWARE":"1","URGAL_SYNTHETIC_PORT_START":nonce,
             "URGAL_SYNTHETIC_PC134_NONCE":project_nonce,"URGAL_SYNTHETIC_PC134_PATH":str(packet),
             "URGAL_SYNTHETIC_PC134_CASE":case,**creds}
        app=subprocess.Popen([str(godot),"--display-driver","x11","--resolution","640x480","--position","0,0",
                              "--audio-driver","Dummy","--path",str(proj),"--script","pc134.gd"],
                             stdout=subprocess.PIPE,stdin=subprocess.PIPE,stderr=subprocess.DEVNULL,
                             bufsize=0,env=env,umask=0o077)
        stack.callback(stop,app)
        mark("receiver_ready")
        ready=cue(app,READY)
        xid=int(ready[3])
        need(ready[1]==nonce.encode() and int(ready[2])==app.pid and 1<xid<=0x1fffffff,
             "fixture_pc134_owner")

        def check():
            need(server_owned() and owned(app,godot) and inherited_pipe(app,app.stdin),"fixture_pc134_owner")

        check()
        need(not os.path.lexists(packet),"fixture_pc134_early_writer")
        for key,value in creds.items():
            stack.callback(os.environ.pop,key,None)
            os.environ[key]=value
        got=subprocess.check_output(["xdotool","getwindowpid",str(xid)],env=dict(os.environ,**creds),
                                    stderr=subprocess.DEVNULL,timeout=2).strip()
        need(got==str(app.pid).encode(),"fixture_pc134_owner")
        check()
        focus(creds,xid)
        epoch=object()

        def owner(window):
            check()
            return epoch if ((window.display,window.xid,window.expected_pid,window.env.get("XAUTHORITY"))
                             ==(creds["DISPLAY"],xid,app.pid,creds["XAUTHORITY"])) else None

        hook=start.PortNaturalStart(epoch,owner)
        gate=pc134.PortNaturalFirstPause(hook,run_dir,project_nonce)
        clicked=[]
        inspected=[]
        def modeled_opening(root,role,opening_env,*,paired_port_factory):
            need((root,role)==(pair,"port") and not clicked,"fixture_pc134_prelude")
            window=paired_port_factory(creds["DISPLAY"],xid,24,"port",app.pid)
            window.prepare_press(time.monotonic_ns)
            window.click(start.START) # Actual Stage1 and its closed real XRecord, not a mocked delivery.
            clicked.append(window)
            return {"status":"RECORDED_PRIVATE_VISUAL","side":"port"}

        def modeled_visual(path,role,refs,**_):
            # Synthetic prelude handoff only: no legacy timeline, rain,
            # letter or authentic pause credit is claimed by this fixture.
            need(path==pair/"opening"/"port" and role=="port" and len(clicked)==1 and not inspected,
                 "fixture_pc134_prelude")
            inspected.append(path)

        mark("start_delivery")
        with patch.object(start.opening,"capture",modeled_opening),patch.object(start.opening_pair,"inspect",modeled_visual):
            proof=hook.capture_opening(pair,{"SR_OPENING_VIRTUAL_PAIR":"1"})
        need(len(clicked)==len(inspected)==1 and proof.window is clicked[0],"fixture_pc134_prelude")
        mark("projection_file")
        age_packet(packet,case,check)
        mark("projection_observe")
        verdict(case,lambda:gate.observe(proof,check),clicked[0]) # All real production Stage2 primitives.
        mark("teardown")
        check()
        need(os.write(app.stdin.fileno(),b"Q")==1,"fixture_pc134_pipe")
        check_report(cue(app,REPORT),ready.groups(),"pass") # Same PID/XID saw exactly DU in every case.
        need(app.wait(timeout=3)==0 and server_owned(),"fixture_pc134_teardown")
        tail=app.stdout.read(2049)
        need(len(tail)<=2048 and b"FX_PORT_START_" not in tail,"fixture_pc134_cue")


def run_case(case,attempt,*,clock=time.monotonic_ns,stream=None):
    """Report only generated test labels and a bounded elapsed time on failure."""
    need(case in CASES,"fixture_pc134_mode")
    began=clock()
    phase="setup"

    def mark(name):
        nonlocal phase
        need(name in PHASES,"fixture_pc134_phase")
        phase=name

    try:
        attempt(mark)
    except FAILURES as exc:
        elapsed_ms=max(0,min(120_000,(clock()-began)//1_000_000))
        print(f"GENERATED_PORT_PC134_X11=NOT_RUN reason={failure_reason(exc)} "
              f"case={case} phase={phase} elapsed_ms={elapsed_ms}",
              file=sys.stderr if stream is None else stream,flush=True)
        raise SystemExit(1) from None


class Tests(unittest.TestCase):
    def test_generated_pixels_split_typed_book_from_visual_pause(self):
        self.assertEqual(REFS.observe(generated_pause("pass"))[0],"pause")
        im=generated_pause("typed_only")
        self.assertEqual(REFS.observe(im)[0],"reveal")
        self.assertEqual(im.crop((520,240,540,260)).tobytes(),PAUSE.crop((520,240,540,260)).tobytes())
        self.assertNotEqual(im.tobytes(),PAUSE.tobytes())

    def test_failure_output_preserves_fixed_reason_and_masks_private_text(self):
        self.assertEqual(failure_reason(Unobserved("natural_pc134_projection")), "natural_pc134_projection")
        self.assertEqual(failure_reason(Unobserved("natural_pc134_visual")), "natural_pc134_visual")
        self.assertEqual(failure_reason(ValueError("fixture_pc134_file")), "fixture_pc134_file")
        for value in ("private/example/path", "natural_pc134_projection\nprivate", "fixture_" + "a"*71):
            self.assertEqual(failure_reason(ValueError(value)), "fixture_pc134_setup")

    def test_generated_failure_labels_are_bounded_and_preserve_exit(self):
        def fail(mark):
            mark("projection_observe")
            raise Unobserved("natural_pc134_projection")
        sink=io.StringIO()
        with self.assertRaises(SystemExit) as caught:
            run_case("pass",fail,clock=iter((1_000_000_000,1_023_000_000)).__next__,stream=sink)
        self.assertEqual(caught.exception.code,1)
        self.assertEqual(sink.getvalue(),"GENERATED_PORT_PC134_X11=NOT_RUN reason=natural_pc134_projection "
                         "case=pass phase=projection_observe elapsed_ms=23\n")

    def test_generated_failure_masks_unknown_details_and_phase(self):
        for failure in (lambda mark: mark("private/path"),
                        lambda mark: (_ for _ in ()).throw(ValueError("private/path"))):
            sink=io.StringIO()
            with self.assertRaises(SystemExit) as caught:
                run_case("foreign",failure,clock=iter((0,121_000_000_000)).__next__,stream=sink)
            self.assertEqual(caught.exception.code,1)
            self.assertIn("case=foreign phase=setup elapsed_ms=120000",sink.getvalue())
            self.assertNotIn("private/path",sink.getvalue())
        self.assertIn("reason=fixture_pc134_setup",sink.getvalue())

    def test_expected_refusals_are_not_reported_as_failures(self):
        sink=io.StringIO()
        window=object()
        def attempt(mark):
            mark("projection_observe")
            verdict("stale",lambda:(_ for _ in ()).throw(Unobserved("natural_pc134_projection")),window)
        run_case("stale",attempt,clock=lambda:0,stream=sink)
        self.assertEqual(sink.getvalue(),"")

    def test_result_must_match_expected_fixed_reason_and_exact_scope(self):
        window=object()
        proof=pc134._FirstPause(window,object())
        self.assertIsNone(verdict("pass",lambda:proof,window))
        for case,reason in CASES.items():
            if reason is not None:
                def fail():
                    raise Unobserved(reason)
                self.assertIsNone(verdict(case,fail,window))
                with self.assertRaisesRegex(Unobserved,"fixture_pc134_false_credit"):
                    verdict(case,lambda:proof,window)
                with self.assertRaisesRegex(Unobserved,"fixture_pc134_unrelated_refusal"):
                    verdict(case,lambda:(_ for _ in ()).throw(Unobserved("other")),window)
        with self.assertRaisesRegex(Unobserved,"fixture_pc134_false_credit"):
            verdict("pass",lambda:proof,object())
        self.assertIn("prelude=MODELED authored=NOT_RUN",OUTPUT)


def failure_reason(exc):
    code = str(exc)
    return (code if re.fullmatch(r"(?:fixture|natural_pc134|natural_port_start|record|tail)_[a-z0-9_]{2,70}", code)
            else "fixture_pc134_setup")


def main():
    if sys.argv[1:]==["--self-test"]:
        unittest.main(argv=[sys.argv[0]])
        return
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot",required=True,type=Path)
    parser.add_argument("--xvfb",required=True,type=Path)
    args=parser.parse_args()
    need(not any(os.environ.get(k) for k in DONT),"fixture_ambient")
    godot,xvfb=(p.resolve(strict=True) for p in (args.godot,args.xvfb))
    need(xvfb.name=="Xvfb","fixture_wrong_xvfb")
    for case in CASES:
        run_case(case,lambda mark:run(godot,xvfb,case,mark))
    print(OUTPUT)


if __name__=="__main__":
    try:
        main()
    except FAILURES as exc:
        print("GENERATED_PORT_PC134_X11=NOT_RUN reason="+failure_reason(exc),file=sys.stderr)
        raise SystemExit(1) from None
