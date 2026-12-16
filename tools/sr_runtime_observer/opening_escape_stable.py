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
    changed = []
    motion_roi = (0, 100, 470, 380)
    for row in captures[onset:stable+1]:
        if not changed or mae(row.image, changed[-1], motion_roi) > .45:
            changed.append(row.image)
    if len(changed) < 3:
        raise Unobserved("motion_unobserved")
    previous_onset = captures[onset-1].interval.begin if onset else before.interval.begin
    return dict(first_row_ms=relative_ms(previous_onset, captures[onset].interval.end, down),
                settled_rows_ms=relative_ms(captures[stable-1].interval.begin, window[0].interval.end, down),
                settled_samples=len(window), distinct_motion=len(changed),
                background_ratio_permille=round(1000 * end_ratio))
