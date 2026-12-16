"""Bounded private Wine 9 BitBlt bridge for the generated phase-4 worker."""
from dataclasses import dataclass
import hashlib
from pathlib import Path
import re
import subprocess

from wine_gdi_relay import BIND, CALL, GETDC, PREFIX, RET

_MAX_DCS = 64
_MAX_PHASE_ROWS = 80
_KEY = r"HKCU\Software\Wine\Debug"
_VALUES = (("RelayInclude","gdi32.BitBlt"),("RelayFromInclude","wined3d.dll"))
_WINE3D = Path("/usr/lib/i386-linux-gnu/wine/i386-windows/wined3d.dll")
_WINE3D_SHA = "cd50dcd7ac2355f8ce6b429eaaf1e828ac1df656cc9846cce381122c41917ab4"
SITE_RVA = 0xDC47F  # Exact post-BitBlt instruction, not the other imported call.


def verify_wined3d():
    try:
        return (not _WINE3D.is_symlink() and _WINE3D.stat().st_size == 20422710
                and hashlib.sha256(_WINE3D.read_bytes()).hexdigest() == _WINE3D_SHA)
    except OSError:
        return False


def configure(run, env):
    """No broad relay and no changes outside the fresh generated prefix."""
    if Path(env["WINEPREFIX"]).resolve() != run/"wine16":
        return False
    opts = dict(env=dict(env,WINEDEBUG="-all"),stdin=subprocess.DEVNULL,stderr=subprocess.DEVNULL,
                timeout=8,check=True)
    try:
        for key,value in _VALUES:
            subprocess.run(["/usr/bin/wine","reg","add",_KEY,"/v",key,"/t","REG_SZ","/d",value,"/f"],
                           stdout=subprocess.DEVNULL,**opts)
        for key,value in _VALUES:
            result = subprocess.run(["/usr/bin/wine","reg","query",_KEY,"/v",key],stdout=subprocess.PIPE,
                                    text=True,**opts)
            pattern = r"[ \t]+"+re.escape(key)+r"[ \t]+REG_SZ[ \t]+"+re.escape(value)
            if len(result.stdout) > 2048 or sum(bool(re.fullmatch(pattern,r.rstrip())) for r in
                                                result.stdout.splitlines()) != 1:
                return False
        return True
    except (OSError, subprocess.SubprocessError):
        return False


@dataclass(frozen=True)
class Lookup:
    sequence: int
    tid: int
    hwnd: int
    refreshed: bool


@dataclass(frozen=True)
class Binding:
    sequence: int
    tid: int
    xid: int


class Bridge:
    """Own generated operation only; addresses/arguments never leave the parser."""
    def __init__(self):
        self.sequence = 0
        self.bindings = {}
        self.lookups = {}
        self.phase = None
        self.overflow = False

    def begin(self, pid, hwnd, xid, image_base, *, partial=False):
        if not 0 < image_base <= 0xffffffff - SITE_RVA or image_base & 0xfff:
            return
        self.phase = dict(pid=pid,hwnd=hwnd,xid=xid,site=image_base+SITE_RVA,order="queue",
                          worker=None,copy_at=None,call=None,result=None,budget=0,ambiguous=partial)

    def _remember(self, table, key, value):
        if len(table) >= _MAX_DCS and key not in table:
            self.overflow = True
        else:
            table[key] = value

    def feed(self, raw, backend):
        if self.overflow:
            return
        self.sequence += 1
        row = raw.rstrip(b"\r")
        p = self.phase
        if match := BIND.fullmatch(row):
            pid, tid, dc, xid = (int(group,16) for group in match.groups())
            if not pid or not tid or not dc or not xid:
                return
            key = pid,dc
            old = self.bindings.get(key)
            if p and p["call"] and pid == p["pid"] and dc == p["call"][2] and (not old or old.xid != xid):
                p["ambiguous"] = True  # Rebound during a candidate call.
            self._remember(self.bindings,key,Binding(self.sequence,tid,xid))
            return
        if match := GETDC.fullmatch(row):
            pid,tid,hwnd,dc = (int(group,16) for group in match.groups())
            if not pid or not tid or not dc:
                return
            key = pid,dc
            old, bound = self.lookups.get(key),self.bindings.get(key)
            refreshed = row.endswith(b" (updated)")
            if p and p["call"] and pid == p["pid"] and dc == p["call"][2] and (refreshed or (old and old.hwnd != hwnd)):
                p["ambiguous"] = True
            if old and bound and bound.sequence < old.sequence and (refreshed or old.hwnd != hwnd):
                del self.bindings[key]  # No fresh marker renewed that installation.
            self._remember(self.lookups,key,Lookup(self.sequence,tid,hwnd,refreshed))
            return

        call, ret = CALL.fullmatch(row),RET.fullmatch(row)
        if p is None or p["ambiguous"]:
            return
        if backend and backend.pid == p["pid"] and backend.kind in ("queue","copy","worker_return"):
            expected = {"queue":"queue","copy":"copy","worker_return":"worker_return"}.get(p["order"])
            if (backend.kind == "worker_return" and backend.tid == p["worker"]
                    and p["order"] in ("call","ret")):
                p["order"] = "closed_missing"
                return
            if (backend.kind != expected or (backend.kind == "queue" and backend.interval != 1)
                    or (backend.kind == "worker_return" and backend.tid != p["worker"])):
                p["ambiguous"] = True
                return
            if backend.kind == "copy":
                p["worker"] = backend.tid
                p["copy_at"] = self.sequence
            p["order"] = {"queue":"copy","copy":"call","worker_return":"closed"}[backend.kind]
            return
        if not (call or ret or b"gdi32.bitblt" in row.lower()):
            return
        header = re.match(PREFIX,row)
        if header is None or int(header[1],16) != p["pid"]:
            return
        tid = int(header[2],16)
        p["budget"] += 1
        if p["budget"] > _MAX_PHASE_ROWS or tid != p["worker"]:
            p["ambiguous"] = True
            return
        if call and p["order"] == "call":
            _, _, args, site = call.groups()
            dc, dx, dy, width, height, src, sx, sy, rop = (int(v,16) for v in args.split(b","))
            if not tid or int(site,16) != p["site"] or not dc or not src:
                p["ambiguous"] = True
                return
            rect = ("full_origin_srccopy" if (dx,dy,width,height,sx,sy,rop) == (0,0,640,480,0,0,0xcc0020)
                    else "empty_extent" if not width or not height else "other")
            target = self._target(tid,dc)
            p["call"] = tid,int(site,16),dc,rect,target
            p["order"] = "ret"
        elif ret and p["order"] == "ret":
            _, _, value, site = ret.groups()
            if (tid,int(site,16)) != p["call"][:2]:
                p["ambiguous"] = True
                return
            p["result"] = bool(int(value,16))
            p["call"] = *p["call"][:2],None,*p["call"][3:]
            p["order"] = "worker_return"
        else:
            p["ambiguous"] = True

    def _target(self, tid, dc):
        p = self.phase
        key = p["pid"],dc
        current, installed = self.lookups.get(key),self.bindings.get(key)
        if current is None or current.sequence <= p["copy_at"] or current.tid != tid:
            return "unbound"
        if current.hwnd != p["hwnd"]:
            return "wrong_hwnd"
        if installed is None:
            return "unbound"
        fresh = installed.sequence > p["copy_at"] and installed.tid == tid
        reused = installed.sequence <= p["copy_at"] and not current.refreshed
        if not (fresh or reused):
            return "unbound"
        if installed.xid != p["xid"]:
            return "other_drawable"
        return "exact_fresh" if fresh else "exact_cache_return"

    def receipt(self):
        p = self.phase
        if self.overflow or not p or p["ambiguous"]:
            return "not_joined"
        if p["order"] != "closed":
            return "call_or_return_unobserved"
        _,_,_,rect,target = p["call"]
        result = "true" if p["result"] else "false"
        return f"bool={result}:rect={rect}:target={target}:source=unverified"
