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

    available_ticks: set[int] = set()
    last_ordinal, last_tick = judgment.committed, -1
    shifted_at: list[int] = []
    return_at: list[int] = []
    for paint in paints:
        if paint.row != row or paint.ordinal <= last_ordinal or paint.tick < max(last_tick, 0):
            raise ValueError("not an ordered same-row post-judgment paint")
        last_ordinal, last_tick = paint.ordinal, paint.tick
        if paint.tick <= 4:
            available_ticks.add(paint.tick)
        if paint.submitted_y is None:
            continue
        offset = paint.submitted_y - paint.baseline_y
        if offset not in (0, 4, 8, 12, 16):
            raise ValueError("not a Hy note bounce displacement")
        if offset:
            if paint.tick >= 4 or offset != 4 * (4 - paint.tick):
                raise ValueError("displacement contradicts elapsed logical ticks")
            shifted_at.append(paint.tick)
        elif paint.tick >= 4:
            return_at.append(paint.tick)
    if shifted_at and (
        any(t > shifted_at[0] for t in shifted_at[1:]) or return_at
    ):
        motion = Motion.BOUNCE
    elif not shifted_at and available_ticks == {0, 1, 2, 3, 4}:
        motion = Motion.FLAT_OR_ABSENT
    else:
        motion = Motion.UNRESOLVED
    return Result(judgment.tier, score.after - score.before, motion)
