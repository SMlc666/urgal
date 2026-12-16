#!/usr/bin/env python3
"""Local authored Godot process rehearsal; no desktop or protected mode."""
import argparse
import os
from pathlib import Path
import re
import secrets
import select
import struct
import stat
import subprocess
import sys
import tempfile
import time
import unittest

HERE = Path(__file__).resolve()
ROOT = HERE.parents[2]
sys.path.insert(0,str(ROOT/"tools"/"sr_runtime_observer"))
from hosted_port_room_route import RoomProjection

HEX = rb"[0-9a-f]{32}"
UINT = rb"[1-9][0-9]{0,9}"
OID = rb"-?[1-9][0-9]{0,18}"
READY = re.compile(rb"GODOT_SEED2_READY (" + HEX + rb") (" + UINT + rb") (" + UINT +
                   rb") (" + OID + rb") (" + OID + rb")")
ACK = re.compile(rb"GODOT_SEED2_ACK (" + HEX + rb") (" + HEX + rb") (" + UINT + rb") (" +
                 UINT + rb") (" + UINT + rb") (" + OID + rb") (" + OID + rb")")
SEED = b"actor wait 1162"
CASES = ("positive","wrong-receiver","stale-generation","trailing","early-eof")


def need(ok, label):
    if not ok:
        raise ValueError(label)


def marker(fd, seconds):
    """Do not return engine logs or dump raw malformed protocol rows."""
    end = time.monotonic()+seconds
    line = bytearray()
    for _ in range(8192):
        left = end-time.monotonic()
        if left <= 0 or not select.select([fd],[],[],left)[0]:
            break
        item = os.read(fd,1)
        if not item:
            break
        if item == b"\n":
            if line.startswith(b"GODOT_SEED2_"):
                return bytes(line)
            line.clear()
        else:
            line.extend(item)
            if len(line)>512:
                break
    raise ValueError("process_marker_missing")


def frame(challenge,nonce,pid,prior,root_id,vm_id):
    payload = b"SEED2 %s %s %d %d %d %d\n" % (challenge,nonce,pid,prior,root_id,vm_id)
    need(78<=len(payload)<=160,"process_frame_size")
    return struct.pack("<I",len(payload))+payload


def match_ready(raw,nonce,pid):
    row = READY.fullmatch(raw)
    need(row is not None and row[1]==nonce and int(row[2])==pid,"process_ready_identity")
    return tuple(int(v) for v in row.groups()[2:])


def match_ack(raw,challenge,nonce,pid,prior,root_id,vm_id):
    row = ACK.fullmatch(raw)
    need(row is not None and row[1]==challenge and row[2]==nonce and
         tuple(int(v) for v in row.groups()[2:]) == (pid,prior,prior+1,root_id,vm_id),
         "process_ack_identity")


def owned(app, godot):
    try:
        return app.poll() is None and Path(f"/proc/{app.pid}/exe").resolve(strict=True)==godot
    except OSError:
        return False


def write(fd,payload):
    need(os.write(fd,payload)==len(payload),"process_write")


def private_bytes(path):
    with os.fdopen(os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK),"rb") as stream:
        node=os.fstat(stream.fileno())
        need(stat.S_ISREG(node.st_mode) and node.st_uid==os.getuid() and node.st_nlink==1
             and stat.S_IMODE(node.st_mode)==0o600 and 1<=node.st_size<=80,"process_private_file")
        raw=stream.read(81)
    need(len(raw)==node.st_size,"process_private_file")
    return raw



def progress_marker(raw, phase):
    limits = {"REQUEST": b"REQUEST", "EOF": b"EOF"}
    row = re.fullmatch(rb"GODOT_SEED2_IDLE_"+limits[phase]+rb" ("+UINT+rb")",raw)
    need(row is not None,"process_loop_marker")
    return int(row[1])


def frame_marker(raw, challenge, generation, request_count):
    row=re.fullmatch(rb"GODOT_SEED2_BOUND ("+HEX+rb") ("+UINT+rb") ("+UINT+rb")",raw)
    need(row is not None and row[1]==challenge and int(row[2])==generation
         and int(row[3])>request_count,"process_loop_bound")
    return int(row[3])


def run(godot, game, case, *, loop_control=False):
    with tempfile.TemporaryDirectory(prefix="urgal-godot-seed-") as folder:
        private=Path(folder).resolve()
        nonce=secrets.token_hex(16).encode("ascii")
        challenge=secrets.token_hex(16).encode("ascii")
        env={"PATH":"/usr/bin:/bin","HOME":folder,"XDG_DATA_HOME":folder,"XDG_CONFIG_HOME":folder,
             "XDG_CACHE_HOME":folder,"TMPDIR":folder,"LC_ALL":"C.UTF-8","URGAL_SR_DIR":str(game),
             "URGAL_TEST_SEED_PIPE_DIR":str(private),"URGAL_TEST_SEED_PIPE_NONCE":nonce.decode("ascii")}
        script = "prove_hy_a01_seed_process_loop.gd" if loop_control else "prove_hy_a01_seed_process_pipe.gd"
        app=subprocess.Popen([str(godot),"--headless","--audio-driver","Dummy","--path",str(ROOT),
                              "--script",f"tests/kogado_hy/{script}",
                              "--","--actor-batch-writer"],env=env,stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE,stderr=subprocess.PIPE,bufsize=0,umask=0o077)
        try:
            fd_in,fd_out=app.stdin.fileno(),app.stdout.fileno()
            reader=RoomProjection(private/"letter-state",nonce.decode("ascii"),actor_motion=True,env12_enabled=True)
            prior,window_id,vm_id=match_ready(marker(fd_out,100),nonce,app.pid)
            need(owned(app,godot) and reader._payload()==(prior,SEED),"process_legacy_seed")
            request_count = progress_marker(marker(fd_out,4),"REQUEST") if loop_control else 0
            need(not loop_control or request_count>=4,"process_loop_request_progress")
            if case != "early-eof":
                write(fd_in,frame(challenge,nonce,app.pid,prior-int(case=="stale-generation"),
                                  window_id,vm_id+int(case=="wrong-receiver")))
            refused=case in ("wrong-receiver","stale-generation","early-eof")
            if refused:
                app.stdin.close()
                need(marker(fd_out,4)==b"GODOT_SEED2_REFUSED request","process_request_not_refused")
                need(owned(app,godot) and reader.previous==prior,"process_refusal_order")
                # The fixture deliberately leaves the old seed untouched.
                # Read exact bytes without requalifying that possibly aged row.
                need(private_bytes(private/"letter-state")==b"%s %d %s" % (nonce,prior,SEED),
                     "process_refusal_wrote_seed")
            else:
                bound = frame_marker(marker(fd_out,4),challenge,prior+1,request_count) if loop_control else 0
                match_ack(marker(fd_out,4),challenge,nonce,app.pid,prior,window_id,vm_id)
                need(owned(app,godot) and reader._payload()==(prior+1,SEED),"process_new_seed")
                if loop_control:
                    need(progress_marker(marker(fd_out,4),"EOF")>=bound+4 and owned(app,godot),
                         "process_loop_eof_progress")
                if case=="trailing":
                    write(fd_in,b"!")
                app.stdin.close()
                expected=(b"GODOT_SEED2_REFUSED trailing" if case=="trailing" else
                          b"GODOT_SEED2_DONE source_1162 no_post_seed_input")
                need(marker(fd_out,4)==expected,"process_final_marker")
                need(private_bytes(private/"letter-state")==b"%s %d other" % (nonce,prior+2),
                     "process_revoke_missing")
            need(app.wait(timeout=4)==(0 if case=="positive" else 1),"process_exit")
            extra=app.stdout.read(8193)
            err=app.stderr.read(8193)
            need(len(extra)<8193 and len(err)<8193 and b"GODOT_SEED2_" not in extra
                 and b"SCRIPT ERROR" not in err and b"ObjectDB instances" not in err,
                 "process_tail")
        finally:
            if not app.stdin.closed:
                app.stdin.close()
            if app.poll() is None:
                app.terminate()
                try:
                    app.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    app.kill()
                    app.wait(timeout=2)
            app.stdout.close()
            app.stderr.close()


class WireTest(unittest.TestCase):
    def test_framing_and_signed_internal_id(self):
        a,b = b"a"*32,b"b"*32
        raw = frame(a,b,10,20,30,-40)
        self.assertEqual(struct.unpack("<I",raw[:4])[0],len(raw[4:]))
        self.assertEqual(raw[4:],b"SEED2 "+a+b" "+b+b" 10 20 30 -40\n")
        self.assertEqual(match_ready(b"GODOT_SEED2_READY "+b+b" 10 20 30 -40",b,10),(20,30,-40))

    def test_provisional_ack_requires_exact_identity_renewed_generation_and_challenge(self):
        a,b = b"a"*32,b"b"*32
        proof = b"GODOT_SEED2_ACK "+a+b" "+b+b" 10 20 21 30 -40"
        match_ack(proof,a,b,10,20,30,-40)
        for replacement in (proof.replace(b" 10 ",b" 11 "),proof.replace(b" 21 ",b" 20 "),
                            proof.replace(b" -40",b" -41"),proof+b" extra",proof.replace(a,b,1)):
            with self.subTest(replacement=replacement),self.assertRaisesRegex(ValueError,"process_ack_identity"):
                match_ack(replacement,a,b,10,20,30,-40)


    def test_loop_markers_require_distinct_new_submitted_frame(self):
        a=b"a"*32
        self.assertEqual(progress_marker(b"GODOT_SEED2_IDLE_REQUEST 4","REQUEST"),4)
        self.assertEqual(frame_marker(b"GODOT_SEED2_BOUND "+a+b" 9 5",a,9,4),5)
        for row in (b"GODOT_SEED2_BOUND "+a+b" 8 5",b"GODOT_SEED2_BOUND "+a+b" 9 4",
                    b"GODOT_SEED2_BOUND "+b"b"*32+b" 9 5"):
            with self.assertRaisesRegex(ValueError,"process_loop_bound"):
                frame_marker(row,a,9,4)


def main():
    if sys.argv[1:]==["--self-test"]:
        unittest.main(argv=[sys.argv[0]])
        return
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--godot",type=Path,required=True)
    cli.add_argument("--game",type=Path,required=True)
    cli.add_argument("--case",choices=CASES,default="positive")
    cli.add_argument("--loop-control",action="store_true")
    opt=cli.parse_args()
    if opt.case=="early-eof" and not opt.loop_control:
        cli.error("--case early-eof needs --loop-control")
    run(opt.godot.resolve(strict=True),opt.game.resolve(strict=True),opt.case,loop_control=opt.loop_control)
    verdict="PASS" if opt.case=="positive" else "EXPECTED_REFUSAL"
    label="PORT_A01_GODOT_LOOP" if opt.loop_control else "PORT_A01_GODOT_PIPE"
    witness=" requested_cpu_submissions=PASS" if opt.loop_control and opt.case=="positive" else ""
    print(f"{label}={verdict} case={opt.case} stop=1162 no_post_seed_input=true{witness} x11=NOT_RUN original=NOT_RUN")


if __name__=="__main__":
    try:
        main()
    except (OSError,ValueError,RuntimeError,subprocess.SubprocessError) as exc:
        label=str(exc)
        if not re.fullmatch(r"process_[a-z_]{1,60}",label):
            label="process_setup_or_timeout"
        print(f"PORT_A01_GODOT_PIPE=NOT_RUN reason={label}",file=sys.stderr)
        raise SystemExit(1) from None
