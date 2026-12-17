"""Opt-in private first-L optical readout. No launcher or input actuator."""
from dataclasses import dataclass
from math import ceil
import time

from opening_album_exit import Shot
from opening_escape_stable import Interval, NS_MS, Unobserved, valid
from opening_free_play_first_hit import DRAW_OFFSETS, NOTE_PCM, Y_BASE, _clef_cover, cursor_bin
from opening_free_play_first_note import ART, HORIZON_MS, SAMPLE_LIMIT, References as EntryReferences
from opening_free_play_first_note import RESULTS, Scorer as EntryScorer, _matches, _pixels, _private_asset
from opening_hover_anchor import _delta
from option_pair import private

# Native 441308/441681: 441 chart units/pixel; port and pinned audio use
# 88200 chart units/sec. Admission bounds, not measured scanout or timing.
PIXELS_PER_SEC = 200
MAX_BRACKET_MS = 42
MAX_STEP_MS = 50
MAX_ADVANCE = 12
MAX_HOLD_MS = 100
FOLLOW_MS = 2750
BAD = 14112  # inclusive 441487
FIRST_TRACK_X = 198  # Conservative ingress/ordinary approach aperture.
# TMusicUnit SheetP x154/y300; the authored renderer adds a 9px inset
# before either note pass. This is a crop edge, not note lifetime.
SHEET_X, SHEET_Y = 154,300
SHEET_CLIP_LEFT,SHEET_RIGHT,SHEET_BOTTOM = 163,640,480
SCORE_XS = (123,110,97,84,71,58,45,32,19)  # TMusicUnit Score00..08.
SCORE_TOLERANCE = 13
SCORE_FRACTION = .96
# Require a majority with room for one bad pixel, even for a tiny glyph stroke.
MIN_SCORE_SUPPORT = 3
ROLES = ("original","port")
NOT_VERIFIED = "NOT_VERIFIED"
NOTE_UNRESOLVED = "passive_l_note_unresolved"
SEARCH_FLOOR = "passive_l_terminal_search_floor"
CLEF_SUPPORT = "passive_l_terminal_clef_support_limited"
UNKNOWN_SUPPORT = "passive_l_terminal_support_incomplete"
CLEAR_SUPPORT = "passive_l_terminal_staff_on_support"
UNKNOWN_PIXELS = "passive_l_terminal_appearance_unresolved"
NOTE_UNRESOLVED_REASONS = frozenset((NOTE_UNRESOLVED,SEARCH_FLOOR,CLEF_SUPPORT,UNKNOWN_SUPPORT,
                                    CLEAR_SUPPORT,UNKNOWN_PIXELS))


@dataclass(frozen=True)
class _ScoreTile:
    pixels: tuple
    sparse_alternatives: tuple

    def zero(self, pixels):
        misses = {i for i,(x,y,rgb) in enumerate(self.pixels)
                  if _delta(pixels[x,y],rgb) > SCORE_TOLERANCE}
        if len(self.pixels)-len(misses) < SCORE_FRACTION*len(self.pixels):
            return False
        # The baseline must win a strict majority on every small authored
        # discriminator. Ties cannot turn a noisy digit into a zero.
        return all(2*len(misses & ink)<len(ink) for ink in self.sparse_alternatives)


def _zero_score_tiles(atlas,frame):
    digits = tuple(tuple(atlas[u,v+20*n] for v in range(20) for u in range(12)) for n in range(10))
    tiles = []
    for col,x in enumerate(SCORE_XS):
        baseline = digits[0] if not col else tuple(frame[x+u,60+v] for v in range(20) for u in range(12))
        alternatives = digits[1:] if not col else digits
        budget = len(baseline)-ceil(SCORE_FRACTION*len(baseline))
        sparse = []
        for alternative in alternatives:
            # Two radius-13 RGB (L-infinity) neighborhoods cannot overlap
            # at any point separated by >26, including in RGB565 captures.
            ink = frozenset(i for i,(a,b) in enumerate(zip(baseline,alternative,strict=True))
                            if _delta(a,b)>2*SCORE_TOLERANCE)
            if len(ink)<MIN_SCORE_SUPPORT:
                raise Unobserved("passive_l_anchor_score_ones" if not col else "passive_l_anchor_score_higher")
            if len(ink)<=2*budget:
                sparse.append(ink)
        tile = tuple((x+u,360+v,baseline[12*v+u]) for v in range(20) for u in range(12))
        tiles.append(_ScoreTile(tile,tuple(sparse)))
    return tuple(tiles)


class References:
    def __init__(self, entry, staff, stem_atlas, glyph_atlas, clef, score_atlas, score_frame):
        self.entry = entry
        sheet = _pixels(staff,(486,180))
        stem,letters = _pixels(stem_atlas,(135,132)),_pixels(glyph_atlas,(270,69))
        covers = _clef_cover(clef)
        glyph = {(x,y): letters[162+x,y] for x in range(27) for y in range(23)
                 if letters[162+x,y] != letters[162,0]}
        stem = {(x,y): stem[27+x,66+y] for x in range(27) for y in range(66)
                if stem[27+x,66+y] != stem[0,0] and (x,y) not in glyph}
        self.shapes = {}
        self._clef_limited = set()
        self._staff = staff.copy()
        def staff_support(px,py,color):
            return (SHEET_CLIP_LEFT<=px<SHEET_RIGHT and SHEET_Y<=py<SHEET_BOTTOM
                    and _delta(color,sheet[px-SHEET_X,py-SHEET_Y])>=28)

        for x in range(SHEET_CLIP_LEFT,SHEET_RIGHT):
            for dy in DRAW_OFFSETS:
                groups = []
                for ink in (stem,glyph):
                    points = [(x+dx,Y_BASE+dy+y,c) for (dx,y),c in sorted(ink.items())
                              if (x+dx,Y_BASE+dy+y) not in covers
                              and staff_support(x+dx,Y_BASE+dy+y,c)]
                    groups.append(points[::max(1,len(points)//28)])
                if min(map(len,groups)) >= 16:
                    self.shapes[x,dy] = groups
                elif cursor_bin(x)[0] > NOTE_PCM+BAD and all(
                        sum(staff_support(x+dx,Y_BASE+dy+y,c) for (dx,y),c in ink.items()) >= 16
                        for ink in (stem,glyph)):
                    # Both passes had support before the conservative
                    # union of possible clef phases removed it.
                    self._clef_limited.add((x,dy))
        if any((x,0) not in self.shapes for x in (238,239,280,400,504,616)):
            raise Unobserved("passive_l_anchor_stencil")

        atlas,frame = _pixels(score_atlas,(12,200)),_pixels(score_frame,(154,180))
        self.score = _zero_score_tiles(atlas,frame)

    @classmethod
    def load(cls,path):
        path = private(path)
        return cls(EntryReferences.load(path), *(
            _private_asset(path/(name+".png"),size) for name,size in (
                ("sr_staff",(486,180)), ("sr_stem_atlas",(135,132)), ("sr_letter_atlas",(270,69)),
                ("sr_clef",(64,160)), ("sr_score_atlas",(12,200)), ("sr_score_frame",(154,180)),
            )))

    def inspect(self, image, positions):
        px = _pixels(image)
        if not (all(_matches(px, p, 21, .91) for p in self.entry._top)
                and all(_matches(px, p, 15, .85) for p in self.entry._staff)):
            raise Unobserved("passive_l_context")
        if not all(tile.zero(px) for tile in self.score):
            raise Unobserved("passive_l_zero_score")
        candidates = [(x,dy) for x in positions for dy in DRAW_OFFSETS
                      if (shape := self.shapes.get((x,dy)))
                      and all(_matches(px, group, 15, .89) for group in shape)]
        return candidates[0] if len(candidates) == 1 else None

    def terminal_extent(self,last_x,limit):
        """The post-BAD continuation needs support for every plausible origin."""
        if last_x-limit < SHEET_CLIP_LEFT:
            return (),SEARCH_FLOOR
        extent=range(last_x-limit,last_x+1)
        missing=[(x,dy) for x in extent for dy in DRAW_OFFSETS if (x,dy) not in self.shapes]
        if missing:
            reason=CLEF_SUPPORT if all(k in self._clef_limited for k in missing) else UNKNOWN_SUPPORT
            return (),reason
        return extent,None

    def unresolved_terminal(self, image, last_x, limit):
        """Classify one already-refused sample; never return a tracked note.

        This is an optical statement over the existing motion and model
        support, not evidence of removal, actual clef phase, or native MISS.
        """
        extent,limited=self.terminal_extent(last_x,limit)
        if limited:
            return limited

        px = _pixels(image)
        staff = _pixels(self._staff,(486,180))
        for key in ((x,dy) for x in extent for dy in DRAW_OFFSETS):
            excludes = False
            for group in self.shapes[key]:
                disjoint = 0
                for x,y,ink in group:
                    base = staff[x-SHEET_X,y-SHEET_Y]
                    if _delta(px[x,y],base) > 13:
                        return UNKNOWN_PIXELS
                    # The raw background radius (13) and the existing
                    # foreground radius (15) must be strictly disjoint.
                    disjoint += int(_delta(base,ink)>28)
                # A glyph whose best matching count cannot reach the exact
                # foreground floor is excluded only within this aperture.
                excludes |= len(group)-disjoint < .89*len(group)
            if not excludes:
                return UNKNOWN_SUPPORT
        return CLEAR_SUPPORT


@dataclass(frozen=True)
class Played:
    """Trusted in-memory PLAY route receipt; never deserialized."""
    window: object
    before: Shot
    down: Interval
    up: Interval


@dataclass(frozen=True)
class OwnedShot:
    scope: object
    role: str
    shot: Shot


@dataclass(frozen=True)
class Result:
    approach: str
    crossing: str
    beyond_window: str
    disappearance: str
    reason: str
    native_miss: str = NOT_VERIFIED


class Observer:
    """Concrete scored frames must use the same live role and one aperture."""
    def __init__(self, ref, selection, scope, role, before, down, up):
        if scope is None or role not in ROLES:
            raise Unobserved("passive_l_owner")
        self.entry = EntryScorer(ref.entry,selection,before,down,up)
        self.ref,self.scope,self.role = ref,scope,role
        self.qualified = False
        self.first = self.previous = self.change = None
        self.x = None
        self.left = 0
        self.prior = self.approach = self.crossing = self.beyond = False
        self.done = None

    def result(self, reason, *, absent=False):
        return Result("OBSERVED" if self.approach else NOT_VERIFIED,
                      "SAMPLED_BOTH_SIDES" if self.crossing else NOT_VERIFIED,
                      "STILL_VISIBLE" if self.beyond else NOT_VERIFIED,
                      "UNRESOLVED" if absent else NOT_VERIFIED,reason)

    def push(self,row):
        if (self.done is not None or type(row) is not OwnedShot or row.scope is not self.scope
                or row.role != self.role or type(row.shot) is not Shot):
            raise Unobserved("passive_l_owner")
        shot = row.shot
        t = shot.interval
        if not valid(t,MAX_BRACKET_MS):
            raise Unobserved("passive_l_clock")
        if self.previous is not None:
            if not self.previous.end <= t.begin or t.end-self.previous.begin > MAX_STEP_MS*NS_MS:
                self.done = self.result("passive_l_sample_gap")
                return self.done
            if t.end-self.first.begin > FOLLOW_MS*NS_MS:
                self.done = self.result("passive_l_follow_deadline")
                return self.done

        if not self.qualified:
            result = self.entry.push(shot)
            if self.entry.started is not None:
                self.ref.inspect(shot.image,())  # zero award, including exact-ink ingress.
            if self.entry.positions:
                x = self.entry.positions[-1]
                # A previous position isn't evidence for a rejected frame.
                if self.entry.bad:
                    raise Unobserved("passive_l_entry")
                self._advance(x,t)
            if result is not None:
                if result != RESULTS[ART]:
                    raise Unobserved("passive_l_entry")
                self.qualified = True
            return None

        extent = range(max(FIRST_TRACK_X,self.x-MAX_ADVANCE),min(SHEET_RIGHT-1,self.x+2)+1)
        limited=None
        limit=self._motion_limit(t)
        if self.beyond and self.x-limit < FIRST_TRACK_X:
            # Separate passive extension only after the same L has already
            # crossed BAD. A hidden contender is not evidence of uniqueness.
            extent,limited=self.ref.terminal_extent(self.x,limit)
        # Even a censored aperture still checks the same role's context and
        # entire zero-score baseline; no weaker score or identity may pass.
        track = self.ref.inspect(shot.image,extent)
        if track is None:
            # Never skip that frame to attach a later note to this track.
            reason = (limited or self.ref.unresolved_terminal(shot.image,self.x,limit)
                      if self.beyond else NOTE_UNRESOLVED)
            self.done = self.result(reason,absent=True)
            return self.done
        x,dy = track
        if dy:
            raise Unobserved("passive_l_shifted_note")
        self._advance(x,t)
        if x == SHEET_CLIP_LEFT:
            self.done = self.result("passive_l_visible_at_left_boundary")
        return self.done

    def _motion_limit(self,t):
        elapsed = t.end-self.previous.begin
        return min(MAX_ADVANCE,(elapsed*PIXELS_PER_SEC+10**9-1)//10**9+2)

    def _advance(self,x,t):
        if self.first is None:
            self.first = self.change = t
        else:
            step = self.x-x
            if step < 0 or step > self._motion_limit(t):
                raise Unobserved("passive_l_motion")
            if not step and t.end-self.change.end > MAX_HOLD_MS*NS_MS:
                raise Unobserved("passive_l_frozen")
            if step:
                self.change = t
                self.left += 1
        self.previous,self.x = t,x
        low,high = cursor_bin(x)
        self.prior |= high < NOTE_PCM
        self.approach |= self.qualified and self.left >= 6 and 239 <= x <= 267
        self.crossing |= self.approach and self.prior and low > NOTE_PCM
        self.beyond |= self.crossing and low > NOTE_PCM+BAD

    def finish(self):
        return self.done or self.result("passive_l_capture_incomplete")


def capture_after_play(window, ref, selection, played, verify_owner, checkpoint, *, passive=False):
    """Only a separately approved caller may supply the same-session PLAY receipt.

    No selector was changed; no CLI/hosted caller is enabled. The read-only
    X RECORD aperture rejects delivered inputs after it is armed; this is
    not a game-internal input, timing, audio or judge receipt.
    """
    from hosted_story_actor_motion import PassiveActorInput
    from native_input_trace import owned_root_xid
    from opening_a01_actor_tail_bridge import _app_image, _same_window
    from opening_escape_x11 import recorder
    from opening_first_route import OwnedOpeningWindow, VirtualOpeningWindow
    from opening_x11_diagnostic import Display, _bind

    if (passive is not True or not isinstance(window,OwnedOpeningWindow) or not window.exact_focus
            or (window.role,window.depth) not in (("original",16),("port",24))
            or (window.role == "original") != isinstance(window,VirtualOpeningWindow)
            or type(played) is not Played or played.window is not window
            or not callable(verify_owner) or not callable(checkpoint)):
        raise Unobserved("passive_l_owner")

    role = window.role
    ancestry = window.desktop_binding if role == "original" else (owned_root_xid(window.env),None)
    root,desktop = ancestry
    signature = window.display,window.xid,window.depth,window.expected_pid,role
    scope = object()
    score = Observer(ref,selection,scope,role,played.before,played.down,played.up)

    def check():
        if ((window.display,window.xid,window.depth,window.expected_pid,window.role) != signature
                or (role == "original" and window.desktop_binding != ancestry)
                or verify_owner() is not None):
            raise Unobserved("passive_l_owner")

    check()
    deadline = played.up.begin+(HORIZON_MS-110)*NS_MS
    with recorder(window,factory=PassiveActorInput) as listen:
        view = Display(_bind(),listen.ctrl)
        while score.done is None and time.monotonic_ns() < deadline and score.entry.count < SAMPLE_LIMIT:
            checkpoint()
            start = time.monotonic_ns()
            check()
            listen.check_clear(focus=True)
            _same_window(view,root,desktop,window)
            image = _app_image(view,window)
            _same_window(view,root,desktop,window)
            listen.check_clear(focus=True)
            check()
            listen.pump(time.monotonic_ns())
            score.push(OwnedShot(scope,role,Shot(Interval(start,time.monotonic_ns()),image)))
            time.sleep(.010)
        listen.finish()
        check()
    return score.finish()
