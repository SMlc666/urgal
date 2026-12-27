"""Opt-in port half of the desktop room route; not a worker or workflow mode."""

from contextlib import contextmanager
import ctypes as c
import os
import re
import stat
import subprocess
import time

import opening_pair
import opening_story_clear as erase
import opening_story_prefix as prefix
import opening_a01_last_letter as last
import opening_a01_room_handoff as room
import opening_a01_room_ordinary as ordinary
from hosted_story_clear_pair import Projection
from native_story_trigger import CLEAR_WAITS
from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved
from opening_escape_x11 import record_scope
from opening_first_route import OwnedOpeningWindow, opening_refs
from opening_letter_route import Bracket, INTERLUDE, State, TARGET
from opening_letter_x11 import actuate
from opening_x11_diagnostic import Display, ERROR_HANDLER, _bind
from option_pair import Window


class RoomProjection(Projection):
    """Read only the fixed, fresh, same-role private projection protocol."""

    def __init__(self, path, nonce, *, env12_enabled=False, actor_motion=False, actor_tail=False,
                 actor_reopen_dir=None, natural_actor=False, **options):
        if (type(env12_enabled) is not bool or type(actor_motion) is not bool or type(actor_tail) is not bool
                or type(natural_actor) is not bool
                or (actor_motion and not env12_enabled) or (actor_tail and not actor_motion)
                or (natural_actor and (not actor_motion or actor_tail or actor_reopen_dir is not None))):
            raise ValueError("invalid port ENV12 projection")
        super().__init__(path, nonce, **options)
        self.env12_enabled = env12_enabled
        self.actor_motion = actor_motion
        self.actor_tail = actor_tail
        self.actor_reopen_dir = actor_reopen_dir
        self.natural_actor = natural_actor
        self.natural_room_ack = 0
        # A single state-file generation cannot supply an >=80ms cohort.
        self.max_age_ns = 72 * NS_MS
        self.strict_file = True

    def read_ordinary_diagnostic(self):
        quality = []
        stamp = self.read("ordinary", _audit=quality.append)
        return stamp, (quality[0] if quality else "not_ordinary" if stamp is None else None)

    def read_actor_diagnostic(self, *, reopen_check=None):
        quality = []
        directory = getattr(self, "actor_reopen_dir", None)
        reopen = (directory, reopen_check) if directory is not None and reopen_check is not None else None
        stamp = self.read("actor", _audit=quality.append, _actor_reopen=reopen)
        return stamp, quality[0] if quality else None

    def read(self, phase="prefix", *, _audit=None, _actor_reopen=None, _distinguish_unlinked=False):
        options = ({"audit":_audit,"distinguish_unlinked":True}
                   if _audit is not None and (phase=="actor" or _distinguish_unlinked)
                   else {"audit":_audit} if _audit is not None else {})
        if phase == "actor" and self.actor_motion and _actor_reopen is not None:
            options["actor_reopen"] = _actor_reopen
        if self.natural_actor:
            audit=options.get("audit")

            def check_packet(reason):
                if reason in ("protocol","sequence"):
                    raise Unobserved("natural_actor_projection")
                if audit is not None:
                    audit(reason)
            options["audit"]=check_packet
        item = self._payload(**options)
        if item is None:
            return None
        seq, payload = item
        if self.natural_actor and phase in ("handoff","ordinary") and payload==b"actor room 790":
            self.natural_room_ack=seq
            return room.ROOM_PC
        if (self.natural_actor and phase in ("handoff","ordinary") and payload==b"ordinary 790"):
            return None # No legacy 790 stamp can acknowledge the actor producer.
        if phase == "clear":
            return self._decode(seq, payload, clear=True)
        if phase == "prefix" and payload == b"interlude":
            return State(INTERLUDE, "interlude")
        if phase in ("prefix", "last", "source"):
            hit = re.fullmatch(rb"wait ([0-9]{3}) ([0-9]{2,3}) ([0-9]{2,3})", payload)
            if hit:
                pc, x, y = map(int, hit.groups())
                allowed = CLEAR_WAITS if phase == "prefix" else last.WAITS if phase == "last" else (room.SOURCE_PC,)
                if pc in allowed and pc != INTERLUDE:
                    if phase == "prefix" and pc == 444:
                        self.wait_444 = seq
                    return State(pc, "wait", (x, y))
            return None
        if phase == "timer" and payload == b"timer 698":
            return ("timer", 698)
        if phase == "erase":
            for spec in last.ERASES.values():
                if payload == f"erase {spec.opcode_pc}".encode("ascii"):
                    return spec.label
        if phase == "handoff":
            for pc in (room.HIDE, room.FIRST_TIMER, room.STAGE, room.ROOM_TIMER):
                if payload == f"room {pc}".encode("ascii"):
                    return pc
            return room.ROOM_PC if payload == b"ordinary 790" else None
        if phase == "actor_tail":
            if not self.actor_tail:
                return None
            # Keep the exact PC1162 prior actor token and add one distinct
            # tail-only packet; never widen the previous actor whitelist.
            return {b"actor wait 1162":1162, b"actor tail wait 1184":1184}.get(payload)
        if self.actor_motion and phase in ("env12","actor"):
            from opening_port_actor_route import decode
            stamp=decode(payload,phase)
            if phase=="actor" and stamp is None and _audit is not None:
                _audit("not_actor")
            return stamp
        if phase == "env12" and self.env12_enabled:
            from opening_a01_env12 import Stamp
            return {b"env12 pre": Stamp.PRE_READY, b"env12 timer": Stamp.TIMER_SELECTED,
                    b"env12 final": Stamp.FINAL_SELECTED}.get(payload)
        if phase == "ordinary":
            if self.env12_enabled and payload == (b"actor env pre" if self.actor_motion else b"env12 pre"):
                return 956
            match = re.fullmatch(rb"ordinary ([0-9]{3})", payload)
            if match and int(match[1]) in ordinary.WAITS:
                pc = int(match[1])
                return None if self.env12_enabled and pc == 956 else pc
        return None


class OwnedScope:
    """Per-frame exact owner check; the installer and actuator keep existing guards."""

    def __init__(self, api, display, window, pid_atom, *, depth=24):
        self.api, self.display = api, display
        self.window, self.pid_atom = window, pid_atom
        self.depth = depth
        self.root = api.XDefaultRootWindow(display)
        self.view = Display(api, display)

    def check(self):
        api, display = self.api, self.display
        xid = self.window.xid
        focus, revert = c.c_ulong(), c.c_int()
        kind, fmt, count, left = c.c_ulong(), c.c_int(), c.c_ulong(), c.c_ulong()
        data = c.c_void_p()
        bad = False

        @ERROR_HANDLER
        def refuse(_display, _error):
            nonlocal bad
            bad = True
            return 0

        previous = api.XSetErrorHandler(c.cast(refuse, c.c_void_p))
        try:
            if not api.XGetInputFocus(display,c.byref(focus),c.byref(revert)) or focus.value != xid:
                raise Unobserved("ordinary_scope")
            attr = self.view.attrs(xid)
            if ((attr.root, attr.width, attr.height, attr.depth, attr.window_class, attr.map_state) !=
                    (self.root,640,480,self.depth,1,2) or self.view.origin(xid,self.root) != (0,0)):
                raise Unobserved("ordinary_scope")
            # Xlib stores a format-32 CARDINAL in an unsigned long on LP64.
            rc = api.XGetWindowProperty(display,xid,self.pid_atom,0,1,0,6,c.byref(kind),c.byref(fmt),
                                        c.byref(count),c.byref(left),c.byref(data))
            if (bad or rc or (kind.value,fmt.value,count.value,left.value) != (6,32,1,0)
                    or not data or c.cast(data,c.POINTER(c.c_ulong))[0] != self.window.expected_pid):
                raise Unobserved("ordinary_scope")
        finally:
            try:
                if data:
                    api.XFree(data)
            finally:
                api.XSetErrorHandler(previous)


@contextmanager
def _owner_scope(window, *, depth=24):
    if (depth not in (16,24) or (depth == 16 and (
            window.role != "original" or window.depth != 16))):
        raise Unobserved("ordinary_scope")
    record_scope(window)
    api = _bind()
    pointer = c.POINTER
    ulong, integer, void = c.c_ulong, c.c_int, c.c_void_p
    funcs = {
        "XGetInputFocus": (integer,[void,pointer(ulong),pointer(integer)]),
        "XInternAtom": (ulong,[void,c.c_char_p,integer]),
        "XGetWindowProperty": (integer,[void,ulong,ulong,c.c_long,c.c_long,integer,ulong,
                                         pointer(ulong),pointer(integer),pointer(ulong),pointer(ulong),pointer(void)]),
    }
    for name,(restype,argtypes) in funcs.items():
        fn = getattr(api,name)
        fn.restype,fn.argtypes = restype,argtypes
    display = api.XOpenDisplay(window.display.encode("ascii"))
    if not display:
        raise Unobserved("ordinary_scope")
    try:
        pid_atom = api.XInternAtom(display,b"_NET_WM_PID",1)
        if not pid_atom:
            raise Unobserved("ordinary_scope")
        scope = (OwnedScope(api,display,window,pid_atom) if depth == 24
                 else OwnedScope(api,display,window,pid_atom,depth=depth))
        if not scope.root or scope.root == window.xid:
            raise Unobserved("ordinary_scope")
        scope.check()
        yield scope
    finally:
        api.XCloseDisplay(display)


def _bracket(window, projection, phase, *, clock, owner, grab=None):
    lo = clock()
    # Timing includes both checks. Even an image-free timer/transient must
    # not borrow a fresh projection epoch from a lost or replaced window.
    def check():
        try:
            owner.check()
        except (OSError, ValueError) as exc:
            stage = ("last_letter_scope" if phase in ("timer", "last", "erase")
                     else "room_scope" if phase in ("source", "handoff")
                     else "ordinary_scope" if phase == "ordinary" else "story_prefix_ownership")
            raise Unobserved(stage) from exc

    check()
    diagnose = phase == "ordinary" and getattr(projection,"actor_motion",False) is True
    before, before_quality = (projection.read_ordinary_diagnostic() if diagnose
                              else (projection.read(phase), None))
    image = None
    if before is not None and phase != "timer" and not (
            phase == "handoff" and before != room.ROOM_PC):
        mode = "RGB" if phase in ("source", "handoff", "ordinary") or before == State(INTERLUDE, "interlude") else "L"
        image = (window.grab() if grab is None else grab()).convert(mode)
    after, after_quality = (projection.read_ordinary_diagnostic() if diagnose
                            else (projection.read(phase), None))
    check()
    acquired = Acquired(Interval(lo, clock()), image)
    if diagnose:
        return ordinary.PortApprovalBracket(acquired,before,after,before_quality,after_quality)
    return Bracket(acquired, before, after)


def _run(window, projection, checkpoint, *, through_956, clock, sleep, owner, grab=None, phase_changed=None):
    """Keep one owned X receiver and one state projection for every gate."""
    if grab is not None:
        owner.check()
    record_scope(window)
    Window.command(window, "mousemove", *map(str, TARGET))
    record_scope(window)
    outer = clock() + (last.PREFIX_TO_TERMINAL_MS + room.MAX_MS + ordinary.MAX_MS)*NS_MS

    def frame(phase):
        return _bracket(window, projection, phase, clock=clock, owner=owner,
                        **({"grab":grab} if grab is not None else {}))

    def click(approve, **options):
        if grab is not None:
            owner.check()
        return actuate(window, approve, checkpoint, **options)

    if phase_changed is not None:
        phase_changed("prefix")
    result = prefix._run(lambda: frame("prefix"), click, checkpoint, clock=clock, sleep=sleep,
                         clear_sample=lambda: frame("clear"))
    if result.get("status") != "OBSERVED" or result.get("stage") != "a01_prefix_through_536":
        return result

    def sample_erase(spec):
        capture = frame("erase")
        if capture.before == capture.after == spec.label:
            return capture
        return Bracket(capture.acquisition, None, None)

    if phase_changed is not None:
        phase_changed("last_letter")
    result = last.run(lambda: frame("last"), sample_erase, lambda: frame("timer"), click, checkpoint,
                      clock=clock, sleep=sleep, outer_limit=outer)
    if result.get("status") != "OBSERVED" or result.get("stage") != last.SUCCESS:
        return result
    if phase_changed is not None:
        phase_changed("transition")
    result = room._transition(lambda: frame("source"), lambda: frame("handoff"), click, checkpoint,
                              clock=clock, sleep=sleep)
    if result != {"status": "OBSERVED", "stage": room.SUCCESS}:
        return result
    if through_956:
        diag = {"diagnose_approval": True} if getattr(projection,"actor_motion",False) is True else {}
        result = ordinary._advance(lambda: frame("ordinary"), click, checkpoint, clock=clock, sleep=sleep, **diag)
    else:
        # Also corroborate the settled MesWait in the observed port frame.
        # Do not click PC790 in the handoff-only path.
        if phase_changed is not None:
            phase_changed("settled_wait")
        start = clock()
        try:
            ordinary._settle(lambda: frame("ordinary"), room.ROOM_PC, checkpoint, outgoing=None,
                             lower=start, limit=start + 1600*NS_MS, clock=clock, sleep=sleep)
        except Unobserved as exc:
            return {"status":"NOT_RUN", "stage":str(exc), "expected_pc":room.ROOM_PC}
    record_scope(window)
    if grab is not None:
        owner.check()
    return result


def capture_port(obs, run, role, process, xid, *, nonce, through_956=False, after_ordinary=None,
                 actor_motion=False, actor_tail=False):
    """Call only inside the single owned port role with port_room_state=True."""
    reason = "story_prefix_opening"
    try:
        if (role != "port" or type(through_956) is not bool or process.poll() is not None
                or type(actor_motion) is not bool or (actor_motion and after_ordinary is None)
                or type(actor_tail) is not bool or (actor_tail and not actor_motion)
                or (after_ordinary is not None and (not through_956 or not callable(after_ordinary)))
                or (run/".seal-enabled").exists() or (run/".seal-enabled").is_symlink()):
            raise Unobserved("ordinary_scope")
        folder = run/"port"
        node = folder.lstat()
        if (not stat.S_ISDIR(node.st_mode) or node.st_uid != os.getuid()
                or stat.S_IMODE(node.st_mode) != 0o700):
            raise Unobserved("ordinary_scope")
        projection = RoomProjection(folder/"letter-state", nonce, env12_enabled=after_ordinary is not None,
                                    **({"actor_motion":True,"actor_reopen_dir":(node.st_dev,node.st_ino)} if actor_motion else {}),
                                    **({"actor_tail":True} if actor_tail else {}))
        refs = opening_refs(run/"pair")
        opening_pair.inspect(run/"pair"/"opening"/role, role, refs, manifest_version=2,
                             analyze=lambda rows, refs: opening_pair.measure(rows, refs, first_wait_only=True))
        reason = "story_prefix_live_scope"
        window = OwnedOpeningWindow(os.environ["DISPLAY"], int(xid), 24, role, process.pid, exact_focus=True)
        with _owner_scope(window) as owner:
            result = _run(window, projection, obs.STOP.checkpoint, through_956=through_956,
                          clock=time.monotonic_ns, sleep=time.sleep, owner=owner)
            if (after_ordinary is not None and process.poll() is None
                    and result == {"status": "OBSERVED", "stage": ordinary.SUCCESS}):
                result = after_ordinary(window, projection, owner, result)
        if process.poll() is None:
            return result
    except prefix.PrefixRefusal as exc:
        return {"status": "NOT_RUN", "stage": str(exc), "expected_pc": exc.expected_pc}
    except (OSError, ValueError, RuntimeError, TypeError, KeyError, IndexError, subprocess.SubprocessError) as exc:
        if isinstance(exc, Unobserved) and str(exc) == "ordinary_scope":
            reason = "ordinary_scope"
    return {"status": "NOT_RUN", "stage": reason}
