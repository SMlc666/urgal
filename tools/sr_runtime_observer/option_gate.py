"""Private one-shot timing diagnostic, complementary to option_pair, never a pass gate."""
import argparse
import json
import subprocess
import time
from pathlib import Path

from option_pair import ROUTE, ROLES, References, Window, require

MS = 1_000_000


def relative(event, anchor):
    """Interval between events with uncertain times, in milliseconds."""
    return [(event[0] - anchor[1]) / MS, (event[1] - anchor[0]) / MS]


def measure(host, refs, direction, after_half_ms, hold_ms=70, clock=time):
    """One attempted return. Start on a settled source, in an isolated Xvfb."""
    require(direction in (0, 1) and 400 <= after_half_ms <= 1200
            and 50 <= hold_ms <= 650, "bad_probe_parameters")
    now = clock.monotonic_ns

    def sample():
        start = now()
        image = host.grab()
        end = now()
        stage, fraction, _ = refs.observe(image, direction)
        return (start, end), stage, fraction

    def button(name):
        start = now()
        host.command(name, "1")
        return start, now()

    def move(idx):
        host.check()
        host.command("mousemove", *map(str, ROUTE[idx][1]))
        host.check()

    move(direction)
    require(sample()[1] == "source", "wrong_source")
    try:
        button("mousedown")
        clock.sleep(.07)
    finally:
        release = button("mouseup")

    # Do not infer a transition's origin from another trial. Bracket each
    # crossing between the previous grab's start and the next grab's end.
    crossings = {}
    previous = release
    mixed = []
    stable = 0
    moved = False
    while now() - release[1] < 4_000 * MS:
        stamp, stage, fraction = sample()
        for threshold in (2, 25, 50, 75, 93):
            if threshold not in crossings and fraction >= threshold / 100:
                crossings[threshold] = previous[0], stamp[1]
        previous = stamp
        if stage == "wipe":
            require(not stable and (not mixed or fraction >= max(mixed) - .06), "reordered_wipe")
            mixed.append(fraction)
        elif stage == "target":
            stable += 1
        else:
            require(not stable and not (mixed and stage == "source"), "unstable_page")
        if stable == 2:
            require(len(mixed) >= 2 and mixed[-1] - mixed[0] >= .15, "missing_wipe")
            require(all(b - a <= 80 * MS for a, b in crossings.values()), "sparse_capture")
            half = crossings[50]
            due = (half[0] + half[1]) // 2 + after_half_ms * MS
            require(now() < due, "late_target")
            move(1 - direction)
            moved = True
        elif moved and now() >= due:
            break
        clock.sleep(.005)
    else:
        raise ValueError("incomplete_wipe")

    host.check()
    require(sample()[1] == "target", "lost_target")
    try:
        down = button("mousedown")
        while now() - down[1] < hold_ms * MS:
            require(sample()[1] == "target", "changed_before_release")
            clock.sleep(.005)
    finally:
        up = button("mouseup")
    host.check()

    # A missed gesture is not proof the engine rejected it. Demand a real
    # reverse wipe for acceptance and distinguish an incomplete observation.
    backwards = []
    uncertain = False
    settled = 0
    previous = up
    while True:
        stamp, stage, fraction = sample()
        require(stamp[1] - previous[0] <= 80 * MS, "sparse_return")
        previous = stamp
        if stage == "wipe":
            require(not settled and (not backwards or fraction <= min(backwards) + .06),
                    "reordered_return")
            backwards.append(fraction)
        elif stage == "source":
            require(len(backwards) >= 2 and backwards[0] - backwards[-1] >= .15,
                    "missing_return_wipe")
            settled += 1
            if settled == 2:
                result = "RETURN_OBSERVED"
                break
        elif stage == "unknown":
            # As in option_pair.inspect, cells in the feather band may be
            # unclassified between verified stages. Never count these as
            # stable endpoint evidence or an unsuccessful probe.
            require(not settled, "unstable_return")
            uncertain = True
        else:
            require(stage == "target" and not backwards and not settled, "ambiguous_return")
        if stamp[0] - up[1] >= 1500 * MS:
            require(not uncertain and not backwards and not settled, "incomplete_return")
            result = "NO_RETURN_OBSERVED"
            break
        clock.sleep(.005)
    host.check()
    return dict(status=result, direction=ROUTE[direction][0],
                phase_ms={k: relative(v, release) for k, v in crossings.items()},
                down_from_half_ms=relative(down, half), up_from_half_ms=relative(up, half),
                down_from_target_ms=relative(down, crossings[93]),
                down_from_release_ms=relative(down, release), hold_ms=relative(up, down))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("role", choices=ROLES)
    p.add_argument("direction", choices=["open", "close"])
    p.add_argument("--display", required=True)
    p.add_argument("--window", type=lambda s: int(s, 0), required=True)
    p.add_argument("--depth", choices=[16, 24], type=int, required=True)
    p.add_argument("--title", type=Path, required=True)
    p.add_argument("--config", type=Path, required=True)
    p.add_argument("--after-half-ms", type=int, required=True)
    p.add_argument("--hold-ms", type=int, default=70)
    a = p.parse_args()
    try:
        refs = References(a.title, a.config)
        host = Window(a.display, a.window, a.depth, a.role)
        result = measure(host, refs, int(a.direction == "close"), a.after_half_ms, a.hold_ms)
        print(json.dumps(dict(role=a.role, **result)))
        return 0
    except (OSError, ValueError, RuntimeError, ImportError, subprocess.SubprocessError) as exc:
        print(json.dumps(dict(status="BLOCKED", reason=str(exc) if type(exc) is ValueError
                              and str(exc).replace("_", "").isalpha() else "environment")))
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
