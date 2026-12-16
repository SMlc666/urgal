"""Port-specific visible title hover witness, excluding the software cursor."""
from PIL import Image


START_BOX = (21, 21, 221, 85)
CURSOR = (80, 48, 112, 80)
CONTROL_BOXES = ((230, 24, 280, 75), (20, 105, 216, 154))
BEFORE, AFTER, OTHER = "neutral", "hover", "unobserved"


def xy(rect, stride):
    l,t,r,b = rect
    return [(x,y) for y in range(t,b,stride) for x in range(l,r,stride)]


def _delta(a, b):
    return max(abs(a[i]-b[i]) for i in (0,1,2))


def _image(image):
    if not isinstance(image,Image.Image) or image.size != (640,480):
        raise ValueError("unverified_title_anchor")
    return image.convert("RGB")


class PortHover:
    def __init__(self, neutral, hover):
        lc, tc, rc, bc = CURSOR
        a, b = _image(neutral).load(), _image(hover).load()
        self.delta = [(x,y,a[x,y],b[x,y]) for x,y in xy(START_BOX,2)
                      if not lc <= x < rc or not tc <= y < bc
                      if _delta(a[x,y], b[x,y]) >= 38]
        self.control = [(x,y,a[x,y]) for box in CONTROL_BOXES for x,y in xy(box,4)
                        if _delta(a[x,y], b[x,y]) <= 3]
        if not 24 <= len(self.delta) <= 5000 or len(self.control) < 100:
            raise ValueError("unverified_title_anchor")

    def observe(self, image):
        try:
            src = _image(image).load()
        except ValueError:
            return OTHER
        if sum(_delta(src[x,y], expected) <= 10 for x,y,expected in self.control) < .95*len(self.control):
            return OTHER
        left = sum(_delta(src[x,y], a) <= 10 for x,y,a,_ in self.delta)
        right = sum(_delta(src[x,y], b) <= 10 for x,y,_,b in self.delta)
        if left >= .95*len(self.delta) and right <= .05*len(self.delta):
            return BEFORE
        if right >= .95*len(self.delta) and left <= .05*len(self.delta):
            return AFTER
        return OTHER
