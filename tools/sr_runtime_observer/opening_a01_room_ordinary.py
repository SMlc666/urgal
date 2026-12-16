"""One pinned ordinary-dialogue route. Ends before the ENV12 side effect."""
import subprocess
import time

from opening_a01_room_handoff import room_art
from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved, valid
from opening_escape_x11 import record_scope
from opening_letter_route import (Bracket, FRAME_MS, GAP_MS, INTERLUDE_TEXT, MAX_HOLD_MS,
                                  interlude_pixels)
from opening_letter_x11 import actuate

# Exact pinned A01 wait cursors and total full-width timed cells.
# PC764 sets speed200: floor(30000/200) = 150 units at 30 Hz/100 units.
EDGES = ((790,812,31),(812,834,40),(834,856,36),(856,868,23),
         (868,890,47),(890,912,42),(912,934,32),(934,956,46))
WAITS = (790,)+tuple(end for _,end,_ in EDGES)
SUCCESS = "a01_ordinary_through_956"
MAX_MS = 32_000
# The fixed ordinary MesWait in the authored TSubWinUnit, not NovelWait.
MES_BOOK = (612,452,632,472)

FAILURES = frozenset((
    "ordinary_wait_unobserved", "ordinary_room_art_unobserved", "ordinary_panel_unobserved",
    "ordinary_marker_unobserved", "ordinary_turnover_unobserved", "ordinary_wait_unstable",
    "ordinary_wait_lost", "ordinary_capture_clock", "ordinary_skipped_wait",
    "ordinary_input_unverified", "ordinary_scope",
))


def stamp_wait(read):
    from native_story_trigger import _read_proof

    def classify(sid,pc,next_pc,kind,halted,pending):
        return pc if sid == 1 and pc == next_pc and kind == 1 and not halted and not pending and pc in WAITS else None

    return _read_proof(read,classify)


def _body(image):
    return image.crop(INTERLUDE_TEXT).convert("L").tobytes()


def _optics(image, outgoing):
    if not room_art(image):
        return "ordinary_room_art_unobserved"
    if not interlude_pixels(image):
        return "ordinary_panel_unobserved"
    if sum(image.crop(MES_BOOK).convert("L").histogram()[220:]) < 40:
        return "ordinary_marker_unobserved"
    if outgoing is not None:
        body = _body(image)
        lost, gained = 0, 0
        for a,b in zip(outgoing,body):
            lost += (a >= 210 and b <= 165)
            gained += (b >= 210 and a <= 165)
        if lost < 30 or gained < 30:
            return "ordinary_turnover_unobserved"
    return "ordinary_wait_unstable"  # Eligible, still needs a stable cohort.


RANK = {label:i for i,label in enumerate((
    "ordinary_wait_unobserved", "ordinary_room_art_unobserved", "ordinary_panel_unobserved",
    "ordinary_marker_unobserved", "ordinary_turnover_unobserved", "ordinary_wait_unstable",
))}


def _settle(sample, expected, checkpoint, *, outgoing, lower, limit, clock, sleep):
    previous, first = lower, None
    reason = "ordinary_wait_unobserved"
    while clock() < limit:
        checkpoint()
        frame = sample()
        span = frame.acquisition.interval
        if not valid(span,FRAME_MS) or span.begin < previous or span.end > clock() or span.end > limit:
            raise Unobserved("ordinary_capture_clock")
        stamp = frame.before if frame.before == frame.after else None
        if stamp in WAITS and stamp > expected:
            raise Unobserved("ordinary_skipped_wait")
        result = _optics(frame.acquisition.image,outgoing) if stamp == expected else "ordinary_wait_unobserved"
        if RANK[result] > RANK[reason]:
            reason = result
        if result != "ordinary_wait_unstable":
            first = None
        elif first is None or span.begin-previous > GAP_MS*NS_MS:
            first = span.end
        elif span.begin-first >= 80*NS_MS:
            return span.end
        previous = span.end
        sleep(.025)
    raise Unobserved(reason)


def _advance(sample, click, checkpoint, *, clock, sleep):
    start = clock()
    ceiling = start + MAX_MS*NS_MS
    outgoing, lower, limit = None, start, start+1600*NS_MS
    expected = WAITS[0]
    try:
        for old,next_wait,cells in EDGES:
            if old != expected:
                raise Unobserved("ordinary_scope")
            settled = _settle(sample,expected,checkpoint,outgoing=outgoing,
                              lower=lower,limit=limit,clock=clock,sleep=sleep)

            approved_once = None

            def approve():
                nonlocal approved_once
                if approved_once is not None:
                    raise Unobserved("ordinary_input_unverified")
                frame = sample()
                span = frame.acquisition.interval
                if (frame.before != expected or frame.after != expected or not valid(span,FRAME_MS)
                        or not settled <= span.begin < span.end <= clock() < limit
                        or _optics(frame.acquisition.image,outgoing) != "ordinary_wait_unstable"):
                    raise Unobserved("ordinary_wait_lost")
                approved_once = frame
                return frame

            approved, pair, _ = click(approve)
            if approved_once is None or approved is not approved_once or type(pair) is not tuple or len(pair) != 2:
                raise Unobserved("ordinary_input_unverified")
            down, up = pair
            last = approved.acquisition.interval
            if (not valid(down,FRAME_MS) or not valid(up,FRAME_MS)
                    or not last.end <= down.begin < down.end <= up.begin
                    or down.begin-last.end > GAP_MS*NS_MS or up.end-down.begin > MAX_HOLD_MS*NS_MS
                    or up.end > clock() or up.end >= ceiling):
                raise Unobserved("ordinary_input_unverified")
            outgoing = _body(approved.acquisition.image)
            lower, expected = up.end,next_wait
            limit = min(ceiling,up.end+(1500+cells*50)*NS_MS)
        if expected != WAITS[-1]:
            raise Unobserved("ordinary_scope")
        _settle(sample,WAITS[-1],checkpoint,outgoing=outgoing,
                lower=lower,limit=limit,clock=clock,sleep=sleep)
        return {"status":"OBSERVED","stage":SUCCESS}  # No PC956 gesture.
    except (OSError,ValueError,TypeError,subprocess.SubprocessError) as err:
        reason = str(err) if isinstance(err,Unobserved) and str(err) in FAILURES else "ordinary_input_unverified"
        return {"status":"NOT_RUN","stage":reason,"expected_pc":expected}


def capture(obs, run, game, process, xid, *, after_ordinary=None):
    from opening_a01_room_handoff import capture as room

    def continuation(window,native,checkpoint):
        def typed():
            before = native.a01_ordinary_room_stamp()
            if before is None:
                return None
            geometry = native.novel_wait_geometry()
            if geometry is None or native.a01_ordinary_room_stamp() != before:
                return None
            return before if not all(geometry[-2][:2]) else None

        def sample():
            lo = time.monotonic_ns()
            before = typed()
            image = None
            if before is not None:
                window.check()
                image = window.grab().convert("RGB")
                window.check()
            after = typed()
            return Bracket(Acquired(Interval(lo,time.monotonic_ns()),image),before,after)

        def click(approve):
            return actuate(window,approve,checkpoint)

        try:
            record_scope(window)
            row = _advance(sample,click,checkpoint,clock=time.monotonic_ns,sleep=time.sleep)
            record_scope(window)
            if after_ordinary is not None and row == {"status":"OBSERVED","stage":SUCCESS}:
                return after_ordinary(window,native,checkpoint,row)
            return row
        except (OSError,ValueError,subprocess.SubprocessError):
            return {"status":"NOT_RUN","stage":"ordinary_scope"}

    return room(obs,run,game,process,xid,after_room=continuation)


def published(rc,path,read_report):
    if rc != 2:
        return None
    try:
        with path.open("rb") as report:
            return validate_row(read_report(report))
    except (OSError,ValueError,TypeError,UnicodeError,RecursionError):
        return None


def validate_row(row):
    try:
        if type(row) is not dict:
            return None
        if row == {"status":"OBSERVED","stage":SUCCESS}:
            return row
        if row.get("status") == "NOT_RUN":
            if row == {"status":"NOT_RUN","stage":"ordinary_scope"}:
                return row
            if (set(row) == {"status","stage","expected_pc"} and type(row["stage"]) is str
                    and row["stage"] in FAILURES and type(row["expected_pc"]) is int and row["expected_pc"] in WAITS):
                return row
            from opening_a01_room_handoff import validate_row
            return validate_row(row)
    except (OSError,ValueError,TypeError,UnicodeError,RecursionError):
        pass
    return None
