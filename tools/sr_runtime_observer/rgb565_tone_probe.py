#!/usr/bin/env python3
"""Test a half-black RGB565 hypothesis on a declared, already aligned ROI."""
import argparse
import json
from pathlib import Path

from PIL import Image, ImageChops


def expand(value, bits):
    return (value << (8 - bits)) | (value >> (2 * bits - 8))


def lut(bits, half=False):
    return [expand((i >> (8-bits)) >> int(half),bits) for i in range(256)]


def inspect(ref, base, box):
    if ref.mode != "RGB" or base.mode != "RGB" or ref.size != base.size:
        raise ValueError("compare equal-size RGB frames, without conversion or resize")
    x,y,u,v=box
    if not (0 <= x < u <= ref.width and 0 <= y < v <= ref.height):
        raise ValueError("ROI lies outside the capture")
    observed=ref.crop(box).point(lut(5)+lut(6)+lut(5))
    expected=base.crop(box).point(lut(5,True)+lut(6,True)+lut(5,True))
    delta=ImageChops.difference(observed,expected)
    r,g,b=delta.split()
    peak=ImageChops.lighter(ImageChops.lighter(r,g),b)
    count=(u-x)*(v-y)
    return {"roi":list(box),"pixels":count,"exact_after_half_black_rgb565":peak.histogram()[0],
            "largest_channel_delta":peak.getextrema()[1],
            "assumption":"registered captures; hypothesis only, not compositor attribution"}


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("observed",type=Path)
    ap.add_argument("undimmed_base",type=Path)
    ap.add_argument("--roi",nargs=4,required=True,type=int,metavar=("LEFT","TOP","RIGHT","BOTTOM"))
    args=ap.parse_args()
    with Image.open(args.observed,formats=["PNG","BMP"]) as a, Image.open(args.undimmed_base,formats=["PNG","BMP"]) as b:
        print(json.dumps(inspect(a,b,args.roi),sort_keys=True))

if __name__=="__main__":
    main()
