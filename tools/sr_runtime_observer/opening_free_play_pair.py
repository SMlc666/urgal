"""Bounded private Title→SR01 optical receipts, never a PLAY actuator."""
from pathlib import Path
import time

from PIL import Image

from opening_album_exit import FRAME_MS, Shot, _delta, _mix, _pos, _ratio, _rgb, _samples
from opening_escape_stable import Interval, NS_MS, Unobserved, valid
from opening_escape_x11 import record_scope
from opening_free_play_selector import READY, FreePlaySelector
from opening_letter_x11 import FREE_PLAY, actuate
from option_pair import Window, read_image

ROLES = ("original", "port")
OBSERVED = "windmill_selector_observed"
DIRECT = "terminal_sampled_without_windmill"
NO_WINDMILL = "windmill_unobserved"
NO_TERMINAL = "windmill_terminal_unobserved"
COVERED = "selector_art_unverified"
WINDMILL_COVERED = "windmill_selector_art_unverified"
NO_ROUTE = "destination_unobserved"
STAGES = frozenset((
    OBSERVED, DIRECT, NO_WINDMILL, NO_TERMINAL, COVERED, WINDMILL_COVERED, NO_ROUTE,
    "anchor_extract", "input_scope", "title_neutral", "title_freeplay_hover",
    "input_unverified", "capture_clock",
))
HORIZON_MS = 4000
SAMPLE_LIMIT = 175
MAX_GAP_MS = 130
MIN_DWELL_MS = 150


def _cursor_safe(point):
    x, y = point
    cx, cy = FREE_PLAY
    return not (cx - 2 <= x < cx + 34 and cy - 2 <= y < cy + 35)


def _to_rgb(image):
    # Avoid conversion overhead during capture if the role already supplied RGB.
    if not isinstance(image, Image.Image):
        raise Unobserved("anchor_geometry")
    return image if image.size == (640, 480) and image.mode == "RGB" else _rgb(image)


class References:
    def __init__(self, title, hover, selected, wrong, empty, disabled, windmill):
        title, hover, selected, windmill = map(_to_rgb, (title, hover, selected, windmill))
        gray, green, blue = windmill.split()
        if gray.tobytes() != green.tobytes() or gray.tobytes() != blue.tobytes():
            raise Unobserved("anchor_extract")
        self.selector = FreePlaySelector(selected, wrong, empty, disabled)
        self.button = tuple(p for p in _pos((29, 185, 157, 211), 1)
                            if _cursor_safe(p) and _delta(title.getpixel(p), hover.getpixel(p)) >= 36)
        self.neutral = _samples(title, self.button)
        self.hovered = _samples(hover, self.button)
        self.context = tuple(_pos((278, 19, 630, 453), 11) + _pos((15, 238, 195, 408), 9))
        self.title_context = _samples(title, self.context)
        if len(self.button) < 28 or len(set(self.title_context)) < 80:
            raise Unobserved("anchor_extract")
        # Ignore the moving pointer and the release tile. Other source cells
        # are immutable; one matching half of a generic dissolve isn't enough.
        self.cells = tuple(p for p in _pos((6, 8, 634, 472), 11)
                           if _cursor_safe(p) and not (15 <= p[0] <= 210 and 177 <= p[1] <= 225)
                           and _delta(title.getpixel(p), selected.getpixel(p)) >= 54)
        self.old = _samples(title, self.cells)
        self.new = _samples(selected, self.cells)
        mask = _samples(gray, self.cells)
        self.phases = []
        for phase in range(1, 32):
            weights = [(17 * min(15, max(0, m + 8*phase - 240)) + 1)//2 for m in mask]
            groups = [[i for i,w in enumerate(weights) if check(w)]
                      for check in (lambda w: w == 0, lambda w: 32 <= w <= 96, lambda w: w == 128)]
            if min(map(len, groups)) < 35:
                continue
            target = tuple(_mix(a,b,w) for a,b,w in zip(self.old,self.new,weights))
            self.phases.append((phase, target, groups))
        if len(self.cells) < 200 or len(self.phases) < 4:
            raise Unobserved("anchor_extract")

    @classmethod
    def load(cls, path: Path):
        return cls(*(read_image(path / (name + ".png")) for name in (
            "title", "title_freeplay", "sr01", "sr02", "empty", "disabled", "windmill"
        )))

    def title(self, image, *, hovered):
        im = _to_rgb(image)
        if _ratio(_samples(im, self.context), self.title_context, 18) < .95:
            return False
        want, other = (self.hovered, self.neutral) if hovered else (self.neutral, self.hovered)
        got = _samples(im, self.button)
        return _ratio(got, want, 18) >= .92 and _ratio(got, other, 18) <= .08

    def winding(self, image):
        got = _samples(_to_rgb(image), self.cells)
        if min(_ratio(got, self.old, 19), _ratio(got, self.new, 19)) < .055:
            return ()
        phases = []
        for phase, expected, groups in self.phases:
            good = tuple(_delta(a,b) <= 19 for a,b in zip(got,expected))
            if sum(good) >= .93*len(good) and all(sum(good[i] for i in g) >= .88*len(g) for g in groups):
                phases.append(phase)
        return tuple(phases)


def _bracket(before, down, up):
    if (not isinstance(before, Shot) or not valid(before.interval, FRAME_MS)
            or not valid(down, FRAME_MS) or not valid(up, FRAME_MS)
            or not before.interval.end <= down.begin < down.end <= up.begin
            or down.begin - before.interval.end > FRAME_MS * NS_MS
            or up.end - down.begin > 130 * NS_MS):
        raise Unobserved("input_unverified")


def measure(ref, before, down, up, samples):
    """Pure scorer; caller separately verifies the receiver and exact down/up."""
    _bracket(before, down, up)
    if not ref.title(before.image, hovered=True):
        raise Unobserved("title_freeplay_hover")
    if type(samples) is not list or not 1 <= len(samples) <= SAMPLE_LIMIT:
        raise Unobserved("capture_clock")
    last = up.end
    prior_phase = None
    covered = []
    stable = []
    advanced = False
    started_terminal = False
    for shot in samples:
        if (not isinstance(shot, Shot) or not valid(shot.interval, FRAME_MS)
                or not last <= shot.interval.begin <= last + MAX_GAP_MS * NS_MS
                or shot.interval.end - up.begin > HORIZON_MS * NS_MS):
            raise Unobserved("capture_clock")
        last = shot.interval.end
        if ref.selector.observe(shot.image) == READY:
            covered.clear()
            stable.append(shot)
            started_terminal = True
        else:
            stable.clear()
            phases = ref.winding(shot.image)
            if phases:
                covered.clear()
                if started_terminal or (prior_phase is not None and max(phases) < prior_phase):
                    # Already showing the verified selector or moving
                    # backwards cannot begin/revalidate a new transition.
                    advanced = False
                    prior_phase = None
                    started_terminal = True
                elif prior_phase is not None and min(phases) > prior_phase:
                    advanced = True
                    prior_phase = max(phases)
                elif prior_phase is None:
                    prior_phase = max(phases)
            elif ref.selector.context(shot.image):
                covered.append(shot)
            else:
                covered.clear()
    if len(stable) >= 4 and last - stable[0].interval.begin >= MIN_DWELL_MS*NS_MS:
        if advanced:
            return OBSERVED
        if len(stable) == len(samples) and stable[0].interval.end - up.end <= FRAME_MS*NS_MS:
            return DIRECT
        return NO_WINDMILL
    if last - up.begin < (HORIZON_MS - 250) * NS_MS:
        raise Unobserved("capture_clock")
    if len(covered) >= 4 and last - covered[0].interval.begin >= MIN_DWELL_MS*NS_MS:
        return WINDMILL_COVERED if advanced else COVERED
    return NO_TERMINAL if advanced else NO_ROUTE


def route(window, ref, role, checkpoint):
    """One Title Free Play gesture on an existing authenticated role.

    The launcher must have independently restored a clean role with no
    preexisting saves or unlocks; optics do not authenticate the profile.
    """
    if role not in ROLES or getattr(window, "role", None) != role:
        raise Unobserved("input_scope")

    def shot():
        window.check()
        begin = time.monotonic_ns()
        im = _to_rgb(window.grab())
        end = time.monotonic_ns()
        window.check()
        return Shot(Interval(begin, end), im)

    def poised(hovered):
        first = 0
        count = 0
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            checkpoint()
            record_scope(window)
            frame = shot()
            if valid(frame.interval, FRAME_MS) and ref.title(frame.image, hovered=hovered):
                first = first or frame.interval.begin
                count += 1
                if count >= 3 and frame.interval.end - first >= (65 if hovered else 130)*NS_MS:
                    return
            else:
                first = count = 0
            time.sleep(.026)
        raise Unobserved("title_freeplay_hover" if hovered else "title_neutral")

    def approve():
        frame = shot()
        if not valid(frame.interval, FRAME_MS) or not ref.title(frame.image, hovered=True):
            raise Unobserved("title_freeplay_hover")
        return frame

    record_scope(window)
    Window.command(window, "mousemove", "639", "479")
    poised(False)
    record_scope(window)
    Window.command(window, "mousemove", *map(str, FREE_PLAY))
    poised(True)
    before, (down, up), tracks = actuate(window, approve, checkpoint, sample=shot, target=FREE_PLAY)
    _bracket(before, down, up)
    record_scope(window)
    if not tracks or tracks[-1].interval.begin < up.end:
        raise Unobserved("capture_clock")
    captures = [tracks[-1]]
    first = count = 0
    deadline = up.begin + (HORIZON_MS - 90)*NS_MS
    while True:
        frame = captures[-1]
        if ref.selector.observe(frame.image) == READY:
            first = first or frame.interval.begin
            count += 1
            if count >= 4 and frame.interval.end-first >= MIN_DWELL_MS*NS_MS:
                break
        else:
            first = count = 0
        if time.monotonic_ns() >= deadline or len(captures) >= SAMPLE_LIMIT:
            break
        checkpoint()
        time.sleep(.019)
        captures.append(shot())
    record_scope(window)
    return measure(ref, before, down, up, captures)


def paired(original, port):
    """Only fixed labels leave the private runner; never claim total parity."""
    if any(type(stage) is not str or stage not in STAGES for stage in (original, port)):
        raise ValueError("unsafe_free_play_stages")
    return {"status": "OBSERVED" if original == port == OBSERVED else "NOT_RUN",
            "original": original, "port": port}
