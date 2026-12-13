"""Reject flat, absent or unchanged opening stages even if both ports agree.

Use on the private opening-trace/ directory from HY_CAPTURE_OPENING_TRACE=1.
Run after the paired comparison:
    python3 tools/check_hy_opening_stages.py /private/run/opening-trace

Decode the last pre-transition frame of both timed stages and the click
pause. Require at least half the peripheral tiles to span five luminance
levels, and at least half to change by five levels across >=10% of their
area between the first and second stages. These conservative smoke-test
thresholds do not establish art identity, rain, Wine timing or pixel parity.
Tick 0 is AVG entry, after title loading. The v2 trace checks both AVG
stage fades, zero-count waits, separate releases, and the NovelWin ramp
before text appears. No image is written to the report.
"""
import argparse
import json
from pathlib import Path

from PIL import Image, ImageChops

# Ignore the calendar, bottom panel, central dialogue and cursor. Compare
# a broad set of regions, not one pixel that an overlay could change.
TILES = [(x, y, x + 160, y + 60) for y in (90, 150, 320, 380)
         for x in range(0, 640, 160)]

# Authored waits: 150 and 90 ticks at 30 Hz. A stage fade is 32 ticks;
# zero and release occupy separate samples before another dispatch.
FIRST_FADE, FIRST_ZERO, FIRST_RELEASE = 32, 182, 183
SECOND_START, SECOND_FADE, SECOND_ZERO, SECOND_RELEASE = 184, 216, 306, 307
PANEL_START, PANEL_RELEASE, TEXT_START = 308, 314, 315
MAX_TRACE = 481


def expected_frame(tick, last=False):
    state = dict(scene="a01", app_state="AVG", stage_wait=False, pause_phase="NONE",
                 bg_id=2360 if tick < SECOND_START else 1585, wait_ms=0, dialogue_count=0,
                 revealing=False, waiting_click=False)
    if tick < FIRST_FADE:
        return dict(state, pc=56, stage_wait=True)
    if tick < SECOND_START:
        return timing_frame(state, tick, 64, FIRST_ZERO, FIRST_RELEASE)
    if tick < SECOND_FADE:
        return dict(state, pc=78, stage_wait=True)
    if tick < PANEL_START:
        return timing_frame(state, tick, 86, SECOND_ZERO, SECOND_RELEASE)
    state["protected"] = not last
    if tick < PANEL_RELEASE:
        step = tick - PANEL_START
        return dict(state, pc=132, pause_phase="NOVEL_IN", pause_ticks=5 - step, novel_step=step)
    if tick == PANEL_RELEASE:
        return dict(state, pc=132, pause_phase="RELEASED", novel_step=5)
    return dict(state, pc=134 if last else 132, dialogue_count=1,
                revealing=not last, waiting_click=last)


def timing_frame(state, tick, pc, zero, released):
    if tick == released:
        return dict(state, pc=pc, pause_phase="RELEASED")
    remaining = zero - tick
    return dict(state, pc=pc, pause_phase="TIMER", pause_ticks=remaining,
                wait_ms=(remaining * 1000 + 29) // 30)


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
    if not TEXT_START + 2 <= len(frames) <= MAX_TRACE:
        raise ValueError("missing opening trace or first pause")
    images = []
    for tick, row in enumerate(frames):
        label = f"a01.start-return.t{tick:04d}"
        if row != {"id": label, "pixels": label + ".rgba.png", "state": label + ".json"}:
            raise ValueError(f"missing or reordered frame {tick}")
        state = json.loads((folder / row["state"]).read_text())
        last = tick == len(frames) - 1
        path = folder / row["pixels"]
        expected = expected_frame(tick, last)
        if any(type(state.get(key)) is not type(value) or state[key] != value
               for key, value in expected.items()) or not path.stat().st_size:
            raise ValueError(f"bad opening state or missing pixels at {tick}")
        if tick in (FIRST_ZERO, SECOND_ZERO) or last:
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
