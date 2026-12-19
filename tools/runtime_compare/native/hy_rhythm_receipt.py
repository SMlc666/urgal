"""Reduce a row-local Hy Musicu receipt; this does not collect live evidence."""

from dataclasses import dataclass
from enum import Enum, IntEnum


class Tier(IntEnum):
    MISS = 0
    BAD = 1
    GOOD = 2
    GREAT = 3


class Trigger(Enum):
    TIMEOUT = "timeout"
    BUFFERED_EDGE = "buffered_edge"
    IMMEDIATE_EDGE = "immediate_edge"


class Motion(Enum):
    BOUNCE = "bounce"
    FLAT_OR_ABSENT = "flat_or_absent"
    UNRESOLVED = "unresolved"


class Trajectory(Enum):
    """Observed visual coverage, separate from the compatibility verdict."""

    UNRESOLVED = "unresolved"
    FIRST_SHIFT_ONLY = "first_shift_only"
    PROGRESSED_NO_RETURN = "progressed_no_return"
    RETURN_OBSERVED = "return_observed"
    COMPLETE_BOUNCE = "complete_bounce"
    COMPLETE_FLAT = "complete_flat"
    COMPLETE_ABSENT = "complete_absent"
    COMPLETE_FLAT_OR_ABSENT = "complete_flat_or_absent"


@dataclass(frozen=True)
class VisualEvidence:
    trajectory: Trajectory
    tick_zero_dy: int | None
    qualified_ticks: tuple[int, ...]

    @property
    def motion(self) -> Motion:
        if self.trajectory in (Trajectory.PROGRESSED_NO_RETURN,
                               Trajectory.RETURN_OBSERVED, Trajectory.COMPLETE_BOUNCE):
            return Motion.BOUNCE
        if self.trajectory in (Trajectory.COMPLETE_FLAT, Trajectory.COMPLETE_ABSENT,
                               Trajectory.COMPLETE_FLAT_OR_ABSENT):
            return Motion.FLAT_OR_ABSENT
        return Motion.UNRESOLVED


@dataclass(frozen=True)
class Row:
    """Local chart load generation, ordinal, authored clock, and native lane."""

    chart: int
    index: int
    clock: int
    lane: int


@dataclass(frozen=True)
class Judgment:
    row: Row
    call: int
    committed: int
    trigger: Trigger
    tier: Tier


@dataclass(frozen=True)
class Score:
    """Independent same-call score procedure; values before/after its return."""

    row: Row
    call: int
    ordinal: int
    tier: Tier
    before: int
    after: int


@dataclass(frozen=True)
class Paint:
    """One qualified staff compositor opportunity for the same row.

    ordinal is shared with the judgment/score trace. tick is relative to the
    judgment: before decrement = 0, and recovery from state 5 = tick 4. Set
    submitted_y=None only for explicitly observed non-submission in an
    otherwise eligible full note region. Omit unknown/partial paints instead.
    """

    row: Row
    ordinal: int
    tick: int
    baseline_y: int
    submitted_y: int | None


@dataclass(frozen=True)
class Result:
    tier: Tier
    score_delta: int
    motion: Motion


def reduce_note(judgment: Judgment, score: Score, paints: tuple[Paint, ...]) -> Result:
    """Require an independently observed score and do not infer missing paint."""

    row = judgment.row
    if min(row.chart, row.index, row.clock) < 0 or not 0 <= row.lane < 30:
        raise ValueError("invalid chart-row identity")
    if not isinstance(judgment.trigger, Trigger) or not isinstance(judgment.tier, Tier):
        raise ValueError("invalid judgment classification")
    if (judgment.trigger is Trigger.TIMEOUT) != (judgment.tier is Tier.MISS):
        raise ValueError("timeout is not a keyed BAD")
    if judgment.call <= 0 or (score.row, score.call, score.tier) != (
        row,
        judgment.call,
        judgment.tier,
    ):
        raise ValueError("score does not belong to this judgment")
    if not judgment.call < score.ordinal < judgment.committed:
        raise ValueError("score must finish inside the judgment")
    maximum = 999_999_999
    if not 0 <= score.before <= score.after <= maximum:
        raise ValueError("invalid score transition")
    if judgment.tier <= Tier.BAD:
        candidates = (0,)
    elif judgment.tier is Tier.GOOD:
        candidates = (8,)
    else:
        # 35 plus the capped streak term in steps of 20, and 96 at a full gauge.
        # Use the actual same-call score, not a reconstructed HUD digit or a
        # constructed score inferred from tier alone.
        candidates = tuple(35 + streak * 20 + full for streak in range(10) for full in (0, 96))
    if score.after not in {min(maximum, score.before + n) for n in candidates}:
        raise ValueError("score transition contradicts the tier")

    motion = measure_visual_paints(row, judgment.committed, paints).motion
    return Result(judgment.tier, score.after - score.before, motion)


def measure_visual_paints(row: Row, after: int, paints: tuple[Paint, ...]) -> VisualEvidence:
    """Reduce independent same-row paints, not draw-list claims or score."""

    by_tick: dict[int, set[int | None]] = {}
    last_ordinal, last_tick = after, -1
    baseline = paints[0].baseline_y if paints else None
    for paint in paints:
        if paint.row != row or paint.ordinal <= last_ordinal or paint.tick < max(last_tick, 0):
            raise ValueError("not an ordered same-row post-judgment paint")
        if paint.baseline_y != baseline:
            raise ValueError("baseline changed for the same lane")
        last_ordinal, last_tick = paint.ordinal, paint.tick
        offset = None if paint.submitted_y is None else paint.submitted_y - paint.baseline_y
        if offset is not None and offset not in (0, 4, 8, 12, 16):
            raise ValueError("not a Hy note bounce displacement")
        if offset and (paint.tick >= 4 or offset != 4 * (4 - paint.tick)):
            raise ValueError("displacement contradicts elapsed logical ticks")
        offsets = by_tick.setdefault(paint.tick, set())
        if offset is not None and any(y is not None and y != offset for y in offsets):
            raise ValueError("contradictory visible paints in one tick")
        offsets.add(offset)

    tick_zero = by_tick.get(0, set())
    tick_zero_dy = next(iter(tick_zero)) if len(tick_zero) == 1 else None
    window = range(5)
    qualified = tuple(k for k in window if k in by_tick)
    shifted_at = [k for k, values in by_tick.items() if any(y for y in values)]
    returned = any(k >= 4 and 0 in values for k, values in by_tick.items())
    if shifted_at:
        if all(by_tick.get(k) == {4 * (4 - k)} for k in window):
            kind = Trajectory.COMPLETE_BOUNCE
        elif returned:
            kind = Trajectory.RETURN_OBSERVED
        elif len(shifted_at) > 1:
            kind = Trajectory.PROGRESSED_NO_RETURN
        else:
            kind = Trajectory.FIRST_SHIFT_ONLY
    elif len(qualified) == len(window):
        if all(by_tick[k] == {0} for k in window):
            kind = Trajectory.COMPLETE_FLAT
        elif all(by_tick[k] == {None} for k in window):
            kind = Trajectory.COMPLETE_ABSENT
        else:
            kind = Trajectory.COMPLETE_FLAT_OR_ABSENT
    else:
        kind = Trajectory.UNRESOLVED
    return VisualEvidence(kind, tick_zero_dy, qualified)
