#!/usr/bin/env python3
"""Compare original-five receiver predicates on generated, asset-free Xvfb."""
from contextlib import ExitStack
import ctypes as c
import os
from pathlib import Path
import secrets
import signal
import stat
from statistics import median
import subprocess as sp
import sys
import tempfile
import time

from check_xrecord_pointer import (
    ASSET_ENV, DISPLAY_ENV, THIS as AUTH_PROBE, XVFB, Button, fingerprint, owned_child, require, stop, terminate,
)
from opening_a01_ordinary_batch_ledger import Lease
from opening_a01_original_five_scope import OriginalFiveScope
from opening_escape_x11 import record_scope
from opening_first_route import VirtualOpeningWindow
from opening_x11_diagnostic import Display, _bind
from wine_virtual_desktop import TITLE


PHASE = ["entry"]
D,L,I,U = c.c_void_p,c.c_ulong,c.c_int,c.c_uint


def tick_barrier(x,d,window,lease,fast,server_owns):
    from opening_a01_actor_tail import FRESH_MS, MAX_HOLD_MS
    from opening_a01_batch_pointer_trace import MASK32, continuous_pointer_trace
    from opening_a01_original_five_arm import _sender
    from opening_escape_stable import NS_MS
    from opening_letter_route import TARGET
    from xrecord_escape import KEY_PRESS, KEY_RELEASE

    for name,result,args in (
        ("XSelectInput",I,[D,L,c.c_long]),("XWarpPointer",I,[D,L,L,I,I,U,U,I,I]),
        ("XCheckTypedWindowEvent",I,[D,L,I,D]),
    ):
        f=getattr(x,name)
        f.restype,f.argtypes=result,args
    require(server_owns(),"tick_fixture_owner")
    child=window.xid
    x.XSelectInput(d,child,12)  # ButtonPressMask | ButtonReleaseMask
    x.XWarpPointer(d,0,child,0,0,0,0,*TARGET)
    x.XSync(d,0)

    def process():
        require(server_owns(),"tick_fixture_owner")

    event=(c.c_long*24)()
    with continuous_pointer_trace(window,lease,pairs=5,
                                  verify_fixture=lambda row:row is lease and server_owns(),
                                  verify_receiver=lambda row:row is lease and window.expected_pid==os.getpid(),
                                  original_five_scope=fast.check) as tap:
        with _sender(tap,process) as send:
            for _ in range(5):
                source_approved=time.monotonic_ns()
                held_from=None
                for kind,wire in ((KEY_PRESS,4),(KEY_RELEASE,5)):
                    PHASE[0]="tick_barrier_down" if kind==KEY_PRESS else "tick_barrier_up"
                    tap.arm(kind)
                    _,_,first=tap._expected
                    later=tap._dispatch_floor
                    require(type(later) is int and 0 < ((later-first)&MASK32) < (1<<31),"tick_proof_missing")
                    if kind==KEY_PRESS:
                        held_from=time.monotonic_ns()

                    def check_fresh():
                        now=time.monotonic_ns()
                        require((0 <= now-source_approved <= FRESH_MS*NS_MS) if kind==KEY_PRESS else
                                (0 <= now-held_from <= MAX_HOLD_MS*NS_MS),"tick_fixture_freshness")

                    send(kind,check_fresh)
                    tap.receive()
                    x.XSync(d,0)
                    require(x.XCheckTypedWindowEvent(d,child,wire,c.byref(event)),"tick_application_receipt")
                    e=Button.from_buffer(event)
                    require(e.type==wire and not e.send_event and e.button==1
                            and e.window==child and e.root==window.desktop_binding[0] and not e.subwindow
                            and (e.x,e.y)==(e.root_x,e.root_y)==TARGET and e.same_screen==1
                            and e.state==(0 if wire==4 else 256),"tick_application_receipt")
                require(tap.verifies(tap.prefix()),"tick_prefix")
        PHASE[0]="tick_barrier_end"
        trace=tap.seal()
        require(tap.verifies(trace) and len(trace.deliveries)==10 and trace.sealed,"tick_terminal_receipt")
        require(not any(x.XCheckTypedWindowEvent(d,child,t,c.byref(event)) for t in (4,5)),"tick_extra_input")


def compare(display, cookie, server_owns, *, tick_only=False):
    x=_bind()
    d=x.XOpenDisplay(display.encode("ascii"))
    require(d,"drawable_open")
    with ExitStack() as stack:
        stack.callback(x.XCloseDisplay,d)
        for name,result,args in (
            ("XCreateSimpleWindow",L,[D,L,I,I,U,U,U,L,L]),
            ("XMapWindow",I,[D,L]),("XDestroyWindow",I,[D,L]),
            ("XSetInputFocus",I,[D,L,I,L]),("XStoreName",I,[D,L,c.c_char_p]),
            ("XInternAtom",L,[D,c.c_char_p,I]),("XChangeProperty",I,[D,L,L,L,I,I,D,I]),
            ("XDeleteProperty",I,[D,L,L]),("XMoveResizeWindow",I,[D,L,I,I,U,U]),
            ("XReparentWindow",I,[D,L,L,I,I]),
        ):
            f=getattr(x,name)
            f.restype,f.argtypes=result,args
        require(server_owns(),"before_drawable_mutation")
        root=x.XDefaultRootWindow(d)
        parent=x.XCreateSimpleWindow(d,root,0,0,640,480,0,0,0)
        child=x.XCreateSimpleWindow(d,parent,0,0,640,480,0,0,0)
        pid=x.XInternAtom(d,b"_NET_WM_PID",0)
        name=x.XInternAtom(d,b"_NET_WM_NAME",0)
        utf8=x.XInternAtom(d,b"UTF8_STRING",0)
        owner=os.getpid()

        def set_pid(*values):
            data=(L*len(values))(*values)
            x.XChangeProperty(d,child,pid,6,32,0,c.cast(data,D),len(values))
            x.XSync(d,0)

        def set_title(raw):
            data=c.create_string_buffer(raw)
            x.XChangeProperty(d,parent,name,utf8,8,0,c.cast(data,D),len(raw))
            x.XSync(d,0)

        def focus(xid):
            x.XSetInputFocus(d,xid,0,0)
            x.XSync(d,0)

        set_pid(owner)
        x.XStoreName(d,parent,TITLE.encode("ascii"))
        set_title(TITLE.encode("ascii"))
        x.XMapWindow(d,parent)
        x.XMapWindow(d,child)
        focus(child)
        window=VirtualOpeningWindow(display,child,16,"original",owner)
        lease=Lease("original",object(),window,object())
        read=x.XOpenDisplay(display.encode("ascii"))
        require(read and read != d,"distinct_drawable_socket")
        stack.callback(x.XCloseDisplay,read)
        fast=OriginalFiveScope(Display(x,read),window,lease,
                               lambda row:row is lease and server_owns())
        if tick_only:
            tick_barrier(x,d,window,lease,fast,server_owns)
            return None
        old=lambda:record_scope(window)
        times=([],[])
        for _ in range(25):
            for probe,timings in zip((old,fast.check),times):
                began=time.monotonic_ns()
                probe()
                timings.append(time.monotonic_ns()-began)

        def rejected(probe):
            try:
                probe()
            except (OSError,ValueError,RuntimeError,sp.SubprocessError):
                return
            raise ValueError("accepted_negative")

        def both(label):
            PHASE[0]=label
            rejected(old)
            rejected(fast.check)

        focus(parent)
        both("wrong_focus")
        focus(child)
        set_pid(owner+1)
        both("wrong_pid")
        set_pid(owner)
        set_title(b"Wrong generated virtual desktop")
        both("wrong_title")
        PHASE[0]="fallback_title"
        x.XDeleteProperty(d,parent,name)
        x.XSync(d,0)
        old()
        fast.check()
        x.XMoveResizeWindow(d,child,0,0,639,480)
        x.XSync(d,0)
        both("wrong_size")
        x.XMoveResizeWindow(d,child,0,0,640,480)
        x.XReparentWindow(d,child,root,0,0)
        focus(child)
        both("wrong_parent")
        x.XReparentWindow(d,child,parent,0,0)
        focus(child)
        old()
        fast.check()

        # These are deliberately stricter than a permissive CLI property
        # decode; production already refuses an obscured scoring drawable.
        PHASE[0]="malformed_cardinal"
        set_pid(owner,owner)
        rejected(fast.check)
        set_pid(owner)
        PHASE[0]="covering_window"
        cover=x.XCreateSimpleWindow(d,root,3,3,30,30,0,0,0)
        x.XMapWindow(d,cover)
        x.XSync(d,0)
        rejected(fast.check)
        x.XDestroyWindow(d,cover)
        x.XSync(d,0)
        fast.check()
        PHASE[0]="cookie_identity"
        replacement=cookie.with_name("replacement")
        replacement.write_bytes(cookie.read_bytes())
        replacement.chmod(0o600)
        replacement.replace(cookie)
        rejected(fast.check)
        return tuple(median(rows)/1e6 for rows in times)


def run(directory, *, tick_only=False):
    number=str(1800+secrets.randbelow(8000))
    lock,socket=Path(f"/tmp/.X{number}-lock"),Path(f"/tmp/.X11-unix/X{number}")
    require(not os.path.lexists(lock) and not os.path.lexists(socket),"display_occupied")
    display=f":{number}"
    cookie,empty=directory/"cookie",directory/"empty"
    for file in (cookie,empty):
        file.touch(mode=0o600,exist_ok=False)
    PHASE[0]="cookie"
    sp.run(["/usr/bin/xauth","-q","-f",str(cookie),"source","-"],
           input=f"add {display} MIT-MAGIC-COOKIE-1 {secrets.token_hex(16)}\n",text=True,
           stdout=sp.DEVNULL,stderr=sp.DEVNULL,timeout=3,check=True)
    xbin=XVFB.resolve(strict=True)
    PHASE[0]="display_start"
    ready=False

    def notified(_signal,_frame):
        nonlocal ready
        ready=True

    with ExitStack() as stack:
        previous=signal.signal(signal.SIGUSR1,notified)
        try:
            server=sp.Popen(["/bin/sh","-c",'trap "" USR1; exec "$@"',"xvfb-scope-fixture",
                             str(xbin),display,"-nolisten","tcp","-noreset","-auth",str(cookie),
                             "-screen","0","640x480x16"],
                            stdin=sp.DEVNULL,stdout=sp.DEVNULL,stderr=sp.DEVNULL)
            stack.callback(stop,server)
            deadline=time.monotonic()+8
            while not ready and server.poll() is None and time.monotonic()<deadline:
                time.sleep(.02)
            require(ready and server.poll() is None,"display_not_ready")
        finally:
            signal.signal(signal.SIGUSR1,previous)
        PHASE[0]="display_identity"
        nodes=tuple(fingerprint(path) for path in (cookie,lock,socket))
        require(all(row[2]==os.getuid() for row in nodes) and stat.S_ISREG(nodes[0][3])
                and stat.S_IMODE(nodes[0][3])==0o600 and stat.S_ISREG(nodes[1][3])
                and stat.S_ISSOCK(nodes[2][3]),"display_nodes_invalid")
        os.environ.update(DISPLAY=display,XAUTHORITY=str(cookie))
        stack.callback(os.environ.pop,"DISPLAY",None)
        stack.callback(os.environ.pop,"XAUTHORITY",None)

        def server_owns():
            return (owned_child(server,xbin) and tuple(fingerprint(path) for path in (cookie,lock,socket)) == nodes
                    and lock.read_text(encoding="ascii").strip()==str(server.pid)
                    and os.environ.get("DISPLAY")==display and os.environ.get("XAUTHORITY")==str(cookie))

        require(server_owns(),"display_owner")
        PHASE[0]="empty_cookie_control"
        sp.run([sys.executable,"-B",str(AUTH_PROBE),"--empty-test",display],
               env=dict(os.environ,XAUTHORITY=str(empty),POINTER_FIXTURE_SERVER_PID=str(server.pid)),
               stdin=sp.DEVNULL,stdout=sp.DEVNULL,stderr=sp.DEVNULL,timeout=3,check=True)
        PHASE[0]="positive"
        return compare(display,cookie,server_owns,tick_only=tick_only)


def main():
    args=sys.argv[1:]
    require(args in ([],["--tick-barrier"]) and not any(os.environ.get(k) for k in DISPLAY_ENV+ASSET_ENV),
            "unexpected_environment")
    signal.signal(signal.SIGTERM,terminate)
    with tempfile.TemporaryDirectory(prefix="urgal-xrecord-proof-") as root:
        result=run(Path(root).resolve(),tick_only=bool(args))
    if args:
        print("GENERATED_ORIGINAL_FIVE_TICK_BARRIER=PASS VERIFIED_PAIRS=5 ORIGINAL_GAME=NOT_RUN",flush=True)
        return
    before,after=result
    print("GENERATED_ORIGINAL_FIVE_SCOPE=PASS POSITIVE=25 BOTH_REFUSALS=5 FAST_ONLY_REFUSALS=3 "
          f"LEGACY_MEDIAN_MS={before:.3f} FAST_MEDIAN_MS={after:.3f} ORIGINAL_GAME=NOT_RUN",flush=True)


if __name__ == "__main__":
    try:
        main()
    except (OSError,RuntimeError,ValueError,TypeError,c.ArgumentError,sp.SubprocessError):
        print(f"GENERATED_ORIGINAL_FIVE_SCOPE=UNQUALIFIED STAGE={PHASE[0]}",file=sys.stderr,flush=True)
        raise SystemExit(1) from None
