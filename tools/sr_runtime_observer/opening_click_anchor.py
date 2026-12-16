"""Data Load hover and modal art witnesses independent of action delivery."""
from PIL import Image

from opening_hover_anchor import _delta, _image, xy
from opening_letter_x11 import DATA_LOAD


TITLE, HOVERED, MODAL, OTHER = "title", "hovered", "load_modal", "unobserved"
HOVER_BOX = (22, 61, 220, 87)
TITLE_CONTEXT = ((356, 0, 630, 440), (20, 108, 216, 153))
# Static ornate corners and baked heading. Stay outside the slot list, LOAD
# button, pointer, and scroll thumb. Only fully opaque background cells count.
LOAD_CONTEXT = ((123, 65, 165, 99), (264, 65, 374, 98), (475, 65, 514, 99))


def _fit(source, points, tolerance):
    return sum(_delta(source[x, y], color) <= tolerance for x, y, color in points)


class ClickAnchors:
    def __init__(self, neutral, hover, modal):
        n, h = _image(neutral).load(), _image(hover).load()
        if not isinstance(modal, Image.Image) or modal.mode != "RGBA" or modal.size != (640, 480):
            raise ValueError("click_anchor")
        a = modal.load()
        cx, cy = DATA_LOAD
        cells = [(x, y) for x, y in xy(HOVER_BOX, 2)
                 if (not cx <= x < cx+34 or not cy <= y < cy+36)
                 and _delta(n[x, y], h[x, y]) >= 30]
        self.neutral = [(x, y, n[x, y]) for x, y in cells]
        self.hover = [(x, y, h[x, y]) for x, y in cells]
        self.context = [(x, y, n[x, y]) for box in TITLE_CONTEXT for x, y in xy(box, 8)
                        if _delta(n[x, y], h[x, y]) <= 3]
        self.panel = [[(x, y, a[x, y][:3]) for x, y in xy(box, 2)
                       if a[x, y][3] == 255
                       and min(_delta(a[x, y], p[x, y]) for p in (n, h)) >= 34]
                      for box in LOAD_CONTEXT]
        if not 18 <= len(cells) <= 1800 or len(self.context) < 240 or any(
                len(region) < 40 for region in self.panel):
            raise ValueError("click_anchor")

    def observe(self, image):
        try:
            pix = _image(image).load()
        except ValueError:
            return OTHER
        panel = all(_fit(pix, region, 10) >= .95 * len(region) for region in self.panel)
        title = _fit(pix, self.context, 10) >= .95 * len(self.context)
        if panel:
            return MODAL if not title else OTHER
        if not title:
            return OTHER
        n, h = _fit(pix, self.neutral, 10), _fit(pix, self.hover, 10)
        npoints = len(self.neutral)
        if n >= .95*npoints and h <= .05*npoints:
            return TITLE
        if h >= .95*npoints and n <= .05*npoints:
            return HOVERED
        return OTHER
