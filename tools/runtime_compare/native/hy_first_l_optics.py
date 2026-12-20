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


def load_optics(game_dir, library):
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
        return FirstLOptics(*images)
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
