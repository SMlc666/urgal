#!/usr/bin/env python3
"""Check a private co-capture. Timestamps are host receipt, not speaker playback."""
import argparse
import json
from pathlib import Path
import re

from sr_accept import EXE_SHA

MAX_BYTES = 2 * 1024 * 1024
DIGEST = re.compile(r"[0-9a-f]{64}")
RUN = re.compile(r"[0-9a-f]{20}")
OPENING = (("start_callback","0x00442ea8"),("a01_request","0x00420744"),
           ("scene_loaded","0x00435453"),("vm_batch_end","0x00424abd"))

def stamp(row):
    n = row.get("host_monotonic_ns")
    if type(n) is not int or n <= 0:
        raise ValueError("invalid host clock")
    return n

def digest(row,key):
    return isinstance(row.get(key),str) and DIGEST.fullmatch(row[key]) is not None

def ordered(rows):
    return all(stamp(a) <= stamp(b) for a,b in zip(rows,rows[1:]))

def check(capture):
    if capture.get("exe_sha256") != EXE_SHA or not RUN.fullmatch(capture.get("run","")):
        raise ValueError("unverified original/run identity")
    vm,frames,mix=(capture[k] for k in ("vm","frames","mix"))
    if not all(isinstance(x,list) for x in (vm,frames,mix)) or len(vm)>2048 or len(frames)>100 or len(mix)>800:
        raise ValueError("invalid evidence budget")
    if not all(ordered(x) for x in (vm,frames,mix)):
        raise ValueError("evidence out of order")
    if len(vm)<4:
        raise ValueError("incomplete opening trace")
    pid=vm[0].get("target_pid")
    if type(pid) is not int or pid<=0:
        raise ValueError("invalid original PID")
    for i,row in enumerate(vm,1):
        if (row.get("target_pid")!=pid or row.get("source")!="sr_vm" or row.get("profile")!="opening"
                or row.get("exe_sha256")!=EXE_SHA or row.get("seq")!=i):
            raise ValueError("mixed debugger targets")
    if tuple((r.get("event"), r.get("site")) for r in vm[:4])!=OPENING:
        raise ValueError("unproven opening chronology")
    load=vm[2]
    if (load.get("alias")!="a01" or load.get("script_id")!=1 or load.get("return_byte")!=1
            or load.get("script_checksum")!=0x306B85E3 or load.get("halted")!=0):
        raise ValueError("unproven original scene load")
    if any(not digest(f,"frame_sha256") for f in frames):
        raise ValueError("invalid frame hashes")
    if any(b.get("block")!=i or b.get("frames")!=4410 or b.get("rate")!=44100
           or type(b.get("nonzero_samples")) is not int or not 0<=b["nonzero_samples"]<=8820
           or not digest(b,"sha256") for i,b in enumerate(mix,1)):
        raise ValueError("invalid private mix stream")
    after=[f for f in frames if stamp(f)>=stamp(load)]
    played=[b for b in mix if stamp(b)>=stamp(load) and b["nonzero_samples"]>0]
    if len(after)<2 or not played:
        raise ValueError("post-load frame or non-silent mix evidence absent")
    return {"status":"CO_CAPTURED","run":capture["run"],"target_pid":pid,"first_batch_pc":vm[3]["pc"],
            "post_load_frames":len(after),"post_load_nonzero_mix_blocks":len(played),
            "first_click_wait":any(r.get("event")=="first_wait" and r.get("pc")==0x86 for r in vm),
            "clock":"host_receipt_not_device_playback"}

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("capture",type=Path)
    p=ap.parse_args().capture
    try:
        if p.is_symlink() or p.stat().st_size>MAX_BYTES:
            raise ValueError("capture size")
        print(json.dumps(check(json.loads(p.read_text())),sort_keys=True))
        return 0
    except (AttributeError,KeyError,OSError,TypeError,ValueError) as exc:
        print(json.dumps({"status":"UNVERIFIED","reason":str(exc)}))
        return 1

if __name__=="__main__":
    raise SystemExit(main())
