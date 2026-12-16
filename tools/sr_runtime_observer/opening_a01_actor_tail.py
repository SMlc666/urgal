"""Unwired, one-edge A01 actor-tail controller. No launcher or X/XTest calls.

A future reviewed adapter must provide the independent role, scope, pixel,
authorization and input-event producers. No serialized report can arm this.
"""
from dataclasses import dataclass

from PIL import ImageChops

from opening_a01_actor_tail_diagnostic import down as down_refusal, prefix
from opening_a01_env12 import Sample
from opening_a01_room_ordinary import _body, _optics
from opening_escape_stable import Interval, NS_MS, Unobserved, valid
from opening_native_actor_passive import REGIONS

SOURCE, TARGET = 1162, 1184
ROLES = ("original", "port")
PRE_MS, POST_MS, FRESH_MS, GAP_MS = 1600, 9000, 55, 150
MAX_ACQUISITIONS, STABLE_MS, MAX_HOLD_MS = 420, 80, 130


@dataclass(frozen=True)
class Wait:
    pc: int
    background: int = 1260
    actors: tuple = (-1, 90, -1)
    calendar: tuple = (11, 27, 18, 6)
    ordinary_settled: bool = True


@dataclass(frozen=True)
class ClosedActorAperture:
    # Construct only in the same trusted process/window session, after its
    # independent 1162 actor cohort is complete and passive recorder drained.
    role: str
    scope: object
    terminal: Sample
    passive_done_ns: int


@dataclass(frozen=True)
class OnePair:
    scope: object
    approval: Sample
    down: Interval
    up: Interval


@dataclass(frozen=True)
class SealedAudit:
    # Independent, continuously bound delivered-input record, not an event
    # counter attached to the actuator. Missing/endless records cannot pass.
    scope: object
    interval: Interval
    down: Interval
    up: Interval
    only_one_pair: bool


def _typed(row, pc):
    return (type(row.before) is Wait and type(row.after) is Wait
            and row.before == row.after == Wait(pc)
            and row.before.ordinary_settled is True and row.after.ordinary_settled is True)


def _visible(row, outgoing=None):
    return (getattr(row.image, "size", None) == (640, 480)
            and getattr(row.image, "mode", None) == "RGB"
            and _optics(row.image, outgoing) == "ordinary_wait_unstable")


def _preserved(before, after):
    # These four PC1162 guard regions exclude the active eye, feather,
    # weather and colon apertures. The prior actual actor cohort establishes
    # what they depict. Similar crops alone do not identify an actor or room.
    for box in REGIONS[4:]:
        channels = ImageChops.difference(before.crop(box), after.crop(box)).split()
        peak = ImageChops.lighter(ImageChops.lighter(channels[0], channels[1]), channels[2])
        if 20 * sum(peak.histogram()[32:]) > peak.width * peak.height:
            return False
    return True


def observe(seed, sample, verify_owner, act_once, verify_audit, seal_audit, checkpoint, *, clock, sleep):
    """Only a fresh actual 1162 source may grant a single use of before_down.

    The trusted adapter must check the same X input receiver immediately after
    before_down(approval), then send the single verified down/up. A driver that
    doesn't implement this exact contract must not call this function. It must
    always stop after the returned result (including refusal), never retry.
    """
    if (type(seed) is not ClosedActorAperture or seed.role not in ROLES or seed.scope is None
            or type(seed.terminal) is not Sample or seed.terminal.scope is not seed.scope):
        raise prefix("leaf_seed_shape")
    if not valid(seed.terminal.interval,FRESH_MS):
        raise prefix("leaf_seed_interval")
    if not _typed(seed.terminal,SOURCE):
        raise prefix("leaf_seed_wait")
    if not _visible(seed.terminal):
        raise prefix("leaf_seed_optics")
    if (type(seed.passive_done_ns) is not int
            or not seed.terminal.interval.end <= seed.passive_done_ns <= clock()
            or clock() - seed.passive_done_ns > PRE_MS * NS_MS):
        raise prefix("leaf_seed_age")

    started = clock()
    previous = seed.passive_done_ns
    sample_count = 0
    before_click = None
    down_permission = None
    first_source_begin = None
    pre_limit = started + PRE_MS * NS_MS

    def recheck():
        checkpoint()
        if verify_owner(seed.scope) is not True:
            raise Unobserved("tail_scope")

    def acquire(deadline):
        nonlocal previous, sample_count
        recheck()
        if sample_count >= MAX_ACQUISITIONS or clock() >= deadline:
            raise Unobserved("tail_sample_budget")
        row = sample()
        recheck()
        sample_count += 1
        if type(row) is not Sample or row.scope is not seed.scope:
            raise Unobserved("tail_scope")
        interval = row.interval
        if (not valid(interval,FRESH_MS) or interval.begin < previous or interval.end > deadline
                or not 0 <= clock() - interval.end <= GAP_MS * NS_MS):
            raise Unobserved("tail_capture_clock")
        if sample_count > 1 and interval.begin - previous > GAP_MS * NS_MS:
            raise Unobserved("tail_capture_clock")
        previous = interval.end
        if ((row.before is not None and type(row.before) is not Wait)
                or (row.after is not None and type(row.after) is not Wait)):
            raise Unobserved("tail_typed_wait")
        return row

    def settle_source():
        nonlocal first_source_begin
        first = None
        while clock() < pre_limit:
            row = acquire(pre_limit)
            if first_source_begin is None:
                first_source_begin = row.interval.begin
            if not _typed(row,SOURCE):
                raise Unobserved("tail_source_wait")
            if _visible(row) and _preserved(seed.terminal.image,row.image):
                if first is None:
                    first = row
                elif row.interval.begin - first.interval.end >= STABLE_MS * NS_MS:
                    return
            else:
                first = None
            sleep(.025)
        raise Unobserved("tail_source_optical")

    def approve():
        nonlocal before_click
        if before_click is not None or down_permission is not None:
            raise Unobserved("tail_repeat_approval")
        row = acquire(pre_limit)
        if not _typed(row,SOURCE) or not _visible(row) or not _preserved(seed.terminal.image,row.image):
            raise Unobserved("tail_source_lost")
        before_click = row
        return row

    def before_down(approval):
        nonlocal down_permission
        recheck()
        if down_permission is not None or before_click is None or approval is not before_click:
            raise down_refusal("down_approval_identity")
        if not 0 <= clock() - before_click.interval.end <= FRESH_MS * NS_MS:
            raise down_refusal("down_approval_age")
        if clock() >= pre_limit:
            raise down_refusal("down_source_deadline")
        fresh = acquire(pre_limit)
        if not _typed(fresh,SOURCE):
            raise down_refusal("down_source_wait")
        if not _visible(fresh):
            raise down_refusal("down_source_optical")
        if not _preserved(before_click.image,fresh.image):
            raise down_refusal("down_source_support")
        if verify_audit(seed.scope,first_source_begin) is not True:
            raise down_refusal("down_audit_unverified")
        if not 0 <= clock() - fresh.interval.end <= FRESH_MS * NS_MS:
            raise down_refusal("down_sample_age")
        down_permission = clock(), fresh.interval.end  # allow exactly one send

    if verify_audit(seed.scope,started) is not True:
        raise Unobserved("tail_input_audit")
    settle_source()
    pair = act_once(approve,before_down)
    if (type(pair) is not OnePair or pair.scope is not seed.scope or before_click is None
            or pair.approval is not before_click or down_permission is None
            or not valid(pair.down,FRESH_MS) or not valid(pair.up,FRESH_MS)
            or not before_click.interval.end <= down_permission[1] <= down_permission[0] <= pair.down.begin
            or not pair.down.begin < pair.down.end <= pair.up.begin
            or pair.down.begin - down_permission[1] > FRESH_MS * NS_MS
            or pair.up.end - pair.down.begin > MAX_HOLD_MS * NS_MS or pair.up.end > clock()):
        raise Unobserved("tail_pair_unverified")
    # No observation during held phase is needed or credited. On this one owned
    # pair, a release alone cannot constitute the new settled text witness.
    previous = pair.up.end
    deadline = pair.up.end + POST_MS * NS_MS
    old_body = _body(before_click.image)
    first = None
    target_seen = False
    failure = "tail_target_wait"
    while clock() < deadline:
        row = acquire(deadline)
        for stamp in (row.before,row.after):
            if stamp is not None and (type(stamp.pc) is not int or stamp.pc not in (SOURCE,TARGET)
                    or stamp != Wait(stamp.pc) or (target_seen and stamp.pc != TARGET)):
                raise Unobserved("tail_skipped_or_regressed")
        if _typed(row,TARGET):
            target_seen = True
            if not _visible(row,old_body) or not _preserved(before_click.image,row.image):
                failure = "tail_target_optical"
                first = None
            elif first is None:
                first = row
            elif row.interval.begin - first.interval.end >= STABLE_MS * NS_MS:
                audit = seal_audit(row.interval)
                recheck()
                if (type(audit) is not SealedAudit or audit.scope is not seed.scope
                        or not valid(audit.interval, PRE_MS + POST_MS + MAX_HOLD_MS + 200)
                        or not seed.passive_done_ns <= audit.interval.begin <= first_source_begin
                        or not row.interval.end <= audit.interval.end <= clock()
                        or audit.down != pair.down or audit.up != pair.up or audit.only_one_pair is not True):
                    raise Unobserved("tail_input_audit")
                return {"stage":"a01_1162_to_1184", "role":seed.role, "status":"OBSERVED",
                        "typed_wait":"OBSERVED", "body_turnover":"OBSERVED", "coverage_credit":"NONE"}
        else:
            if target_seen:
                raise Unobserved("tail_skipped_or_regressed")
            first = None
        sleep(.025)
    raise Unobserved(failure)
