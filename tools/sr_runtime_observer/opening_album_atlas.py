"""Independent authored EXIT atlas witness, not a transition acceptance rule."""

from PIL import Image

SHEET = (60, 56)
ORIGIN = (469, 434)
WIDTH, HEIGHT = 60, 14
MIN_CELLS = 64
SEPARATION = 50
MATCH = 12
VISIBLE = frozenset(("hover_tile", "pressed_tile", "unclassified", "unverified"))


def _unpack565(colors):
    """Project source RGB8 to the fixed little-endian X11 RGB565 visual."""
    packed = bytearray()
    for r,g,b in colors:
        word = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
        packed.extend(word.to_bytes(2,"little"))
    # Use the same canonical expansion as the X11 reader, not a port
    # framebuffer conversion or a fitted transform on the observed data.
    image = Image.frombytes("RGB", (len(colors),1), bytes(packed), "raw", "BGR;16")
    return tuple(image.getpixel((x,0)) for x in range(len(colors)))


def _delta(a, b):
    return max(abs(x-y) for x,y in zip(a,b))


class ExitAtlas:
    def __init__(self, image, cursor):
        if image.size != SHEET or image.mode != "RGBA":
            raise ValueError("atlas geometry")
        positions, hover, pressed = [], [], []
        for y in range(HEIGHT):
            for x in range(WIDTH):
                pt = ORIGIN[0]+x, ORIGIN[1]+y
                if cursor[0]-2 <= pt[0] < cursor[0]+30 and cursor[1]-2 <= pt[1] < cursor[1]+30:
                    continue
                h, p = image.getpixel((x,y+HEIGHT)), image.getpixel((x,y+2*HEIGHT))
                # On fully opaque separated cells, underlay color or edge
                # alpha alone cannot map one crop's endpoint to the other.
                if h[3] == p[3] == 255 and _delta(h[:3],p[:3]) >= SEPARATION:
                    positions.append(pt)
                    hover.append(h[:3])
                    pressed.append(p[:3])
        if len(positions) < MIN_CELLS:
            raise ValueError("weak opaque atlas")
        self.points = tuple(positions)
        self.hover, self.pressed = _unpack565(hover), _unpack565(pressed)

    def classify(self, image):
        if image.size != (640,480) or image.mode != "RGB":
            return "unverified"
        count = len(self.points)
        actual = tuple(image.getpixel(p) for p in self.points)
        h = sum(_delta(a,b)<=MATCH for a,b in zip(actual,self.hover))
        p = sum(_delta(a,b)<=MATCH for a,b in zip(actual,self.pressed))
        if h*100 >= count*90 and p*100 <= count*5:
            return "hover_tile"
        if p*100 >= count*90 and h*100 <= count*5:
            return "pressed_tile"
        return "unclassified"


def optional_exit_atlas(path, cursor):
    """Malformed or missing diagnostic inputs never block original scoring."""
    try:
        if path.is_symlink() or not path.is_file() or not 0<path.stat().st_size<=50000:
            return None
        with Image.open(path) as image:
            if image.format != "PNG" or getattr(image,"is_animated",False):
                return None
            return ExitAtlas(image, cursor)
    except (ValueError, OSError, Image.DecompressionBombError):
        return None


def valid_details(data):
    return (type(data) is dict and set(data) == {"earlier_sample","held_sample"}
            and all(type(value) is str and value in VISIBLE for value in data.values()))
