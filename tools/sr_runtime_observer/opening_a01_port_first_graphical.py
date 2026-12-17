"""Callable first-edge port host driver for an already owned graphical role.

Not a launcher/selector. The GUI child must implement separate pre-input
LIVE_READY; the earlier closed seed and headless READY are not that role.
"""
from dataclasses import dataclass, field
import hashlib
import os
from pathlib import Path
import stat
import time
from types import SimpleNamespace
from weakref import WeakKeyDictionary

from check_a01_first_edge_pipe import LiveChannel, cue, marker
from check_a01_godot_seed_process import owned, private_bytes
from hosted_free_play_pair import fresh_game
from hosted_opening import check_game, diagnostic_nosync_ini
from hosted_port_room_route import OwnedScope
from opening_a01_actor_tail import FRESH_MS, GAP_MS, MAX_HOLD_MS, POST_MS, SOURCE, STABLE_MS, Wait, _preserved, _visible
from opening_a01_actor_tail_bridge import _app_image, _bracket, _same_window
from opening_a01_batch_pointer_trace import continuous_pointer_trace
from opening_a01_ordinary_batch_ledger import Lease, Readback, _outline
from opening_a01_original_five_arm import _sender
from opening_a01_port_first_ack import FirstPortAck, PACKET
from opening_a01_room_ordinary import _body
from opening_escape_stable import NS_MS, Unobserved
from xrecord_escape import KEY_PRESS, KEY_RELEASE

POLL_MS = 10
HOLD_MS = 60
READY = b"A01WIRE LIVE_READY "


def need(ok, phase):
    if not ok:
        raise Unobserved(phase)


def live_ready(raw, challenge, nonce, pid):
    # Ordinary headless READY announces after its *modeled* pair. Do not
    # let an allowlisted parser or matching nonce reclassify that child.
    need(type(raw) is bytes and raw.startswith(READY),"port_live_preinput_ready")
    return marker(b"A01WIRE READY "+raw[len(READY):],b"READY",challenge=challenge,nonce=nonce,pid=pid)[0]


def inherited_pipe(app, stream):
    try:
        if stream is not app.stdin or stream.closed:
            return False
        writer=os.fstat(stream.fileno())
        reader=os.stat(f"/proc/{app.pid}/fd/0")
        return (stat.S_ISFIFO(writer.st_mode) and stat.S_ISFIFO(reader.st_mode)
                and (writer.st_dev,writer.st_ino)==(reader.st_dev,reader.st_ino))
    except (OSError,AttributeError,TypeError):
        return False


@dataclass(eq=False)
class Role:
    """Created by the future dedicated launcher, not from any published receipt."""
    window: object
    owner: OwnedScope
    app: object
    godot: Path
    path: Path
    game: Path
    ready: bytes
    challenge: bytes
    nonce: bytes
    # Verify right app program and retained VM/writer on this child's
    # fresh NoSync directory, plus disposable X server/cookie and scope.
    verify_live: object
    verify_fixture: object
    _used: bool = field(default=False,init=False,repr=False)


class Rows:
    def __init__(self, lease, nonce, source_gen, next_wait, read, verify, hierarchy, image, clock):
        self.lease,self.nonce,self.source_gen,self.next = lease,nonce,source_gen,next_wait
        self.read,self.verify,self.hierarchy,self.image,self.clock = read,verify,hierarchy,image,clock
        self.anchor = SimpleNamespace(scope=lease.scope)
        self.sequence=0
        self.last=None
        self.rows=WeakKeyDictionary()

    def packet(self):
        row=PACKET.fullmatch(self.read())
        need(row is not None and row[1]==self.nonce,"port_live_projection")
        gen,token=int(row[2]),row[3]
        if self.last is not None:
            need(gen>=self.last[0] and (gen!=self.last[0] or token==self.last[1]),"port_live_projection")
        self.last=gen,token
        return gen,token

    def state(self):
        gen,token=self.packet()
        if (gen,token)==(self.source_gen,b"actor wait %d" % SOURCE):
            return Wait(SOURCE)
        if gen==self.source_gen+1 and token==b"other":
            return None
        if gen>=self.source_gen+2 and token==b"actor batch wait %d" % self.next:
            return Wait(self.next)
        raise Unobserved("port_live_projection")

    @staticmethod
    def _seal(image):
        need(getattr(image,"mode",None)=="RGB" and getattr(image,"size",None)==(640,480),"port_live_drawable")
        return hashlib.sha256(image.tobytes()).digest()

    def _require_bracket(self,before,after,row):
        need(before==after and row.before==row.after,"port_live_torn")

    def capture(self):
        self.verify()
        before=self.packet()
        row=_bracket(self.anchor,self.state,self.verify,self.hierarchy,self.image,self.clock)
        after=self.packet()
        self.verify()
        self._require_bracket(before,after,row)
        if row.before is None:
            return None
        self.sequence+=1
        result=Readback(self.lease,self.sequence,row)
        self.rows[result]=self._seal(row.image)
        return result

    def verifies(self,row):
        seal=self.rows.get(row)
        return seal is not None and seal==self._seal(row.sample.image)


def _wait(until, tap, checkpoint, *, clock, sleep):
    checkpoint()
    tap.pump(clock())
    delay=min(POLL_MS*NS_MS,until-clock())
    if delay>0:
        sleep(delay/1_000_000_000)


def _drive(rows, ctrl, pipe, tap, send, checkpoint, target_cue, done_cue, *, clock, sleep):
    # Two stable source frames precede the sole source-only preflight.
    source=rows.capture()
    need(source is not None and source.sample.before==Wait(SOURCE) and _visible(source.sample),
         "port_live_seed")
    stable=source.sample.interval.end+STABLE_MS*NS_MS
    while clock()<stable:
        _wait(stable,tap,checkpoint,clock=clock,sleep=sleep)
    fresh=rows.capture()
    need(fresh is not None and fresh.sample.before==Wait(SOURCE)
         and fresh.sample.interval.begin<=source.sample.interval.end+GAP_MS*NS_MS
         and _body(fresh.sample.image)==_body(source.sample.image) and _preserved(source.sample.image,fresh.sample.image),
         "port_live_seed_cohort")
    empty=tap.prefix()
    permission=object()
    ctrl.preflight(fresh,empty,permission,lambda given, frame, trace: given is permission and frame is fresh and trace is empty)
    checkpoint()
    tap.arm(KEY_PRESS)

    def down_check():
        need(0<=clock()-fresh.sample.interval.end<=FRESH_MS*NS_MS,"port_live_down_stale")

    send(KEY_PRESS,down_check)
    held=clock()
    tap.receive()
    until=held+HOLD_MS*NS_MS
    while clock()<until:
        _wait(until,tap,checkpoint,clock=clock,sleep=sleep)
    checkpoint()
    tap.arm(KEY_RELEASE)

    def up_check():
        need(0<=clock()-held<=MAX_HOLD_MS*NS_MS,"port_live_hold_stale")

    send(KEY_RELEASE,up_check)
    tap.receive()
    prefix=tap.prefix()
    pipe.ack(ctrl.acknowledge(prefix))

    deadline=prefix.deliveries[-1].interval.end+POST_MS*NS_MS
    while clock()<deadline and not ctrl.observe_pending():
        _wait(deadline,tap,checkpoint,clock=clock,sleep=sleep)
    need(ctrl.phase=="awaiting_target","port_live_pending")
    start=None
    target_mark=None
    while clock()<deadline:
        checkpoint()
        tap.pump(clock())
        target_mark=target_mark or target_cue()
        frame=rows.capture()
        if frame is not None:
            need(frame.sample.before==Wait(rows.next),"port_live_target")
            old=_body(fresh.sample.image)
            visible=_visible(frame.sample,old) and _preserved(fresh.sample.image,frame.sample.image)
            if start is None and visible:
                start=frame
            elif start is not None:
                need(visible and _body(frame.sample.image)==_body(start.sample.image),"port_live_target_lost")
                gap=frame.sample.interval.begin-start.sample.interval.end
                need(gap<=GAP_MS*NS_MS,"port_live_target_clock")
                if target_mark is not None and gap>=STABLE_MS*NS_MS:
                    finish=pipe.end(start,frame,tap.seal(),target_mark)
                    need(done_cue()==b"A01WIRE DONE","port_live_child_finish")
                    ctrl.retired(finish)
                    return {"status":"OBSERVED","stage":"port_first_retired"}
        elif start is not None:
            raise Unobserved("port_live_target_lost")
        _wait(deadline,tap,checkpoint,clock=clock,sleep=sleep)
    raise Unobserved("port_live_target_unobserved")


def observe_port_first(role, outline, verify_plan, target_cue, checkpoint, *, clock=time.monotonic_ns, sleep=time.sleep):
    """Run one pair on a caller-owned dedicated graphical role, then dispose.

    target_cue is a bounded nonblocking reader for this child's private
    TARGET marker, not a report lookup. The caller must dispose this exact
    role on any failure (including after-down), never retry or refocus.
    """
    need(type(role) is Role and not role._used,"port_live_once")
    role._used=True
    lease=Lease("port",object(),role.window,object())
    window,owner,app=role.window,role.owner,role.app
    b=live_ready(role.ready,role.challenge,role.nonce,app.pid)
    fresh_game(role.game,diagnostic_nosync_ini)
    check_game(role.game)  # Exact DFM source as data only.
    steps=_outline(outline)
    need(steps is not None and len(steps)==5 and steps[0].source==SOURCE
         and type(owner) is OwnedScope and owner.window is window and window.expected_pid==app.pid==b.pid
         and owner.root!=window.xid and window.exact_focus,"port_live_scope")
    expected=(window.display,window.xid,window.expected_pid,window.env.get("XAUTHORITY"),owner.root,owner.view.display)

    def same_owner():
        now=(window.display,window.xid,window.expected_pid,window.env.get("XAUTHORITY"),owner.root,owner.view.display)
        need(now==expected and role.verify_fixture(role) is True and role.verify_live(role) is True
             and owned(app,role.godot),"port_live_owner")
        owner.check()
        need((window.display,window.xid,window.expected_pid,window.env.get("XAUTHORITY"),
              owner.root,owner.view.display)==expected,"port_live_owner")

    def verify():
        same_owner()
        need(inherited_pipe(app,app.stdin),"port_live_owner")

    def verify_retirement(epoch, channel, path, nonce, gen):
        # EOF intentionally closes host's only writer. Keep the same
        # live process/window check until retirement without reopening it.
        if app.stdin.closed:
            same_owner()
        else:
            verify()
        return epoch is lease and channel is role and path is role.path and nonce==b.nonce and gen==b.source

    def recorder_live(epoch):
        # END/cleanup can run after host closed stdin, but nothing can arm again.
        return verify_retirement(epoch,role,role.path,b.nonce,b.source)

    rows=Rows(lease,b.nonce,b.source,steps[0].target,lambda:private_bytes(role.path),verify,
              lambda:_same_window(owner.view,owner.root,None,window),lambda:_app_image(owner.view,window),clock)
    with continuous_pointer_trace(window,lease,pairs=1,verify_fixture=recorder_live,verify_receiver=recorder_live) as tap:
        ctrl=FirstPortAck(outline,tap,lease,role,role.path,b.nonce,b.source,verify_plan=verify_plan,
                          verify_owner=verify_retirement,verify_readback=rows.verifies,clock=clock)
        pipe=LiveChannel(app.stdin,b,ctrl,lambda bound,_,stream: bound is b and stream is app.stdin and verify() is None)
        with _sender(tap,verify) as send:
            return _drive(rows,ctrl,pipe,tap,send,checkpoint,target_cue,lambda:cue(app.stdout.fileno(),.045),
                          clock=clock,sleep=sleep)
