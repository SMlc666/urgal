#!/usr/bin/env python3
"""Private first-edge inherited pipe and explicit authored *headless* control."""
import argparse
from dataclasses import dataclass
import os
from pathlib import Path
import re
import secrets
import select
import stat
import struct
import subprocess
import sys
import tempfile
import time

from check_a01_godot_seed_process import owned, private_bytes, write

ROOT = Path(__file__).resolve().parents[2]
HEX = rb"[0-9a-f]{32}"
NUM = rb"[1-9][0-9]{0,9}"
OID = rb"-?[1-9][0-9]{0,18}"
MARK = re.compile(rb"A01WIRE (READY|TARGET) ("+HEX+rb") ("+HEX+rb") ("+NUM+rb") ("+OID+
                  rb") ("+OID+rb") ("+NUM+rb") ("+NUM+rb")")
CASES = ("positive","wrong-ack","wrong-end","trailing","early-eof","missing-eof")
AMBIENT = ("DISPLAY","WAYLAND_DISPLAY","XAUTHORITY","KOGADO_SR_DIR","URGAL_SR_DIR","WINEPREFIX")


def require(valid, reason):
    if not valid:
        raise ValueError(reason)


@dataclass(frozen=True)
class Binding:
    challenge: bytes
    nonce: bytes
    pid: int
    window: int
    vm: int
    source: int


def marker(raw, kind, *, challenge, nonce, pid, expected=None):
    row = MARK.fullmatch(raw)
    require(row is not None and (row[1],row[2],row[3],int(row[4]))==(kind,challenge,nonce,pid),
            "wire_marker_identity")
    _,_,_,_,root,vm,seed,sequence = row.groups()
    binding = Binding(challenge,nonce,pid,int(root),int(vm),int(seed))
    generation = int(sequence)
    require((kind==b"READY" and expected is None and generation==binding.source)
            or (kind==b"TARGET" and binding==expected and generation>=binding.source+2),
            "wire_marker_generation")
    return binding,generation


def frame(kind,binding,generation):
    require(kind in (b"ACK",b"END") and type(binding) is Binding and type(generation) is int,
            "wire_frame_scope")
    payload = b"A01%s %s %s %d %d %d %d %d\n" % (kind,binding.challenge,binding.nonce,binding.pid,
                binding.window,binding.vm,binding.source,generation)
    require(80<=len(payload)<=192,"wire_frame_size")
    return struct.pack("<I",len(payload))+payload


class LiveChannel:
    """Only a caller already holding the real same-app binding may use this.

    The owner verifies the anonymous descriptor was inherited by that
    exact Godot process and bound rooted app transport. fstat alone does
    not prove which process has the other endpoint. No injection here.
    """
    def __init__(self,stream,binding,controller,verify_channel):
        from opening_a01_port_first_ack import FirstPortAck
        require(type(controller) is FirstPortAck and type(binding) is Binding
                and controller._generation==binding.source and controller._nonce==binding.nonce,
                "wire_live_binding")
        self.stream,self.bind,self.controller,self.verify = stream,binding,controller,verify_channel
        self.fileno = stream.fileno()
        node = os.fstat(self.fileno)
        require(stat.S_ISFIFO(node.st_mode),"wire_live_descriptor")
        self.node = (node.st_dev,node.st_ino)
        self.phase = "ready"
        self._owned()

    def _owned(self):
        require(not self.stream.closed and self.stream.fileno()==self.fileno,"wire_live_descriptor")
        node = os.fstat(self.fileno)
        require(stat.S_ISFIFO(node.st_mode) and (node.st_dev,node.st_ino)==self.node
                and self.verify(self.bind,self.controller,self.stream) is True,"wire_live_binding")

    def ack(self, receipt):
        require(self.phase=="ready","wire_live_order")
        self.phase = "failed"
        self._owned()
        self.controller.consume_ack(receipt)
        self._owned()
        write(self.fileno,frame(b"ACK",self.bind,self.bind.source))
        self.phase = "ack"

    def end(self, first, last, sealed, target_marker):
        require(self.phase=="ack","wire_live_order")
        self.phase="failed"
        self._owned()
        _,generation=marker(target_marker,b"TARGET",challenge=self.bind.challenge,
                             nonce=self.bind.nonce,pid=self.bind.pid,expected=self.bind)
        finish=self.controller.settle(first,last,sealed)
        require(generation==self.controller._target_generation,"wire_live_generation")
        self._owned()
        write(self.fileno,frame(b"END",self.bind,generation))
        self.stream.close()
        self.phase="end"
        return finish


def cue(fd, seconds):
    end = time.monotonic()+seconds
    line = bytearray()
    for _ in range(16384):
        wait=end-time.monotonic()
        if wait<=0 or not select.select([fd],[],[],wait)[0]:
            break
        char=os.read(fd,1)
        if not char:
            break
        if char==b"\n":
            if line.startswith(b"A01WIRE "):
                return bytes(line)
            line.clear()
        else:
            line.extend(char)
            if len(line)>768:
                break
    raise ValueError("wire_cue_missing")


def headless(godot,game,case):
    # Intentional modeled software input control; never via LiveChannel,
    # the protected runner, XRecord, XTest, an ambient display or Wine.
    with tempfile.TemporaryDirectory(prefix="urgal-first-edge-") as folder:
        root=Path(folder)
        nonce,challenge=(secrets.token_hex(16).encode() for _ in range(2))
        env={"PATH":"/usr/bin:/bin","HOME":folder,"TMPDIR":folder,
             "XDG_CONFIG_HOME":folder,"XDG_DATA_HOME":folder,"XDG_CACHE_HOME":folder,"LC_ALL":"C.UTF-8",
             "URGAL_SR_DIR":str(game),"URGAL_TEST_FIRST_PIPE_DIR":folder,
             "URGAL_TEST_FIRST_PIPE_NONCE":nonce.decode(),"URGAL_TEST_FIRST_PIPE_CHALLENGE":challenge.decode()}
        with tempfile.TemporaryFile(dir=root) as err:
            app=subprocess.Popen([str(godot),"--headless","--audio-driver","Dummy",
                "--path",str(ROOT),"--script","tests/kogado_hy/prove_hy_a01_first_edge_pipe.gd",
                "--","--actor-batch-writer"],env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,
                stderr=err,bufsize=0,umask=0o077)
            try:
                src,seq=marker(cue(app.stdout.fileno(),120),b"READY",challenge=challenge,nonce=nonce,pid=app.pid)
                path=root/"letter-state"
                require(owned(app,godot) and private_bytes(path)==b"%s %d actor wait 1162"%(nonce,seq),
                        "wire_seed_packet")
                pipe=app.stdin.fileno()
                if case!="early-eof":
                    write(pipe,frame(b"ACK",src,seq+int(case=="wrong-ack")))
                if case in ("wrong-ack","early-eof"):
                    app.stdin.close()
                    require(cue(app.stdout.fileno(),3)==b"A01WIRE REFUSED ack","wire_ack_control")
                    require(b"actor batch wait" not in private_bytes(path),"wire_false_target")
                else:
                    _,target=marker(cue(app.stdout.fileno(),6),b"TARGET",challenge=challenge,nonce=nonce,
                                     pid=app.pid,expected=src)
                    require(owned(app,godot) and private_bytes(path)==b"%s %d actor batch wait 1184"%(nonce,target),
                            "wire_target_packet")
                    write(pipe,frame(b"END",src,target+int(case=="wrong-end")))
                    if case=="trailing":
                        write(pipe,b"!")
                    if case!="missing-eof":
                        app.stdin.close()
                    want=b"A01WIRE DONE" if case=="positive" else b"A01WIRE REFUSED end"
                    require(cue(app.stdout.fileno(),3)==want,"wire_end_control")
                    if not app.stdin.closed:
                        app.stdin.close()
                    require(private_bytes(path)==b"%s %d other"%(nonce,target+1),"wire_retirement")
                require(app.wait(timeout=4)==(0 if case=="positive" else 1),"wire_child_exit")
                err.seek(0)
                logs=err.read(16385)
                extra=app.stdout.read(8193)
                require(len(logs)<16385 and b"SCRIPT ERROR" not in logs and b"ObjectDB instances" not in logs
                        and len(extra)<8193 and b"A01WIRE " not in extra,"wire_child_logs")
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


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot",type=Path,required=True)
    parser.add_argument("--game",type=Path,required=True)
    parser.add_argument("--case",choices=CASES,default="positive")
    args=parser.parse_args()
    require(not any(os.environ.get(k) for k in AMBIENT),"wire_ambient_scope")
    headless(args.godot.resolve(strict=True),args.game.resolve(strict=True),args.case)
    status="PASS" if args.case=="positive" else "EXPECTED_REFUSAL"
    print(f"PORT_A01_FIRST_PIPE={status} case={args.case} input=MODELED xrecord=NOT_RUN x11=NOT_RUN original=NOT_RUN")


if __name__=="__main__":
    try:
        main()
    except (OSError,ValueError,RuntimeError,TypeError,subprocess.SubprocessError) as exc:
        why=str(exc)
        print("PORT_A01_FIRST_PIPE=NOT_RUN stage="+
              (why if re.fullmatch(r"wire_[a-z_]{1,60}",why) else "wire_setup_or_timeout"),file=sys.stderr)
        raise SystemExit(1) from None
