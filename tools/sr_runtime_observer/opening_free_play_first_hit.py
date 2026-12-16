"""Passive first-L opportunity and bounce scorer; this module sends no input."""
from dataclasses import dataclass

from opening_album_exit import Shot
from opening_escape_stable import NS_MS, Unobserved, valid
from opening_free_play_first_note import ART, References as EntryReferences, _matches, _pixels, _private_asset
from opening_hover_anchor import _delta
from option_pair import private

NOTE_PCM = 869395
PCM_PER_PIXEL = 441
X_AT_TARGET = 238  # Sheet origin 154 + native 441691 offset 0x54.
Y_BASE = 345       # Authored SheetP.y 300 + native pitch column L y45.
DRAW_OFFSETS = (0, 4, 8, 12, 16)
GREAT = 1764      # Inclusive distance (441460).
GOOD = 7056       # Inclusive distance (44146F).
LOCAL_X = range(190, 282)
MAX_ENTRY_TO_HIT_MS = 2800  # Scope bound, not expected latency or a key schedule.
MAX_SAMPLE_MS = 42
MAX_STEP_MS = 72
HORIZON_MS = 250
MIN_NEGATIVE_TAIL_MS = 175
NEED_MORE = "first_hit_capture_incomplete"
BOUNCE = "first_scored_l_bounce_observed"
NO_SCORE = "first_scored_l_unverified"
NO_NOTE = "first_l_unobserved_after_score"
FROZEN_Y = "first_l_continued_flat_after_score"
INCOMPLETE_BOUNCE = "first_l_bounce_order_unverified"


def cursor_bin(x):
    """The chart cursor interval encoded by this one visible glyph origin."""
    if type(x) is not int or x not in range(163, 640):
        raise Unobserved("first_l_position")
    clock_floor = NOTE_PCM//PCM_PER_PIXEL + X_AT_TARGET-x
    if clock_floor < 0:
        raise Unobserved("first_l_position")
    return clock_floor*PCM_PER_PIXEL, (clock_floor+1)*PCM_PER_PIXEL-1


def visible_window(x):
    a, b = cursor_bin(x)
    d = max(abs(a-NOTE_PCM), abs(b-NOTE_PCM))
    # This says nothing about dispatch time: a previous front-buffer
    # image and a later keyboard receipt are not the same clock.
    return "great_bin" if d <= GREAT else "good_bin" if d <= GOOD else "outside_scoring_bin"


def _clef_cover(clef):
    """Conservative union of the seven possible keyed clef footprints."""
    px = _pixels(clef, (64,160))
    occupied = set()
    for phase in range(7):
        w,h = 48+8*phase,120+20*phase
        ox,oy = 140+(96-w)//2,270+(240-h)//2
        for y in range(h):
            sy = ((y+1)*160-1)//h if h < 160 else y*160//h
            for x in range(w):
                sx = ((x+1)*64-1)//w if w < 64 else x*64//w
                if px[sx,sy] != (0,255,0):
                    # Guard native/port rounding boundaries, not just the
                    # most likely clef phase or the renderer's current state.
                    occupied.update((ox+x+i,oy+y+j) for i,j in
                                    ((0,0),(-1,0),(1,0),(0,-1),(0,1)))
    return occupied


class References:
    def __init__(self, entry, staff, stem_atlas, glyph_atlas, clef, score_atlas, score_frame):
        self.entry = entry
        sheet = _pixels(staff,(486,180))
        stems = _pixels(stem_atlas,(135,132))
        letters = _pixels(glyph_atlas,(270,69))
        covers = _clef_cover(clef)
        glyph = {(u,v): letters[162+u,v] for u in range(27) for v in range(23)
                 if letters[162+u,v] != letters[162,0]}
        stem = {(u,v): stems[27+u,66+v] for u in range(27) for v in range(66)
                if stems[27+u,66+v] != stems[0,0] and (u,v) not in glyph}
        self.shapes = {}
        for x in LOCAL_X:
            for offset in DRAW_OFFSETS:
                y = Y_BASE+offset
                groups = [[(x+dx,y+dy,color) for (dx,dy),color in sorted(raw.items())
                           if (x+dx,y+dy) not in covers and _delta(color,sheet[x+dx-154,y+dy-300]) >= 28]
                          for raw in (stem,glyph)]
                if min(map(len,groups)) >= 16:
                    self.shapes[x,offset] = [g[::max(1,len(g)//30)] for g in groups]
        if any((X_AT_TARGET,d) not in self.shapes for d in DRAW_OFFSETS) or len(self.shapes) < 280:
            raise Unobserved("first_hit_anchor")

        atlas = _pixels(score_atlas,(12,200))
        frame = _pixels(score_frame,(154,180))

        def digit(x,y,n):
            return atlas[x,y+n*20]

        # The three observed values require the correct ones/tens and an
        # unchanged empty hundreds tile. Do not infer digits from bright ink.
        self.digits = []
        for v, tens, ones in ((0,None,0),(8,None,8),(35,3,5)):
            expected = []
            for x, value in ((123,ones),(110,tens),(97,None)):
                tile = [(x+i,360+j,frame[x+i,60+j] if value is None else digit(i,j,value))
                        for i in range(12) for j in range(20)]
                expected.append(tile)
            self.digits.append((v,expected))
        for k, (_, expected) in enumerate(self.digits):
            if any(not any(sum(_delta(a[2],b[2]) >= 22 for a,b in zip(c,d)) >= 12 for c,d in zip(expected,other))
                   for i,(_,other) in enumerate(self.digits) if i != k):
                raise Unobserved("first_hit_anchor")

    @classmethod
    def load(cls, path):
        path = private(path)
        return cls(EntryReferences.load(path), *(
            _private_asset(path/(name+".png"),size) for name,size in (
                ("sr_staff",(486,180)), ("sr_stem_atlas",(135,132)), ("sr_letter_atlas",(270,69)),
                ("sr_clef",(64,160)), ("sr_score_atlas",(12,200)), ("sr_score_frame",(154,180)),
            )
        ))

    def observe(self, image):
        pixels = _pixels(image)
        if not all(_matches(pixels, pts, 21, .91) for pts in self.entry._top):
            raise Unobserved("first_hit_gameplay_context")
        if not all(_matches(pixels, pts, 15, .85) for pts in self.entry._staff):
            raise Unobserved("first_hit_gameplay_context")
        scores = [n for n, tiles in self.digits if all(_matches(pixels, t, 13, .96) for t in tiles)]
        score = scores[0] if len(scores) == 1 else None
        hits = [point for point, groups in self.shapes.items()
                if all(_matches(pixels, group, 15, .89) for group in groups)]
        return score, hits[0] if len(hits) == 1 else None


@dataclass(frozen=True)
class Result:
    visual: str
    score: int | None
    window: str


def _times(frames, earlier=None, *, loosen=False):
    for row in frames:
        if (not isinstance(row,Shot) or not valid(row.interval,MAX_SAMPLE_MS)
                or (earlier is not None and
                    not earlier <= row.interval.begin <= earlier+(100 if loosen else MAX_STEP_MS)*NS_MS)):
            raise Unobserved("first_hit_capture_clock")
        earlier = row.interval.end


def _left_motion(track, minimum):
    if not track:
        return False
    return (all(0 <= a[0]-b[0] <= 23 for a,b in zip(track,track[1:]))
            and len({x for x,_ in track}) >= minimum)


def measure(ref, entry, approach, delivery, frames):
    """Evaluate already-acquired private images; external delivery proof required.

    Delivery must be the bounded *keydown* interval for one owned L in the
    same role from the caller's separate authenticated input route. An X
    receipt is not handler ACK. No caller is enabled by this module.
    """
    if (type(entry) not in (tuple,list) or len(entry) != 3
            or type(approach) not in (tuple,list) or not 2 <= len(approach) <= 7
            or type(frames) not in (tuple,list) or not 3 <= len(frames) <= 22
            or not valid(delivery,MAX_SAMPLE_MS)):
        raise Unobserved("first_hit_capture_clock")
    _times(entry,loosen=True)
    _times(approach)
    _times(frames,delivery.end)
    if (not entry[-1].interval.end < approach[0].interval.begin
            or not 0 <= delivery.begin-approach[-1].interval.end <= 42*NS_MS
            or delivery.end-entry[-1].interval.end > MAX_ENTRY_TO_HIT_MS*NS_MS
            or frames[-1].interval.end-delivery.begin > HORIZON_MS*NS_MS):
        raise Unobserved("first_hit_capture_clock")

    origins = []
    for s in entry:
        top, edge, x, _ = ref.entry.observe(s.image,scan_note=True)
        if top != ART or not edge or x is None:
            raise Unobserved("first_hit_entry")
        origins.append((x,0))
    if not 592 <= origins[0][0] <= 633 or not _left_motion(origins,3) or origins[0][0]-origins[-1][0] < 16:
        raise Unobserved("first_hit_entry")

    lead = []
    for frame in approach:
        score, note = ref.observe(frame.image)
        if score != 0 or note is None or note[1] != 0:
            raise Unobserved("first_hit_baseline")
        lead.append(note)
    window = visible_window(lead[-1][0])
    if lead[0][0] >= origins[-1][0] or not _left_motion(lead,2) or window == "outside_scoring_bin":
        raise Unobserved("first_hit_baseline")

    scored = None
    track = []
    holes = False
    for row in frames:
        score, note = ref.observe(row.image)
        if score is None or (scored is not None and score != scored):
            raise Unobserved("first_hit_score_order")
        if score == 0:
            if note is not None and note[1]:
                raise Unobserved("first_hit_bounce_before_score")
            continue
        scored = score
        if note is None:
            holes = True
            continue
        track.append(note)
    if frames[-1].interval.end-delivery.end < MIN_NEGATIVE_TAIL_MS*NS_MS:
        raise Unobserved(NEED_MORE)
    if scored is None:
        return Result(NO_SCORE,None,window)
    if not track:
        return Result(NO_NOTE,scored,window)
    if not _left_motion([lead[-1],*track],4):
        return Result(INCOMPLETE_BOUNCE,scored,window)

    ys = [y for _,y in track]
    if all(y == 0 for y in ys) and not holes:
        return Result(FROZEN_Y,scored,window)
    if (not holes and ys[0] >= 12 and ys[-1] == 0 and any(0 < y < ys[0] for y in ys)
            and all(a >= b for a,b in zip(ys,ys[1:]))):
        return Result(BOUNCE,scored,window)
    return Result(INCOMPLETE_BOUNCE,scored,window)
