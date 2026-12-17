"""Unwired, per-role A01 ordinary-wait batch ledger; no launcher or input API.

The reviewed planner, active receiver and continuous delivered-input trace
must each be attested independently. The injected verifiers are trust roots,
not convenience validators over their own caller's events. No public receipt
is an input to this module. See OPENING_A01_ORDINARY_BATCH_LEDGER.md.
"""
from copy import deepcopy
from dataclasses import dataclass
from functools import wraps

from opening_a01_actor_tail import (
    ClosedActorAperture, FRESH_MS, GAP_MS, MAX_HOLD_MS, POST_MS, PRE_MS, ROLES, STABLE_MS,
    Wait, _preserved, _visible,
)
from opening_a01_env12 import Sample
from opening_a01_room_ordinary import _body
from opening_escape_stable import Interval, NS_MS, valid

MAX_EDGES = 32  # Same safety ceiling as the offline planner; not a required count.
MAX_PC = 4 * 1024 * 1024
WIDTHS = {"clear_one_row_wait":(1,12), "clear_two_rows_wait":(2,22)}
PLAN_KEYS = frozenset(("evidence","coverage","coverage_credit","seed_wait_pc","edges","last_wait_pc",
                       "frontier","last_wait_click","provenance"))
EDGE_KEYS = frozenset(("from_wait_pc","wait_opcode_pc","next_wait_pc","grammar","fragments",
                       "typewriter_cells","authored_calendar_units","reached",
                       "authored_logical_reveal_units_max","authored_calendar_ms"))


def _uint(value, lo, hi):
    return type(value) is int and lo <= value <= hi


def _pc(value):
    return _uint(value,2,MAX_PC) and value % 2 == 0


@dataclass(frozen=True)
class Edge:
    source: int
    target: int


def _outline(data):
    """Parse frozen PC edges only after validating the planner's detailed shape."""
    if (type(data) is not dict or set(data) != PLAN_KEYS
            or data["provenance"] != "PINNED_SR01_A01" or data["coverage"] != "UNKNOWN"
            or data["evidence"] != "AUTHORED_ORDINARY_WINDOW_PLAN_ONLY"
            or data["coverage_credit"] != "NONE" or data["last_wait_click"] != "NOT_AUTHORIZED"):
        return None
    start,last,rows,boundary = (data[k] for k in ("seed_wait_pc","last_wait_pc","edges","frontier"))
    if (not _pc(start) or not _pc(last) or type(rows) is not list or not 1 <= len(rows) <= MAX_EDGES
            or type(boundary) is not dict or type(boundary.get("pc")) is not int
            or boundary != {"status":"unresolved","pc":last,"reason":"separate_owned_operation","scope":"actor_bank"}):
        return None
    out = []
    here = start
    prior_interval = None
    for row in rows:
        if type(row) is not dict or set(row) != EDGE_KEYS or row["reached"] != "UNKNOWN":
            return None
        source,opcode,target,grammar = (row[k] for k in ("from_wait_pc","wait_opcode_pc","next_wait_pc","grammar"))
        if (not _pc(source) or not _pc(opcode) or not _pc(target) or source != here or opcode + 2 != target
                or type(grammar) is not str or grammar not in WIDTHS):
            return None
        n,width = WIDTHS[grammar]
        fragments = row["fragments"]
        if target - source != width or type(fragments) is not list or len(fragments) != n:
            return None
        timed = 0
        for fragment in fragments:
            if (type(fragment) is not dict or set(fragment) != {"mode","full_width_cells"}
                    or fragment["mode"] not in ("typewriter","instant_prefix")
                    or not _uint(fragment["full_width_cells"],1,26)):
                return None
            if fragment["mode"] == "typewriter":
                timed += fragment["full_width_cells"]
        tc,cc,work,charge = (row[k] for k in ("typewriter_cells","authored_calendar_units",
                                              "authored_logical_reveal_units_max","authored_calendar_ms"))
        if (type(tc) is not int or type(cc) is not int or tc != timed or cc != timed
                or not _uint(work,0,52*30000) or type(charge) is not int or charge != work):
            return None
        if timed == 0:
            if work:
                return None
        else:
            units,remainder = divmod(work,timed)
            if remainder or not _uint(units,1,30000) or (prior_interval is not None and prior_interval != units):
                return None
            prior_interval = units
        out.append(Edge(source,target))
        here = target
    return tuple(out) if here == last else None


@dataclass(frozen=True, eq=False)
class Lease:
    role: str
    scope: object
    receiver: object  # Opaque live process/window ownership, not name/geometry alone.
    recorder: object  # Opaque one continuously owned delivered-input source.


@dataclass(frozen=True, eq=False)
class Readback:
    lease: Lease
    sequence: int
    sample: Sample  # Includes before/after typed Wait, acquisition interval and owned app RGB.


@dataclass(frozen=True)
class Delivery:
    lease: Lease
    sequence: int  # Unique increasing identity assigned by the independent receiver stream.
    kind: str      # Only qualified owned Button1 down/up; no expected/issued/synthetic receipts.
    interval: Interval


@dataclass(frozen=True)
class Trace:
    lease: Lease
    interval: Interval
    deliveries: tuple
    continuous: bool
    sealed: bool   # True only on verified END after covering target; never an actuator flag.


@dataclass(frozen=True, eq=False)
class _Permission:
    # Must be returned by identity exactly once to preflight, then once to settle.
    ordinal: int


class Refused(ValueError):
    """Public reason is a fixed stage, not an exception from a provider."""


def _guarded(action):
    @wraps(action)
    def check(self,*args,**kwargs):
        try:
            return action(self,*args,**kwargs)
        except Refused:
            raise
        except Exception:
            self._stop("provider_error")
    return check


class Ledger:
    def __init__(self, outline, lease, *, verify_plan, verify_owner, verify_anchor, verify_readback, verify_trace, clock):
        self._lease = lease
        self._owner,self._anchor,self._readback,self._trace = verify_owner,verify_anchor,verify_readback,verify_trace
        self._clock = clock
        try:
            self._steps = _outline(outline)
            reviewed = deepcopy(outline) if self._steps is not None else None
            unchanged = reviewed is not None and self._ok(verify_plan,outline) and outline == reviewed
        except Exception:
            self._steps,unchanged = None,False
        self._ordinal,self._reason,self._state = 0,None,"unopened"
        self._interval_start,self._trace_end = None,0
        self._seq,self._frame_end = 0,0
        self._seen = ()
        self._initial,self._previous_body,self._settled_end = None,None,None
        self._permission,self._approval_end,self._authorized = None,None,None
        if self._steps is None or not unchanged:
            self._reason = "outline_unverified"
        elif (type(lease) is not Lease or lease.role not in ROLES
                or any(x is None for x in (lease.scope,lease.receiver,lease.recorder))):
            self._reason = "role_unverified"

    @staticmethod
    def _ok(check, argument):
        try:
            return check(argument) is True
        except Exception:
            return False

    def summary(self):
        stage = self._reason or ("MODEL_SEALED" if self._state == "finished" else "MODEL_PENDING")
        failed = None
        if self._reason is not None:
            failed = 0 if self._state == "unopened" else min(self._ordinal+1,len(self._steps))
        return {"checked_prefix_edges":self._ordinal,"failure_ordinal":failed,"stage":stage}

    def admitted_waits(self):
        """Private, shape/pin-attested source and targets, never input authority."""
        if self._reason is not None or self._state == "finished":
            return ()
        return (self._steps[0].source, *(edge.target for edge in self._steps))

    def _stop(self, stage):
        if self._state != "finished" and self._reason is None:
            self._reason = stage
        raise Refused(self._reason or stage)

    def _stale_readback(self, reason):
        # Preserve the shared public refusal and reducer state. Only the
        # opt-in port diagnostic may inspect this fixed local subtype.
        try:
            self._stop("readback_stale")
        except Refused as exc:
            exc.readback_freshness = reason
            raise

    def _require(self, state):
        if self._reason is not None:
            raise Refused(self._reason)
        if self._state != state:
            self._stop("wrong_order")
        self._owned()

    def _owned(self):
        if not self._ok(self._owner,self._lease):
            self._stop("receiver_unverified")

    def _record(self, trace, total, floor, *, sealed=False):
        epoch = self._lease
        now = self._clock()
        if (type(trace) is not Trace or trace.lease is not epoch or trace.continuous is not True
                or trace.sealed is not sealed or type(trace.deliveries) is not tuple
                or len(trace.deliveries) != total or trace.deliveries[:len(self._seen)] != self._seen
                or not valid(trace.interval, (PRE_MS+POST_MS+MAX_HOLD_MS+1000)*MAX_EDGES)
                or not self._trace_end <= trace.interval.end <= now
                or now - trace.interval.end > FRESH_MS*NS_MS or trace.interval.end < floor
                or (self._interval_start is not None and trace.interval.begin != self._interval_start)
                or not self._ok(self._trace,trace)):
            self._stop("input_trace_unverified")
        self._trace_end = trace.interval.end

    @staticmethod
    def _typed(stamp, pc):
        return (type(stamp) is Wait and type(stamp.pc) is int and stamp.pc == pc
                and type(stamp.background) is int and stamp.background == 1260
                and type(stamp.actors) is tuple and all(type(x) is int for x in stamp.actors)
                and stamp.actors == (-1,90,-1) and type(stamp.calendar) is tuple
                and all(type(x) is int for x in stamp.calendar) and stamp.calendar == (11,27,18,6)
                and stamp.ordinary_settled is True)

    def _read(self, frame, wanted, lower, *, age=FRESH_MS):
        if (type(frame) is not Readback or frame.lease is not self._lease
                or not _uint(frame.sequence,self._seq+1,(1<<63)-1)
                or type(frame.sample) is not Sample or frame.sample.scope is not self._lease.scope
                or not self._ok(self._readback,frame)):
            self._stop("readback_unverified")
        sample = frame.sample
        now = self._clock()
        if not valid(sample.interval,FRESH_MS):
            self._stale_readback("sample_span_unverified")
        if sample.interval.begin < max(lower,self._frame_end):
            self._stale_readback("sample_order_unverified")
        if not 0 <= now-sample.interval.end <= age*NS_MS:
            self._stale_readback("sample_age_unverified")
        if not self._typed(sample.before,wanted) or not self._typed(sample.after,wanted):
            self._stop("typed_wait_unverified")
        self._seq,self._frame_end = frame.sequence,sample.interval.end
        return sample

    def _same(self, sample):
        if not _visible(sample) or not _preserved(self._initial,sample.image):
            self._stop("source_optical_unverified")
        if _body(sample.image) != self._previous_body:
            self._stop("source_body_changed")

    @_guarded
    def open(self, anchor, first, trace):
        self._require("unopened")
        seed = self._steps[0].source
        now = self._clock()
        if (type(anchor) is not ClosedActorAperture or anchor.role != self._lease.role
                or anchor.scope is not self._lease.scope or type(anchor.terminal) is not Sample
                or anchor.terminal.scope is not self._lease.scope or not valid(anchor.terminal.interval,FRESH_MS)
                or not self._typed(anchor.terminal.before,seed) or not self._typed(anchor.terminal.after,seed)
                or type(anchor.passive_done_ns) is not int
                or not anchor.terminal.interval.end <= anchor.passive_done_ns <= now
                or now-anchor.passive_done_ns > PRE_MS*NS_MS or not _visible(anchor.terminal)
                or not self._ok(self._anchor,anchor)):
            self._stop("anchor_unverified")
        if type(trace) is not Trace or not valid(trace.interval,PRE_MS) or trace.interval.begin < anchor.passive_done_ns:
            self._stop("input_trace_unverified")
        initial = self._read(first,seed,trace.interval.begin)
        self._record(trace,0,initial.interval.end)
        self._initial = anchor.terminal.image.copy()
        self._previous_body = _body(self._initial)
        self._same(initial)
        self._owned()
        self._interval_start,self._settled_end = trace.interval.begin,initial.interval.end
        self._state = "ready"

    @_guarded
    def authorize(self, source, trace):
        """Approve a new source only. A send still requires preflight of this exact token."""
        self._require("ready")
        if self._ordinal >= len(self._steps):
            self._stop("terminal_wait")
        fresh = self._read(source,self._steps[self._ordinal].source,self._settled_end)
        if (self._clock() - self._settled_end > PRE_MS*NS_MS
                or (self._ordinal == 0 and fresh.interval.begin - self._settled_end < STABLE_MS*NS_MS)):
            self._stop("source_cohort_unverified")
        self._same(fresh)
        self._record(trace,len(self._seen),fresh.interval.end)
        self._owned()
        self._permission = _Permission(self._ordinal+1)
        self._approval_end,self._state = fresh.interval.end,"approved"
        return self._permission

    @_guarded
    def preflight(self, token, source, trace):
        """Consume permission exactly once immediately before a future separate actuator."""
        self._require("approved")
        if token is not self._permission:
            self._stop("permission_unverified")
        fresh = self._read(source,self._steps[self._ordinal].source,self._approval_end)
        self._same(fresh)
        self._record(trace,len(self._seen),fresh.interval.end)
        self._owned()
        now = self._clock()
        if now-self._approval_end > FRESH_MS*NS_MS:
            self._stale_readback("approval_age_unverified")
        if now-fresh.interval.end > FRESH_MS*NS_MS:
            self._stale_readback("preflight_sample_age_unverified")
        if now-self._settled_end > PRE_MS*NS_MS:
            self._stale_readback("settled_cohort_age_unverified")
        self._authorized,self._state = now,"delivery"
        self._send_clock_used = False

    @_guarded
    def confirm_fresh_send(self, token):
        """Check the exact approval clock after the independent tap arms.

        The tap checks receiver and pointer on arm; the actuator has its own
        live-process check. This cheap check does not signal that input
        delivered, and does not consume or advance the delivery ledger.
        """
        if self._reason is not None:
            raise Refused(self._reason)
        if self._state != "delivery" or token is not self._permission or self._send_clock_used:
            self._stop("permission_unverified")
        if not 0 <= self._clock()-self._authorized <= FRESH_MS*NS_MS:
            self._stop("readback_stale")
        self._send_clock_used = True

    @_guarded
    def settle(self, token, first, second, trace):
        """Admit one independently delivered pair and stable new typed/optical target."""
        self._require("delivery")
        if token is not self._permission:
            self._stop("permission_unverified")
        self._record(trace,len(self._seen)+2,self._authorized)
        down,up = trace.deliveries[-2:]
        prev = self._seen[-1].sequence if self._seen else 0
        for event,kind in ((down,"button1_down"),(up,"button1_up")):
            if (type(event) is not Delivery or event.lease is not self._lease or event.kind != kind
                    or not _uint(event.sequence,prev+1,(1<<63)-1) or not valid(event.interval,FRESH_MS)):
                self._stop("delivery_unverified")
            prev = event.sequence
        if (not self._authorized <= down.interval.begin < down.interval.end <= up.interval.begin
                or up.interval.end > trace.interval.end or down.interval.begin-self._authorized > FRESH_MS*NS_MS
                or up.interval.end-down.interval.begin > MAX_HOLD_MS*NS_MS):
            self._stop("delivery_unverified")
        wanted = self._steps[self._ordinal].target
        first_sample = self._read(first,wanted,up.interval.end,age=GAP_MS)
        last_sample = self._read(second,wanted,first_sample.interval.end)
        if (not STABLE_MS*NS_MS <= last_sample.interval.begin-first_sample.interval.end <= GAP_MS*NS_MS
                or last_sample.interval.end > min(trace.interval.end,up.interval.end+POST_MS*NS_MS)):
            self._stop("target_cohort_unverified")
        if any(not _visible(row,self._previous_body) or not _preserved(self._initial,row.image)
               for row in (first_sample,last_sample)):
            self._stop("target_optical_unverified")
        new = _body(first_sample.image)
        if new != _body(last_sample.image):
            self._stop("target_body_unstable")
        self._owned()
        self._seen,self._previous_body = trace.deliveries,new
        self._settled_end = last_sample.interval.end
        self._ordinal += 1
        self._permission,self._state = None,"ready"

    @_guarded
    def finish(self, trace):
        self._require("ready")
        if self._ordinal != len(self._steps):
            self._stop("unfinished_batch")
        self._record(trace,len(self._seen),self._settled_end,sealed=True)
        self._owned()
        self._state = "finished"
        return self.summary()
