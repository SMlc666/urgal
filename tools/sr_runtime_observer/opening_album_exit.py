"""Strict optical witnesses for Album EXIT's retained source, Wait0 and Noise29."""
from dataclasses import dataclass
from statistics import median

from PIL import Image

from opening_album_atlas import valid_details

from opening_escape_stable import Interval, NS_MS, Unobserved, valid, sampled_interval_separations
from opening_letter_x11 import ALBUM_ENTRY, ALBUM_EXIT, ALBUM_FRAME_MS
from native_album_held import INPUT_STATES

SIZE = (640, 480)
CURSOR_GUARD = 29
LIMIT_MS = 6000
GAP_MS = 110
FRAME_MS = ALBUM_FRAME_MS
FPS_TICK = range(1, 32)


def _delta(a, b):
    return max(abs(x-y) for x,y in zip(a,b))


def _mix(a,b,w):
    return tuple((x*(128-w)+y*w)//128 for x,y in zip(a,b))


def _far(p, cursor):
    return max(abs(a-b) for a,b in zip(p,cursor)) > CURSOR_GUARD


def _rgb(im, size=SIZE):
    if im.size != size or im.mode not in ("RGB", "RGBA"):
        raise Unobserved("anchor_geometry")
    return im.convert("RGB")


def _ratio(a,b, tol):
    return sum(_delta(x,y) <= tol for x,y in zip(a,b))/len(a)


def _pos(bounds, step):
    x0,y0,x1,y1 = bounds
    return [(i,j) for j in range(y0,y1,step) for i in range(x0,x1,step)]


def _samples(image, points):
    return tuple(image.getpixel(p) for p in points)


@dataclass(frozen=True)
class Shot:
    interval: Interval
    image: Image.Image


class Anchors:
    def __init__(self, title, title_album, album, held, wait, noise, *, album_hover=None, exit_atlas=None):
        self.title, self.album = _rgb(title), _rgb(album)
        self.exit_atlas = exit_atlas
        self.held, self.hover = _rgb(held), _rgb(title_album)
        noise, atlas = _rgb(noise), _rgb(wait, (240,352))
        self.page = [p for p in _pos((5,5,635,475),13)
                     if _far(p,ALBUM_EXIT) and _far(p,ALBUM_ENTRY)
                     and _delta(self.title.getpixel(p),self.album.getpixel(p)) >= 65]
        if len(self.page) < 140:
            raise Unobserved("indistinct_pages")
        self.title_points = _samples(self.title,self.page)
        self.album_points = _samples(self.album,self.page)
        self.entry = self._button(self.title,self.hover,(28,107,220,143),ALBUM_ENTRY)
        exit_roi = (465,429,534,454)
        self.exit = self._button(self.album,self.held,exit_roi,ALBUM_EXIT)
        self.exit_hover = None
        if album_hover is not None:
            album_hover = _rgb(album_hover)
            try:
                self.exit_hover = (self._button(self.album,album_hover,exit_roi,ALBUM_EXIT),
                                   self._button(self.held,album_hover,exit_roi,ALBUM_EXIT))
            except Unobserved as exc:
                if str(exc) != "button_anchor_weak":
                    raise
                # A weak new diagnostic never invalidates the old gate.

        # Use the exact atlas bounds and keep heading cells independent of
        # variants on the little character. The full Wait frame is not a
        # generic dark/blank-screen acceptance rule.
        self.wait0 = self._wait_row(atlas,0)
        self.waitrows = tuple(self._wait_row(atlas,i) for i in range(11))
        self.points = [p for p in _pos((6,7,634,477),12) if _far(p,ALBUM_EXIT)]
        self.word = [p for p in _pos((384,393,591,434),3) if _far(p,ALBUM_EXIT) and
                     max(self.wait0.getpixel(p)) >= 135]
        self.dark_control = _pos((386,393,591,434),3)
        self.dark_control = [p for p in self.dark_control if max(self.wait0.getpixel(p)) <= 11
                             and _far(p,ALBUM_EXIT)]
        if min(len(self.word),len(self.dark_control)) < 40:
            raise Unobserved("wait_anchor_weak")
        self.mask = tuple(sum(noise.getpixel(p))//3 for p in self.points)
        if len(set(self.mask)) < 30:
            raise Unobserved("noise_anchor_weak")
        self.incoming = _samples(self.title,self.points)
        self.waitpoints = tuple(_samples(img,self.points) for img in self.waitrows)
        self.waitword = _samples(self.wait0,self.word)
        self.noise_vectors = []
        for phase in FPS_TICK:
            weights = tuple((17*min(15,max(0,k+phase*8-240))+1)//2 for k in self.mask)
            # Colored AND outgoing spatial support are independently checked;
            # blank frames, endpoint copies and coarse uniform dissolves fail.
            active = [i for i,(a,b,w) in enumerate(zip(self.waitpoints[0],self.incoming,weights))
                      if _delta(a,b)>=65 and w>=112]
            retained = [i for i,(a,b,w) in enumerate(zip(self.waitpoints[0],self.incoming,weights))
                        if _delta(a,b)>=65 and w<=16]
            if len(active)>=60 and len(retained)>=60:
                self.noise_vectors.append((phase,weights,active,retained))
        if not self.noise_vectors:
            raise Unobserved("noise_anchor_weak")

    @staticmethod
    def _wait_row(atlas,row):
        frame = Image.new("RGB",SIZE)
        frame.paste(atlas.crop((0,0,240,72)),(384,392))
        if row:
            frame.paste(atlas.crop((0,44+28*row,240,72+28*row)),(384,436))
        return frame

    @staticmethod
    def _button(a,b,bounds,cursor):
        # Original inks its own note-shaped cursor. Exclude only its
        # right/down footprint here; the complete static page test is separate.
        pts = [p for p in _pos(bounds,1)
               if not(cursor[0]-2 <= p[0] <cursor[0]+30 and cursor[1]-2 <= p[1] <cursor[1]+30)
               and _delta(a.getpixel(p),b.getpixel(p)) >= 50]
        if len(pts) < 30:
            raise Unobserved("button_anchor_weak")
        return pts,_samples(a,pts),_samples(b,pts)

    def page_is(self, im, state):
        actual = _samples(_rgb(im),self.page)
        expect = self.title_points if state=="title" else self.album_points
        other = self.album_points if state=="title" else self.title_points
        return _ratio(actual,expect,25) >= .93 and _ratio(actual,other,25) <= .08

    def button_is(self, im, stage):
        pts, a, b = self.entry if stage=="entry" else self.exit
        actual = _samples(im,pts)
        return _ratio(actual,b,23)>=.86 and _ratio(actual,a,23)<=.14

    @staticmethod
    def _button_matches(im, anchor, *, alternative=True):
        pts, a, b = anchor
        if not alternative:
            a, b = b, a
        actual = _samples(im,pts)
        return _ratio(actual,b,23)>=.86 and _ratio(actual,a,23)<=.14

    def exit_hover_is(self, im):
        return self.exit_hover is not None and all(
            self._button_matches(im, anchor) for anchor in self.exit_hover
        )

    def check_held(self, shot, before=None, down=None):
        """Keep the held-source gate intact; distinguish why it refused."""
        if not valid(shot.interval, FRAME_MS):
            raise Unobserved("held_acquisition_slow")
        im = _rgb(shot.image)
        if not self.page_is(im, "album"):
            reason = "held_frame_black" if im.getbbox() is None else "held_album_unverified"
            raise Unobserved(reason)
        if self.button_is(im, "held"):
            return
        # Hover is diagnostic only and cannot replace the down-style gate.
        # The two independent masks avoid calling a third style "hover" just
        # because it differs from one of the known endpoints.
        if self.exit_hover_is(im):
            if (before is not None and down is not None and valid(before.interval, FRAME_MS)
                    and 0 <= down.begin - before.interval.end <= FRAME_MS * NS_MS
                    and self.page_is(before.image, "album") and self.exit_hover_is(_rgb(before.image))):
                raise Unobserved("held_button_remains_hover")
            raise Unobserved("held_button_matches_hover")
        if self._button_matches(im, self.exit, alternative=False):
            raise Unobserved("held_button_matches_neutral")
        raise Unobserved("held_button_unclassified")

    def wait_is(self,im, pixels):
        return (_ratio(pixels,self.waitpoints[0],23)>=.95
                and _ratio(_samples(im,self.word),self.waitword,35)>=.85
                and sum(max(g)<=23 for g in _samples(im,self.dark_control))>=.84*len(self.dark_control))

    def fade(self,im,pixels,source,source_word):
        # Fit a common weight on many source/background-destination samples.
        # Median of independent high-contrast channels gives a bounded
        # candidate; verify both whole-frame fade and lit Wait heading.
        weight = []
        for a,b,g in zip(source,self.waitpoints[0],pixels):
            idx=max(range(3),key=lambda i: abs(b[i]-a[i]))
            if abs(b[idx]-a[idx])>=120:
                weight.append((g[idx]-a[idx])*128/(b[idx]-a[idx]))
        if len(weight)<85:
            return None
        w=round(median(weight)/4)*4
        if not 4<=w<=124 or _ratio(pixels,source,5)>=.94:
            return None
        expect = tuple(_mix(a,b,w) for a,b in zip(source,self.waitpoints[0]))
        word = _samples(im,self.word)
        on = [_mix(a,b,w) for a,b in zip(source_word,self.waitword)]
        off = [_mix(a,(0,0,0),w) for a in source_word]
        if _ratio(pixels,expect,13)<.92:
            return None
        with_loading = sum(_delta(x,y)+7 < _delta(x,z) for x,y,z in zip(word,on,off))
        return w, (_ratio(word,on,23)>=.82 and with_loading>=max(10,len(word)//2))

    def noise(self,pixels):
        for phase,W,active,retained in self.noise_vectors:
            if (_ratio([pixels[i] for i in active],[self.incoming[i] for i in active],28)<.84 or
                    _ratio([pixels[i] for i in retained],[self.waitpoints[0][i] for i in retained],23)<.92):
                continue
            for old in self.waitpoints:
                if _ratio(pixels,tuple(_mix(a,b,w) for a,b,w in zip(old,self.incoming,W)),18)>=.93:
                    return phase
        return None


def _bounds(begin,end,edge):
    return [(begin-edge.end)//NS_MS, (end-edge.begin+NS_MS-1)//NS_MS]


def check_release_bracket(held, down, up):
    if (not valid(down, FRAME_MS) or not valid(up, FRAME_MS)
            or not valid(held.interval,130) or not down.end<=held.interval.begin
            or not held.interval.end<=up.begin or up.end-down.begin>130*NS_MS):
        raise Unobserved("invalid_release_bracket")

def measure(ref, held, down, up, captures, *, port_capture=False):
    check_release_bracket(held, down, up)
    ref.check_held(held)
    return _measure_after_source(ref, held, up, captures, port_capture=port_capture)


def hover_release_source_refusal(ref, before, early, held, down, up, native_detail):
    """Explain a withheld release-only baseline; None proves the source only."""
    check_release_bracket(held, down, up)
    try:
        ref.check_held(held, before, down)
    except Unobserved as exc:
        if str(exc) not in HOVER_HELD_STAGES:
            return "hover_release_source_unverified"
    else:
        return "hover_release_source_unverified"
    atlas = ref.exit_atlas
    if (native_detail != "down_with_pressed_tile" or atlas is None
            or early is None or not valid(early.interval, FRAME_MS)
            or not down.end <= early.interval.begin < early.interval.end <= held.interval.begin
            or not ref.page_is(early.image, "album")
            or any(atlas.classify(item.image) != "hover_tile" for item in (early, held))):
        return "hover_release_source_unverified"
    # A composed before-hover refusal is not enough to prove that the
    # original left hover. Check the independently authored cells, but
    # never waive the exact pre-down acquisition bracket or page anchor.
    if (before is None or not valid(before.interval, FRAME_MS)
            or not 0 <= down.begin - before.interval.end <= FRAME_MS * NS_MS):
        return "hover_release_before_clock_unverified"
    if not ref.page_is(before.image, "album"):
        return "hover_release_before_album_unverified"
    if atlas.classify(before.image) != "hover_tile":
        return "hover_release_before_atlas_unverified"
    # Keep the frozen source byte-exact at every transition fit point,
    # including the Wait-heading ROI and the opaque atlas cells. All three
    # point sets deliberately omit the cursor.
    points = (*ref.points, *ref.word, *atlas.points)
    pixels = _samples(held.image, points)
    if any(_samples(item.image, points) != pixels for item in (before, early)):
        return "hover_release_source_changed"
    return None


def measure_hover_release(ref, before, early, held, down, up, captures, native_detail):
    refusal = hover_release_source_refusal(ref, before, early, held, down, up, native_detail)
    if refusal is not None:
        raise Unobserved(refusal)
    if not captures or captures[0].interval.begin < up.end:
        raise Unobserved("noncontiguous_capture")
    return _measure_after_source(ref, held, up, captures)


def _measure_after_source(ref, held, up, captures, *, port_capture=False):
    if not 4<=len(captures)<=192:
        raise Unobserved("capture_count")
    source = _samples(held.image,ref.points)
    source_word = _samples(held.image,ref.word)
    prior = held.interval
    last_source = held.interval
    fade_edge=load_edge=noise_edge=stable=None
    stable_count=0
    prev_weight=0
    stages_seen=set()
    for i, shot in enumerate(captures):
        span=shot.interval
        timing = None
        if (not isinstance(span,Interval) or type(span.begin) is not int or type(span.end) is not int
                or not 0 <= span.begin < span.end):
            timing = "capture_clock_order"
        elif span.end-span.begin>FRAME_MS*NS_MS:
            timing = "capture_frame_too_wide"
        elif span.begin<prior.end or (port_capture and i==0 and span.begin<up.end):
            timing = "capture_clock_order"
        elif span.begin-prior.end>GAP_MS*NS_MS:
            timing = "capture_gap_too_wide"
        elif span.end-up.begin>LIMIT_MS*NS_MS:
            timing = "capture_deadline"
        if timing is not None:
            raise Unobserved(timing if port_capture else "noncontiguous_capture")
        im=_rgb(shot.image)
        pix=_samples(im,ref.points)
        prior_before=prior
        prior=span
        if ref.page_is(im,"title"):
            if stable is None:
                stable=span
            stable_count+=1
            continue
        if stable is not None:
            raise Unobserved("unstable_title")
        if _ratio(pix,source,7)>=.98:
            if any((fade_edge,load_edge,noise_edge)):
                raise Unobserved("source_reappeared")
            last_source=span
            continue
        if not noise_edge:
            fade=ref.fade(im,pix,source,source_word)
            if fade is not None:
                w, visible=fade
                if w+4<prev_weight:
                    raise Unobserved("fade_reversed")
                prev_weight=w
                stages_seen.add(w)
                if fade_edge is None:
                    fade_edge=_bounds(last_source.begin,span.end,up)
                if visible and load_edge is None:
                    load_edge=_bounds(prior_before.begin,span.end,up)
                continue
            if ref.wait_is(im,pix):
                if load_edge is None:
                    load_edge=_bounds(prior_before.begin,span.end,up)
                continue
        if ref.noise(pix) is not None:
            if noise_edge is None:
                noise_edge=_bounds(prior_before.begin,span.end,up)
            continue
        # Never silently relabel a missing first transition as observed.
        # RGB565/clock variation can make an intermediate unscorable after
        # the ordered stages are independently established.
        if not fade_edge:
            raise Unobserved("first_change_unverified")
        if not load_edge or not noise_edge:
            raise Unobserved("unclassified_transition")
    if stable is None:
        last_proved = ("noise" if noise_edge else "loading" if load_edge
                       else "fade" if fade_edge else "source")
        raise Unobserved("stable_title_unverified_after_" + last_proved)
    if stable_count<4 or prior.end-stable.begin<150*NS_MS:
        raise Unobserved("stable_title_unverified_short_cohort")
    if fade_edge is None or len(stages_seen)<2:
        raise Unobserved("fade_unobserved")
    if load_edge is None:
        raise Unobserved("loading_unobserved")
    if noise_edge is None:
        raise Unobserved("noise_unobserved")
    return {"status":"OBSERVED","first_fade_ms":fade_edge,"loading_ms":load_edge,
            "noise_ms":noise_edge,"stable_title_ms":_bounds(stable.begin,prior.end,up)}


HOVER_HELD_STAGES = frozenset(("held_button_matches_hover", "held_button_remains_hover"))
NATIVE_HELD_STAGES = HOVER_HELD_STAGES | {"held_button_matches_neutral", "held_button_unclassified"}
ORIGINAL_PREFLIGHT_STAGES = frozenset((
    "exit_prehover_anchor_unavailable", "exit_prehover_native_unverified",
    "exit_prehover_atlas_unverified", "exit_prehover_album_unverified",
    "exit_prehover_clock_unverified", "exit_prehover_unstable",
    "exit_prehover_fresh_unverified",
))
PORT_CAPTURE_STAGES = frozenset((
    "capture_frame_too_wide", "capture_gap_too_wide", "capture_clock_order", "capture_deadline",
))
RESULT_STAGES=frozenset((
    "anchor_geometry","indistinct_pages","wait_anchor_weak","noise_anchor_weak",
    "button_anchor_weak","invalid_release_bracket","held_source_unverified","capture_count",
    "held_acquisition_slow","held_frame_black","held_album_unverified",
    "noncontiguous_capture","unstable_title","source_reappeared","fade_reversed",
    "first_change_unverified","unclassified_transition","stable_title_unverified",
    "stable_title_unverified_after_source","stable_title_unverified_after_fade",
    "stable_title_unverified_after_loading","stable_title_unverified_after_noise",
    "stable_title_unverified_short_cohort",
    "fade_unobserved","loading_unobserved","noise_unobserved","anchor_extract","anchor_editor_import","role_restore",
    "role_start","role_cleanup","input_scope","title_neutral","title_album_hover","album_enter",
    "record_unavailable","record_unverified","record_down_not_delivered","record_up_not_delivered",
    "button_state_unverified","record_wrong_receiver","input_send","route",
)) | NATIVE_HELD_STAGES | PORT_CAPTURE_STAGES | ORIGINAL_PREFLIGHT_STAGES
KEYS=("first_fade_ms","loading_ms","noise_ms","stable_title_ms")
HOVER_RELEASE_STAGES = frozenset((
    "hover_release_source_unverified", "hover_release_before_clock_unverified",
    "hover_release_before_album_unverified", "hover_release_before_atlas_unverified",
    "hover_release_source_changed", "input_scope", "capture_count", "noncontiguous_capture",
    "unstable_title", "source_reappeared", "fade_reversed", "first_change_unverified",
    "unclassified_transition", "stable_title_unverified_after_source",
    "stable_title_unverified_after_fade", "stable_title_unverified_after_loading",
    "stable_title_unverified_after_noise", "stable_title_unverified_short_cohort",
    "fade_unobserved", "loading_unobserved", "noise_unobserved",
))


def _valid_observed(side):
    if type(side) is not dict or set(side)!={"status",*KEYS} or side["status"]!="OBSERVED":
        return False
    prev=-130
    for key in KEYS:
        pair=side[key]
        if (type(pair) is not list or len(pair)!=2 or any(type(x) is not int for x in pair)
                or not -130<=pair[0]<=pair[1]<=LIMIT_MS or pair[1]<prev):
            return False
        prev=pair[1]
    return True


def _valid_hover_release(value):
    return (_valid_observed(value) or
            (type(value) is dict and set(value) == {"status","stage"}
             and value["status"] == "NOT_RUN" and type(value["stage"]) is str
             and value["stage"] in HOVER_RELEASE_STAGES))


def safe_receipt(row):
    if type(row) is not dict or set(row)!={"original","port"}:
        return None
    for role, side in row.items():
        if type(side) is not dict:
            return None
        if side.get("status") == "NOT_RUN":
            stage = side.get("stage")
            if (type(stage) is not str or stage not in RESULT_STAGES
                    or (stage in PORT_CAPTURE_STAGES and role != "port")
                    or (stage in ORIGINAL_PREFLIGHT_STAGES and role != "original")):
                return None
            extras = set(side)-{"status","stage"}
            if extras and (role != "original" or stage not in NATIVE_HELD_STAGES
                           or extras-{"native_button","atlas_button","release_only"}):
                return None
            if ("native_button" in extras and
                    (type(side["native_button"]) is not str or side["native_button"] not in INPUT_STATES)):
                return None
            if "atlas_button" in extras and not valid_details(side["atlas_button"]):
                return None
            if "release_only" in extras and (
                    stage not in HOVER_HELD_STAGES or side.get("native_button") != "down_with_pressed_tile"
                    or side.get("atlas_button") != {"earlier_sample":"hover_tile","held_sample":"hover_tile"}
                    or not _valid_hover_release(side["release_only"])):
                return None
            continue
        if not _valid_observed(side):
            return None
    return row


def sampled_advisory(row, *, run_id):
    """Summarize one already-admitted published NoSync pair, never a live gate."""
    if (type(run_id) is not str or not 1 <= len(run_id) <= 20
            or not run_id.isascii() or not run_id.isdecimal() or run_id.startswith("0")):
        return None
    admitted = safe_receipt(row)
    if admitted is None or any(side["status"] != "OBSERVED" for side in admitted.values()):
        return None  # Nested release-only and per-side refusals are not pairs.
    candidates = sampled_interval_separations(admitted["original"], admitted["port"], KEYS)
    if not candidates:
        return None  # Overlap is no advisory, not a parity claim.
    return {"status": "advisory", "scope": "historical_same_run",
            "source_run_id": run_id, "source": "hy_album_exit_x11_nosync",
            "window": "owned_app_window_optical", "anchor": "x_server_release_receipt",
            "metric_semantics": "qualified_sample_bounds_not_actual_onset",
            "comparison_status": "not_run", "current_build_status": "not_run",
            "candidates": candidates}
