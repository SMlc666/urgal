#!/usr/bin/env python3
"""Generate tiny original geometric font faces used by the preference smoke."""
from pathlib import Path

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTCollection


def make_face(name, advance):
    font = FontBuilder(1000, isTTF=True)
    order = [".notdef", "space", "witness"]
    font.setupGlyphOrder(order)
    font.setupCharacterMap({0x20: "space", 0xFF12: "witness"})
    glyphs = {character: TTGlyphPen(None).glyph() for character in order}
    pen = TTGlyphPen(None)
    pen.moveTo((70, 0))
    for point in [(advance - 70, 0), (advance - 70, 670), (70, 670)]:
        pen.lineTo(point)
    pen.closePath()
    glyphs["witness"] = pen.glyph()
    font.setupGlyf(glyphs)
    font.setupHorizontalMetrics({character: (advance, 70) for character in order})
    font.setupHorizontalHeader(ascent=800, descent=-200)
    font.setupNameTable({"familyName": name, "styleName": "Regular",
                         "uniqueFontIdentifier": name, "psName": name.replace(" ", "")})
    font.setupOS2(sTypoAscender=800, sTypoDescender=-200, usWinAscent=800, usWinDescent=200)
    font.setupPost()
    font.font.recalcTimestamp = False
    font.font["head"].created = font.font["head"].modified = 2082844800
    return font.font


collection = TTCollection()
collection.fonts = [make_face("Test Profile A", 500), make_face("Test Profile B", 1000)]
collection.save(Path(__file__).with_name("profile_fixture.ttc"))
