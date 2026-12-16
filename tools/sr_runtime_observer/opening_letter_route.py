"""First-glyph timing in the pinned A01 continuation, not frame scanout."""

from dataclasses import dataclass

from PIL import ImageChops

from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved, geometry, relative_ms, valid


WAITS = (134, 174, 210, 230)
INTERLUDE = 174
# Within the ordinary Mes text window and its separately positioned
# right-hand controls; never use the stale NovelWait rectangle at PC174.
INTERLUDE_TEXT = (62, 333, 542, 391)
INTERLUDE_CLOSE = (573, 322, 600, 350)
INTERLUDE_ACTIONS = (573, 397, 603, 461)

WITNESSED_REVEAL_PC = 250
TARGET = (370, 270)
CELL = (60, 120, 80, 144)
NEIGHBORS = (80, 120, 120, 144)
CONTROLS = ((600, 256, 630, 288), (76, 182, 296, 212), (60, 168, 600, 176))
BUDGET_MS = 2000
FRAME_MS = 55
GAP_MS = 120
MAX_HOLD_MS = 130


@dataclass(frozen=True)
class State:
    """A reduced owned-role observation; never exported in a timing receipt."""
    pc: int
    kind: str
    book: tuple[int, int] | None = None
    glyphs: int | None = None


@dataclass(frozen=True)
class Bracket:
    acquisition: Acquired
    before: State | None
    after: State | None


def interlude_state(frame):
    return (isinstance(frame, Bracket) and valid(frame.acquisition.interval, FRAME_MS)
            and frame.before == frame.after == State(INTERLUDE, "interlude"))


def interlude_pixels(image):
    # Exact A01 VM state is mandatory as well. Three disjoint regions
    # corroborate visible ordinary dialogue rather than another letter
    # or a black/uncovered frame. Only a local pixels predicate, not
    # published imagery or pixel parity across the two renderers.
    if image.mode != "RGB" or image.size != (640, 480):
        return False
    luma = image.crop(INTERLUDE_TEXT).convert("L")
    if sum(luma.histogram()[210:]) < 75:
        return False
    for area, min_blue, min_highlight in ((INTERLUDE_CLOSE, 35, 4), (INTERLUDE_ACTIONS, 85, 6)):
        control = image.crop(area)
        channels = control.tobytes()
        if (sum(b >= 55 and b-r >= 24 for r, b in zip(channels[::3], channels[2::3])) < min_blue
                or sum(control.convert("L").histogram()[210:]) < min_highlight):
            return False
    return True


def wait_state(frame, pc, *, allowed=WAITS):
    if pc == INTERLUDE:
        return interlude_state(frame) and interlude_pixels(frame.acquisition.image)
    if (not isinstance(frame, Bracket) or pc not in allowed
            or not valid(frame.acquisition.interval, FRAME_MS)
            or not geometry(frame.acquisition.image)
            or not isinstance(frame.before, State) or frame.before != frame.after):
        return False
    state = frame.before
    if (state.pc != pc or state.kind != "wait" or state.glyphs is not None
            or type(state.book) is not tuple or len(state.book) != 2):
        return False
    box = novel_book_box(state, pc)
    return box is not None and sum(frame.acquisition.image.crop(box).histogram()[220:]) >= 40


def novel_book_box(state, pc):
    """Exact shared novel-marker geometry predicate, independent of brightness."""
    if not isinstance(state, State) or type(state.book) is not tuple or len(state.book) != 2:
        return None
    x, y = state.book
    if (type(x) is not int or type(y) is not int or not 60 <= x <= 580 or not 48 <= y <= 408
            or (x - 60) % 20 or (y - 48) % 24 or (pc == 230 and state.book != (520, 72))):
        return None
    return (x, y, x+20, y+20)


def _same(a, b, area):
    return ImageChops.difference(a.crop(area), b.crop(area)).getbbox() is None


def _has_ink(before, after):
    base, changed = before.crop(CELL), after.crop(CELL)
    pts = [(i % 20, i // 20) for i, (a, b) in enumerate(zip(base.tobytes(), changed.tobytes()))
           if b >= 220 and a <= 170 and b - a >= 55]
    return len(pts) >= 8 and len({x for x, _ in pts}) >= 3 and len({y for _, y in pts}) >= 3


def measure(clear, down, release, captures, *, port):
    """Constrain onset by delivered edges, an unchanged cell and first new ink."""
    if not wait_state(clear, 230):
        raise Unobserved("target_wait_unverified")
    if (not valid(down, FRAME_MS) or not valid(release, FRAME_MS)
            or not clear.acquisition.interval.end <= down.begin < down.end <= release.begin
            or down.begin - clear.acquisition.interval.end > GAP_MS * NS_MS
            or release.end - down.begin > MAX_HOLD_MS * NS_MS):
        raise Unobserved("input_clock")
    if type(captures) is not list or not 2 <= len(captures) <= 160:
        raise Unobserved("capture_length")
    if sum(clear.acquisition.image.crop(CELL).histogram()[220:]):
        raise Unobserved("target_cell_not_blank")
    basis = clear.acquisition.image
    previous = None
    last_blank = None
    first = None
    confirmed = False
    next_ink = None
    for row in captures:
        if not isinstance(row, Bracket):
            raise Unobserved("capture_clock")
        frame = row.acquisition
        span = frame.interval
        if (not valid(span, FRAME_MS) or not geometry(frame.image)
                or span.begin < (previous if previous is not None else down.end)
                or span.begin - (previous if previous is not None else down.end) > GAP_MS * NS_MS
                or span.end - down.begin > BUDGET_MS * NS_MS):
            raise Unobserved("capture_clock")
        previous = span.end
        if any(not _same(basis, frame.image, roi) for roi in CONTROLS):
            raise Unobserved("background_changed")
        blank = _same(basis, frame.image, CELL)
        neighbors_blank = _same(basis, frame.image, NEIGHBORS)
        # A new line already skipped beyond the next cell does not tell us
        # which frame was first. Do not classify an unrelated image change.
        if not confirmed and not neighbors_blank:
            raise Unobserved("first_cell_unverified")
        if blank and first is None:
            last_blank = span
            continue
        if confirmed:
            continue
        if blank or not _has_ink(basis, frame.image):
            raise Unobserved("first_cell_unverified")
        s = row.before
        if (not isinstance(s, State) or s != row.after or s.kind != "reveal"
                or s.pc != WITNESSED_REVEAL_PC or s.glyphs != (1 if port else None)
                or last_blank is None):
            raise Unobserved("reveal_unbracketed")
        if first is None:
            first = span
            next_ink = frame.image
            continue
        if not _same(next_ink, frame.image, CELL):
            raise Unobserved("first_cell_unverified")
        confirmed = True
    if not confirmed:
        raise Unobserved("first_ink_unobserved")
    down_ms = relative_ms(last_blank.begin, first.end, down)
    up_ms = [(last_blank.begin - release.end) // NS_MS,
             (first.end - release.begin + NS_MS - 1) // NS_MS]
    if not valid_timing(down_ms, up_ms):
        raise Unobserved("capture_clock")
    return {"status": "OBSERVED", "down_to_ink_ms": down_ms, "release_to_ink_ms": up_ms}


def valid_timing(down, release):
    for bounds, low in ((down, 0), (release, -MAX_HOLD_MS)):
        if (type(bounds) is not list or len(bounds) != 2 or any(type(i) is not int for i in bounds)
                or not low <= bounds[0] <= bounds[1] <= BUDGET_MS or bounds[1] - bounds[0] > 230):
            return False
    return (release[0] <= down[0] and release[1] <= down[1]
            and down[0] - release[0] <= MAX_HOLD_MS and down[1] - release[1] <= MAX_HOLD_MS)
