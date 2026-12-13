"""Reject flat, absent or unchanged opening stages even if both ports agree.

Use on the private opening-trace/ directory from HY_CAPTURE_OPENING_TRACE=1.
Run after the paired comparison:
    python3 tools/check_hy_opening_stages.py /private/run/opening-trace

Decode the last pre-transition frame of both timed stages and the click
pause. Require at least half the peripheral tiles to span five luminance
levels, and at least half to change by five levels across >=10% of their
area between the first and second stages. These conservative smoke-test
thresholds do not establish art identity, rain, Wine timing or pixel parity.
No image is written to the report.
"""
import argparse
import json
from pathlib import Path

from PIL import Image, ImageChops

# Ignore the calendar, bottom panel, central dialogue and cursor. Compare
# a broad set of regions, not one pixel that an overlay could change.
TILES = [(x, y, x + 160, y + 60) for y in (90, 150, 320, 380)
         for x in range(0, 640, 160)]


def inspect_images(first, letter, pause):
    def textured(im):
        return sum(hi - lo >= 5 for lo, hi in
                   (im.crop(box).getextrema() for box in TILES))

    def changed(a, b):
        delta = ImageChops.difference(a, b)
        return sum(sum(delta.crop(box).histogram()[5:]) >= 960 for box in TILES)

    counts = dict(first=textured(first), letter=textured(letter), pause=textured(pause),
                  stage_change=changed(first, letter))
    return {"tiles": counts, "failures": [k for k, count in counts.items() if count < 8]}


def inspect_entry(folder):
    manifest = json.loads((folder / "manifest.json").read_text())
    frames = manifest["checkpoints"][4:]
    if not 242 <= len(frames) <= 361:
        raise ValueError("missing opening trace or first pause")
    images = []
    for tick, row in enumerate(frames):
        label = f"a01.start-return.t{tick:04d}"
        if row != {"id": label, "pixels": label + ".rgba.png", "state": label + ".json"}:
            raise ValueError(f"missing or reordered frame {tick}")
        state = json.loads((folder / row["state"]).read_text())
        last = tick == len(frames) - 1
        pc = 64 if tick < 150 else 86 if tick < 240 else 134 if last else 132
        wait = max(0, (5000 if tick < 150 else 8000) - tick * 1000 // 30)
        path = folder / row["pixels"]
        if (state["scene"] != "a01" or state["app_state"] != "AVG" or
                state["pc"] != pc or state["wait_ms"] != wait or
                state["waiting_click"] is not last or not path.stat().st_size):
            raise ValueError(f"bad opening state or missing pixels at {tick}")
        if tick in (149, 239) or last:
            with Image.open(path) as image:
                if image.size != (640, 480) or image.mode != "RGBA":
                    raise ValueError(f"wrong framebuffer format at {tick}")
                images.append(Image.alpha_composite(Image.new("RGBA", image.size, "black"),
                                                    image).convert("L"))
    return inspect_images(*images)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path)
    args = parser.parse_args()
    reports = {}
    for entry in ("launcher", "standalone"):
        try:
            reports[entry] = inspect_entry(args.trace / entry)
        except (OSError, ValueError, KeyError, TypeError) as error:
            reports[entry] = {"failures": [str(error)]}
    print(json.dumps(reports, indent=2))
    return int(any(report["failures"] for report in reports.values()))


if __name__ == "__main__":
    raise SystemExit(main())
