"""Optical readiness for the clean Free Play selector, not input authority."""
from opening_hover_anchor import _delta, _image, xy

READY = "neutral_sr01_play_visible"
OTHER = "unobserved"

# TSongSelectMenu authored component extents. Park the pointer outside these
# regions; do not fill, inpaint, or learn an anchor from a live sample.
TITLE = (140, 44, 500, 192)
INFO = (193, 218, 447, 405)
PLAY = (271, 432, 371, 459)
CONTEXT = ((12, 46, 105, 173), (535, 81, 626, 205))


class FreePlaySelector:
    def __init__(self, sr01, sr02, empty, disabled):
        expected, wrong, blank, locked = (_image(i).load() for i in (sr01, sr02, empty, disabled))

        def contrast(rect, stride, controls):
            return [(x, y, expected[x, y]) for x, y in xy(rect, stride)
                    if all(_delta(expected[x, y], c[x, y]) >= 34 for c in controls)]

        self._points = [contrast(TITLE, 3, (wrong, blank)),
                        contrast(INFO, 3, (wrong, blank)),
                        contrast(PLAY, 1, (locked,))]
        self._points.extend(
            [(x, y, expected[x, y]) for x, y in xy(box, 6)
             if all(_delta(expected[x, y], c[x, y]) <= 3 for c in (wrong, blank, locked))]
            for box in CONTEXT
        )
        if any(len(points) < minimum for points, minimum in zip(
            self._points, (32, 32, 24, 100, 100), strict=True
        )):
            raise ValueError("unverified_free_play_selector_reference")
        # Constant-color context alone is not a source witness.
        if any(len({value for _, _, value in points}) < 8 for points in self._points[3:]):
            raise ValueError("unverified_free_play_selector_context")

    def context(self, image):
        try:
            frame = _image(image).load()
        except ValueError:
            return False
        return all(self._matches(frame, points) for points in self._points[3:])

    @staticmethod
    def _matches(frame, points):
        return 100 * sum(_delta(frame[x, y], value) <= 12 for x, y, value in points) >= 95 * len(points)

    def cards(self, image):
        """Independent SR01 card identity, without assuming a PLAY focus phase."""
        try:
            frame = _image(image).load()
        except ValueError:
            return False
        points = self._points[:2] + self._points[3:]
        return all(self._matches(frame, p) for p in points)

    def observe(self, image):
        try:
            frame = _image(image).load()
        except ValueError:
            return OTHER
        return READY if all(self._matches(frame, p) for p in self._points) else OTHER
