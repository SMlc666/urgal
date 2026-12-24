"""Bound an Escape panel witness; acquisition evidence is not scanout."""
from dataclasses import dataclass
from math import isfinite

from PIL import ImageChops, ImageStat


NS_MS = 1_000_000
FIRST = (0, 100, 370, 124)
END_ROWS = ((190, 100, 370, 124), (270, 356, 450, 380))
BACKGROUND = (570, 80, 630, 390)
MAX_GAP_MS = 150
MAX_ONE_SAMPLE_MS = 55
MAX_HOLD_MS = 130
MIN_STABLE_MS = 90
MOTION_ROI = (0, 100, 470, 380)
MOTION_DELTA = .45
# A long visible repeat is a diagnostic threshold, not a target frame time.
CADENCE_PAIR_MS = 25
CADENCE_REPEAT_MS = 75
CADENCE_MIN_REPEAT_SAMPLES = 4


class Unobserved(ValueError):
    pass


@dataclass(frozen=True)
class Interval:
    begin: int
    end: int


@dataclass(frozen=True)
class Acquired:
    interval: Interval
    image: object


def valid(span, bound_ms):
    return (isinstance(span, Interval) and type(span.begin) is int and type(span.end) is int
            and 0 <= span.begin < span.end and span.end - span.begin <= bound_ms * NS_MS)


def relative_ms(lo, hi, key):
    return [max(0, (lo - key.end) // NS_MS),
            (hi - key.begin + NS_MS - 1) // NS_MS]


def sampled_interval_separations(original, port, metrics):
    """Advisory arithmetic only, over already-qualified same-run sampled bounds.

    A touching endpoint is still overlap. Different first-qualified samples
    do not establish different actual onset, native consumption or timing.
    """
    if type(original) is not dict or type(port) is not dict:
        return None
    pairs = []
    for metric in metrics:
        a, b = original.get(metric), port.get(metric)
        if any(type(v) is not list or len(v) != 2
               or any(type(n) is not int for n in v) or v[0] > v[1]
               for v in (a, b)):
            return None  # Refuse the full packet, not merely the bad metric.
        pairs.append((metric, a, b))
    candidates = []
    for metric, a, b in pairs:
        if a[1] < b[0]:
            earlier, gap = "original", b[0] - a[1]
        elif b[1] < a[0]:
            earlier, gap = "port", a[0] - b[1]
        else:
            continue
        candidates.append({"metric": metric, "original_ms": list(a), "port_ms": list(b),
                           "earlier_qualified_interval": earlier, "minimum_gap_ms": gap})
    return candidates


def geometry(image):
    return getattr(image, "size", None) == (640, 480) and getattr(image, "mode", None) == "L"


def mae(a, b, box):
    return ImageStat.Stat(ImageChops.difference(a.crop(box), b.crop(box))).mean[0]


def mean(im):
    return ImageStat.Stat(im.crop(BACKGROUND)).mean[0]


def panel_sample(image, base, base_lum):
    ratio = mean(image) / base_lum
    pred = base.point(lambda n: int(n * ratio))
    return ratio, mae(image, pred, FIRST) > 3, mae(image, pred, END_ROWS[1]) > 5


def cadence_status(blind_intervals, longest_repeat_ms):
    if longest_repeat_ms >= CADENCE_REPEAT_MS:
        return "LONG_REPEAT_OBSERVED"
    return "COVERAGE_SPARSE" if blind_intervals else "NO_LONG_REPEAT_OBSERVED"


def sampled_cadence(captures):
    """Compare admitted samples, including the first settled frame only as a bound."""
    first = captures[0]
    count, longest, widest, blind = 1, 0, 0, 0
    for idx in range(1, len(captures)):
        previous, sample = captures[idx-1], captures[idx]
        # Either capture could have acquired anywhere inside its own bracket.
        span = sample.interval.end - previous.interval.begin
        widest = max(widest, span)
        wide = span > CADENCE_PAIR_MS * NS_MS
        blind += wide
        if idx == len(captures)-1:
            break  # The settled tail is not an animation repeat.
        if wide or mae(sample.image, first.image, MOTION_ROI) > MOTION_DELTA:
            first, count = sample, 1
            continue
        count += 1
        if count >= CADENCE_MIN_REPEAT_SAMPLES:
            longest = max(longest, sample.interval.begin - first.interval.end)
    longest_ms = longest // NS_MS  # lower bound between sampled exposures
    return {"status": cadence_status(blind, longest_ms), "blind_intervals": blind,
            "max_sample_span_ms": (widest + NS_MS - 1) // NS_MS,
            "longest_repeat_ms": longest_ms}


def measure(before, down, release, captures):
    """Requires prior external proof the fixed key edges targeted this role."""
    if (not isinstance(before, Acquired) or not valid(before.interval, MAX_ONE_SAMPLE_MS)
            or not geometry(before.image) or not valid(down, MAX_ONE_SAMPLE_MS)
            or not valid(release, MAX_ONE_SAMPLE_MS)
            or not before.interval.end <= down.begin < down.end <= release.begin
            or down.begin - before.interval.end > MAX_GAP_MS * NS_MS
            or release.end - down.begin > MAX_HOLD_MS * NS_MS):
        raise Unobserved("input_or_baseline")
    if not (type(captures) is list and 10 <= len(captures) <= 200):
        raise Unobserved("capture_length")
    previous = before.interval.end
    for row in captures:
        if (not isinstance(row, Acquired) or not valid(row.interval, MAX_ONE_SAMPLE_MS)
                or not geometry(row.image) or row.interval.begin < previous
                or row.interval.begin - previous > MAX_GAP_MS * NS_MS):
            raise Unobserved("capture_clock")
        previous = row.interval.end
    if (captures[0].interval.begin < down.end
            or not 1500 * NS_MS <= captures[-1].interval.end - down.begin <= 2000 * NS_MS):
        raise Unobserved("capture_clock")

    base = before.image
    base_lum = mean(base)
    if not isfinite(base_lum) or base_lum <= 10:
        raise Unobserved("flat_background")
    data = [panel_sample(row.image, base, base_lum) for row in captures]
    onset = next((idx for idx, (_, first, _) in enumerate(data) if first), None)
    if onset is None:
        raise Unobserved("first_row_unobserved")

    # A final image alone is not evidence of settling. Walk backward
    # over contiguous same-geometry, same-shade acquisitions, retaining
    # temporal span even when images repeat byte-for-byte.
    end_image = captures[-1].image
    end_ratio = data[-1][0]
    stable = len(captures)
    while stable > onset:
        idx = stable - 1
        sample = captures[idx]
        ratio, first, last = data[idx]
        if (not first or not last or abs(ratio - end_ratio) > .022
                or any(mae(sample.image, end_image, box) >= 1 for box in END_ROWS)):
            break
        stable -= 1
    window = captures[stable:]
    if (stable <= onset or len(window) < 4
            or window[-1].interval.begin - window[0].interval.end < MIN_STABLE_MS * NS_MS):
        raise Unobserved("no_stable_panel")
    motion = captures[onset:stable+1]
    changed = []
    for row in motion:
        if not changed or mae(row.image, changed[-1], MOTION_ROI) > MOTION_DELTA:
            changed.append(row.image)
    if len(changed) < 3:
        raise Unobserved("motion_unobserved")
    previous_onset = captures[onset-1].interval.begin if onset else before.interval.begin
    return dict(first_row_ms=relative_ms(previous_onset, captures[onset].interval.end, down),
                settled_rows_ms=relative_ms(captures[stable-1].interval.begin, window[0].interval.end, down),
                settled_samples=len(window), distinct_motion=len(changed),
                background_ratio_permille=round(1000 * end_ratio),
                cadence=sampled_cadence(motion))
