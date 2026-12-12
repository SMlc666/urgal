#!/usr/bin/env python3
"""Build a distributable typography subset from the pinned Noto CJK upstream.

Requires fonttools==4.61.1. See docs/native-font-layout.md for the source.
"""
import argparse
import hashlib
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont


SOURCE_SHA256 = "2c76254f6fc379fddfce0a7e84fb5385bb135d3e399294f6eeb6680d0365b74b"
RANGES = (
    (0x0020, 0x007E),  # ASCII, including the layout-generated hyphen
    (0x00A0, 0x00FF),  # Latin-1 (including non-breaking space)
    (0x2000, 0x206F),  # general punctuation
    (0x2190, 0x21FF),  # arrows
    (0x2212, 0x2212),  # minus
    (0x2460, 0x24FF),  # enclosed alphanumerics
    (0x25A0, 0x25FF),  # geometric shapes, including the missing-glyph square
    (0x3000, 0x30FF),  # CJK punctuation, kana
    (0x31F0, 0x31FF),  # katakana phonetic extensions
    (0xFE10, 0xFE6F),  # vertical/small and CJK compatibility forms
    (0xFF00, 0xFFEF),  # halfwidth and fullwidth forms
)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--test-primary", action="store_true",
                        help="build the intentionally incomplete CI face instead")
    args = parser.parse_args()
    digest = hashlib.sha256(args.source.read_bytes()).hexdigest()
    if digest != SOURCE_SHA256:
        parser.error(f"input SHA-256 {digest} is not the pinned Noto source")
    options = subset.Options()
    options.name_IDs = [0, 1, 2, 3, 4, 5, 6, 13, 14, 16, 17]
    options.name_languages = ["*"]
    options.recalc_timestamp = False
    # The runtime only shapes one authored codepoint at a time. Keep default
    # outlines and advances without cross-codepoint or locale substitutions.
    options.drop_tables += ["GSUB", "GPOS", "GDEF"]
    font = TTFont(args.source, recalcTimestamp=False)
    cutter = subset.Subsetter(options=options)
    if args.test_primary:
        # Compact CI model of a renderer whose primary covers the Han text but
        # not the corresponding fullwidth digits or punctuation.
        cutter.populate(text=" -重量的话绝对是斤以上连网之后估计这家伙就会小时宅在房间里了吧")
    else:
        cutter.populate(unicodes=(c for start, end in RANGES for c in range(start, end + 1)))
    cutter.subset(font)
    family = "Entis CJK Coverage Fixture" if args.test_primary else "Entis CJK Symbols"
    postscript = family.replace(" ", "") + "-Regular"
    renamed = {1: family, 2: "Regular", 3: postscript, 4: f"{family} Regular",
               6: postscript, 16: family, 17: "Regular"}
    for name in font["name"].names:
        if name.nameID in renamed:
            name.string = renamed[name.nameID]
    cff = font["CFF "].cff
    cff.fontNames[0] = postscript
    cff[0].FamilyName = family
    cff[0].FullName = renamed[4]
    for font_dict in cff[0].FDArray:
        if hasattr(font_dict, "FontName"):
            font_dict.FontName = postscript
    font.save(args.output)
    cmap = font.getBestCmap()
    if args.test_primary:
        assert set(map(ord, "斤小时-")).issubset(cmap)
        assert not set(map(ord, "２０４，。")).intersection(cmap)
    else:
        assert set(map(ord, "２０２４，。　□-")).issubset(cmap)


if __name__ == "__main__":
    main()
