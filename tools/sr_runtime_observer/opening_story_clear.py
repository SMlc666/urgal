"""First independently observed erase of the outgoing A01 PC444 Novel page."""
from PIL import ImageChops, ImageStat

from opening_escape_stable import NS_MS, Unobserved, geometry, valid
from opening_letter_route import FRAME_MS, GAP_MS

INK = (58, 172, 580, 226)  # Old lower rows; the new page starts up at y48.
CONTROLS = ((15, 60, 52, 280), (590, 60, 628, 280))
MAX_CLEAR_MS = 600
LABEL = "clear_script_window"


def ink_mask(image, *, area=INK):
    """Use this owned run's outgoing bright lower-page pixels only."""
    if not geometry(image):
        raise Unobserved("story_clear_old_ink_unobserved")
    width = area[2]-area[0]
    ink = [(i, value) for i, value in enumerate(image.crop(area).tobytes()) if value >= 220]
    if (len(ink) < 128 or len({i//width//6 for i,_ in ink}) < 2
            or len({i%width//64 for i,_ in ink}) < 3
            or any(ImageStat.Stat(image.crop(box)).mean[0] < 15 for box in CONTROLS)):
        raise Unobserved("story_clear_old_ink_unobserved")
    return ink


def _same_art(base, current):
    return all(ImageStat.Stat(ImageChops.difference(base.crop(box), current.crop(box))).mean[0] <= 4
               and ImageStat.Stat(current.crop(box)).mean[0] >= 15 for box in CONTROLS)


def _cleared(base, current, ink, area):
    if not geometry(current) or not _same_art(base,current):
        return False
    raw = current.crop(area).tobytes()
    return sum(raw[i] <= 170 and old-raw[i] >= 55 for i,old in ink)*100 >= len(ink)*85


def _bounds(span, edge):
    return [(span.begin-edge.end)//NS_MS, (span.end-edge.begin+NS_MS-1)//NS_MS]


def _relation(release_bounds):
    lo,hi = release_bounds
    return "held" if hi <= 0 else "after_release" if lo >= 0 else "release_bracket"


def valid_receipt(row):
    if type(row) is not dict or set(row) != {"first_sample_from_down_ms", "first_sample_from_up_ms", "relation"}:
        return False
    down,up = row["first_sample_from_down_ms"],row["first_sample_from_up_ms"]
    for interval,low,high in ((down,0,MAX_CLEAR_MS+130),(up,-130,MAX_CLEAR_MS)):
        if (type(interval) is not list or len(interval) != 2 or not all(type(v) is int for v in interval)
                or not low <= interval[0] <= interval[1] <= high or interval[1]-interval[0] > 2*FRAME_MS+1):
            return False
    return (row["relation"] == _relation(up) and 0 <= down[0]-up[0] <= 130
            and 0 <= down[1]-up[1] <= 130)


def observe(before, down, up, immediate, sample, checkpoint, *, clock, sleep, area=INK, label=LABEL, deadline_ns=None):
    """Receive an already verified owned pair. Do not send any further input."""
    base = before.acquisition.image
    ink = ink_mask(base, area=area)
    first = None
    previous = down.end
    deadline = up.begin + MAX_CLEAR_MS*NS_MS
    if deadline_ns is not None:
        deadline = min(deadline,deadline_ns)

    def check(bracket):
        nonlocal first, previous
        span = bracket.acquisition.interval
        if (not valid(span,FRAME_MS) or span.begin < previous
                or span.begin-previous > GAP_MS*NS_MS or span.end > clock() or span.end > deadline):
            raise Unobserved("story_clear_timing_unverified")
        previous = span.end
        if bracket.before != label or bracket.after != label or not _cleared(base, bracket.acquisition.image, ink, area):
            first = None
        elif first is None:
            first = span
        elif span.begin-first.end >= 30*NS_MS:
            a,b = _bounds(first,down),_bounds(first,up)
            row = {"first_sample_from_down_ms":a,"first_sample_from_up_ms":b,"relation":_relation(b)}
            if not valid_receipt(row):
                raise Unobserved("story_clear_timing_unverified")
            return row
        return None

    for bracket in immediate:
        result = check(bracket)
        if result is not None:
            return result
    while clock() < deadline:
        checkpoint()
        result = check(sample())
        if result is not None:
            return result
        sleep(.012)
    raise Unobserved("story_clear_optical_unobserved")
