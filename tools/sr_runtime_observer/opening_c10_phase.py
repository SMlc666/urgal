"""Private C10 sample reduction. No live capture, acceptance, or public output."""

from dataclasses import dataclass

from PIL import Image

import opening_pair as opening
from option_pair import distance

MS = 1_000_000
MAX_SAMPLES = 480
MAX_SPAN_NS = 26_000 * MS
MAX_ACQUISITION_NS = 35 * MS
MAX_ADJACENT_NS = 130 * MS
TEXT = (96, 228, 518, 263)


@dataclass(frozen=True)
class Shot:
    # Same role's elapsed monotonic clock, before and after an owned read.
    begin: int
    end: int
    rgb: object


def _ink_mask(blank, settled):
    return tuple(a < 200 and b >= 220 and b - a >= 38 for a, b in zip(blank, settled))


class Ink:
    """Same-role tonal endpoints and an independently verified first glyph cell."""

    def __init__(self, blank, settled, cell, refs):
        x, y, right, bottom = cell
        # Keep the established strip as the control and admit at most one
        # 24px row of extension solely for the independently supplied cell.
        # Example: a source-drawn row at y240 ends at y264, below TEXT.
        if not (TEXT[0] <= x < right <= TEXT[2] and TEXT[1] <= y < TEXT[3]
                and y < bottom <= TEXT[3] + 24
                and 8 <= right - x <= 26 and 8 <= bottom - y <= 30
                and refs.observe(blank)[0] == "reveal" and refs.observe(settled)[0] == "pause"):
            raise ValueError("unverified_first_cell")
        self.box = (TEXT[0], TEXT[1], TEXT[2], max(TEXT[3], bottom))
        self.blank = blank.convert("L").crop(self.box).tobytes()
        self.settled = settled.convert("L").crop(self.box).tobytes()
        width = self.box[2] - self.box[0]
        cell = {i for i in range(len(self.blank))
                if x <= self.box[0] + i % width < right and y <= self.box[1] + i // width < bottom}
        # Do not promote unrelated pixels just because the cell extends
        # the enclosing crop. Only that cell and the old strip can vote.
        control_domain = set(range(width * (TEXT[3] - TEXT[1]))) | cell
        stencil = {i for i, yes in enumerate(_ink_mask(self.blank, self.settled))
                   if yes and i in control_domain}
        self.inside = tuple(sorted(stencil & cell))
        self.outside = tuple(sorted(stencil - cell))
        if len(self.inside) < 12 or len(self.outside) < 50:
            raise ValueError("unverified_first_cell")
        self.control = tuple(sorted(control_domain - stencil))
        self.domain = tuple(sorted(control_domain))

    def matches_settled(self, lum):
        pixels = lum.crop(self.box).tobytes()
        return all(pixels[i] == self.settled[i] for i in self.domain)

    def classify(self, lum):
        pixels = lum.crop(self.box).tobytes()
        if sum(abs(pixels[i] - self.blank[i]) > 18 for i in self.control) > 12:
            return None
        if sum(pixels[i] - self.blank[i] >= 38 for i in self.outside) > 2:
            return None  # Later cells were already painted; cadence lost.
        if all(abs(pixels[i] - self.blank[i]) <= 12 for i in self.inside):
            return False
        if sum(pixels[i] >= 220 and abs(pixels[i] - self.settled[i]) <= 16
               for i in self.inside) * 10 >= len(self.inside) * 9:
            return True
        return None


def _bracket(shots, states, confirm=None):
    # No interpolation across an ambiguous frame or across a wide read.
    # Earliest positive without a valid predecessor is a miss, not a move
    # to an easier later onset. Both comparisons require scoped acquisitions.
    for i, state in enumerate(states):
        if state is not True:
            continue
        if i == 0 or states[i - 1] is not False:
            return None
        if confirm is not None:
            if (i + 1 == len(states) or states[i + 1] is not True
                    or shots[i + 1].end - shots[i].begin > MAX_ADJACENT_NS
                    or not confirm(i)):
                return None
        return _interval(shots[i - 1], shots[i])
    return None


def _interval(before, after):
    if after.end - before.begin > MAX_ADJACENT_NS:
        return None
    return before.begin, after.end


def _cohort(shots):
    return (3 <= len(shots) <= MAX_SAMPLES
            and all(type(s) is Shot for s in shots)
            and all(type(s.begin) is int and type(s.end) is int
                    and 0 <= s.begin < s.end <= MAX_SPAN_NS
                    and s.end - s.begin <= MAX_ACQUISITION_NS
                    and isinstance(s.rgb, Image.Image) and s.rgb.mode == "RGB" and s.rgb.size == (640, 480) for s in shots)
            and all(a.end < b.begin for a, b in zip(shots, shots[1:])))


def observe_ns(shots, refs, *, ink=None):
    """Screen-only per-role nanosecond intervals; no ownership or parity claim.

    Input has to be bounded, already owned/certified, same-role observations
    around one Start release. This function cannot attest ownership. A legacy
    post-grab timestamp is not a full Shot and must not be promoted to one.
    """
    out = dict(rain_body=None, rain_hud=None, letter_bright=None,
               first_ink_cell=None, visible_pause=None)
    if not _cohort(shots):
        return out
    try:
        scores = opening.measure(((s.end, s.rgb) for s in shots), refs, first_wait_only=True)
    except ValueError:
        return out
    samples = []
    first_rain = None
    for i, shot in enumerate(shots):
        sample = refs.observe(shot.rgb)
        samples.append(sample)
        if first_rain is None and sample[0] == "rain":
            first_rain = i
        if sample[0] == "pause":
            break
    if first_rain is None:
        return out

    # Qualify body without HUD, but only against the same role's actual
    # later full rain. The first accepted sample must also be followed by
    # independently sampled localized multi-tile motion, not grayscale fade.
    rain_reference = samples[first_rain][1]
    rain = []
    hud = []
    letter = []
    glyph = []
    for stage, pix, lum in samples:
        body_match = (sum(distance(pix[i], rain_reference[i]) <= 20 for i in opening.ART) >= .90 * len(opening.ART)
                      and sum(max(pix[i]) - min(pix[i]) <= 12 for i in opening.ART) > .95 * len(opening.ART))
        dark = all(max(pix[p]) < 12 for p in opening.ART)
        rain.append(True if body_match else False if dark else None)
        hud.append(True if stage == "rain" else False if body_match or dark else None)
        letter.append(True if stage == "letter" else False if stage == "rain" or dark else None)
        glyph.append(ink.classify(lum) if ink is not None and stage == "reveal" else None)
    motion = lambda i: opening.rain_moves(samples[i][2], samples[i + 1][2])
    out["rain_body"] = _bracket(shots, rain, motion)
    out["rain_hud"] = _bracket(shots, hud)
    out["letter_bright"] = _bracket(shots, letter)
    if (ink is not None and samples[-1][0] == "pause"
            and ink.matches_settled(samples[-1][2])):
        out["first_ink_cell"] = _bracket(shots, glyph, lambda _: True)
    # Preserve the stable pause requirement. This remains a viewport
    # text+book finding; only a separate typed receiver can certify PC134.
    for i, (stage, _, _) in enumerate(samples):
        if stage == "pause":
            if i and samples[i - 1][0] == "reveal" and "pause" in scores["spans_ns"]:
                out["visible_pause"] = _interval(shots[i - 1], shots[i])
            break
    return out


def outward_ms(interval):
    if interval is None:
        return None
    lower, upper = interval
    return lower // MS, -(-upper // MS)


def observe(shots, refs, *, ink=None):
    """Legacy standalone view in whole milliseconds, rounded outward."""
    return {phase: outward_ms(interval) for phase, interval
            in observe_ns(shots, refs, ink=ink).items()}


def _span(value):
    return (type(value) is tuple and len(value) == 2
            and all(type(x) is int and 0 <= x <= MAX_SPAN_NS for x in value)
            and value[0] < value[1])


def after_delivered_release(event, release):
    """Local-clock subtraction only; caller must authenticate the release.

    A malformed or overlapping bracket is not a proven after-release
    phase. Do not pass host command return or X server ticks as this input.
    """
    if not _span(event) or not _span(release) or release[1] > event[0]:
        return None
    return event[0] - release[1], event[1] - release[0]


def phase_duration(left, right):
    """Conservative occurrence interval of right minus left, or no claim."""
    if left is None or right is None or left[1] > right[0]:
        return None
    return right[0] - left[1], right[1] - left[0]


def paired_delta(original, port):
    if original is None or port is None:
        return None
    return port[0] - original[1], port[1] - original[0]
