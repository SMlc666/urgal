"""Original-only A01 PC718→790. One owned gesture, then observation only."""
import subprocess
import time

from PIL import ImageStat

from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved, valid
from opening_escape_x11 import record_scope
from opening_letter_route import (Bracket, FRAME_MS, GAP_MS, MAX_HOLD_MS, State,
                                  interlude_pixels, wait_state)
from opening_letter_x11 import actuate
from opening_story_clear import CONTROLS

SOURCE_PC = 718
ROOM_PC = 790
MAX_MS = 11_000
SUCCESS = "a01_room_wait_790"
# Values are parked *after* the authored commands 718/734/748/756.
HIDE, FIRST_TIMER, STAGE, ROOM_TIMER, ROOM = 720, 736, 750, 758, ROOM_PC
PHASES = ((HIDE, 0, "room_hide_unobserved"),
          (FIRST_TIMER, 80, "room_first_timer_unobserved"),
          (STAGE, 0, "room_commit_unobserved"),
          (ROOM_TIMER, 80, "room_second_timer_unobserved"),
          (ROOM, 80, "room_ordinary_wait_unobserved"))
FAILURES = frozenset(stage for _, _, stage in PHASES) | frozenset((
    "room_novel_wait_unobserved", "room_novel_wait_lost", "room_input_unverified",
    "room_capture_clock", "room_state_regressed", "room_ordinary_optics_unobserved",
    "room_art_unobserved", "room_panel_unobserved", "room_scope",
))

# Disjoint room anchors within the artwork area, not the dialogue window.
# Coarse hue/brightness proportions with large authored-software margins;
# no pixel-identical reference, fixed framebuffer hash, or equal-image test.
ART = ((15,90,107,270), (145,115,250,280), (418,94,508,231), (5,10,620,40))


def stamp_state(read):
    from native_story_trigger import _read_proof

    def classify(sid, pc, next_pc, kind, halted, pending):
        if sid != 1 or pc != next_pc or halted or pending:
            return None
        if pc in (SOURCE_PC, ROOM_PC):
            return pc if kind == 1 else None
        return pc if pc in (HIDE,FIRST_TIMER,STAGE,ROOM_TIMER) else None

    return _read_proof(read, classify)  # Exact source hash and double snapshot.


def _color(image, box, predicate):
    p = image.load()
    hit = total = lum = 0
    for y in range(box[1],box[3],4):
        for x in range(box[0],box[2],4):
            r,g,b = p[x,y]
            l = (77*r+150*g+29*b+128)>>8
            hit += predicate(r,g,b,l)
            lum += l
            total += 1
    return 100*hit/total, lum/total


def room_art(image):
    if getattr(image,"mode",None) != "RGB" or image.size != (640,480):
        return False
    gray, win_lum = _color(image,ART[0],lambda r,g,b,l: l >= 125 and max(r,g,b)-min(r,g,b) <= 32)
    warm, wood_lum = _color(image,ART[1],lambda r,g,b,_: r >= 100 and r-g >= 15 and g-b >= 10)
    yellow, wall_lum = _color(image,ART[2],lambda r,g,b,_: r >= 144 and g >= 122 and g-b >= 30)
    blue, _ = _color(image,ART[3],lambda r,_,b,_l: b >= 55 and b-r >= 24)
    return (gray >= 45 and warm >= 45 and yellow >= 10 and blue >= 45
            and win_lum-wood_lum >= 35 and win_lum-wall_lum >= 20)


def _novel(frame):
    image = frame.acquisition.image
    if (getattr(image,"mode",None) != "RGB" or image.size != (640,480)
            or room_art(image) or any(ImageStat.Stat(image.crop(box).convert("L")).mean[0] < 15 for box in CONTROLS)):
        return False
    luma = Bracket(Acquired(frame.acquisition.interval,image.convert("L")), frame.before, frame.after)
    return wait_state(luma, SOURCE_PC, allowed=(SOURCE_PC,))


def _transition(sample_novel, sample_room, click, checkpoint, *, clock, sleep):
    stage = "room_novel_wait_unobserved"
    try:
        previous = clock()
        pre_deadline = previous + 1600*NS_MS
        first = None
        while clock() < pre_deadline:
            checkpoint()
            frame = sample_novel()
            span = frame.acquisition.interval
            if not valid(span,FRAME_MS) or span.begin < previous or span.end > clock():
                raise Unobserved("room_capture_clock")
            if not _novel(frame):
                first = None
            elif first is None or span.begin-previous > GAP_MS*NS_MS:
                first = span.end
            elif span.begin-first >= 80*NS_MS:
                previous = span.end
                break
            previous = span.end
            sleep(.025)
        else:
            raise Unobserved(stage)

        def approve():
            frame = sample_novel()
            span = frame.acquisition.interval
            if not _novel(frame) or span.begin < previous or span.end > clock() or clock() >= pre_deadline:
                raise Unobserved("room_novel_wait_lost")
            return frame

        stage = "room_input_unverified"
        approved, (down, up), immediate = click(approve, sample=sample_room)
        last = approved.acquisition.interval
        if (not valid(down,FRAME_MS) or not valid(up,FRAME_MS)
                or not last.end <= down.begin < down.end <= up.begin
                or down.begin-last.end > GAP_MS*NS_MS or up.end-down.begin > MAX_HOLD_MS*NS_MS
                or up.end > clock()):
            raise Unobserved(stage)

        deadline = up.end + MAX_MS*NS_MS
        previous, first, index, furthest = down.end, None, 0, -1
        room_typed = art_seen = panel_seen = False
        order = {pc:i for i,(pc,_,_) in enumerate(PHASES)}
        queued = iter(immediate)
        while clock() < deadline:
            expected, minimum, stage = PHASES[index]
            checkpoint()
            frame = next(queued,None)
            if frame is None:
                frame = sample_room()
            span = frame.acquisition.interval
            if (not valid(span,FRAME_MS) or span.begin < previous
                    or span.end > clock() or span.end > deadline):
                raise Unobserved("room_capture_clock")
            token = frame.before if frame.before == frame.after else None
            if token in order:
                if order[token] < furthest:
                    raise Unobserved("room_state_regressed")
                furthest = order[token]
                if furthest > index:
                    raise Unobserved(stage)  # Never credit a missed earlier phase.
            if token == ROOM and expected == ROOM:
                room_typed = True
                frame_image = frame.acquisition.image
                if not room_art(frame_image):
                    token = None
                else:
                    art_seen = True
                    if not interlude_pixels(frame_image):
                        token = None
                    else:
                        panel_seen = True
            if token != expected:
                first = None
            else:
                if first is None or span.begin-previous > GAP_MS*NS_MS:
                    first = span.end
                if not minimum or span.begin-first >= minimum*NS_MS:
                    index += 1
                    first = None
                    if index == len(PHASES):
                        return {"status":"OBSERVED","stage":SUCCESS}
            previous = span.end
            sleep(.012)
        stage = PHASES[index][2]
        if index == len(PHASES)-1 and room_typed:
            stage = ("room_art_unobserved" if not art_seen else "room_panel_unobserved" if not panel_seen
                     else "room_ordinary_optics_unobserved")
        raise Unobserved(stage)
    except (OSError, ValueError, subprocess.SubprocessError) as err:
        if isinstance(err,Unobserved) and str(err) in FAILURES:
            stage = str(err)
        return {"status":"NOT_RUN","stage":stage}


def capture(obs, run, game, process, xid, *, after_room=None):
    from opening_a01_last_letter import capture as last_letter

    def continuation(window, native, checkpoint):
        def typed(*, before_input):
            pc = native.a01_room_stamp()
            if before_input and pc != SOURCE_PC:
                return None
            if not before_input and pc in (HIDE,STAGE):
                # A transient typed cursor is not an assertion that X11
                # presented that animation phase.
                return pc
            if pc not in (SOURCE_PC,FIRST_TIMER,ROOM_TIMER,ROOM_PC):
                return None
            geometry = native.novel_wait_geometry()
            if geometry is None or native.a01_room_stamp() != pc:
                return None
            _,_,_,_,_,_,_,x,y,flags,_ = geometry
            if before_input:
                return State(pc,"wait",(x,y)) if all(flags) else None
            return pc if pc != SOURCE_PC and not all(flags[:2]) else None

        def frame(before_input):
            lo = time.monotonic_ns()
            before = typed(before_input=before_input)
            image = None
            if isinstance(before,State) or before == ROOM_PC:
                window.check()
                image = window.grab().convert("RGB")
                window.check()
            after = typed(before_input=before_input)
            return Bracket(Acquired(Interval(lo,time.monotonic_ns()),image),before,after)

        def click(approve, **options):
            return actuate(window, approve, checkpoint, **options)

        try:
            record_scope(window)
            result = _transition(lambda:frame(True), lambda:frame(False), click, checkpoint,
                                 clock=time.monotonic_ns, sleep=time.sleep)
            record_scope(window)
            if after_room is not None and result.get("status") == "OBSERVED" and result.get("stage") == SUCCESS:
                return after_room(window,native,checkpoint)
            return result
        except (OSError,ValueError,subprocess.SubprocessError):
            return {"status":"NOT_RUN","stage":"room_scope"}

    return last_letter(obs, run, game, process, xid, after_letter=continuation)


def published(rc, path, read_report):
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
            if (set(row) == {"status","stage"} and type(row["stage"]) is str and row["stage"] in FAILURES):
                return row
            from opening_a01_last_letter import validate_row
            return validate_row(row)
    except (OSError,ValueError,TypeError,UnicodeError,RecursionError):
        pass
    return None
