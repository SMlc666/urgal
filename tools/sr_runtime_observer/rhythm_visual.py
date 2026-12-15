"""Private SR01 Normal external first-L witness. No audio-derived trigger."""
import numpy as np

from option_pair import digest, read_image, require

SCHEMA = "sr01-visual-l-v1"
# Whole 27x66 SR01 Normal first note, not the old half-sized staff crop.
BOX = (216, 345, 520, 411)
SHAPE = (66, 304, 3)
JUDGE_X = 251


def strip(image):
    return np.asarray(image.crop(BOX).convert("RGB"), dtype=np.int16)


def yellow(rgb):
    return (rgb[..., 0] - rgb[..., 2] > 85) & (rgb[..., 1] - rgb[..., 2] > 55)


class Reference:
    def __init__(self, path, key):
        require(key == "l", "expected_normal_sr01_l")
        # Supply a measured left edge; use only an independently verified
        # original image with the full L in the clear, right of the lamp.
        x = int((path / "l-x.txt").read_text())
        require(310 <= x <= 613, "bad_l_reference_x")
        frame = read_image(path / "l.png")
        ready = read_image(path / "ready.png")
        box = (x, 345, x+27, 411)
        self.tile = np.asarray(frame.crop(box), dtype=np.int16)
        empty = np.asarray(ready.crop(box), dtype=np.int16)
        changed = np.abs(self.tile - empty).max(axis=2) > 40
        self.gold = yellow(self.tile)
        self.dark = changed[:23] & (self.tile[:23].max(axis=2) < 152)
        self.letter = changed[:23] & (self.tile[:23].min(axis=2) > 189)
        require(self.gold[:23].sum() >= 45 and self.gold[23:].sum() >= 20 and
                self.dark.sum() >= 12 and self.letter.sum() >= 15, "invalid_l_reference")
        self.identity = digest(self.tile.astype("u1").tobytes() + empty.astype("u1").tobytes())

    def center(self, lane):
        """Require the private reference's letter, head AND stem; reject duplicate matches."""
        gold = yellow(lane)
        # Compare all placements of a sparse vertical stem before the costlier glyph checks.
        yy, xx = np.where(self.gold[23:])
        offsets = np.arange(SHAPE[1] - 26)
        stem = gold[yy[:, None]+23, xx[:, None]+offsets].mean(axis=0)
        matches = []
        for x in np.flatnonzero(stem >= .76):
            g = gold[:23, x:x+27]
            ref = self.gold[:23]
            if (g & ref).sum() < .72 * (g | ref).sum():
                continue
            head = lane[:23, x:x+27]
            delta = np.abs(head - self.tile[:23]).max(axis=2)
            if (delta[self.dark] <= 40).mean() < .81 or (delta[self.letter] <= 40).mean() < .81:
                continue
            if (delta <= 42).mean() < .86:
                continue
            matches.append(int(x) + BOX[0] + 13)
        return matches[0] if len(matches) == 1 else None


class Approach:
    """One attempt only. A skipped judgment zone cannot be rescued by a later L."""
    def __init__(self):
        self.path = []
        self.crossing = None
        self.failure = None
        self.previous = None

    def step(self, t, row):
        if self.crossing is not None or self.failure:
            return False
        x = row["center"]
        if not self.path and row["chart"] and "staff" in row:
            # An earlier moving note may have been clipped or unreadable. Never
            # recover by targeting another L later in the song.
            left = row["staff"][:, :70]
            if self.previous is not None and np.count_nonzero(
                    np.abs(left-self.previous).max(axis=2) > 40) >= 18:
                self.failure = "motion_before_first_l"
                return False
            self.previous = left
        if x is None:
            if self.path and t - self.path[-1][0] > .16:
                self.failure = "lost_visible_l"
            return False
        if not row["chart"] or row["score"] != "zero":
            self.failure = "invalid_l_context"
            return False
        if not self.path and x < 430:
            self.failure = "late_first_sighting"
            return False
        if self.path:
            previous, last = self.path[-1]
            if x == last and t - previous <= .16:
                return False
            if not (0 < t - previous <= .16 and 0 < last - x <= 30):
                self.failure = "stale_or_reversed_l"
                return False
        self.path.append((t, x))
        if x > JUDGE_X + 14:
            return False
        elapsed = t - self.path[0][0]
        travel = self.path[0][1] - x
        if (x < JUDGE_X or len(self.path) < 4 or travel < 42 or
                not 80 <= travel/max(.001, elapsed) <= 340):
            self.failure = "unproven_l_approach"
            return False
        self.crossing = t
        return True


def assess(rows, key, trial, strict):
    """Never edit or realign the strict audio result. Rebuild approach from private pixels."""
    path = Approach()
    for t, row in rows:
        path.step(t, row)
    crossing = path.crossing
    if trial == "control":
        require(key is None, "input_in_control")
    if key is not None:
        require(crossing is not None and 0 <= key - crossing <= .045,
                "key_not_on_approach")
    issues = []
    if crossing is None:
        issues.append(path.failure or "no_visible_l")
    elif trial == "hit" and key is None:
        issues.append("no_guarded_dispatch")
    else:
        anchor = crossing if key is None else key
        if not any(anchor-.25 < t < anchor and f["chart"] and f["score"] == "zero"
                   for t, f in rows):
            issues.append("no_prior_zero")
        if any(t < anchor and f["chart"] and f["score"] == "hit" for t, f in rows):
            issues.append("early_score")
        # The hit must persist, not flash for one frame or appear at some final screen.
        for lo, hi in ((.08, .28), (.28, .55)):
            scores = [f["score"] for t, f in rows if anchor+lo < t <= anchor+hi and f["chart"]]
            expected = "hit" if trial == "hit" else "zero"
            if len(scores) < 2 or any(value != expected for value in scores):
                issues.append("no_stable_" + expected)
                break
    return dict(visual="FAIL" if issues else "PASS", visual_issues=issues,
                crossing=crossing, positions=len(path.path),
                dispatch_ms=None if key is None else round((key-crossing)*1000, 2),
                strict=strict)
