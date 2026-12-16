"""Compile/run only the pinned generated producer; emit fixed scoped labels."""
from dataclasses import dataclass
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
from tempfile import TemporaryDirectory

from opening_escape_stable import Interval, NS_MS, Unobserved
import opening_native_first_l_offline as receipt

SOURCE = Path(__file__).with_name("generated_first_hit_callback.c")
PIN = "ea19d8cc469fb8ff6f14163411cb323bbcd9469f19951f1b7c42c3d33fc21d93"
ENV = {"LC_ALL": "C", "PATH": "/usr/bin:/bin"}
CASES = ("owned_press", "wrong_frame", "wrong_callback", "no_key", "missed_key", "foreign_key",
         "stale_after_call", "no_record_control")
STATES = ("modeled_hit", "wrong_frame", "wrong_callback", "no_key", "missed_key", "foreign_key",
          "stale_after_call", "no_record", "scope_refused")
PRE, INPUT, ENTER, EXIT, AFTER, CONTROL_DONE = range(1,7)
WIRE_LIMIT = 2048


@dataclass(frozen=True)
class Capture:
    phase: int
    owner: int
    call: int
    exact_frame: int
    stage: int
    previous: int
    current: int
    slot: int
    tier: int
    score: int
    gauge: int
    streak: int
    draw: int
    scan: int
    down: int


class Refused(ValueError):
    pass


def _source():
    with os.fdopen(os.open(SOURCE, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as file:
        if not stat.S_ISREG(os.fstat(file.fileno()).st_mode):
            raise Refused("scope_refused")
        data=file.read(12001)
    if len(data) > 12000 or sha256(data).hexdigest() != PIN:
        raise Refused("scope_refused")
    return data


def collect(cases):
    """No executable/file/environment arguments. The only executable is built here."""
    if (sys.platform != "linux" or type(cases) not in (list,tuple) or not 1 <= len(cases) <= len(CASES)
            or any(type(x) is not str or x not in CASES for x in cases)
            or len(set(cases)) != len(cases)):
        raise Refused("scope_refused")
    compiler=Path("/usr/bin/cc").resolve(strict=True)
    node=compiler.stat()
    if (not compiler.is_relative_to("/usr/bin") or node.st_uid not in (0, 65534)
            or not stat.S_ISREG(node.st_mode) or node.st_mode & 0o022 or os.access(compiler,os.W_OK)):
        raise Refused("scope_refused")
    code=_source()
    with TemporaryDirectory(prefix="sr-generated-first-hit.") as directory:
        root=Path(directory)
        with os.fdopen(os.open(root/"generated.c",os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600),"wb") as file:
            file.write(code)
        subprocess.run([str(compiler),"-x","c","-std=c11","-O2","-Wall","-Wextra","-Werror",
                        "-fno-omit-frame-pointer","generated.c","-o","fixture"],
                       cwd=root,env=ENV|{"TMPDIR":directory},stdin=subprocess.DEVNULL,
                       stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=14,check=True)
        with os.fdopen(os.open(root/"fixture",os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK),"rb") as executable:
            fd=executable.fileno()
            node=os.fstat(fd)
            if (not stat.S_ISREG(node.st_mode) or node.st_uid != os.geteuid() or node.st_nlink != 1
                    or node.st_mode & 0o6022 or not 1000 <= node.st_size <= 131072
                    or executable.read(4) != b"\x7fELF"):
                raise Refused("scope_refused")

            def observe(case):
                # Keep the verified, private compiler output open through launch.
                # No caller binary/descriptor is ever accepted.
                return capture(subprocess.run([f"/proc/self/fd/{fd}",str(CASES.index(case))],
                               cwd=root,env=ENV,pass_fds=(fd,),stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=3,check=True).stdout)
            return {case:observe(case) for case in cases}


def capture(wire):
    if type(wire) is not bytes or len(wire)>WIRE_LIMIT or not wire.endswith(b"\n"):
        raise Refused("scope_refused")
    lines=wire.splitlines()
    if not 2 <= len(lines) <= 5 or lines[0] != b"GFH1":
        raise Refused("scope_refused")
    out=[]
    for row in lines[1:]:
        if re.fullmatch(rb"-?\d{1,7}(?: -?\d{1,7}){14}",row) is None:
            raise Refused("scope_refused")
        out.append(Capture(*map(int,row.split(b" "))))
    return out


def _admit(rows):
    if (type(rows) not in (list,tuple) or not 1 <= len(rows) <= 4 or
            any(type(r) is not Capture for r in rows) or
            (rows[0].phase,rows[0].owner,rows[0].stage) != (PRE,11,3)):
        raise Refused("scope_refused")
    if len(rows)==1:
        raise Refused("no_key")
    base,key,*tail=rows
    if key.phase != INPUT or (key.scan,key.down)!=(6,1):
        raise Refused("scope_refused")
    if key.owner != base.owner:
        raise Refused("foreign_key")
    if not tail:
        raise Refused("missed_key")
    if len(tail)==1 and (tail[0].phase,tail[0].owner,tail[0].score,tail[0].draw) == (CONTROL_DONE,11,35,5):
        raise Refused("no_record")
    if len(tail)!=2 or tail[0].phase!=ENTER:
        raise Refused("scope_refused")
    pick,done=tail
    if done.phase==AFTER:
        raise Refused("stale_after_call")
    if (done.phase!=EXIT or (pick.owner,done.owner)!=(base.owner,base.owner)
            or (pick.scan,pick.down,done.scan,done.down)!=(6,1,6,1)):
        raise Refused("scope_refused")
    if pick.call<1 or pick.call!=done.call:
        raise Refused("wrong_callback")
    if (pick.exact_frame,done.exact_frame)!=(1,1):
        raise Refused("wrong_frame")
    if (pick.current!=done.current or pick.previous!=done.previous or pick.previous==pick.current
            or base.previous!=pick.previous):
        raise Refused("scope_refused")
    return base,pick,done


def offline_inputs(rows):
    """Normalize the *invented* clock/rows to #306's offline input schema."""
    base,pick,done=_admit(rows)
    role=receipt.Scope(10,20,30,pick.call,50,60)
    # These intervals anchor generated optics fixtures; not sampled host or
    # input latency, and not a relation that a live sender may reuse.
    def span(a,b):
        return Interval(a*NS_MS,b*NS_MS)

    def state(data,a,b):
        return receipt.Snapshot(span(a,b),role,data.stage,0,0,receipt.ROW_COUNT,
                   receipt.NOTE_PCM+data.previous-100000,data.score,data.gauge,data.streak,
                   receipt.Row(receipt.NOTE_PCM,6,41,0,data.draw),receipt.Row(receipt.NEXT_PCM,5,42,0,0))

    key=receipt.InputPair(role,receipt.L_DIK,span(1905,1909),span(1930,1935))
    return (state(base,1899,1902),[key],
            receipt.Candidate(state(pick,1910,1912),receipt.KEY_CALL,receipt.L_DIK,0x80,pick.scan,
                              pick.slot,pick.tier,receipt.NOTE_PCM+pick.current-100000),
            receipt.Commit(state(done,1912,1914),receipt.COMMIT_PC,done.tier))


def classify(rows):
    try:
        outcome=receipt.native_judgment(*offline_inputs(rows))
    except Refused as exc:
        return str(exc) if str(exc) in STATES else "scope_refused"
    except (ValueError, AttributeError, TypeError, IndexError):
        return "scope_refused"
    return "modeled_hit" if outcome == ("great",35) else "scope_refused"


def main(args=None):
    args=sys.argv[1:] if args is None else args
    try:
        result={case:classify(rows) for case,rows in collect(args or CASES).items()}
    except (OSError,ValueError,subprocess.SubprocessError):
        print('{"generated_first_hit":"scope_refused"}')
        return 2
    print(json.dumps(result,separators=(",",":")))
    return 0


if __name__=="__main__":
    raise SystemExit(main())
