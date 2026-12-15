"""Optional cold A01 letter replay; no capture provider, issuer or coverage."""
from dataclasses import dataclass
import re

MS = 1_000_000
BODY = (16, 102, 64, 96)  # observe the full asset, not twice a dim pause
CELL = (100, 240, 20, 24)
BOOK = (520, 240, 20, 20)
SIZES = tuple(w * h * 3 for _, _, w, h in (BODY, CELL, BOOK))
ROLES = ("original", "port")
MAX_GAP = 250 * MS
TOL = 100 * MS  # decision margin, not a measurement of frame cadence
IDENT = re.compile(r"[0-9a-f]{24}")
HASH = re.compile(r"[0-9a-f]{64}")


@dataclass(frozen=True)
class Binding:
    role: str
    take: str
    origin: str  # verified Start-release time origin within this role
    build: str


@dataclass(frozen=True)
class References:
    role: str
    build: str
    source: str  # independently prepared; not copied from the sampled take
    full: bytes
    toned: bytes
    no_glyph: bytes
    first_glyph: bytes
    no_book: bytes
    first_book: bytes


@dataclass(frozen=True)
class Frame:
    key: Binding
    ns: int
    pc: int  # caller-verified normalized checkpoint: script 1, same A01 instance
    waiting: bool
    body: bytes
    cell: bytes
    book: bytes


@dataclass(frozen=True)
class Click:
    key: Binding
    uid: str
    before: int
    after: int
    down_ns: int
    dispatch_ns: int  # witnessed handler decision, not return from event injection
    up_ns: int
    accepted: bool


@dataclass(frozen=True)
class Take:
    key: Binding
    refs: References
    error_ns: int
    frames: tuple
    clicks: tuple


class Unobserved(ValueError):
    pass


def need(ok, why):
    if not ok:
        raise Unobserved(why)


def valid(raw, n):
    return type(raw) is bytes and len(raw) == n


def changed(a, b):
    return sum(x != y for x, y in zip(a, b))


def window_ms(bounds):
    a, b = bounds
    return [a // MS, -(-b // MS)]


def spans(t):
    k, r, err, f = t.key, t.refs, t.error_ns, t.frames
    need(k.role in ROLES and all(type(s) is str and IDENT.fullmatch(s)
         for s in (k.take, k.origin, r.source)) and r.role == k.role and r.build == k.build
         and len({k.take, k.origin, r.source}) == 3
         and type(k.build) is str and HASH.fullmatch(k.build), "unbound_reference_or_capture")
    pairs = ((r.full, r.toned), (r.no_glyph, r.first_glyph), (r.no_book, r.first_book))
    need(all(valid(a, n) and valid(b, n) and changed(a, b) >= 24
             for (a, b), n in zip(pairs, SIZES))
         and sum(r.full) * 2 >= sum(r.toned) * 3 and any(v > 64 for v in r.toned),
         "indistinct_reference_planes")
    need(type(err) is int and 0 <= err <= 20 * MS and type(f) is tuple
         and 7 <= len(f) <= 512, "unbounded_sample_clock")
    need(all(type(row) is Frame and row.key == k and type(row.ns) is int
             and 0 <= row.ns <= 30_000 * MS and type(row.pc) is int and type(row.waiting) is bool
             and all(valid(raw, n) for raw, n in zip((row.body, row.cell, row.book), SIZES))
             for row in f), "unbound_frame")
    need(all(0 < b.ns - a.ns <= MAX_GAP for a, b in zip(f, f[1:])), "sparse_or_reversed_samples")

    def index(first, match, why):
        i = next((i for i in range(first, len(f)) if match(f[i])), None)
        need(i is not None, why)
        return i

    def bracket(i):
        return f[i - 1].ns - err, f[i].ns + err

    # Scope guards from authored script counters, not native frame measurements.
    lit = index(1, lambda x: x.pc == 78 and x.body == r.full and not x.waiting,
                "full_asset_not_observed")
    need(f[lit - 1].pc in (76, 78) and f[lit - 1].body != r.full
         and not f[lit - 1].waiting, "first_full_asset_not_bracketed")
    glyph = index(lit + 1, lambda x: x.pc == 132 and x.body == r.toned and x.cell != r.no_glyph,
                  "glyph_not_observed")
    g, before_g = f[glyph], f[glyph - 1]
    need(g.cell == r.first_glyph and not g.waiting and g.book == r.no_book
         and before_g.pc == 132 and before_g.body == r.toned and before_g.cell == r.no_glyph
         and before_g.book == r.no_book and not before_g.waiting, "glyph_not_separated_from_tone")
    book = index(glyph + 1, lambda x: x.body == r.toned and x.book != r.no_book,
                 "book_not_observed")
    b, before_b = f[book], f[book - 1]
    need(b.pc == 134 and b.waiting and b.book == r.first_book and b.cell == r.first_glyph
         and before_b.pc == 132 and not before_b.waiting and before_b.cell == r.first_glyph
         and before_b.body == r.toned and before_b.book == r.no_book, "book_not_separated_from_glyph")
    need(all(not x.waiting and x.cell != r.first_glyph and x.book != r.first_book for x in f[:glyph])
         and all(not x.waiting and x.book != r.first_book for x in f[glyph:book]),
         "contradictory_earlier_ink")
    q, g, b = bracket(lit), bracket(glyph), bracket(book)
    need(q[1] < g[0] and g[1] < b[0], "endpoint_intervals_overlap")

    need(type(t.clicks) is tuple and len(t.clicks) == 2, "actual_clicks_unobserved")
    reject, accept = t.clicks
    for c in t.clicks:
        need(type(c) is Click and c.key == k and type(c.uid) is str and IDENT.fullmatch(c.uid)
             and type(c.accepted) is bool
             and all(type(v) is int for v in (c.before, c.after, c.down_ns, c.dispatch_ns, c.up_ns))
             and 0 <= c.before < c.after < len(f), "unbound_click")
        need(f[c.before].ns + 2 * err < c.down_ns <= c.dispatch_ns <= c.up_ns
             < f[c.after].ns - 2 * err and c.down_ns < c.up_ns, "click_not_between_witnesses")
    need(reject.uid != accept.uid and not reject.accepted and accept.accepted
         and glyph <= reject.before < reject.after < book <= accept.before < accept.after,
         "actual_click_decisions_unobserved")
    need(all(f[i].pc == 132 and not f[i].waiting and f[i].body == r.toned
             and f[i].cell == r.first_glyph and f[i].book == r.no_book
             for i in (reject.before, reject.after)), "rejected_click_changed_owner")
    x, y = f[accept.before], f[accept.after]
    need(x.pc == 134 and x.waiting and x.body == r.toned and x.cell == r.first_glyph
         and x.book == r.first_book and y.pc > 134 and not y.waiting and y.book != r.first_book,
         "book_click_did_not_advance")
    return ((g[0] - q[1], g[1] - q[0]), (b[0] - g[1], b[1] - g[0])), {
        "full": window_ms(q), "glyph": window_ms(g), "book": window_ms(b),
        "rejected_dispatch": window_ms((reject.dispatch_ns - err, reject.dispatch_ns + err)),
        "accepted_dispatch": window_ms((accept.dispatch_ns - err, accept.dispatch_ns + err)),
    }


def replay(scope, left, right, *, verify_take=None):
    """Only an external trusted caller can verify role, clock, imagery and input."""
    result = {"scope": "cold_a01_sampled_letter_endpoints", "coverage_credit": "NONE"}

    def not_run(why):
        return {**result, "status": "NOT_RUN", "first": why}

    if scope not in ("generated", "recorded") or not callable(verify_take):
        return not_run("no_verified_producer")
    try:
        roles = (left, right)
        need(all(type(t) is Take and type(t.key) is Binding and type(t.refs) is References
                 for t in roles) and tuple(t.key.role for t in roles) == ROLES, "unbound_role_pair")
        need(all(getattr(left.key, x) != getattr(right.key, x) for x in ("take", "origin", "build"))
             and left.refs.source != right.refs.source, "reused_role_evidence")
        try:
            authorized = all(verify_take(scope, t) is True for t in roles)
        except Exception:
            return not_run("no_verified_producer")
        need(authorized, "no_verified_producer")
        (a, la), (b, lb) = map(spans, roles)
        need(not {c.uid for c in left.clicks} & {c.uid for c in right.clicks}, "reused_input_evidence")
    except Unobserved as exc:
        return not_run(str(exc))
    except Exception:
        return not_run("invalid_private_evidence")
    labels = ("full_to_glyph", "glyph_to_book")
    deltas = [(rlo - lhi, rhi - llo) for (llo, lhi), (rlo, rhi) in zip(a, b)]
    observed = {"evidence_scope": scope, "input": "observed_reject_and_accept_in_both",
                "sampled_endpoints_ms": {"original": la, "port": lb}}
    for label, (lo, hi) in zip(labels, deltas):
        if lo > TOL or hi < -TOL:
            return {**result, **observed, "status": "SAMPLED_INTERVAL_DIFFERENCE", "first": label,
                    "delta_bound_ms": window_ms((lo, hi))}
    if all(lo >= -TOL and hi <= TOL for lo, hi in deltas):
        return {**result, **observed, "status": "SAMPLED_INTERVALS_WITHIN_TOLERANCE"}
    return {**not_run("timing_bounds_overlap_tolerance"), **observed}
