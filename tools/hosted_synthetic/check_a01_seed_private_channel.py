#!/usr/bin/env python3
"""Generated fixture only: one owned local child, no assets, no input."""
from contextlib import ExitStack
import os
from pathlib import Path
import re
import secrets
import select
import stat
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve()
sys.path.insert(0,str(HERE.parents[1]/"sr_runtime_observer"))
from opening_a01_port_seed_transfer import SEED, TransferProof, qualify_seed
from opening_escape_stable import Interval, Unobserved

NONCE = re.compile(rb"[0-9a-f]{32}")
UINT = rb"[1-9][0-9]{0,9}"
REQ = re.compile(rb"SEED1 (" + NONCE.pattern + rb") (" + NONCE.pattern + rb") (" + UINT + rb")\n")
ACK = re.compile(rb"SEED1 (" + NONCE.pattern + rb") (" + NONCE.pattern + rb") (" + UINT +
                 rb") (" + UINT + rb") (" + UINT + rb")\n")
LIVE_ACK_MS = 75


def changed_prefix(token):
    return (b"1" if token[0:1] == b"0" else b"0") + token[1:]

FORBIDDEN = ("DISPLAY","XAUTHORITY","WAYLAND_DISPLAY","XENVIRONMENT","URGAL_SR_DIR","KOGADO_SR_DIR",
             "YOSUGA_GAME_DIR","WINEPREFIX")


def need(value, label):
    if not value:
        raise Unobserved(label)


def read_line(fd, end_ns):
    data = b""
    while len(data) < 160 and time.monotonic_ns() < end_ns:
        left = (end_ns-time.monotonic_ns())/1_000_000_000
        if left <= 0 or not select.select([fd],[],[],left)[0]:
            break
        item = os.read(fd,1)
        if not item:
            break
        data += item
        if item == b"\n":
            return data
    raise Unobserved("fixture_channel_read")


def child_alive(app):
    return (app.poll() is None and Path(f"/proc/{app.pid}/exe").resolve(strict=True)
            == Path(sys.executable).resolve(strict=True))


def put(path, nonce, seq, *, mode=0o600):
    parent = path.parent
    tmp = parent/"next"
    with os.fdopen(os.open(tmp,os.O_WRONLY|os.O_EXCL|os.O_CREAT|os.O_NOFOLLOW,mode),"wb") as sink:
        sink.write(b"%s %d %s" % (nonce,seq,SEED))
    os.replace(tmp,path)


class SeedChannel:
    """Only this harness's spawned child stdout may mint a receipt.

    No localhost listener, arbitrary target address, or reusable credentials.
    The challenge is returned by the real child and scoped to this one pipe.
    """
    def __init__(self,app,path,nonce,verify_receiver,*,wait_ms=LIVE_ACK_MS):
        self.app,self.path,self.nonce = app,path,nonce
        self.owner,self.wait_ms = verify_receiver,wait_ms
        self._attempted,self._issued,self._closed = False,None,False

    def _owned(self,closed):
        return (not self._closed and child_alive(self.app) and closed.window.expected_pid == self.app.pid
                and closed.projection.path == self.path and closed.projection.nonce == self.nonce
                and self.owner(closed) is True)

    def request(self,closed):
        if self._attempted:
            return None
        self._attempted = True
        try:
            if not self._owned(closed):
                return None
            prior = closed.projection.previous
            challenge = secrets.token_hex(16).encode("ascii")
            msg = b"SEED1 %s %s %d\n" % (challenge,self.nonce,prior)
            need(REQ.fullmatch(msg),"fixture_channel_request")
            before = time.monotonic_ns()
            fd_in,fd_out = self.app.stdin.fileno(),self.app.stdout.fileno()
            need(os.write(fd_in,msg) == len(msg),"fixture_channel_send")
            row = ACK.fullmatch(read_line(fd_out,before+self.wait_ms*1_000_000))
            after = time.monotonic_ns()
            if (row is None or row[1] != challenge or row[2] != self.nonce
                    or int(row[3]) != self.app.pid or int(row[4]) < prior or int(row[5]) != int(row[4])+1
                    or not self._owned(closed) or select.select([fd_out],[],[],0)[0]):
                return None
            self._issued = TransferProof(closed,int(row[4]),int(row[5]),Interval(before,after))
            return self._issued
        except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
            return None

    def verifies(self, proof):
        try:
            return (proof is not None and proof is self._issued and self._owned(proof.closed)
                    and not select.select([self.app.stdout.fileno()],[],[],0)[0])
        except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
            return False

    def close(self):
        self._issued,self._closed = None,True


def child(path, nonce, fault, *, draw=lambda _: None, ready=0):
    # Own exactly one Fd-backed handoff and one private projection file.
    # The generated producer can no longer call its legacy writer after
    # this fence, even if the old callback was already queued.
    need(path.name=="letter-state" and path.parent.name.startswith("urgal-seed-fixture-")
         and not os.path.lexists(path) and not os.path.lexists(path.parent/"next")
         and NONCE.fullmatch(nonce), "fixture_child_scope")
    pstat = path.parent.stat(follow_symlinks=False)
    need(stat.S_ISDIR(pstat.st_mode) and stat.S_IMODE(pstat.st_mode)==0o700 and pstat.st_uid==os.getuid(),
         "fixture_child_private_directory")
    sequence = 19
    old_open = True

    def legacy():
        if old_open:
            put(path,nonce,sequence)
            return True
        return False

    need(legacy(),"fixture_old_seed")
    os.write(1,b"READY %d\n" % ready)
    req = REQ.fullmatch(read_line(0,time.monotonic_ns()+7_000_000_000))
    need(req is not None and req[2]==nonce and int(req[3])==sequence,"fixture_seed_request")
    old_open = False
    need(not legacy(),"fixture_old_not_fenced")
    draw(fault)
    claim = sequence+1
    if fault not in ("stale_file","replayed_ack"):
        put(path,changed_prefix(nonce) if fault=="wrong_file_nonce" else nonce,claim)
    ack = b"SEED1 %s %s %d %d %d\n" % (
        changed_prefix(req[1]) if fault=="wrong_challenge" else req[1],nonce,
        os.getpid()+int(fault=="wrong_pid"),sequence,claim)
    if fault == "replayed_ack":
        # Only the test may plant a generated envelope from a completed
        # different child. It never comes from or goes to a live session.
        replay = path.parent/"fixture-replayed-wire"
        with os.fdopen(os.open(replay,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK),"rb") as source:
            ack = source.read(161)
        need(ACK.fullmatch(ack),"fixture_replayed_wire_shape")
    os.write(1,ack + (ack if fault=="duplicate_ack" else b""))
    # There is intentionally no second request/response. No input API.
    need(not os.read(0,1),"fixture_second_request")


def spawn(directory, nonce, fault, *, display=None, display_env=None):
    script = [sys.executable,"-I","-B",str(HERE)]
    env = {"PATH":"/usr/bin:/bin","LC_ALL":"C.UTF-8","HOME":str(directory)}
    if display is not None:
        env.update(display_env)
    args = [str(directory/"letter-state"),nonce.decode("ascii"),fault]
    if display is not None:
        args.extend(display)
    return subprocess.Popen([*script,"--fixture-child",*args],env=env,
                            stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,bufsize=0)


def stop(app):
    if app.stdin:
        app.stdin.close()
    try:
        app.wait(timeout=2)
    except subprocess.TimeoutExpired:
        app.terminate()
        try:
            app.wait(timeout=2)
        except subprocess.TimeoutExpired:
            app.kill()
            app.wait(timeout=2)
    finally:
        if app.stdout:
            app.stdout.close()


def x_receiver(display, server_pid, path, nonce, fault):
    import ctypes as c
    from opening_a01_room_handoff import ART
    from sr_accept import _bind_image_api

    auth = Path(os.environ.get("XAUTHORITY",""))
    need(re.fullmatch(r":[1-9][0-9]{3}",display) and display == os.environ.get("DISPLAY")
         and auth == path.parent.parent/"cookie"
         and re.fullmatch(r"[1-9][0-9]{0,9}",server_pid)
         and Path(f"/tmp/.X{display[1:]}-lock").read_bytes().strip() == server_pid.encode("ascii")
         and b"PPid:\t"+str(os.getppid()).encode("ascii") in
             Path(f"/proc/{server_pid}/status").read_bytes().splitlines()
         and Path(f"/proc/{server_pid}/exe").resolve(strict=True).name == "Xvfb", "fixture_x_child_server")
    lib = c.CDLL("libX11.so.6")
    _bind_image_api(lib)
    D,I,U = c.c_void_p,c.c_int,c.c_ulong

    def fn(name,result,*args):
        f = getattr(lib,name)
        f.restype,f.argtypes = result,list(args)
        return f

    conn = lib.XOpenDisplay(display.encode("ascii"))
    need(conn,"fixture_x_child_open")
    try:
        root = lib.XDefaultRootWindow(conn)
        win = fn("XCreateSimpleWindow",U,D,U,I,I,c.c_uint,c.c_uint,c.c_uint,U,U)(
            conn,root,0,0,640,480,0,0,0)
        atom = fn("XInternAtom",U,D,c.c_char_p,I)(conn,b"_NET_WM_PID",0)
        pid = U(os.getpid())
        fn("XChangeProperty",I,D,U,U,U,I,I,D,I)(conn,win,atom,6,32,0,c.byref(pid),1)
        fn("XMapWindow",I,D,U)(conn,win)
        fn("XSetInputFocus",I,D,U,I,U)(conn,win,2,0)
        gc = fn("XCreateGC",D,D,U,U,D)(conn,win,0,None)
        fill = fn("XFillRectangle",I,D,U,D,I,I,c.c_uint,c.c_uint)
        color = fn("XSetForeground",I,D,D,U)
        sync = fn("XSync",I,D,I)

        def rect(box,pixel):
            x,y,right,bottom = box
            color(conn,gc,pixel)
            fill(conn,win,gc,x,y,right-x+1,bottom-y+1)

        def paint(treatment):
            rect((0,0,639,479),0x644e38)
            for box,tint in zip(ART,(0xcacdd1,0x946e46,0xac9426,0x183869)):
                rect(box,tint)
            rect((50,322,595,446),0x1e3159)
            rect((573,410,597,457),0x1e3460)
            for box in ((583,330,591,333),(582,419,590,422)):
                rect(box,0xedf0f5)
            offset = 200 if treatment=="changed_body" else 0
            rect((85+offset,346,170+offset,352),0xf6f8f9)
            rect((615,455,627,467),0xfef4e5)
            sync(conn,0)

        paint("")
        child(path,nonce,fault,draw=paint,ready=win)
    finally:
        lib.XCloseDisplay(conn)


def _display(stack, directory, xbin):
    # Existing generated CI Xvfb practice: private cookie and same owned
    # child lock/socket checks before any X request. No ambient targets.
    import signal
    from check_xrecord_pointer import fingerprint, owned_child

    number = str(1800+secrets.randbelow(8000))
    name = f":{number}"
    lock,sock = Path(f"/tmp/.X{number}-lock"),Path(f"/tmp/.X11-unix/X{number}")
    need(not os.path.lexists(lock) and not os.path.lexists(sock),"fixture_x_display_occupied")
    cookie,empty = directory/"cookie",directory/"empty"
    for row in (cookie,empty):
        row.touch(mode=0o600,exist_ok=False)
    helper_env = {"PATH":"/usr/bin:/bin","HOME":str(directory),"LC_ALL":"C.UTF-8"}
    subprocess.run(["/usr/bin/xauth","-q","-f",str(cookie),"source","-"],
                   input=f"add {name} MIT-MAGIC-COOKIE-1 {secrets.token_hex(16)}\n",env=helper_env,
                   text=True,check=True,timeout=3,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    env = {"DISPLAY":name,"XAUTHORITY":str(cookie)}
    ready = [False]
    previous = signal.signal(signal.SIGUSR1,lambda *_:ready.__setitem__(0,True))
    try:
        proc = subprocess.Popen(["/bin/sh","-c",'trap "" USR1; exec "$@"',"xvfb-fixture",str(xbin),
                                 name,"-nolisten","tcp","-noreset","-auth",str(cookie),"-screen","0","640x480x24"],
                                stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,
                                env=dict(helper_env,LD_LIBRARY_PATH=os.environ.get("LD_LIBRARY_PATH","")))
        def stop_x():
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=2)
        stack.callback(stop_x)
        end = time.monotonic()+5
        while proc.poll() is None and not ready[0] and time.monotonic()<end:
            time.sleep(.01)
        need(ready[0],"fixture_x_start")
    finally:
        signal.signal(signal.SIGUSR1,previous)
    fixed = tuple(map(fingerprint,(lock,sock,cookie)))

    def owned():
        return (owned_child(proc,xbin) and tuple(map(fingerprint,(lock,sock,cookie))) == fixed
                and all(r[2]==os.getuid() for r in fixed) and stat.S_ISREG(fixed[0][3])
                and stat.S_ISSOCK(fixed[1][3]) and stat.S_ISREG(fixed[2][3])
                and stat.S_IMODE(fixed[2][3])==0o600 and lock.read_bytes().strip()==str(proc.pid).encode("ascii"))

    need(owned(),"fixture_x_owner")
    # Verify empty credential cannot query the same dedicated server.
    cmd = [sys.executable,"-I","-B","-c",
           "import ctypes as c,sys; x=c.CDLL('libX11.so.6'); x.XOpenDisplay.restype=c.c_void_p;"
           "sys.exit(1 if x.XOpenDisplay(None) else 0)"]
    result=subprocess.run(cmd,env=dict(helper_env,DISPLAY=name,XAUTHORITY=str(empty)),
                          stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=2)
    need(result.returncode==0 and owned(),"fixture_x_empty_cookie")
    return (name,str(proc.pid)),env,owned


def run_x(xbin, fault):
    from hosted_port_room_route import RoomProjection, _owner_scope
    from opening_a01_actor_tail_bridge import PassiveClose,_app_image,_same_window
    from opening_a01_env12 import Sample
    from opening_first_route import OwnedOpeningWindow

    with ExitStack() as stack:
        directory = Path(stack.enter_context(tempfile.TemporaryDirectory(prefix="urgal-seed-x11-"))).resolve()
        display,env,server_owned = _display(stack,directory,xbin)
        files = directory/"urgal-seed-fixture-child"
        files.mkdir(mode=0o700)
        nonce = secrets.token_hex(16).encode("ascii")
        app = spawn(files,nonce,fault,display=display,display_env=env)
        stack.callback(stop,app)
        start = re.fullmatch(rb"READY ("+UINT+rb")\n",read_line(app.stdout.fileno(),time.monotonic_ns()+3_000_000_000))
        need(start is not None and child_alive(app) and server_owned(),"fixture_x_ready")
        for name,value in env.items():
            old = os.environ.get(name)
            if old is None:
                stack.callback(os.environ.pop,name,None)
            else:
                stack.callback(os.environ.__setitem__,name,old)
            os.environ[name]=value
        window=OwnedOpeningWindow(display[0],int(start[1]),24,"port",app.pid,exact_focus=True)
        owner=stack.enter_context(_owner_scope(window))
        path=files/"letter-state"
        projection=RoomProjection(path,nonce.decode("ascii"),actor_motion=True,env12_enabled=True)
        lo=time.monotonic_ns()
        # Take a real app image; generate no events of any kind.
        owner.check()
        need(projection.read("actor")==1162,"fixture_previous_cursor")
        _same_window(owner.view,owner.root,None,window)
        image=_app_image(owner.view,window)
        _same_window(owner.view,owner.root,None,window)
        need(projection.read("actor")==1162,"fixture_previous_cursor")
        owner.check()
        now=time.monotonic_ns()
        scope=object()
        closed=PassiveClose(window,scope,Sample(scope,Interval(lo,now),1162,1162,image),now,owner,projection)
        channel=SeedChannel(app,path,nonce,lambda row:row is closed and server_owned())
        stack.callback(channel.close)

        def process():
            need(child_alive(app) and server_owned(),"fixture_x_owner")

        return qualify_seed(closed,channel.request,verify_transfer=channel.verifies,
                            verify_process=process,clock=time.monotonic_ns)


def main():
    args=sys.argv[1:]
    if args[:1]==["--fixture-child"] and len(args) in (4,6):
        _,file,nonce,fault,*display=args
        need(fault in ("ok","wrong_challenge","wrong_pid","duplicate_ack","stale_file","wrong_file_nonce","changed_body","replayed_ack"),
             "fixture_bad_fault")
        if display:
            x_receiver(*display,Path(file),nonce.encode("ascii"),fault)
        else:
            need(not any(os.environ.get(k) for k in FORBIDDEN),"fixture_ambient")
            child(Path(file),nonce.encode("ascii"),fault)
        return
    need(args[:1]==["--fixture-x11"] and len(args)==2 and not any(os.environ.get(k) for k in FORBIDDEN),
         "fixture_arguments")
    xbin=Path(args[1]).resolve(strict=True)
    need(xbin.name=="Xvfb","fixture_wrong_server")
    for fault,stage in (("ok","port_seed_transfer"),("stale_file","seed_transfer_wait"),
                        ("changed_body","seed_transfer_optics")):
        expected={"status":"OBSERVED" if fault=="ok" else "NOT_RUN","stage":stage}
        row=run_x(xbin,fault)
        if row!=expected:
            raise Unobserved(f"fixture_x_{fault}_{row['stage']}")
    print("GENERATED_A01_SEED_X11=PASS same_receiver=true new_generation=true stale_and_body_controls=PASS input=NONE")
    print("ACTUAL_PORT_GODOT_X11_AND_PROTECTED_ROUTE=NOT_RUN")


if __name__=="__main__":
    try:
        main()
    except (Unobserved,OSError,ValueError,RuntimeError,subprocess.SubprocessError) as exc:
        label=str(exc)
        if not re.fullmatch(r"fixture_[a-z0-9_]{2,100}",label):
            label="fixture_transport_or_setup"
        print(f"GENERATED_A01_SEED=UNQUALIFIED reason={label}",file=sys.stderr)
        raise SystemExit(1) from None
