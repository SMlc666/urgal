"""Private port batch chronology on an independently owned graphical app.

No launcher, workflow or standalone input tool. A future launcher must
select the distinct batch producer and provide its exact owned credentials.
"""
from dataclasses import dataclass, field
from pathlib import Path
import time

from check_a01_godot_seed_process import owned, private_bytes
from hosted_free_play_pair import fresh_game
from hosted_opening import check_game, diagnostic_nosync_ini
from hosted_port_room_route import OwnedScope
from opening_a01_actor_tail_bridge import _app_image, _same_window
from opening_a01_batch_pointer_trace import continuous_pointer_trace
from opening_a01_ordinary_batch_ledger import Lease
from opening_a01_original_five_arm import _sender

from opening_a01_actor_tail import ClosedActorAperture, FRESH_MS, GAP_MS, MAX_HOLD_MS, POST_MS, SOURCE, STABLE_MS, Wait, _preserved, _visible
from opening_a01_ordinary_batch_ledger import Ledger, _outline
from opening_a01_port_batch_wire import BatchWire, COUNT, marker, need
from opening_a01_port_five_diagnostic import Failure
from opening_a01_port_first_graphical import HOLD_MS, Rows, _wait, inherited_pipe
from opening_a01_room_ordinary import _body
from opening_escape_stable import NS_MS, Unobserved
from xrecord_escape import KEY_PRESS, KEY_RELEASE


class BatchRows(Rows):
    def __init__(self, lease, nonce, source_gen, edges, read, verify, hierarchy, image, clock):
        super().__init__(lease,nonce,source_gen,edges[0].target,read,verify,hierarchy,image,clock)
        self.edges=edges
        self.i=0
        self.source=edges[0].source
        self.gen=source_gen
        self.pending=False
        self._pending_publication=None
        self._join_packet=None

    def packet_at_source(self):
        return self.gen, ((b"actor wait %d" if self.i==0 else b"actor batch wait %d") % self.source)

    def state(self):
        gen,token=self.packet()
        if (gen,token)==self.packet_at_source() and not self.pending:
            return Wait(self.source)
        if gen==self.gen+1 and token==b"other":
            return None
        if self.pending and gen>=self.gen+2 and token==b"actor batch wait %d"%self.next:
            return Wait(self.next)
        raise Unobserved("port_batch_projection")

    def _require_bracket(self,before,after,row):
        try:
            super()._require_bracket(before,after,row)
        except Unobserved as exc:
            # Identify only the exact expected file advancement. This is
            # not an optical match; the captured frame stays inadmissible.
            reason="target_bracket_torn_unclassified"
            expected=Wait(self.next)
            target=b"actor batch wait %d"%self.next
            if (self.pending and (before,after)==((self.gen+1,b"other"),(self.gen+2,target))):
                if row.before is None and row.after is None:
                    reason="target_publish_after_inner"
                elif row.before is None and row.after==expected:
                    reason="target_publish_within_inner"
                elif row.before==row.after==expected:
                    reason="target_publish_before_inner"
                # When the first inner read was pending, _bracket never
                # sampled pixels, irrespective of when the target published
                # after that read. Transfer only this exception/packet once;
                # neither this bracket nor its timestamps qualify the target.
                if (row.before is None and (row.after is None or row.after==expected)
                        and row.image is None and self._join_packet is None):
                    self._pending_publication=(exc,after)
            elif (self.pending and before[1]==after[1]==target
                    and self.gen+2<=before[0]<after[0] and row.before==row.after==expected):
                reason="target_generation_advanced"
            exc.port_batch_projection_detail=reason
            raise
        if self._join_packet is not None:
            need(after==self._join_packet,"port_batch_target_packet")

    def join_pending_publication(self,exc):
        proof=self._pending_publication
        self._pending_publication=None
        if (proof is None or proof[0] is not exc or not self.pending or self._join_packet is not None
                or proof[1]!=(self.gen+2,b"actor batch wait %d"%self.next) or self.last!=proof[1]):
            return False
        self._join_packet=proof[1]
        return True

    def see_pending(self):
        row=self.packet()
        if row==self.packet_at_source():
            return False
        need(row==(self.gen+1,b"other"),"port_batch_pending")
        self.pending=True
        return True

    def finish_edge(self):
        gen,token=self.packet()
        need(self.pending and gen>=self.gen+2 and token==b"actor batch wait %d"%self.next
             and (self._join_packet is None or (gen,token)==self._join_packet),"port_batch_target_packet")
        self._join_packet=None
        self.gen,self.source,self.pending=gen,self.next,False
        self.i+=1
        if self.i<len(self.edges):
            self.next=self.edges[self.i].target
        return gen


def plan_edges(outline, verify_plan):
    plan=_outline(outline)
    need(plan is not None and len(plan)==COUNT and plan[0].source==SOURCE
         and verify_plan(outline) is True,"port_batch_plan")
    return plan


def _source(rows, wanted):
    r=rows.capture()
    need(r is not None and r.sample.before==Wait(wanted) and _visible(r.sample),"port_batch_source")
    return r


def _finish_pixels(rows,tap,step,source,last_release,target_marker,checkpoint,at,*,clock,sleep):
    at("target_pending")
    until=last_release+POST_MS*NS_MS
    while clock()<until and not rows.see_pending():
        _wait(until,tap,checkpoint,clock=clock,sleep=sleep)
    need(rows.pending,"port_batch_pending")
    at("target_pixels")
    first=None
    mark=None
    old=_body(source.sample.image)
    joined=False
    while clock()<until:
        checkpoint()
        tap.pump(clock())
        mark=mark or target_marker()
        try:
            frame=rows.capture()
        except Unobserved as exc:
            if (joined or first is not None or mark is not None or clock()>=until
                    or not rows.join_pending_publication(exc)):
                raise
            joined=True
            # No pixels or timestamps are carried over. Continue the same
            # original observation budget and never arm/send another pair.
            _wait(until,tap,checkpoint,clock=clock,sleep=sleep)
            continue
        if joined:
            need(clock()<=until and frame is not None and frame.sample.interval.end<=until,
                 "port_batch_target_clock")
        if frame is not None:
            need(frame.sample.before==Wait(step.target),"port_batch_target")
            visible=_visible(frame.sample,old)
            if joined:
                need(_preserved(source.sample.image,frame.sample.image) and (visible or mark is None),
                     "port_batch_target_lost")
            else:
                visible=visible and _preserved(source.sample.image,frame.sample.image)
            if first is None and visible:
                first=frame
            elif first is not None:
                need(visible and _body(frame.sample.image)==_body(first.sample.image),"port_batch_target_lost")
                gap=frame.sample.interval.begin-first.sample.interval.end
                need(gap<=GAP_MS*NS_MS,"port_batch_target_clock")
                if mark is not None and gap>=STABLE_MS*NS_MS:
                    return first,frame,mark
        elif first is not None:
            raise Unobserved("port_batch_target_lost")
        _wait(until,tap,checkpoint,clock=clock,sleep=sleep)
    raise Unobserved("port_batch_target_unobserved")


def drive(rows, ledger, anchor, tap, wire, send, armed_cue, target_cue, retired_cue, checkpoint,
          *, clock=time.monotonic_ns, sleep=time.sleep, failure=None):
    """Five exact attempts. Record refusal before the recorder/role closes."""
    if failure is None:
        failure=Failure()
    failure.at("seed_anchor")
    with failure.remember(tap):
        return _drive(rows,ledger,anchor,tap,wire,send,armed_cue,target_cue,retired_cue,checkpoint,
                      failure,clock=clock,sleep=sleep)


def _drive(rows,ledger,anchor,tap,wire,send,armed_cue,target_cue,retired_cue,checkpoint,
           failure,*,clock,sleep):
    need(type(wire) is BatchWire and wire.tap is tap and len(rows.edges)==COUNT and
         ledger.admitted_waits()==(SOURCE,*(step.target for step in rows.edges)),"port_batch_route")
    seed=_source(rows,SOURCE)
    ledger.open(anchor,seed,tap.prefix())
    stable=seed.sample.interval.end+STABLE_MS*NS_MS
    while clock()<stable:
        _wait(stable,tap,checkpoint,clock=clock,sleep=sleep)

    previous=seed
    for ordinal,step in enumerate(rows.edges,1):
        failure.at("source_approval",ordinal)
        checkpoint()
        before=_source(rows,step.source)
        need(_body(before.sample.image)==_body(previous.sample.image)
             and _preserved(previous.sample.image,before.sample.image),"port_batch_source_changed")
        failure.at("app_arm_write",ordinal)
        wire.arm(ordinal,step.source,step.target,rows.gen,tap.prefix())
        failure.at("app_arm_echo",ordinal)
        wire.armed(armed_cue())  # dedicated bounded private IPC, no hover or input
        # New captures after the child's arm; never spend the prior
        # body sample as the last physical authorization.
        failure.at("fresh_approval",ordinal)
        r=_source(rows,step.source)
        need(r.sample.interval.begin>=before.sample.interval.end
             and _body(r.sample.image)==_body(before.sample.image)
             and _preserved(before.sample.image,r.sample.image),"port_batch_source_changed")
        failure.at("fresh_authorize",ordinal)
        token=ledger.authorize(r,tap.prefix())
        failure.at("fresh_preflight",ordinal)
        fresh=_source(rows,step.source)
        ledger.preflight(token,fresh,tap.prefix())

        authorized=clock()
        checkpoint()
        failure.at("down_arm",ordinal)
        tap.arm(KEY_PRESS)
        failure.at("down_send",ordinal)
        send(KEY_PRESS,lambda:ledger.confirm_fresh_send(token))
        failure.at("down_receipt",ordinal)
        held=clock()
        tap.receive()
        failure.at("hold",ordinal)
        until=held+HOLD_MS*NS_MS
        while clock()<until:
            _wait(until,tap,checkpoint,clock=clock,sleep=sleep)
        checkpoint()
        failure.at("up_arm",ordinal)
        tap.arm(KEY_RELEASE)

        def release_check():
            need(0<=clock()-held<=MAX_HOLD_MS*NS_MS,"port_batch_hold_stale")

        failure.at("up_send",ordinal)
        send(KEY_RELEASE,release_check)
        failure.at("up_receipt",ordinal)
        tap.receive()
        failure.at("ack_prefix",ordinal)
        prefix=tap.prefix()
        failure.at("app_ack",ordinal)
        wire.ack(prefix,authorized)
        a,b,marked=_finish_pixels(rows,tap,step,fresh,prefix.deliveries[-1].interval.end,target_cue,checkpoint,
                                 lambda phase:failure.at(phase,ordinal),clock=clock,sleep=sleep)
        failure.at("target_settle",ordinal)
        ledger.settle(token,a,b,tap.prefix())
        failure.at("target_echo",ordinal)
        wire.parked(marked,rows.finish_edge())
        previous=b

    failure.at("record_end")
    checkpoint()
    wire.end(tap.seal(),ledger)
    failure.at("app_retirement")
    rows.verify()
    row=retired_cue()
    rows.verify()
    gen,word=rows.packet()
    need(word==b"other","port_batch_retirement")
    wire.retired(row,gen)
    # No sender, ARM, target advancement or input occurs after final END.
    return {"status":"OBSERVED","stage":"port_five_retired","verified_pairs":COUNT,"preseed":"MODELED"}


@dataclass(eq=False)
class Role:
    """Already launched dedicated batch app, not the single-edge/seed app."""
    window: object
    owner: OwnedScope
    app: object
    godot: Path
    game: Path
    path: Path
    challenge: bytes
    nonce: bytes
    ready: bytes
    verify_fixture: object
    verify_live: object
    _used: bool=field(default=False,init=False,repr=False)


def observe_owned_port_batch(role, outline, verify_plan, armed_cue, target_cue, retired_cue,
                             checkpoint, *, clock=time.monotonic_ns, sleep=time.sleep, failure=None):
    """Callable real transport; launcher must own this exact fresh scope.

    All cues read only this child's private pipe. Arm cue is bounded;
    target cue polls without blocking. Caller always disposes the role
    and confirms child/display teardown before publishing any status.
    """
    if failure is None:
        failure=Failure()
    failure.at("role_binding")
    need(type(role) is Role and not role._used,"port_batch_role")
    role._used=True
    edges=plan_edges(outline,verify_plan)
    w,o,app=role.window,role.owner,role.app
    fresh_game(role.game,diagnostic_nosync_ini)
    check_game(role.game)
    binding,_=marker(role.ready,b"READY")
    need((binding.challenge,binding.nonce,binding.pid)==(role.challenge,role.nonce,app.pid)
         and type(o) is OwnedScope and o.window is w and o.root!=w.xid and w.expected_pid==app.pid
         and w.exact_focus and w.depth==24 and w.role=="port","port_batch_role")
    identity=(w.display,w.xid,w.expected_pid,w.env.get("XAUTHORITY"),o.root,o.view.display)
    lease=Lease("port",object(),w,object())

    def key():
        return w.display,w.xid,w.expected_pid,w.env.get("XAUTHORITY"),o.root,o.view.display

    def verify():
        need(key()==identity and role.verify_fixture(role) is True and role.verify_live(role) is True
             and owned(app,role.godot),"port_batch_owner")
        if not app.stdin.closed:
            need(inherited_pipe(app,app.stdin),"port_batch_owner")
        o.check()
        need(key()==identity,"port_batch_owner")

    def live(epoch):
        verify()
        return epoch is lease

    rows=BatchRows(lease,binding.nonce,binding.seed,edges,lambda:private_bytes(role.path),verify,
                   lambda:_same_window(o.view,o.root,None,w),lambda:_app_image(o.view,w),clock)
    # Private fresh parked source, not inferred passive-cadence coverage.
    failure.at("seed_anchor")
    seed=_source(rows,SOURCE)
    anchor=ClosedActorAperture("port",lease.scope,seed.sample,clock())
    failure.at("record_start")
    with continuous_pointer_trace(w,lease,pairs=COUNT,verify_fixture=live,verify_receiver=live,
                                  port_five_barrier=True) as tap, failure.remember(tap):
        ledger=Ledger(outline,lease,verify_plan=verify_plan,verify_owner=live,verify_anchor=lambda a:a is anchor,
                      verify_readback=rows.verifies,verify_trace=tap.verifies,clock=clock)
        wire=BatchWire(app.stdin,binding,tap,lambda stream,b,t:
                       stream is app.stdin and b is binding and t is tap and verify() is None,clock)
        failure.at("sender_open")
        with _sender(tap,verify) as send:
            result=drive(rows,ledger,anchor,tap,wire,send,armed_cue,target_cue,retired_cue,checkpoint,
                         clock=clock,sleep=sleep,failure=failure)
            failure.at("role_teardown")
        return result
