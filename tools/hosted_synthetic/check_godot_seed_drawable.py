#!/usr/bin/env python3
"""Asset-free exact app-drawable progress around a one-use Godot pipe."""
import argparse
from contextlib import ExitStack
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

from check_a01_seed_private_channel import _display, read_line, stop
from check_a01_godot_seed_process import frame, owned, write
from hosted_port_room_route import _owner_scope
from opening_a01_actor_tail_bridge import _app_image, _same_window
from opening_escape_stable import Unobserved
from opening_escape_x11 import recorder
from hosted_story_actor_motion import PassiveActorInput
from opening_a01_port_first_graphical import inherited_pipe
from opening_first_route import OwnedOpeningWindow

HERE=Path(__file__).resolve().parent
TITLE="Urgal Seed Pipe Fixture"
DONT=("DISPLAY","XAUTHORITY","WAYLAND_DISPLAY","XENVIRONMENT","URGAL_SR_DIR","KOGADO_SR_DIR",
      "YOSUGA_GAME_DIR","WINEPREFIX")
HEX=rb"[0-9a-f]{32}"
BIND=re.compile(rb"FX_SEED_BIND ("+HEX+rb") ([1-9][0-9]{0,9}) (19) ([1-9][0-9]{0,18}) ([0-9]{1,10})\n")
READY=re.compile(rb"FX_SEED_READY ("+HEX+rb") ([1-9][0-9]{0,9}) (19) ([1-9][0-9]{0,18}) ([0-9]{1,10})\n")
ACK=re.compile(rb"FX_SEED_ACK ("+HEX+rb") ("+HEX+rb") ([1-9][0-9]{0,9}) (19) (20) ([1-9][0-9]{0,18}) ([0-9]{1,10})\n")
ID=rb"("+HEX+rb" [1-9][0-9]{0,9} [1-9][0-9]{0,18} [1-9][0-9]{0,9} [1-9][0-9]{0,18} -?[1-9][0-9]{0,18})"
CUSTODY_READY=re.compile(rb"FX_CUSTODY_READY "+ID+rb"\n")
CUSTODY_OLD=re.compile(rb"FX_CUSTODY_OLD "+ID+rb" ([1-9][0-9]{0,2})\n")
CUSTODY_FENCED=re.compile(rb"FX_CUSTODY_FENCED ("+HEX+rb") "+ID+rb" ([1-9][0-9]{0,2})\n")
WHITE=((255,255),)*3
BLACK=((0,0),)*3
BODY=(80,130,560,350)
DEADLINE=3.2
# A pinned graphical child may need to preload Mesa before its script can
# publish BIND on a cold runner. No draw/ACK/EOF evidence is timed here.
BIND_BOOT_NS=12_000_000_000
DRAW_CUE_NS=5_000_000_000


def need(ok,label):
    if not ok:
        raise Unobserved(label)


def bits(img,n,x,y):
    value=0
    for i in range(n):
        pixel=img.crop((x+i*12+2,y+2,x+i*12+6,y+6)).getextrema()
        if pixel==WHITE:
            value|=1<<i
        elif pixel!=BLACK:
            return None
    return value


def optical(img):
    """Actual app pixels, never stdout counters or CPU renderer state."""
    if img.mode!="RGB" or img.size!=(640,480):
        return None
    for rect,expected in (((250,145,385,330),((0,0),(0,0),(255,255))),
                           ((100,170,235,315),((255,255),(0,0),(0,0))),
                           ((395,170,535,315),((0,0),(255,255),(0,0)))):
        if img.crop(rect).getextrema()!=expected:
            return None
    phase,serial,gen=bits(img,2,35,22),bits(img,8,35,50),bits(img,8,35,75)
    cells=[bits(img,8,35+(i%4)*104,382+(i//4)*14) for i in range(16)]
    if phase not in (1,2) or not serial or gen not in (19,20) or any(x is None for x in cells):
        return None
    return phase,serial,gen,bytes(cells),img.crop(BODY).tobytes()


def cohort(sample,phase,gen,token,body=None):
    progress,last=0,0
    end=time.monotonic()+DEADLINE
    while time.monotonic()<end:
        row=optical(sample())
        if row is not None and row[0]==phase:
            if row[2:4]!=(gen,token) or (body is not None and row[4]!=body) or row[1]<last:
                raise Unobserved("fixture_pixels_wrong_scope")
            body=row[4]
            if row[1]>last:
                last=row[1]
                progress+=1
                if progress==4:
                    return body
        time.sleep(.01) # bounded polling; an unchanged drawable never scores
    if phase==2 and progress==1:
        raise Unobserved("fixture_x_eof_frozen_drawable")
    raise Unobserved("fixture_x_request_progress" if phase==1 else "fixture_x_eof_progress")


def channel_line(app,end,phase):
    if phase not in ("bind","ready","ack","eof"):
        raise ValueError("invalid fixture phase")
    try:
        return read_line(app.stdout.fileno(),end)
    except Unobserved as exc:
        if str(exc)!="fixture_channel_read":
            raise
        status=app.poll()
        edge=("waiting" if status is None else "refused" if status in (1,2) else "exited")
        raise Unobserved(f"fixture_{phase}_channel_{edge}") from None


def cue(app,matcher,*,custody=False):
    phase={BIND:"bind",READY:"ready",ACK:"ack"}[matcher]
    end=time.monotonic_ns()+(BIND_BOOT_NS if matcher is BIND else DRAW_CUE_NS)
    for _ in range(28):
        line=channel_line(app,end,phase)
        if custody:
            need(not line.startswith(b"FX_CUSTODY_"),"fixture_custody_order")
        if line.startswith(b"FX_SEED_"):
            row=matcher.fullmatch(line)
            need(row,"fixture_unexpected_cue")
            return row
    raise Unobserved("fixture_missing_cue")


def focus(env,xid):
    # Administrative focus of the single verified synthetic window only.
    # Not a test input or keyboard/pointer delivery.
    subprocess.run(["xdotool","windowfocus","--sync",str(xid)],env=dict(os.environ,**env),
                   timeout=2,check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)


def old_packet(path):
    try:
        fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK|os.O_CLOEXEC)
        with os.fdopen(fd,"rb") as inp:
            node=os.fstat(inp.fileno())
            need(stat.S_ISREG(node.st_mode) and node.st_uid==os.getuid()
                 and stat.S_IMODE(node.st_mode)==0o600 and 0<node.st_size<=192,"fixture_writer_file")
            raw=inp.read(193)
            need(len(raw)==node.st_size,"fixture_writer_file")
    except OSError as exc:
        raise Unobserved("fixture_writer_file") from exc
    row=CUSTODY_OLD.fullmatch(raw)
    need(row is not None,"fixture_writer_file")
    return row[1],int(row[2])


def custody_ready(app,nonce,local,xid):
    row=CUSTODY_READY.fullmatch(channel_line(app,time.monotonic_ns()+DRAW_CUE_NS,"ready"))
    need(row is not None,"fixture_custody_ready")
    parts=row[1].split()
    need(parts[:4]==[nonce,str(app.pid).encode(),str(local).encode(),str(xid).encode()]
         and len(set(parts[4:]+parts[2:3]))==3,"fixture_custody_identity")
    return row[1]


def record_ended(tap):
    need(type(tap) is PassiveActorInput and tap.state=="ended" and tap.context
         and not tap.error and not tap.pair.invalid,"fixture_recorder_end")
    return tap


def retired(tap,ended):
    # Recorder.close() changes ended→closing after retiring the context.
    # The exact object must already have seen END *inside* the with-block.
    need(type(tap) is PassiveActorInput and tap is ended and tap.state=="closing"
         and not tap.context and not tap.error and not tap.pair.invalid,"fixture_recorder_end")


def custody_fence(app,challenge,identity,path,minimum):
    row=CUSTODY_FENCED.fullmatch(channel_line(app,time.monotonic_ns()+DRAW_CUE_NS,"ack"))
    need(row is not None and row[1]==challenge.hex().encode() and row[2]==identity
         and int(row[3])>=minimum,"fixture_custody_fence")
    expected=identity,int(row[3])
    need(old_packet(path)==expected,"fixture_writer_not_fenced")
    return expected


def run(godot,xvfb,*,portable=False,freeze=False,custody=None):
    need(custody in (None,"valid","leak","wrong_identity","duplicate") and
         (custody is None or not (portable or freeze)),"fixture_wrong_mode")
    with ExitStack() as stack:
        scope=Path(stack.enter_context(tempfile.TemporaryDirectory(prefix="urgal-godot-draw-"))).resolve()
        project=scope/"project"
        project.mkdir(mode=0o700)
        (project/"project.godot").write_text('config_version=5\n[rendering]\nrendering_method="gl_compatibility"\n')
        (project/"seed.gd").write_bytes((HERE/"godot_seed_draw_fixture.gd").read_bytes())
        nonce=secrets.token_hex(16).encode("ascii")
        challenge=secrets.token_bytes(16)
        creds={}
        server_owned=lambda: True
        if not portable:
            _,creds,server_owned=_display(stack,scope,xvfb)
        env={"PATH":os.environ.get("PATH","/usr/bin:/bin"),"LC_ALL":"C.UTF-8","HOME":str(scope),
             "XDG_DATA_HOME":str(scope),"XDG_CONFIG_HOME":str(scope),"XDG_CACHE_HOME":str(scope),
             "TMPDIR":str(scope),"LIBGL_ALWAYS_SOFTWARE":"1","URGAL_SYNTHETIC_SEED_NONCE":nonce.decode("ascii")}
        env.update(creds)
        flavor=["--headless"] if portable else ["--display-driver","x11","--resolution","640x480","--position","0,0"]
        arg=(["--portable"] if portable else ["--freeze-control"] if freeze else
             ["--custody-still-writing"] if custody=="leak" else ["--custody"] if custody else [])
        app=subprocess.Popen([str(godot),*flavor,"--audio-driver","Dummy","--path",str(project),
                              "--script","seed.gd","--",*arg],stdout=subprocess.PIPE,
                             stdin=subprocess.PIPE,stderr=subprocess.DEVNULL,bufsize=0,env=env,umask=0o077)
        stack.callback(stop,app)
        binding=cue(app,READY if portable else BIND,custody=bool(custody))
        local,xid=int(binding[4]),int(binding[5])
        need(binding[1]==nonce and int(binding[2])==app.pid and owned(app,godot) and server_owned()
             and (xid==0 if portable else 1<xid<=0x1fffffff),"fixture_process_ready")
        if not portable:
            for key,value in creds.items():
                stack.callback(os.environ.pop,key,None)
                os.environ[key]=value
            identity=subprocess.check_output(["xdotool","getwindowpid",str(xid)],env=dict(os.environ,**creds),
                                             timeout=2,stderr=subprocess.DEVNULL)
            need(identity.strip()==str(app.pid).encode("ascii") and owned(app,godot) and server_owned(),
                 "fixture_window_pid")
            # Known exact receiver on the dedicated authenticated display
            # (there is no WM). Administrative focus only; no input.
            focus(creds,xid)
            window=OwnedOpeningWindow(creds["DISPLAY"],xid,24,"port",app.pid,exact_focus=True)
            owner=stack.enter_context(_owner_scope(window))
            # Administrative focus may precede the first completed draw.
            # Only the subsequent, same-identity READY and optical cohort
            # can establish that the generated owner actually drew.
            ready=cue(app,READY,custody=bool(custody))
            need(ready.groups()==binding.groups() and owned(app,godot) and server_owned(),
                 "fixture_ready_retargeted")

            def verify():
                need(owned(app,godot) and server_owned(),"fixture_receiver_lost")
                owner.check()

            def sample():
                verify()
                _same_window(owner.view,owner.root,None,window)
                frame_image=_app_image(owner.view,window)
                _same_window(owner.view,owner.root,None,window)
                verify()
                return frame_image

            if custody:
                verify()
                who=custody_ready(app,nonce,local,xid)
                path=project/"fixture-writer"
                before=old_packet(path)
                need(before[0]==who,"fixture_custody_identity")
                with recorder(window,factory=PassiveActorInput) as listen:
                    listen.check_clear(focus=True)

                    def recorded_sample():
                        listen.pump(time.monotonic_ns())
                        return sample()

                    stable=cohort(recorded_sample,1,19,bytes(16))
                    now=old_packet(path)
                    need(now[0]==who and now[1]>before[1],"fixture_writer_progress")
                    listen.finish() # Real RECORD_END on the active RECORD connection.
                    ended=record_ended(listen)
                retired(listen,ended) # Not just disconnect/error/quiet state.
                verify()
                need(inherited_pipe(app,app.stdin),"fixture_custody_pipe")
            else:
                stable=cohort(sample,1,19,bytes(16))
        fd=app.stdin.fileno()
        request=frame(challenge.hex().encode("ascii"),nonce,app.pid,19,local,
                      xid+int(custody=="wrong_identity"))
        write(fd,request)
        if custody in ("wrong_identity","duplicate"):
            if custody=="duplicate":
                write(fd,request)
            app.stdin.close()
            end=time.monotonic_ns()+DRAW_CUE_NS
            for _ in range(8):
                line=channel_line(app,end,"eof")
                need(line!=b"FX_SEED_DONE\n","fixture_replayed_handoff")
                if line in (b"FX_SEED_REFUSED identity\n",b"FX_SEED_REFUSED eof\n"):
                    expected=b"FX_SEED_REFUSED identity\n" if custody=="wrong_identity" else b"FX_SEED_REFUSED eof\n"
                    need(line==expected and app.wait(timeout=3)==1,"fixture_custody_bad_control")
                    return
            raise Unobserved("fixture_custody_bad_control")
        ack=cue(app,ACK,custody=bool(custody))
        need(ack[1]==challenge.hex().encode("ascii") and ack[2]==nonce
             and (int(ack[3]),int(ack[6]),int(ack[7]))==(app.pid,local,xid)
             and owned(app,godot) and server_owned(),"fixture_seed_ack")
        if custody:
            def fenced_sample():
                need(old_packet(path)==frozen,"fixture_writer_not_fenced")
                rgb=sample()
                need(old_packet(path)==frozen,"fixture_writer_not_fenced")
                return rgb

            try:
                frozen=custody_fence(app,challenge,who,path,now[1])
                cohort(fenced_sample,2,20,challenge,stable)
                need(custody!="leak","fixture_still_writing_pass")
                verify()
                need(inherited_pipe(app,app.stdin) and old_packet(path)==frozen,"fixture_custody_fence")
            except Unobserved as exc:
                if custody=="leak" and str(exc)=="fixture_writer_not_fenced":
                    return
                raise
        if not portable and not custody:
            try:
                cohort(sample,2,20,challenge,stable)
            except Unobserved as exc:
                if freeze and str(exc)=="fixture_x_eof_frozen_drawable":
                    return
                raise
            need(not freeze,"fixture_frozen_named_pass")
        app.stdin.close() # Only now can the worker observe EOF.
        need(channel_line(app,time.monotonic_ns()+3_000_000_000,"eof")==b"FX_SEED_DONE\n"
             and app.wait(timeout=3)==0,"fixture_final")
        if custody:
            need(old_packet(path)==frozen,"fixture_writer_not_fenced")


class OpticalTests(unittest.TestCase):
    @staticmethod
    def picture(phase,serial,gen,nonce):
        from PIL import Image, ImageDraw
        img=Image.new("RGB",(640,480))
        d=ImageDraw.Draw(img)
        for rect,tone in (((80,130,559,349),"blue"),((95,165,244,319),"red"),((390,165,539,319),(0,255,0))):
            d.rectangle(rect,fill=tone)
        def code(v,n,x,y):
            for i in range(n):
                d.rectangle((x+i*12,y,x+i*12+7,y+7),fill="white" if (v>>i)&1 else "black")
        code(phase,2,35,22)
        code(serial,8,35,50)
        code(gen,8,35,75)
        for i,b in enumerate(nonce):
            code(b,8,35+(i%4)*104,382+(i//4)*14)
        return img

    def test_exact_pixels_and_full_challenge(self):
        nonce=bytes(range(16))
        self.assertEqual(optical(self.picture(2,3,20,nonce))[:4],(2,3,20,nonce))
        img=self.picture(1,2,19,bytes(16))
        img.putpixel((252,150),(0,0,254))
        self.assertIsNone(optical(img))

    def test_missing_line_reports_only_fixed_phase_and_child_state(self):
        from unittest.mock import Mock,patch
        app=Mock()
        with patch(__name__+".read_line",side_effect=Unobserved("fixture_channel_read")):
            for phase in ("bind","ready","ack","eof"):
                for status,suffix in ((None,"waiting"),(2,"refused"),(-11,"exited")):
                    app.poll.return_value=status
                    with self.subTest(phase=phase,status=status):
                        with self.assertRaisesRegex(Unobserved,f"^fixture_{phase}_channel_{suffix}$"):
                            channel_line(app,50,phase)
            with self.assertRaises(ValueError):
                channel_line(app,50,"arbitrary-provider-text")

    def test_extra_cold_boot_time_is_only_for_the_pre_capture_binding(self):
        from unittest.mock import Mock,patch
        app=Mock()
        tail=b" "+b"1"*32+b" 123 19 321 10485\n"
        for expression,phase,message,budget in (
            (BIND,"bind",b"FX_SEED_BIND"+tail,12_000_000_000),
            (READY,"ready",b"FX_SEED_READY"+tail,5_000_000_000),
            (ACK,"ack",b"FX_SEED_ACK "+b"2"*32+b" "+b"1"*32+b" 123 19 20 321 10485\n",5_000_000_000),
        ):
            with self.subTest(phase=phase), patch("time.monotonic_ns",return_value=73), \
                 patch(__name__+".channel_line",return_value=message) as line:
                self.assertIsNotNone(cue(app,expression))
                line.assert_called_once_with(app,73+budget,phase)

    def test_binding_and_completed_draw_are_distinct(self):
        same=b" "+b"1"*32+b" 123 19 321 10485\n"
        bind=BIND.fullmatch(b"FX_SEED_BIND"+same)
        ready=READY.fullmatch(b"FX_SEED_READY"+same)
        self.assertIsNone(READY.fullmatch(b"FX_SEED_BIND"+same))
        self.assertIsNone(BIND.fullmatch(b"FX_SEED_READY"+same))
        self.assertEqual(bind.groups(),ready.groups())
        wrong=READY.fullmatch(b"FX_SEED_READY"+same.replace(b" 10485",b" 10486"))
        self.assertNotEqual(bind.groups(),wrong.groups())

    def test_custody_refuses_before_end_and_until_record_context_closes(self):
        from types import SimpleNamespace
        tap=object.__new__(PassiveActorInput)
        tap.state,tap.context,tap.error,tap.pair="ready",13,False,SimpleNamespace(invalid=False)
        for state,context,error,invalid in (("ready",13,False,False),("ending",13,False,False),
                                              ("ended",0,False,False),("ended",13,True,False),
                                              ("ended",13,False,True),("closing",0,False,False)):
            with self.subTest(state=state,context=context,error=error,invalid=invalid):
                tap.state,tap.context,tap.error,tap.pair.invalid=state,context,error,invalid
                with self.assertRaisesRegex(Unobserved,"^fixture_recorder_end$"):
                    record_ended(tap)
        tap.state,tap.context,tap.error,tap.pair.invalid="ended",13,False,False
        proof=record_ended(tap)
        with self.assertRaisesRegex(Unobserved,"^fixture_recorder_end$"):
            retired(tap,proof)
        tap.state,tap.context="closing",0
        for other in (None,object(),SimpleNamespace(**vars(tap))):
            with self.assertRaisesRegex(Unobserved,"^fixture_recorder_end$"):
                retired(tap,other)
        self.assertIsNone(retired(tap,proof))

    def test_fence_must_agree_with_exact_scene_vm_and_retired_writer(self):
        from types import SimpleNamespace
        from unittest.mock import patch
        who=b"b"*32+b" 123 31 77 32 -33"
        challenge=b"a"*16
        req=b"FX_CUSTODY_FENCED "+challenge.hex().encode()+b" "+who+b" 19\n"
        fake=SimpleNamespace()
        with patch(__name__+".channel_line",return_value=req),patch(__name__+".old_packet",return_value=(who,19)):
            self.assertEqual(custody_fence(fake,challenge,who,None,19),(who,19))
        for row,key,number,why in (
            (req,who,20,"fixture_writer_not_fenced"),
            (req.replace(b" 32 -33 ",b" 32 -34 "),who,19,"fixture_custody_fence"),
            (req.replace(b" 32 -33 ",b" 34 -33 "),who,19,"fixture_custody_fence"),
            (req.replace(b" 77 ",b" 78 "),who,19,"fixture_custody_fence"),
            (req.replace(b" 19\n",b" 18\n"),who,19,"fixture_custody_fence"),
        ):
            with self.subTest(why=why,row=row):
                with patch(__name__+".channel_line",return_value=row),patch(__name__+".old_packet",return_value=(key,number)):
                    with self.assertRaisesRegex(Unobserved,f"^{why}$"):
                        custody_fence(fake,challenge,who,None,19)

    def test_custody_cue_before_ready_or_ack_is_a_refusal_not_skipped(self):
        from unittest.mock import Mock,patch
        app=Mock()
        for matcher in (BIND,READY,ACK):
            with patch(__name__+".channel_line",return_value=b"FX_CUSTODY_FENCED early\n"):
                with self.assertRaisesRegex(Unobserved,"^fixture_custody_order$"):
                    cue(app,matcher,custody=True)

    def test_duplicate_frame_cannot_complete_cohort(self):
        from unittest.mock import Mock,patch
        nonce=bytes(range(16))
        row=self.picture(2,1,20,nonce)
        sample=Mock(side_effect=[row,row,row,row])
        with patch("time.monotonic",side_effect=[0,0,1,2,3,4]),patch("time.sleep"):
            with self.assertRaisesRegex(Unobserved,"fixture_x_eof_frozen_drawable"):
                cohort(sample,2,20,nonce)
        sample=Mock(side_effect=[self.picture(2,i,20,nonce) for i in range(1,5)])
        self.assertTrue(cohort(sample,2,20,nonce))


def main():
    if sys.argv[1:]==["--self-test"]:
        unittest.main(argv=[sys.argv[0]])
        return
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot",type=Path,required=True)
    parser.add_argument("--xvfb",type=Path,default=Path("/usr/bin/Xvfb"))
    cases=parser.add_mutually_exclusive_group()
    cases.add_argument("--portable",action="store_true")
    cases.add_argument("--custody",action="store_true")
    args=parser.parse_args()
    need(not any(os.environ.get(k) for k in DONT),"fixture_ambient")
    godot=args.godot.resolve(strict=True)
    if args.portable:
        run(godot,None,portable=True)
        print("GENERATED_GODOT_SEED_PIPE=PASS x11=NOT_RUN authored=NOT_RUN")
    else:
        xvfb=args.xvfb.resolve(strict=True)
        need(xvfb.name=="Xvfb","fixture_wrong_xvfb")
        if args.custody:
            for case in ("valid","leak","wrong_identity","duplicate"):
                run(godot,xvfb,custody=case)
            print("GENERATED_GODOT_CUSTODY=PASS recorder_end=true writer_fenced=true refused_controls=3 input=NONE authored=NOT_RUN")
        else:
            run(godot,xvfb)
            print("GENERATED_GODOT_SEED_POSITIVE=OBSERVED",flush=True)
            run(godot,xvfb,freeze=True)
            print("GENERATED_GODOT_SEED_X11=PASS request_draws=4 eof_draws=4 frozen_refused=true input=NONE authored=NOT_RUN")


if __name__=="__main__":
    try:
        main()
    except (OSError,ValueError,TypeError,RuntimeError,subprocess.SubprocessError) as exc:
        code=str(exc)
        print("GENERATED_GODOT_SEED=NOT_RUN reason="+
              (code if re.fullmatch(r"fixture_[a-z0-9_]{2,80}",code) else "fixture_setup"),
              file=sys.stderr)
        raise SystemExit(1) from None
