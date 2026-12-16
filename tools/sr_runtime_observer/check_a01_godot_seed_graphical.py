#!/usr/bin/env python3
"""Explicit private authored-port X11 seed rehearsal; no post-seed input."""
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
from types import SimpleNamespace
import unittest

from check_a01_godot_seed_process import (
    UINT, SEED, frame, frame_marker, marker, match_ack, match_ready,
    owned, private_bytes, progress_marker, write,
)
from hosted_port_room_route import _owner_scope
from opening_a01_actor_tail import SOURCE, Wait, _preserved, _visible
from opening_a01_actor_tail_bridge import _app_image, _bracket, _same_window
from opening_escape_stable import NS_MS, Unobserved
from opening_first_route import OwnedOpeningWindow

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"tools"/"hosted_synthetic"))
from check_a01_seed_private_channel import _display, stop
from check_godot_seed_drawable import DONT, focus

CASES = ("positive","wrong-receiver")
WINDOW = re.compile(rb"GODOT_SEED2_WINDOW ("+UINT+rb") ("+UINT+rb")")
DRAW = re.compile(rb"GODOT_SEED2_DRAW (REQUEST|BOUND|EOF) ("+UINT+rb") ("+UINT+rb") ([123])")
BODY = (62,333,542,391)
BYTE_PATH = "letter-state"


def need(ok, why):
    if not ok:
        raise Unobserved(why)


def match_window(raw, pid):
    row = WINDOW.fullmatch(raw)
    need(row is not None and int(row[1]) == pid and 1 < int(row[2]) <= 0x1fffffff,
         "graph_window_marker")
    return int(row[2])


def check_draw(raw, phase, xid, generation, number):
    row = DRAW.fullmatch(raw)
    need(row is not None and row[1] == phase and tuple(map(int,row.groups()[1:])) == (xid,generation,number),
         "graph_draw_marker")


def sample_seed(nonce, generation, read, verify, hierarchy, pixels, *,
                previous=None, clock=time.monotonic_ns):
    expected = b"%s %d %s" % (nonce,generation,SEED)

    def typed():
        return Wait(SOURCE) if read() == expected else None

    # Fixture-specific stable bracket around the exact published, already
    # parked generation; it is not the live renewable RoomProjection lease.
    row = _bracket(SimpleNamespace(scope=object()),typed,verify,hierarchy,pixels,clock)
    need(0 <= row.interval.end-row.interval.begin <= 250*NS_MS, "graph_capture_span")
    need(row.before == row.after == Wait(SOURCE),"graph_typed_wait")
    need(_visible(row),"graph_scene")
    if previous is not None:
        need(_preserved(previous,row.image) and previous.crop(BODY).tobytes() == row.image.crop(BODY).tobytes(),
             "graph_seed_changed")
    return row.image


def run(godot, game, xbin, case):
    with ExitStack() as stack:
        folder = stack.enter_context(tempfile.TemporaryDirectory(prefix="urgal-godot-seed-"))
        private = Path(folder).resolve()
        _,credentials,x_owned = _display(stack,private,xbin)
        nonce,challenge = [secrets.token_hex(16).encode("ascii") for _ in range(2)]
        env = {"PATH":"/usr/bin:/bin","HOME":folder,"XDG_DATA_HOME":folder,"XDG_CONFIG_HOME":folder,
               "XDG_CACHE_HOME":folder,"TMPDIR":folder,"LC_ALL":"C.UTF-8","LIBGL_ALWAYS_SOFTWARE":"1",
               "URGAL_SR_DIR":str(game),"URGAL_TEST_SEED_PIPE_DIR":str(private),
               "URGAL_TEST_SEED_PIPE_NONCE":nonce.decode("ascii"),**credentials}
        with tempfile.TemporaryFile(dir=private) as err:
            app = subprocess.Popen([str(godot),"--display-driver","x11","--rendering-method","gl_compatibility",
                                     "--audio-driver","Dummy","--resolution","640x480","--position","0,0",
                                     "--path",str(ROOT),"--script","tests/kogado_hy/prove_hy_a01_seed_graphical.gd",
                                     "--","--actor-batch-writer"],env=env,stdin=subprocess.PIPE,
                                    stdout=subprocess.PIPE,stderr=err,bufsize=0,umask=0o077)
            stack.callback(stop,app)
            fd_in,fd_out = app.stdin.fileno(),app.stdout.fileno()
            read = lambda: private_bytes(private/BYTE_PATH)
            xid = match_window(marker(fd_out,10),app.pid)

            def verify_proc():
                need(owned(app,godot) and x_owned(),"graph_process_owner")

            verify_proc()
            pid_prop = subprocess.check_output(["/usr/bin/xdotool","getwindowpid",str(xid)],env=env,
                                               timeout=2,stderr=subprocess.DEVNULL)
            need(pid_prop.strip()==str(app.pid).encode("ascii"),"graph_window_owner")
            verify_proc()
            for k,v in credentials.items():
                stack.callback(os.environ.pop,k,None)
                os.environ[k] = v
            # One administrative focus call scoped to the verified test XID
            # on the fresh dedicated display. Does not generate key/button/motion.
            focus(credentials,xid)
            window = OwnedOpeningWindow(credentials["DISPLAY"],xid,24,"port",app.pid,exact_focus=True)
            owner = stack.enter_context(_owner_scope(window))

            def verify():
                verify_proc()
                owner.check()

            def check_setup():
                _same_window(owner.view,owner.root,None,window)

            def collect(generation,previous=None):
                return sample_seed(nonce,generation,read,verify,check_setup,lambda: _app_image(owner.view,window),
                                   previous=previous)

            prior,root_id,vm_id = match_ready(marker(fd_out,120),nonce,app.pid)
            draw_request = marker(fd_out,4)
            check_draw(draw_request,b"REQUEST",xid,prior,1)
            request_count = progress_marker(marker(fd_out,4),"REQUEST")
            need(request_count >= 4,"graph_request_progress")
            first = collect(prior)
            verify()
            write(fd_in,frame(challenge,nonce,app.pid,prior,root_id,vm_id+int(case=="wrong-receiver")))
            if case=="wrong-receiver":
                app.stdin.close()
                need(marker(fd_out,4)==b"GODOT_SEED2_REFUSED request","graph_not_refused")
                collect(prior,first)
            else:
                check_draw(marker(fd_out,4),b"BOUND",xid,prior+1,2)
                bound = frame_marker(marker(fd_out,4),challenge,prior+1,request_count)
                match_ack(marker(fd_out,4),challenge,nonce,app.pid,prior,root_id,vm_id)
                collect(prior+1,first)
                check_draw(marker(fd_out,4),b"EOF",xid,prior+1,3)
                need(progress_marker(marker(fd_out,4),"EOF")>=bound+4,"graph_eof_progress")
                collect(prior+1,first)
                verify()
                app.stdin.close()
                need(marker(fd_out,4)==b"GODOT_SEED2_DONE source_1162 no_post_seed_input","graph_final")
                need(read()==b"%s %d other" % (nonce,prior+2),"graph_revoke_missing")
            need(app.wait(timeout=4)==(0 if case=="positive" else 1),"graph_exit")
            tail = app.stdout.read(8193)
            err.seek(0)
            logs = err.read(16385)
            need(len(tail)<8193 and b"GODOT_SEED2_" not in tail and len(logs)<16385
                 and b"SCRIPT ERROR" not in logs and b"ObjectDB instances" not in logs,"graph_log_tail")


class GeneratedTest(unittest.TestCase):
    def test_draw_rejects_wrong_xid_generation_phase_order(self):
        self.assertEqual(match_window(b"GODOT_SEED2_WINDOW 17 23",17),23)
        with self.assertRaisesRegex(Unobserved,"graph_window_marker"):
            match_window(b"GODOT_SEED2_WINDOW 19 23",17)
        ok = b"GODOT_SEED2_DRAW BOUND 23 11 2"
        check_draw(ok,b"BOUND",23,11,2)
        for bad in (ok.replace(b"23",b"22"),ok.replace(b"11",b"10"),ok[:-1]+b"1",ok+b" extra",ok.replace(b"BOUND",b"EOF")):
            with self.assertRaisesRegex(Unobserved,"graph_draw_marker"):
                check_draw(bad,b"BOUND",23,11,2)

    def test_readback_rejects_lost_owner_torn_seed_scene_and_body(self):
        from PIL import Image
        from unittest.mock import Mock,patch
        nonce = b"b"*32
        good = b"%s 11 %s" % (nonce,SEED)
        changed = b"%s 12 %s" % (nonce,SEED)
        image = Image.new("RGB",(640,480))
        verify = Mock()
        with self.assertRaisesRegex(Unobserved,"graph_scene"):
            sample_seed(nonce,11,lambda:good,verify,lambda:None,lambda:image)
        with patch(__name__+"._visible",return_value=True):
            for rows in ((good,changed),(changed,good),(changed,changed)):
                with self.assertRaisesRegex(Unobserved,"graph_typed_wait"):
                    sample_seed(nonce,11,Mock(side_effect=rows),verify,lambda:None,lambda:image)
            foreign = Mock(side_effect=[None,Unobserved("graph_process_owner")])
            with self.assertRaisesRegex(Unobserved,"graph_process_owner"):
                sample_seed(nonce,11,lambda:good,foreign,lambda:None,lambda:image)
            before = image.copy()
            before.putpixel((100,350),(255,255,255))
            with self.assertRaisesRegex(Unobserved,"graph_seed_changed"):
                sample_seed(nonce,11,lambda:good,verify,lambda:None,lambda:image,previous=before)
            self.assertIs(sample_seed(nonce,11,lambda:good,verify,lambda:None,lambda:image,previous=image),image)


def main():
    if sys.argv[1:]==["--self-test"]:
        unittest.main(argv=[sys.argv[0]])
        return
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot",type=Path,required=True)
    parser.add_argument("--game",type=Path,required=True)
    parser.add_argument("--xvfb",type=Path,required=True)
    parser.add_argument("--case",choices=CASES,default="positive")
    args = parser.parse_args()
    need(not any(os.environ.get(k) for k in DONT),"graph_ambient_display_or_assets")
    godot,game,xbin = (v.resolve(strict=True) for v in (args.godot,args.game,args.xvfb))
    need(xbin.name=="Xvfb" and xbin.is_file() and game.is_dir(),"graph_fixture_paths")
    run(godot,game,xbin,args.case)
    verdict = "PASS" if args.case=="positive" else "EXPECTED_REFUSAL"
    print(f"PORT_A01_GODOT_GRAPHICAL={verdict} case={args.case} stop=1162 post_seed_input=NONE original=NOT_RUN")


if __name__=="__main__":
    try:
        main()
    except (Unobserved,ValueError,OSError,RuntimeError,TypeError,subprocess.SubprocessError) as exc:
        reason = str(exc)
        if not re.fullmatch(r"(graph|fixture_x)_[a-z0-9_]{1,75}",reason):
            reason = "graph_setup_or_transport"
        print("PORT_A01_GODOT_GRAPHICAL=NOT_RUN reason="+reason,file=sys.stderr)
        raise SystemExit(1) from None
