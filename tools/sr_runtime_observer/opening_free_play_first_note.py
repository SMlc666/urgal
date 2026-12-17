"""Single opt-in SR01 PLAY release and optical readout, with no note input."""
from pathlib import Path
import io
import time

from PIL import Image

from opening_album_exit import FRAME_MS, Shot
from opening_escape_stable import Interval, NS_MS, Unobserved, valid
from opening_escape_x11 import record_scope
from opening_free_play_pair import OBSERVED as SELECTOR_OBSERVED, ROLES, _bracket, route as selector_route
from opening_free_play_selector import READY
from opening_hover_anchor import _delta, xy
from opening_letter_x11 import FREE_PLAY_START, actuate
from option_pair import Window, private, read_image

HORIZON_MS = 27000
MAX_GAP_MS = 130
SETUP_GAP_MS = 225
SAMPLE_LIMIT = 1400
# Three broad texture regions on the native BGPanel away from frame,
# WordP, and the mouse. Sheet probes avoid the clef, lamp and software cursor.
TOP = ((58, 83, 275, 247), (282, 86, 435, 247), (442, 84, 587, 247))
STAFF = ((275, 337, 511, 386), (275, 395, 514, 438), (377, 438, 515, 467))
EDGE = (570, 333, 639, 454)
PLAY_CROP = (271, 432, 319, 459)
ART, BLANK, WRONG, OTHER = "authored_top", "flat_top", "other_song_top", "unverified_top"
NO_STAFF = "gameplay_staff_unobserved"
NO_NOTE = "first_note_unobserved"
WRONG_NOTE_ORDER = "first_note_order_unverified"
RESULTS = {
    ART: "authored_top_and_first_note_observed",
    BLANK: "first_note_observed_top_flat",
    WRONG: "first_note_observed_wrong_song_top",
    OTHER: "first_note_observed_top_unverified",
}


def _pixels(image, size=(640, 480)):
    if not isinstance(image, Image.Image) or image.size != size or image.mode not in ("RGB", "RGBA"):
        raise Unobserved("gameplay_geometry")
    if image.mode == "RGBA" and image.getextrema()[3] != (255, 255):
        raise Unobserved("gameplay_geometry")
    return image.convert("RGB").load() if image.mode == "RGBA" else image.load()


def _private_asset(path, size):
    path = Path(path)
    if path.is_symlink():
        raise Unobserved("gameplay_anchor")
    path = private(path)
    if not path.is_file() or not 0 < path.stat().st_size <= 2_000_000:
        raise Unobserved("gameplay_anchor")
    with Image.open(io.BytesIO(path.read_bytes())) as image:
        if (image.format != "PNG" or getattr(image, "is_animated", False)
                or image.size != size or image.mode != "RGB"):
            raise Unobserved("gameplay_anchor")
        return image.copy()


def _matches(pixels, points, threshold, fraction):
    return sum(_delta(pixels[x,y], value) <= threshold for x,y,value in points) >= fraction*len(points)


class References:
    """Raw original asset anchors, never originals inferred from a port grab."""

    def __init__(self, selected, disabled, focuses, backdrop, wrong, staff, stem_atlas, letter_atlas):
        if len(focuses) != 3:
            raise Unobserved("gameplay_anchor")
        neutral, locked = map(_pixels, (selected, disabled))
        ready = tuple(map(_pixels, focuses))
        # A neutral/focus state has to be the expected enabled PLAY art on a
        # cursor-independent part of the tile; reversed/hidden states fail.
        self._play_crops = []
        for image in (neutral, *ready):
            points = [(x, y, image[x,y]) for x,y in xy(PLAY_CROP,1)
                      if _delta(image[x,y], locked[x,y]) >= 30]
            if len(points) < 24 or len({v for _,_,v in points}) < 9:
                raise Unobserved("gameplay_anchor")
            self._play_crops.append(points)
        top, other = (_pixels(i, (640,300)) for i in (backdrop, wrong))
        self._top, self._wrong, self._flat_points = [], [], []
        for box in TOP:
            pts = [p for p in xy(box, 9) if _delta(top[p], other[p]) >= 31]
            if len(pts) < 90 or len({top[p] for p in pts}) < 25:
                raise Unobserved("gameplay_anchor")
            self._top.append([(x,y,top[x,y]) for x,y in pts])
            self._wrong.append([(x,y,other[x,y]) for x,y in pts])
            self._flat_points.extend(xy(box, 21))
        sheet = _pixels(staff, (486,180))

        def sheet_at(x,y):
            return sheet[x-154,y-300]

        self._staff = [[(x,y,sheet_at(x,y)) for x,y in xy(box, 5)] for box in STAFF]
        if any(len({v for _,_,v in area}) < 25 for area in self._staff):
            raise Unobserved("gameplay_anchor")
        self._edge = [(x,y,sheet_at(x,y)) for x,y in xy(EDGE,3)]
        note_atlas = _pixels(stem_atlas, (135,132))
        alphabet = _pixels(letter_atlas, (270,69))

        def ink(atlas, sx, sy, h, key):
            return {(x,y): atlas[sx+x,sy+y] for x in range(27) for y in range(h)
                    if atlas[sx+x,sy+y] != key}
        # Normal data projects raw O to L (column 6 row 0). Pattern 6
        # puts the letter over the stem at the same height, logical y345.
        # Use exact atlas color keys and exclude any overdrawn stem cells.
        letter = ink(alphabet, 162, 0, 23, alphabet[162,0])
        stem = {p:v for p,v in ink(note_atlas,27,66,66,note_atlas[0,0]).items() if p not in letter}
        self._ink = stem | letter
        self._note_shapes = {}
        for x in range(504, 640):
            groups = [[(x+dx, 345+dy, value) for (dx,dy),value in sorted(ink_group.items())
                       if x+dx < 640 and _delta(value, sheet_at(x+dx,345+dy)) >= 35]
                      for ink_group in (stem, letter)]
            if min(map(len,groups)) >= 10:
                # Sparse and distributed samples of both independent passes.
                self._note_shapes[x] = [g[::max(1,len(g)//20)] for g in groups]
        if len(self._note_shapes) < 90 or max(self._note_shapes) < 616:
            raise Unobserved("gameplay_anchor")

    @classmethod
    def load(cls, path):
        path = private(path)
        return cls(read_image(path/"sr01.png"), read_image(path/"disabled.png"),
                   tuple(read_image(path/f"sr01_play_focus_{i}.png") for i in range(3)),
                   *(_private_asset(path/(name+".png"), size) for name, size in (
                     ("sr01_init_picture",(640,300)), ("sr02_picture_control",(640,300)),
                     ("sr_staff",(486,180)), ("sr_stem_atlas",(135,132)), ("sr_letter_atlas",(270,69)),
                   )))

    def play(self, image, selector):
        return selector.cards(image) and any(_matches(_pixels(image), pts, 13, .92) for pts in self._play_crops)

    def observe(self, image, *, scan_note):
        px = _pixels(image)
        if not all(_matches(px, box, 15, .92) for box in self._staff):
            return None, False, None, False
        if all(_matches(px, box, 21, .91) for box in self._top):
            art = ART
        elif all(_matches(px, box, 21, .91) for box in self._wrong):
            art = WRONG
        else:
            plane = tuple(px[x,y] for x,y in self._flat_points)
            art = BLANK if all(max(vals)-min(vals) <= 16 for vals in zip(*plane)) else OTHER
        changed = [(x,y,px[x,y]) for x,y,value in self._edge if _delta(px[x,y],value) > 26]
        change = len(changed) > 7
        if not scan_note or not change:
            return art, change, None, False

        def explains_change(x):
            # The first ingress may be clipped, but it cannot contain a
            # preceding/different stencil or an unrelated right-edge mark.
            return sum(_delta(color, self._ink.get((u-x,v-345),(-64,-64,-64))) <= 14
                       for u,v,color in changed) >= len(changed)-2

        # Stem alone, a flat scribble, or an isolated L cannot count. More
        # than one plausible alignment is ambiguous; no best-looking match.
        candidates = [x for x, groups in self._note_shapes.items()
                      if all(_matches(px, g, 14, .86) for g in groups) and explains_change(x)]
        exact = candidates[0] if len(candidates) == 1 else None
        fringe = exact is None and any(explains_change(x) for x in range(620,640))
        return art, change, exact, fringe


class Scorer:
    """Streaming, bounded chronology. No PCM, game metadata, or live training."""

    def __init__(self, refs, selector, before, down, up):
        _bracket(before, down, up)
        if not refs.play(before.image, selector):
            raise Unobserved("play_unverified")
        self.refs = refs
        self.begin = up.begin
        self.last = up.end
        self.count = 0
        self.clean = 0
        self.clean_since = None
        self.staff_seen = False
        self.armed = False
        self.started = None
        self.positions = []
        self.art_readings = []
        self.bad = False
        self.outcome = None

    def push(self, row):
        if (self.outcome is not None or self.count >= SAMPLE_LIMIT
                or not isinstance(row, Shot) or not valid(row.interval, FRAME_MS)
                or not self.last <= row.interval.begin <= self.last + SETUP_GAP_MS*NS_MS
                or row.interval.end - self.begin > HORIZON_MS*NS_MS):
            raise Unobserved("gameplay_capture_clock")
        art, edge_changed, x, fringe = self.refs.observe(row.image, scan_note=not self.bad)
        # The pre-chart loader and potential scheduler stall never count as
        # evidence. Once either side of a gap has staff, use the tighter
        # sampling limit and never bridge a blind part of the moving band.
        if row.interval.begin-self.last > MAX_GAP_MS*NS_MS and (self.staff_seen or art is not None):
            raise Unobserved("gameplay_capture_clock")
        self.count += 1
        self.last = row.interval.end
        if art is None:
            self.clean = 0
            self.clean_since = None
            # Before the first moving object, a lost acquisition could hide
            # its entrance. Don't re-arm later and mislabel a repeated L.
            if self.armed:
                self.bad = True
            return None
        self.staff_seen = True
        if self.bad:
            return None
        if not self.armed:
            if not edge_changed:
                if self.clean_since is None:
                    self.clean_since = row.interval.begin
                self.clean += 1
                self.armed = self.clean >= 3 and self.last-self.clean_since >= 150*NS_MS
            elif self.clean_since is not None or x is not None:
                self.bad = True
            # The Swirl can reveal enough staff to match a frame while
            # still covering its right edge. No note evidence may precede
            # the first continuous clean cohort.
            return None
        if self.started is None and not edge_changed:
            return None
        if self.started is None:
            self.started = row.interval.begin
        if not edge_changed or self.last-self.started > 590*NS_MS:
            self.bad = True
            return None
        self.art_readings.append(art)
        if x is None:  # only an authored clipped fringe can precede the first exact position
            if not fringe or self.positions or self.last-self.started > 230*NS_MS:
                self.bad = True
            return None
        if not self.positions and x < 592:
            self.bad = True
            return None
        if self.positions and (x > self.positions[-1] or self.positions[-1] - x > 51):
            self.bad = True
            return None
        self.positions.append(x)
        if len(set(self.positions)) >= 3 and self.positions[0]-x >= 16:
            kind = art if set(self.art_readings) == {art} else OTHER
            self.outcome = RESULTS[kind]
        return self.outcome

    def finish(self):
        if self.outcome:
            return self.outcome
        if self.last-self.begin < (HORIZON_MS-350)*NS_MS:
            raise Unobserved("gameplay_capture_clock")
        if not self.staff_seen:
            return NO_STAFF
        return WRONG_NOTE_ORDER if self.bad else NO_NOTE


def _shot(window):
    window.check()
    begin = time.monotonic_ns()
    image = window.grab()
    end = time.monotonic_ns()
    window.check()
    return Shot(Interval(begin,end),image)


class ContinuationRefusal(Unobserved):
    """The selector was observed; the separately authorized PLAY leg refused."""


def route(window, selection, refs, role, checkpoint, *, continuation=False, after_play=None):
    """Only a fresh owned selector in this invocation can arm physical PLAY.

    Requires a protected caller supplying independent pinned clean stock
    Normal/NoSync profile provenance. No hosted workflow is wired here.
    """
    if (continuation is not True or role not in ROLES or getattr(window,"role",None) != role
            or (after_play is not None and not callable(after_play))):
        raise Unobserved("input_scope")
    first = selector_route(window, selection, role, checkpoint)
    if first != SELECTOR_OBSERVED:
        return first, "play_not_armed"
    try:
        if after_play is not None:
            return first, _play_after_selector(window, selection, refs, checkpoint, after_play=after_play)
        return first, _play_after_selector(window, selection, refs, checkpoint)
    except Unobserved as exc:
        raise ContinuationRefusal(str(exc)) from None


def _play_after_selector(window, selection, refs, checkpoint, *, after_play=None):
    record_scope(window)
    neutral = _shot(window)
    if not valid(neutral.interval, FRAME_MS) or selection.selector.observe(neutral.image) != READY:
        raise Unobserved("play_unverified")
    Window.command(window, "mousemove", *map(str, FREE_PLAY_START))

    def approve():
        proof = _shot(window)
        if not valid(proof.interval, FRAME_MS) or not refs.play(proof.image, selection.selector):
            raise Unobserved("play_unverified")
        return proof

    # Let the new pointer be seen in the receiving role. Reacquire a new
    # approved capture inside actuate, followed by its extra freshness gate.
    settle = time.monotonic() + 2
    while True:
        checkpoint()
        record_scope(window)
        try:
            approve()
            break
        except Unobserved as exc:
            if str(exc) != "play_unverified" or time.monotonic() >= settle:
                raise
            time.sleep(.019)

    before, (down, up), edges = actuate(window, approve, checkpoint, sample=lambda: _shot(window),
                                      target=FREE_PLAY_START, free_play_continuation=True)
    if after_play is not None:
        record_scope(window)
        if not edges:
            raise Unobserved("gameplay_capture_clock")
        return after_play(window,before,down,up,checkpoint)
    scorer = Scorer(refs, selection.selector, before, down, up)
    record_scope(window)
    if not edges:
        raise Unobserved("gameplay_capture_clock")
    scorer.push(edges[-1])
    deadline = up.begin+(HORIZON_MS-110)*NS_MS
    while not scorer.outcome and time.monotonic_ns() < deadline and scorer.count < SAMPLE_LIMIT:
        checkpoint()
        time.sleep(.019)
        scorer.push(_shot(window))
    record_scope(window)
    return scorer.finish()
