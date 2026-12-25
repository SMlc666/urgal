"""Offline first-L receipt join for the owned SR01 Normal/manual profile.

No capture or action. A future authenticated adapter must seal the chart,
load/device epoch, contiguous native polls, native caller/row/cursor proof
and host ownership/clock fence. These in-memory records are not a wire
format; raw poll data must not be logged or published. A fence is a local
acceptance bound, not a forecast of when DirectInput will deliver a key.
"""
from dataclasses import dataclass

_U32 = 0xffffffff
_HALF = 0x80000000
_MAX_WINDOW_MS = 2_000
_MAX_POLLS = 256
OBSERVED_EDGE_TICK_REFUSALS = frozenset({
    "edge_tick_before_empty", "edge_tick_beyond_span", "edge_tick_half_wrap",
})
BUFFERED_GREAT_REFUSALS = frozenset({
    "buffer_unverified", "consumed_copy_unverified", "edge_order_unverified",
    "edge_tick_unverified", "release_unobserved", *OBSERVED_EDGE_TICK_REFUSALS,
})


@dataclass(frozen=True)
class Edge:
    scan: int
    down: bool
    tick: int
    sequence: int


@dataclass(frozen=True)
class Poll:
    generation: int
    frame: int
    ordinal: int
    tick: int
    hresult: int
    edges: tuple[Edge, ...]
    coarse_tick: int | None = None  # stable native GetTickCount around this WinMM sample


@dataclass(frozen=True)
class Attempt:
    generation: int
    lower_tick: int
    upper_tick: int
    owned_one_dose: bool
    qualified_fence: bool


@dataclass(frozen=True)
class NativeCommit:
    """Preverified native caller/target proof. Hit state 5 is at KEY return."""
    generation: int
    frame: int
    trigger: str
    tier: int
    before: int
    after: int
    row_state: int
    consumed: tuple[int, int, Edge] | None = None  # poll ordinal, slot, copy


@dataclass(frozen=True)
class Proof:
    delivery: str
    judgment: str
    attributed_hit: bool
    score_after: int | None
    release_observed: bool = False
    motion: str = "unresolved"


def _u32(value):
    return type(value) is int and 0 <= value <= _U32


def _delta(later, earlier):
    return (later - earlier) & _U32


def plausible_observed_tick(later, earlier):
    # Sanity ceiling only. A WinMM bucket is NOT a bound on finer DI time.
    return _u32(later) and _u32(earlier) and _delta(later, earlier) <= 64


def _observed_edge_tick_refusal(later, earlier):
    # Same 0..64 ms sanity gate. Half-wrap has no ordering; a large modular
    # backward delta is not an assertion of stale input or clock skew.
    delta = _delta(later, earlier)
    if delta == _HALF:
        return "edge_tick_half_wrap"
    if delta > _HALF:
        return "edge_tick_before_empty"
    if delta > 64:
        return "edge_tick_beyond_span"
    return None


def _l_edge(edge):
    return (type(edge) is Edge and type(edge.scan) is int and edge.scan == 0x26
            and type(edge.down) is bool and _u32(edge.tick) and _u32(edge.sequence))


def _native_result(commit):
    if (type(commit) is not NativeCommit
            or not _u32(commit.generation) or not _u32(commit.frame)
            or any(type(n) is not int for n in (commit.tier, commit.before, commit.after, commit.row_state))
            or commit.before != 0):
        return "unverified", None
    if commit.trigger == "timeout" and (commit.tier, commit.after, commit.row_state) == (0, 0, 1):
        return "timeout", 0
    if (commit.trigger == "buffered_edge" and 1 <= commit.tier <= 3
            and commit.after == (0, 0, 8, 35)[commit.tier] and commit.row_state == 5):
        return "buffered_hit", commit.after
    return "unverified", None


def certify(attempt: Attempt, polls: tuple[Poll, ...], commit: NativeCommit) -> Proof:
    """Separate source-certified native judgment from attempted-L delivery."""
    return _poll_evidence(attempt, polls, commit, observed=False)


def buffered_great_refusal(polls: tuple[Poll, ...], commit: NativeCommit) -> str | None:
    """Fixed refusal for the observed buffer/row join, never a request identity."""
    if _native_result(commit) != ("buffered_hit", 35):
        return "buffer_unverified"
    evidence = _poll_evidence(None, polls, commit, observed=True)
    if evidence.delivery == "buffered_observed":
        return None if evidence.release_observed else "release_unobserved"
    if evidence.delivery in OBSERVED_EDGE_TICK_REFUSALS:
        return evidence.delivery
    return {"commit_unverified": "consumed_copy_unverified",
            "edge_order_unverified": "edge_order_unverified",
            "stale_or_ambiguous": "edge_tick_unverified"}.get(evidence.delivery, "buffer_unverified")


def buffered_great_observed(polls: tuple[Poll, ...], commit: NativeCommit) -> bool:
    """Same native row consumed a real L and gained 35; no request identity."""
    return buffered_great_refusal(polls, commit) is None



def coarse_bucket_great_observed(polls, commit, submitted_tick, returned_tick):
    # Advisory only: the ordinary structural check already requires the
    # exact clean/ordered buffer, consumed down copy and closed release.
    # A genuine generated Win32 marked pair can precede the WinMM sample
    # while sharing the measured coarse system-clock bucket. This is not
    # a unique sender identifier or a relaxed strict acceptance fence.
    if buffered_great_refusal(polls, commit) != "edge_tick_before_empty":
        return False
    pre = polls[0]
    coarse = pre.coarse_tick
    if (not all(map(_u32, (coarse, submitted_tick, returned_tick)))
            or submitted_tick != coarse or returned_tick != coarse
            or not 0 < _delta(pre.tick, coarse) <= 64):
        return False
    previous = coarse
    for poll in polls:
        if (not plausible_observed_tick(poll.coarse_tick, coarse)
                or _delta(poll.coarse_tick, previous) >= _HALF
                or any(edge.tick != coarse for edge in poll.edges)):
            return False
        previous = poll.coarse_tick
    return True


def _poll_evidence(attempt, polls, commit, *, observed):
    judgment, score = _native_result(commit)
    if type(attempt) is Attempt and type(commit) is NativeCommit and attempt.generation != commit.generation:
        judgment, score = "unverified", None

    def refusal(reason):
        return Proof(reason, judgment, False, score)

    if not observed:
        if (type(attempt) is not Attempt or attempt.owned_one_dose is not True
                or attempt.qualified_fence is not True
                or not all(map(_u32, (attempt.generation, attempt.lower_tick, attempt.upper_tick)))):
            return refusal("attempt_unqualified")
        width = _delta(attempt.upper_tick, attempt.lower_tick)
        if not 0 < width <= _MAX_WINDOW_MS:
            return refusal("attempt_unqualified")
    generation = commit.generation if observed else attempt.generation
    if (type(polls) is not tuple or not 2 <= len(polls) <= _MAX_POLLS
            or any(type(p) is not Poll or not all(map(_u32, (p.generation, p.frame, p.ordinal, p.tick, p.hresult)))
                   or p.generation != generation for p in polls)):
        return refusal("poll_trace_unverified")
    pre = polls[0]
    if (pre.hresult != 0 or pre.edges != ()
            or (not observed and not 0 < _delta(attempt.lower_tick, pre.tick) <= _MAX_WINDOW_MS)):
        return refusal("pre_poll_unverified")
    seen = []
    last = None
    tick_refusal = None
    for poll in polls:
        if last is not None:
            # Native re-polls within the same Perform if count was nonzero.
            expected = (last.frame, last.ordinal + 1) if last.edges else (last.frame + 1, 0)
            if (poll.frame, poll.ordinal) != expected or _delta(poll.tick, last.tick) >= _HALF:
                return refusal("poll_trace_unverified")
        last = poll
        if poll.hresult != 0:
            # Never inspect returned records for attribution on these paths,
            # even though the stock wrapper accepts the overflow count.
            return refusal({1: "overflow", 0x8007001e: "device_lost",
                            0x8007000c: "not_acquired"}.get(poll.hresult, "poll_refused"))
        if (type(poll.edges) is not tuple or len(poll.edges) > 32
                or (not plausible_observed_tick(poll.tick, pre.tick) if observed
                    else _delta(poll.tick, pre.tick) > 2 * _MAX_WINDOW_MS)):
            return refusal("poll_trace_unverified")
        for i, edge in enumerate(poll.edges):
            if not _l_edge(edge) or len(seen) >= 2 or edge.down != (len(seen) == 0):
                return refusal("foreign_or_extra_edge")
            if observed:
                if not plausible_observed_tick(edge.tick, pre.tick):
                    # Diagnose timing only after all independent structural
                    # checks, including immutable consumed copy and release.
                    tick_refusal = tick_refusal or _observed_edge_tick_refusal(edge.tick, pre.tick)
            else:
                if not 0 < _delta(edge.tick, attempt.lower_tick) < width:
                    return refusal("stale_or_ambiguous")
                if _delta(poll.tick, edge.tick) >= _HALF:
                    return refusal("poll_trace_unverified")
            if seen:
                prev_edge = seen[-1][3]
                if not 0 < _delta(edge.sequence, prev_edge.sequence) < _HALF:
                    return refusal("edge_order_unverified")
                if _delta(edge.tick, prev_edge.tick) >= _HALF:
                    return refusal("edge_order_unverified")
            seen.append((poll.frame, poll.ordinal, i, edge))
    if last.edges:
        return refusal("closing_drain_unverified")
    if not seen:
        return refusal("not_observed")
    frame, ordinal, slot, edge = seen[0]
    # Match the exact immutable event copy, not a memory slot that is reused
    # by another GetDeviceData call in the same frame. Native outcome remains
    # visible even when the host's specific L could not be tied to it.
    linked = False
    if judgment == "buffered_hit" and commit.frame == frame:
        ref = commit.consumed
        linked = (type(ref) is tuple and len(ref) == 3 and _u32(ref[0]) and _u32(ref[1])
                      and _l_edge(ref[2]) and ref == (ordinal, slot, edge))
    if observed and linked and len(seen) == 2 and tick_refusal is not None:
        return refusal(tick_refusal)
    delivery = ("buffered_observed" if linked else "commit_unverified") if observed else "delivered"
    return Proof(delivery, judgment, linked and not observed, score, len(seen) == 2)
