"""First independently observed erase of the outgoing A01 PC444 Novel page."""
from PIL import ImageChops, ImageFilter, ImageStat

from opening_escape_stable import NS_MS, Unobserved, geometry, valid
from opening_letter_route import FRAME_MS, GAP_MS, wait_state
from opening_letter_x11 import LONG_HOLD_CAP_MS, LONG_HOLD_MS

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


def _hold_art_reference(base):
    # Guard against a central artwork change that leaves both side strips
    # untouched. Dilate the outgoing bright ink before choosing dark controls
    # so removal of anti-aliased glyph edges does not invalidate the control.
    patch = base.crop(INK)
    halo = patch.point(lambda value: 255 if value >= 220 else 0).filter(ImageFilter.MaxFilter(7))
    return tuple((i, value) for i, (value, bright) in enumerate(zip(patch.tobytes(), halo.tobytes()))
                 if not bright and 15 <= value <= 155)[::4]


def _held_art_continuity(reference, image):
    if len(reference) < 384 or not geometry(image):
        return False
    raw = image.crop(INK).tobytes()
    return sum(abs(raw[i]-old) <= 14 for i,old in reference)*100 >= len(reference)*95


def _bounds(span, edge):
    return [(span.begin-edge.end)//NS_MS, (span.end-edge.begin+NS_MS-1)//NS_MS]


def _relation(release_bounds):
    lo,hi = release_bounds
    return "held" if hi <= 0 else "after_release" if lo >= 0 else "release_bracket"


def valid_receipt(row, *, long_hold=False):
    keys = {"first_sample_from_down_ms", "first_sample_from_up_ms", "relation"}
    if long_hold:
        keys.add("late_held_pixels")
    cap = LONG_HOLD_CAP_MS if long_hold else 130
    if type(row) is not dict or set(row) != keys:
        return False
    down,up = row["first_sample_from_down_ms"],row["first_sample_from_up_ms"]
    for interval,low,high in ((down,0,MAX_CLEAR_MS+cap),(up,-cap,MAX_CLEAR_MS)):
        if (type(interval) is not list or len(interval) != 2 or not all(type(v) is int for v in interval)
                or not low <= interval[0] <= interval[1] <= high or interval[1]-interval[0] > 2*FRAME_MS+1):
            return False
    if long_hold:
        if (row["late_held_pixels"] not in ("old_ink", "erased")
                or (row["late_held_pixels"] == "erased") != (row["relation"] == "held")
                or down[1]-up[1] < LONG_HOLD_MS-1
                or down[0]-up[0] < LONG_HOLD_MS-FRAME_MS):
            return False
    return (row["relation"] == _relation(up) and 0 <= down[0]-up[0] <= cap
            and 0 <= down[1]-up[1] <= cap)


def held_pixels(before, down, up, frames):
    """Separate, continuous held-coverage witness; no strict onset inference."""
    base = before.acquisition.image
    ink = ink_mask(base)
    if (not 4 <= len(frames) <= 10 or up.begin-down.begin < LONG_HOLD_MS*NS_MS
            or up.end-down.begin > LONG_HOLD_CAP_MS*NS_MS):
        raise Unobserved("story_clear_held_coverage")
    art = _hold_art_reference(base)
    last_end = down.end
    late = []
    previous_kind = None
    for frame in frames:
        span = frame.acquisition.interval
        if (not valid(span, 40) or not last_end <= span.begin <= span.end <= up.begin
                or span.begin-last_end > 60*NS_MS):
            raise Unobserved("story_clear_held_coverage")
        last_end = span.end
        image = frame.acquisition.image
        kind = None
        if not _held_art_continuity(art,image):
            pass
        elif frame.before == LABEL == frame.after and _cleared(base, image, ink, INK):
            kind = "erased"
        elif wait_state(frame, 444, allowed=(444,)) and _same_art(base, image):
            raw = image.crop(INK).tobytes()
            if sum(abs(raw[i]-old) <= 20 for i,old in ink)*100 >= len(ink)*90:
                kind = "old_ink"
        if kind == "old_ink" and previous_kind == "erased":
            raise Unobserved("story_clear_held_coverage")
        previous_kind = kind or previous_kind
        if span.begin >= down.end + 120*NS_MS:
            late.append((kind, span))
    if (len(late) < 2 or late[-1][0] is None or late[-2][0] != late[-1][0]
            or late[-1][1].begin-late[-2][1].end < 12*NS_MS
            or up.begin-last_end > 65*NS_MS):
        raise Unobserved("story_clear_held_coverage")
    return late[-1][0]


def observe(before, down, up, immediate, sample, checkpoint, *, clock, sleep, area=INK, label=LABEL, deadline_ns=None, held=None):
    """Receive an already verified owned pair. Do not send any further input."""
    base = before.acquisition.image
    ink = ink_mask(base, area=area)
    art = _hold_art_reference(base) if held is not None else None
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
        image = bracket.acquisition.image
        if (bracket.before != label or bracket.after != label or not _cleared(base, image, ink, area)
                or (art is not None and not _held_art_continuity(art,image))):
            first = None
        elif first is None:
            first = span
        elif span.begin-first.end >= 30*NS_MS:
            a,b = _bounds(first,down),_bounds(first,up)
            row = {"first_sample_from_down_ms":a,"first_sample_from_up_ms":b,"relation":_relation(b)}
            if held is not None:
                row["late_held_pixels"] = held
            if not valid_receipt(row, long_hold=held is not None):
                raise Unobserved("story_clear_timing_unverified")
            return row
        return None

    held_result = None
    for index, bracket in enumerate(immediate):
        result = check(bracket)
        if result is not None:
            if held is None:
                return result
            # Validate the whole immediate series before crediting even an
            # early result. Hold coverage is separately checked by the caller.
            if index == len(immediate)-1:
                return held_result or result
            held_result = held_result or result
    if held_result is not None:
        return held_result
    while clock() < deadline:
        checkpoint()
        result = check(sample())
        if result is not None:
            return result
        sleep(.012)
    raise Unobserved("story_clear_optical_unobserved")
