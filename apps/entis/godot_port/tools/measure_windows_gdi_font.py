"""Collect Windows GDI metrics for installed faces. No proprietary font or glyph data is exported."""
import argparse
import ctypes as C
import hashlib
import json
import sys
from ctypes import wintypes as W


class LogFont(C.Structure):
    _fields_ = [(name, W.LONG) for name in ("height", "width", "escape", "orientation", "weight")] + [
        (name, W.BYTE) for name in ("italic", "underline", "strike", "charset", "out", "clip", "quality", "pitch")
    ] + [("face", W.WCHAR * 32)]


class TextMetric(C.Structure):
    _fields_ = [(name, W.LONG) for name in (
        "height", "ascent", "descent", "internal_leading", "external_leading",
        "avg", "max", "weight", "overhang", "dpi_x", "dpi_y",
    )] + [(name, W.WCHAR) for name in ("first", "last", "default", "break_char")] + [
        (name, W.BYTE) for name in ("italic", "underline", "strike", "pitch", "charset")
    ]


class Fixed(C.Structure):
    _fields_ = [("fract", W.WORD), ("value", C.c_short)]


class Mat2(C.Structure):
    _fields_ = [(name, Fixed) for name in ("m11", "m12", "m21", "m22")]


class GlyphMetric(C.Structure):
    _fields_ = [("w", W.UINT), ("h", W.UINT), ("origin", W.POINT),
                ("advance_x", C.c_short), ("advance_y", C.c_short)]


def run(options):
    gdi = C.WinDLL("gdi32", use_last_error=True)

    def bind(name, result, *args):
        routine = getattr(gdi, name)
        routine.restype = result
        routine.argtypes = args
        return routine

    create_dc = bind("CreateCompatibleDC", W.HDC, W.HDC)
    delete_dc = bind("DeleteDC", W.BOOL, W.HDC)
    make_font = bind("CreateFontIndirectW", W.HFONT, C.POINTER(LogFont))
    select = bind("SelectObject", W.HGDIOBJ, W.HDC, W.HGDIOBJ)
    release = bind("DeleteObject", W.BOOL, W.HGDIOBJ)
    get_face = bind("GetTextFaceW", C.c_int, W.HDC, C.c_int, W.LPWSTR)
    get_tm = bind("GetTextMetricsW", W.BOOL, W.HDC, C.POINTER(TextMetric))
    get_width = bind("GetCharWidthW", W.BOOL, W.HDC, W.UINT, W.UINT, C.POINTER(C.c_int))
    get_index = bind("GetGlyphIndicesW", W.DWORD, W.HDC, W.LPCWSTR, C.c_int, C.POINTER(W.WORD), W.DWORD)
    get_glyph = bind("GetGlyphOutlineW", W.DWORD, W.HDC, W.UINT, W.UINT, C.POINTER(GlyphMetric),
                     W.DWORD, W.LPVOID, C.POINTER(Mat2))
    dc = create_dc(None)
    if not dc:
        raise C.WinError(C.get_last_error())
    font = None
    previous = None
    try:
        lf = LogFont(height=options.height, weight=700 if options.bold else 400,
                     italic=int(options.italic), charset=1, face=options.face)
        font = make_font(C.byref(lf))
        if not font:
            raise C.WinError(C.get_last_error())
        previous = select(dc, font)
        if previous in (None, C.c_void_p(-1).value):
            raise RuntimeError("SelectObject failed")
        face = C.create_unicode_buffer(256)
        metric = TextMetric()
        if not get_face(dc, len(face), face) or not get_tm(dc, C.byref(metric)):
            raise C.WinError(C.get_last_error())
        identity = Mat2(Fixed(0, 1), Fixed(0, 0), Fixed(0, 0), Fixed(0, 1))
        output = []
        for char in dict.fromkeys(options.text):
            code = ord(char)
            gm = GlyphMetric()
            advance = C.c_int()
            glyph_index = W.WORD()
            mapped = get_index(dc, char, 1, C.byref(glyph_index), 1) != 0xFFFFFFFF and glyph_index.value != 0xFFFF
            measured = bool(get_width(dc, code, code, C.byref(advance)))
            fmt = 6
            count = get_glyph(dc, code, fmt, C.byref(gm), 0, None, C.byref(identity))
            if count == 0xFFFFFFFF:
                fmt = 1
                count = get_glyph(dc, code, fmt, C.byref(gm), 0, None, C.byref(identity))
            digest = None
            if 0 < count <= 131072:
                buf = C.create_string_buffer(count)
                if get_glyph(dc, code, fmt, C.byref(gm), count, buf, C.byref(identity)) == count:
                    digest = hashlib.sha256(buf.raw).hexdigest()
            output.append({"codepoint": code, "in_selected_face": mapped, "width": advance.value if measured else None,
                           "box": [gm.w, gm.h], "origin": [gm.origin.x, gm.origin.y], "mask_kind": fmt,
                           "mask_sha256": digest})
        return {"requested": options.face, "selected": face.value, "height_request": options.height,
                "height": metric.height, "ascent": metric.ascent, "descent": metric.descent,
                "internal_leading": metric.internal_leading, "glyphs": output}
    finally:
        if previous and previous != C.c_void_p(-1).value:
            select(dc, previous)
        if font:
            release(font)
        delete_dc(dc)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--face", required=True)
    parser.add_argument("--height", type=int, required=True)
    parser.add_argument("--bold", action="store_true")
    parser.add_argument("--italic", action="store_true")
    parser.add_argument("--text", default="AZ かな漢字、。）」")
    args = parser.parse_args()
    if len(args.face) > 31 or abs(args.height) > 256:
        parser.error("face must fit LOGFONT, height must be in [-256, 256]")
    if len(args.text) > 256 or any(not 32 <= ord(c) <= 0xFFFF for c in args.text):
        parser.error("text must contain no more than 256 printable BMP characters")
    if sys.platform != "win32":
        parser.error("native Windows GDI is required")
    print(json.dumps(run(args), ensure_ascii=True, indent=2))


if __name__ == "__main__":
    main()
