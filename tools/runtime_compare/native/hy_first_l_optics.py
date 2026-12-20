"""SR01 first-L recognition from the owned final-canvas crop; never runtime Y."""
import ctypes as C
import hashlib
import os
from pathlib import Path
import struct


ROI = (190, 345, 118, 82)
BPP = {"rgb565le": 2, "rgb555le": 2, "bgr24": 3, "bgrx32": 4}
TOLERANCE = {"rgb565le": (8, 4, 8), "rgb555le": (8, 8, 8),
             "bgr24": (3, 3, 3), "bgrx32": (3, 3, 3)}
FIRST_PCM, X_AT_TARGET, BASE_Y = 869395, 238, 345
NOTE_CELL_W = 27
# The full note must fit the captured ROI. An unsupported shift is unknown.
DY_MAX = ROI[3] - 66
PACK_SIZE = 13277394
PACK_DIGEST = "0244c8622c58b8f334bfbd63f97eae4abd6ca68378ca11f2967f64e238f21284"
# Separate raw identity required: HyPackArchive reopens the pathname,
# so the earlier pack SHA plus a CRC is not an immutable member receipt.
CLEF_SHA256 = "f31fec1d00f937f1be7d560f4a496f089a30124301cdf1b91fde495af5c84652"
CLEF_MAX_BYTES = 64 * 1024
IMAGES = (
    (56084, (270, 69), "e33af9aa3b149efb895ab4e5e34f1ec842a7845f15c4613895de0966275afe93"),
    (53912, (135, 132), "8ca0125cd8de3b0b8bdde34b7ca0ff391ebf20028dfa4a998ffd6f9ea2f8a8f2"),
    (262856, (486, 180), "787650c47c1cd1ceafbcf2f7f9047a3248014c66da5a90dbb8a45dffdaa08859"),
)


def projected_note_x(cursor):
    return X_AT_TARGET + FIRST_PCM//441 - cursor//441


def _rgb(data, p, layout):
    if layout == "bgr24" or layout == "bgrx32":
        return data[p+2], data[p+1], data[p]
    v = data[p] | data[p+1] << 8
    r5, g, b5 = (v >> 11, v >> 5 & 63, v & 31) if layout == "rgb565le" else (
        v >> 10 & 31, v >> 5 & 31, v & 31)
    g8 = (g << 2 | g >> 4) if layout == "rgb565le" else (g << 3 | g >> 2)
    return r5 << 3 | r5 >> 2, g8, b5 << 3 | b5 >> 2


def _within(a, b, tolerance):
    return (abs(a[0] - b[0]) <= tolerance[0] and abs(a[1] - b[1]) <= tolerance[1]
            and abs(a[2] - b[2]) <= tolerance[2])


class BgrBitmap:
    """Plain, bottom-up 24-bit Windows bitmap used by these three assets."""

    def __init__(self, data, size):
        self._data = data
        self.w, self.h = size
        self._pitch = (self.w * 3 + 3) & ~3
        if (len(data) < 54 + self._pitch * self.h or data[:2] != b"BM"
                or struct.unpack_from("<IIiiHHI", data, 10)
                != (54, 40, self.w, self.h, 1, 24, 0)):
            raise ValueError("canvas_reference_bitmap")

    def pixel(self, x, y):
        return _rgb(self._data, 54 + (self.h - 1 - y) * self._pitch + 3*x, "bgr24")


def _optional_clef(lib, pack, images):
    pin = CLEF_SHA256
    if pin is None:
        return None  # Do not resolve or call the new symbol before an exact pin.
    buffer = C.create_string_buffer(CLEF_MAX_BYTES)
    try:
        read = lib.UrgalHyFirstLClef
        read.argtypes, read.restype = (C.c_char_p, C.c_void_p, C.c_size_t), C.c_size_t
        length = read(os.fsencode(pack), buffer, len(buffer))
        if type(length) is not int or not 54 <= length <= len(buffer):
            return None
        data = buffer[:length]
        if hashlib.sha256(data).hexdigest() != pin:
            return None
        return ClefCompositedFirstL(*images, BgrBitmap(data, (64,160)))
    except (OSError, ValueError, AttributeError, C.ArgumentError):
        return None  # The independently verified original three still work.
    finally:
        C.memset(buffer, 0, len(buffer))


def load_optics(game_dir, library, *, keyed_observation=False):
    """Use the reviewed library in-process: decodes only the pinned BMPs."""
    game_dir = Path(game_dir).resolve(strict=True)
    pack = game_dir / "SR.pak"
    if pack.resolve(strict=True) != pack or pack.stat().st_size != PACK_SIZE:
        raise ValueError("canvas_reference_pack")
    with pack.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != PACK_DIGEST:
            raise ValueError("canvas_reference_pack")
    library = Path(library).resolve(strict=True)
    lib = C.CDLL(str(library), **({"winmode": 0x900} if os.name == "nt" else {}))
    read = lib.UrgalHyFirstLRefs
    read.argtypes, read.restype = (C.c_char_p, C.c_void_p, C.c_size_t), C.c_int
    length = sum(item[0] for item in IMAGES)
    buffer = C.create_string_buffer(length)
    try:
        if read(os.fsencode(pack), buffer, length) != 1:
            raise ValueError("canvas_reference_decode")
        images, p = [], 0
        for size, dims, digest in IMAGES:
            data = buffer[p:p+size]
            if hashlib.sha256(data).hexdigest() != digest:
                raise ValueError("canvas_reference_pin")
            images.append(BgrBitmap(data, dims))
            p += size
        optics = FirstLOptics(*images)
        if keyed_observation is True:
            optics.clef_composite = _optional_clef(lib, pack, images)
        return optics
    finally:
        C.memset(buffer, 0, length)


def _glyph_pixels(atlas, x, y, width, height, transparent):
    return {(u, v): value for v in range(height) for u in range(width)
            if (value := atlas.pixel(x+u, y+v)) != transparent}


class FirstLOptics:
    """Find unique authored L + stem at a chart-projected X; Y is only optical."""

    def __init__(self, alphabet, notes, sheet):
        # TMusicUnit's L is QWERTY atlas column 6 in row zero. Pattern 6 is
        # stem column 1 row 1 and the letter is drawn at the same Y afterward.
        glyph = _glyph_pixels(alphabet, 162, 0, 27, 23, alphabet.pixel(162, 0))
        stem = _glyph_pixels(notes, 27, 66, 27, 66, notes.pixel(0, 0))
        stem = {point: rgb for point, rgb in stem.items() if point not in glyph}
        if min(len(glyph), len(stem)) < 16:
            raise ValueError("canvas_reference_shapes")
        self.sheet = sheet
        self.clef_composite = None
        self.glyph = glyph
        self.stem = stem
        self._foreground = {**stem, **glyph}
        self._holes = [(u, v) for v in range(66) for u in range(27) if (u, v) not in self._foreground]
        # Cheap rejection before full shape/background checks. Seeds come
        # from both components and opposite corners, not merely uniform ink.
        self._seeds = [(*point, group[point]) for group in (glyph, stem)
                       for point in (min(group, key=lambda p: (p[1], p[0])),
                                     max(group, key=lambda p: (p[1], p[0])),
                                     min(group, key=lambda p: (p[0], p[1])))]
        self._opaque = ([(u, v, rgb) for (u, v), rgb in glyph.items()],
                        [(u, v, rgb) for (u, v), rgb in stem.items()])

    def _probe(self, layout, data, cursor):
        if (type(layout) is not str or layout not in BPP or type(data) is not bytes or type(cursor) is not int
                or not 0 <= cursor <= 0x7fffffff):
            return None
        rx, ry, rw, rh = ROI
        bpp = BPP[layout]
        if len(data) != rw * rh * bpp:
            return None
        x = projected_note_x(cursor)
        if not rx <= x <= rx + rw - NOTE_CELL_W:
            return None
        tol = TOLERANCE[layout]

        def pose(px, dy):
            py = BASE_Y + dy

            def original(u, v):
                return _rgb(data, ((py+v-ry)*rw+px+u-rx)*bpp, layout)

            if not all(_within(original(u, v), rgb, tol) for u, v, rgb in self._seeds):
                return "opaque_unmatched_in_scope"
            for points in self._opaque:
                distinct = 0
                for u, v, rgb in points:
                    if not _within(original(u, v), rgb, tol):
                        return "opaque_unmatched_in_scope"
                    bg = self.sheet.pixel(px+u-154, py+v-300)
                    if not _within(rgb, bg, (28, 28, 28)):
                        distinct += 1
                if distinct < 16:  # Reject coincident marks on the static staff.
                    return "opaque_unmatched_in_scope"
            # Transparent parts of the cell expose independently authored
            # staff pixels: overwritten, occluded and changed underlay fail.
            return ("matched" if all(_within(original(u, v), self.sheet.pixel(px+u-154, py+v-300), tol)
                                     for u, v in self._holes) else "transparent_underlay_changed")

        return x, pose

    def displacement(self, layout, data, cursor):
        probe = self._probe(layout, data, cursor)
        if probe is None:
            return None
        x, pose = probe
        rx, _, rw, _ = ROI
        hits = [dy for dy in range(DY_MAX + 1) if pose(x, dy) == "matched"]
        if len(hits) != 1:
            return None
        # A second matching L in the captured region makes this assignment
        # ambiguous even if one candidate sits at the expected chart X.
        if any(pose(other_x, dy) == "matched" for other_x in range(rx, rx + rw - NOTE_CELL_W + 1) if other_x != x
               for dy in range(DY_MAX + 1)):
            return None
        return hits[0]

    def unmatched_witness(self, layout, data, cursor):
        """Diagnose one failed strict pose; never infer displacement or a cause."""
        probe = self._probe(layout, data, cursor)
        if probe is None:
            return None
        x, pose = probe
        rx, _, rw, _ = ROI
        expected = [pose(x, dy) for dy in range(DY_MAX + 1)]
        exact = expected.count("matched")
        other = sum(pose(px, dy) == "matched" for px in range(rx, rx + rw - NOTE_CELL_W + 1) if px != x
                    for dy in range(DY_MAX + 1))
        underlay = expected.count("transparent_underlay_changed")
        if exact + other > 1 or underlay > 1 or (other and underlay):
            return "ambiguous_pose"
        if other:
            return "projected_x_mismatch"  # A different visible pose, not a proven stale cursor.
        if not exact:
            return "transparent_underlay_changed" if underlay else "opaque_unmatched_in_scope"
        return None  # Strictly recognized; no missing-sample diagnostic.


# Opt-in exact compositor. The loader supplies a clef reference only
# for a keyed observation with all four independently verified BMPs. This
# model is for the first scored SR01 L only, not the natural/strict profiles.
_CLEF_X, _CLEF_Y, _CLEF_W, _CLEF_H = 140, 270, 96, 240
_CLEF_PHASES = (2, 3, 4, 5, 6)  # 441966 → 43F108; 43F128 steps back to 2
_NEXT_NOTE_DX = 888294//441 - FIRST_PCM//441
_CELL_H = 66


def _pixel_code(layout, rgb):
    """4D19BC..4D1A2F: canonical BGR texels become native packed key codes."""
    r, g, b = rgb
    if layout == "rgb565le":
        return (r >> 3) << 11 | (g >> 2) << 5 | b >> 3
    if layout == "rgb555le":
        return (r >> 3) << 10 | (g >> 3) << 5 | b >> 3
    return r << 16 | g << 8 | b


def _scaled_source(position, source, destination):
    # 40BA8C / 40BB9C write all max(src,dst) accumulator steps.
    # A reduction retains the last sample mapped to each output pixel.
    if source > destination:
        return ((position + 1)*source - 1)//destination
    return position*source//destination


def _spread(points):
    """At least the old contrast support, spanning both axes."""
    return len(points) >= 16 and len({p[0] for p in points}) > 1 and len({p[1] for p in points}) > 1


class ClefCompositedFirstL:
    """Local exact raster model, contingent on an independently pinned atlas.

    probe() returns a fixed label and optical dy only for a unique observed
    overwrite. 'no_note_composite' is a compatible image, not proof that a note
    was absent behind the clef. No raw pixels, phase, or coordinates escape.
    """

    def __init__(self, alphabet, notes, sheet, clef):
        self._images = alphabet, notes, sheet, clef
        if tuple((image.w, image.h) for image in self._images) != ((270,69), (135,132), (486,180), (64,160)):
            raise ValueError("clef_reference_shape")
        self._layouts = {}

    def _references(self, layout):
        if layout not in self._layouts:
            alphabet, notes, sheet, clef = self._images
            rx, ry, rw, rh = ROI

            def code(image, x, y):
                return _pixel_code(layout, image.pixel(x, y))

            def keyed(image, x, y, height, key):
                return {(u,v): value for v in range(height) for u in range(NOTE_CELL_W)
                        if (value := code(image, x+u, y+v)) != key}

            # 43F325/4CCB54 use SongNote's whole-atlas top-left key.
            # 43F53D/4CC9A8 use SongAlphabet's selected L cell top-left key.
            glyph = keyed(alphabet, 162, 0, 23, code(alphabet, 162, 0))
            stem = keyed(notes, 27, 66, _CELL_H, code(notes, 0, 0))
            # A glyph texel coincident with the same-colored stem is not
            # independent glyph evidence. Preserve its real lower layer.
            groups = ((glyph, stem), ({p: c for p, c in stem.items() if p not in glyph}, {}))
            staff = tuple(code(sheet, x-154, y-300) for y in range(ry, ry+rh) for x in range(rx, rx+rw))
            ink, background = {}, {}
            clef_key = code(clef, 0, 0)
            green = _pixel_code(layout, (0,255,0))
            right = min(rx+rw, _CLEF_X+_CLEF_W)
            for phase in _CLEF_PHASES:
                # 43EE74 fills the backing, then nearest raster, then the
                # DFM child painter applies the packed key from the source TL.
                w, h = 48+8*phase, 120+20*phase
                left, top = _CLEF_X+(_CLEF_W-w)//2, _CLEF_Y+(_CLEF_H-h)//2
                current = {}
                for y in range(max(ry, _CLEF_Y), min(ry+rh, _CLEF_Y+_CLEF_H)):
                    for x in range(max(rx, _CLEF_X), right):
                        value = (code(clef, _scaled_source(x-left, 64, w), _scaled_source(y-top, 160, h))
                                 if left <= x < left+w and top <= y < top+h else green)
                        if value != clef_key:
                            current[(y-ry)*rw + x-rx] = value
                ink[phase] = current
                background[phase] = tuple(current.get(p, value) for p, value in enumerate(staff))
            seeds = tuple((u,v,group[u,v]) for group, _ in groups if group
                          for u,v in (min(group, key=lambda p: (p[1],p[0])),
                                      max(group, key=lambda p: (p[1],p[0]))))
            self._layouts[layout] = groups, seeds, staff, ink, background
        return self._layouts[layout]

    def probe(self, layout, data, cursor):
        if (type(layout) is not str or layout not in BPP or type(data) is not bytes or type(cursor) is not int
                or not 0 <= cursor <= 0x7fffffff):
            return "unverified", None
        rx, ry, rw, rh = ROI
        bpp = BPP[layout]
        if len(data) != rw * rh * bpp:
            return "unverified", None
        x = projected_note_x(cursor)
        if not rx <= x <= rx+rw-NOTE_CELL_W:
            return "outside_aperture", None
        if x >= _CLEF_X+_CLEF_W:
            return "outside_clef", None

        groups, seeds, staff, ink, background = self._references(layout)
        if not all(_spread(group) for group, _ in groups):
            return "unverified", None
        # Preserve the full candidate note and observed clef, but exclude any
        # pixel at/after the next record's x (the proven 43 px separation).
        # Pixels left of the crop are never presumed, including for alternates.
        local_x = x-rx
        safe_right = min(x + _NEXT_NOTE_DX, max(_CLEF_X+_CLEF_W, x+NOTE_CELL_W), rx+rw)
        scope = [j*rw+i for j in range(rh) for i in range(safe_right-rx)]
        # BGRx's fourth byte is not an RGB channel. Native authored key
        # values themselves are canonical packed codes (4E6228 zeros byte 4).
        actual = tuple(int.from_bytes(data[p:p+min(bpp,3)], "little") for p in range(0, len(data), bpp))
        rgb_cache = {}

        def rgb(value):
            if value not in rgb_cache:
                rgb_cache[value] = _rgb(value.to_bytes(bpp, "little"), 0, layout)
            return rgb_cache[value]

        def contrasts(a, b):
            return not _within(rgb(a), rgb(b), (28,28,28))

        def note(phase, at_x, dy):
            base = background[phase]
            occluder = ink[phase]
            start = (BASE_Y+dy-ry)*rw + at_x
            deltas, support, overwrite = {}, [], False
            for group, below in groups:
                points = []
                for (u,v), color in group.items():
                    p = start+v*rw+u
                    under = below.get((u,v), staff[p])
                    if p not in occluder:
                        if color != base[p]:
                            deltas[p] = color
                            if contrasts(color, under):
                                points.append((u,v))
                    elif color != occluder[p] and contrasts(color, under):
                        overwrite = True
                support.append(_spread(points))
            return deltas, all(support), overwrite

        matches, invisible = [], False
        for phase in _CLEF_PHASES:
            base = background[phase]
            measured = {p: actual[p] for p in scope if actual[p] != base[p]}
            if not measured:
                invisible = True
                continue
            if any(not local_x <= p % rw < local_x+NOTE_CELL_W for p in measured):
                continue
            for dy in range(DY_MAX+1):
                predicted, visible, overwrite = note(phase, local_x, dy)
                if predicted == measured:
                    matches.append((phase, dy, visible, overwrite))
        if not matches:
            return ("no_note_composite" if invisible else "unverified"), None
        if invisible or len(matches) != 1:
            return "ambiguous", None
        phase, dy, visible, overwrite = matches[0]
        if not visible or not overwrite:
            return "unverified", None

        occluder, base = ink[phase], background[phase]
        # Phase evidence independent of the note: validate contrasting clef
        # ink outside the entire candidate column, not a bbox exception.
        points = [(p % rw,p // rw) for p, value in occluder.items()
                  if p % rw < safe_right-rx and not local_x <= p % rw < local_x+NOTE_CELL_W
                  and contrasts(value, staff[p])]
        if not _spread(points):
            return "unverified", None

        # A recognizable second L in this ROI vetoes the result. Alternates
        # are never accepted instead of the independently projected chart X.
        for other in range(rw-NOTE_CELL_W+1):
            if other == local_x:
                continue
            for other_dy in range(DY_MAX+1):
                start = (BASE_Y+other_dy-ry)*rw + other
                if any((p := start+v*rw+u) not in occluder and actual[p] != color for u,v,color in seeds):
                    continue
                changed, alternative_visible, _ = note(phase, other, other_dy)
                if alternative_visible and all(
                    actual[p] == changed.get(p, base[p])
                    for row in range(_CELL_H) for p in range(start+row*rw, start+row*rw+NOTE_CELL_W)
                ):
                    return "ambiguous", None
        return "matched_overwrite", dy
