"""Read-only actor/weather observations. Does not read process state or send input."""
from collections import Counter
from dataclasses import dataclass
from itertools import pairwise

EFFECTS = ("blink", "feather", "window_rain", "colon")
GUARDS = ("clock_left", "clock_right", "room_ink", "actor_ink")
# A future trusted acquisition producer must independently verify this exact
# settled, input-free ordinary AVG state. The port fixture is not that producer.
# Port/generated fixture still uses the scene-entry minute. Original native
# story time advances on TEXT/TIMER to minute 6 before this wait.
WAIT = ("a01", 1, 1162, 1260, 90, 11, 27, 18, 0, "ordinary-normal-wait")
NATIVE_WAIT = ("a01", 1, 1162, 1260, 90, 11, 27, 18, 6, "ordinary-normal-wait")
MS = 1_000_000


@dataclass(frozen=True)
class Take:
    role: str
    stage: tuple
    regions: tuple
    frames: tuple


@dataclass(frozen=True)
class Frame:
    start_ns: int
    end_ns: int
    before: tuple
    after: tuple
    crops: tuple  # immutable cropped RGB, EFFECTS then GUARDS


def _rect(box):
    return type(box) is tuple and len(box) == 4 and all(type(x) is int for x in box) \
        and 0 <= box[0] < box[2] <= 640 and 0 <= box[1] < box[3] <= 480


def _valid(take, verifier):
    if (type(take) is not Take or take.role not in ("original", "port", "generated")
            or take.stage != (NATIVE_WAIT if take.role == "original" else WAIT)
            or type(take.regions) is not tuple
            or len(take.regions) != len(EFFECTS) + len(GUARDS) or not all(map(_rect, take.regions))
            or type(take.frames) is not tuple or not 90 <= len(take.frames) <= 256
            or not callable(verifier)):
        return False
    for i, (x, y, r, b) in enumerate(take.regions):
        if any(max(x, a) < min(r, c) and max(y, j) < min(b, d) for a, j, c, d in take.regions[:i]):
            return False
    sizes = tuple((r - x) * (b - y) * 3 for x, y, r, b in take.regions)
    # Require genuine neighboring clock controls and static scene support;
    # forbid a full screen or byte fields with no meaningful aperture.
    if min(sizes) < 12 or sum(sizes) > 180_000:
        return False
    previous = None
    for f in take.frames:
        if (type(f) is not Frame or type(f.start_ns) is not int or type(f.end_ns) is not int
                or not 0 <= f.start_ns < f.end_ns <= (1 << 63) - 1 or f.end_ns - f.start_ns > 55 * MS
                or (previous is not None and not 0 <= f.start_ns - previous <= 80 * MS)
                or f.before != take.stage or f.after != take.stage or type(f.crops) is not tuple
                or len(f.crops) != len(sizes)
                or any(type(a) is not bytes or len(a) != b for a, b in zip(f.crops, sizes))):
            return False
        previous = f.end_ns
    span = take.frames[-1].end_ns - take.frames[0].start_ns
    # Caller verifies these exact immutable samples/ROIs against its owned,
    # passive capture, including focus/client geometry, order and no input or
    # script mutation. There is intentionally no default native verifier.
    return 6000 * MS <= span <= 10000 * MS and verifier(take) is True


def _components(a, b, tolerance=3):
    return tuple(i // 3 for i in range(0, len(a), 3)
                 if max(abs(a[i+j] - b[i+j]) for j in range(3)) >= tolerance)


def _localized(a, b, minimum=6, max_ratio=70):
    changed = len(_components(a, b))
    return minimum <= changed and 300 * changed <= max_ratio * len(a)


def _states(seq):
    return [i for i in range(len(seq)) if i == 0 or seq[i] != seq[i-1]]


def _blink(seq, time):
    indices = _states(seq)
    baseline, count = Counter(seq).most_common(1)[0]
    if 4 * count < 3 * len(seq):
        return False
    # A closed/part-closed local pose must return to the same open pose
    # quickly. Uniform persistent eye crops or slow artwork changes do not.
    for x, y in pairwise(indices):
        if seq[x] == baseline or seq[y] != baseline:
            continue
        first = x
        while first and seq[first-1] != baseline:
            first -= 1
        if first and 25 * MS <= time[y] - time[first] <= 450 * MS and _localized(seq[x], baseline):
            return True
    return False


def _feather(seq):
    indices = _states(seq)
    count = Counter(seq[i] for i in indices)
    # Distinct localized poses repeat; two-state global flashing and
    # random per-frame noise are not a feather cycle.
    recurrent = {pose for pose, n in count.items() if n >= 3}
    if len(recurrent) < 3:
        return False
    pairs = [(seq[i], seq[j]) for i, j in pairwise(indices)
             if seq[i] in recurrent and seq[j] in recurrent]
    return sum(_localized(a, b) for a, b in pairs) >= 8


def _streaks(a, b, width):
    changed = _components(a, b)
    if not 18 <= len(changed) <= len(a) // 12:
        return False
    current = [0] * width
    run = [0] * width
    strong = set()
    for p in changed:
        y, x = divmod(p, width)
        run[x] = run[x] + 1 if current[x] == y else 1
        current[x] = y + 1
        if run[x] >= 5:
            strong.add(x)
    return len(strong) >= 3


def _colon_ink(seq, indices):
    if len(set(seq)) != 2 or len(indices) < 2 or not _localized(seq[indices[0]], seq[indices[1]], 3):
        return False
    a, b = (seq[i] for i in indices[:2])
    light = lambda z: sum(min(z[i:i+3]) >= 180 for i in range(0, len(z), 3))
    return abs(light(a) - light(b)) >= 3


def _colon(seq, time):
    indices = _states(seq)
    if len(indices) < 7 or not _colon_ink(seq, indices):
        return False
    # Existing presence-only gate. Cadence may be sampled in a different
    # declared test envelope without changing this qualification.
    gaps = [time[j] - time[i] for i, j in pairwise(indices[1:])]
    return all(250 * MS <= g <= 780 * MS for g in gaps)


def evaluate(take, *, verify_take=None, classify_static=False):
    """Return independent sampled observations, never coverage or parity."""
    missing = dict.fromkeys(EFFECTS, "NOT_RUN")
    result = {"status": "NOT_RUN", "matrix": "NOT_RUN", "coverage_credit": "NONE", "effects": missing}
    try:
        if not _valid(take, verify_take) or (classify_static and take.role != "port"):
            return dict(result, reason="unverified_passive_cohort")
        f = take.frames
        if any(q.crops[len(EFFECTS):] != f[0].crops[len(EFFECTS):] for q in f[1:]):
            return dict(result, reason="changed_control_regions")
        series = tuple(zip(*(q.crops[:len(EFFECTS)] for q in f)))
        time = tuple((q.start_ns + q.end_ns) // 2 for q in f)
        width = take.regions[2][2] - take.regions[2][0]
        ok = (_blink(series[0], time), _feather(series[1]),
              sum(_streaks(a, b, width) for a, b in pairwise(series[2])) >= 8,
              _colon(series[3], time))
        changed = tuple(frozenset(_states(s)[1:]) for s in series)
        # If multiple signals change at exactly the same acquisitions, do
        # not credit those together as independently sampled effects.
        independent = tuple(k and all(changed[i] != other for j, other in enumerate(changed) if j != i)
                            for i, k in enumerate(ok))
        effects = {}
        for i, key in enumerate(EFFECTS):
            effects[key] = ("OBSERVED" if independent[i] else
                            "CHANGED_UNCLASSIFIED" if changed[i] else "STATIC") if classify_static else (
                            "OBSERVED" if independent[i] else "NOT_RUN")
        status = ("OBSERVED" if all(independent) else "PARTIAL"
                  if any(v != "NOT_RUN" for v in effects.values()) else "NOT_RUN")
        return dict(result, status=status, scope=take.role, effects=effects)
    except (ValueError, TypeError, AttributeError, KeyError, OSError):
        return dict(result, reason="invalid_passive_cohort")
