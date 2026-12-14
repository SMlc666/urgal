"""Opt-in C11 replay: title → visible Wait → fade towards AVG, before rain."""
import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image

import modal_pair
import opening_pair
from option_pair import ROLES, digest, private, read_image, require

# Observe the title artwork away from the button and the static Wait header
# separately from the heartbeat tile below it. These are logical 640×480 crops.
BODY = (144, 62, 622, 367)
HEADER = (384, 392, 624, 436)


def texture(image, crop):
    return np.asarray(image.crop(crop).convert("L").resize((96, 48), Image.Resampling.BOX),
                      dtype=np.float32).ravel()


def ordered(samples, direction):
    return (len(samples) >= 2 and direction * (samples[-1][1] - samples[0][1]) >= .24
            and all(direction * (b[1] - a[1]) >= -.16 for a, b in zip(samples, samples[1:])))


class Blend:
    def __init__(self, source, target):
        raw = target - source
        self.cells = np.abs(raw) > 24
        self.source = source[self.cells]
        self.change = raw[self.cells]
        self.power = np.dot(self.change, self.change)

    def fit(self, sample):
        dx = sample[self.cells] - self.source
        progress = float(np.dot(dx, self.change) / self.power)
        residual = dx - progress * self.change
        error = float(np.sqrt(np.dot(residual, residual) / self.power))
        return progress, error


class Preroll:
    def __init__(self, title, wait):
        self.wait = texture(wait, HEADER)
        self.black = texture(wait, BODY)
        self.body = Blend(texture(title, BODY), self.black)
        self.enter = Blend(texture(title, HEADER), self.wait)
        self.leave = Blend(np.zeros_like(self.wait), self.wait)
        require(np.mean(self.black) < 8 and np.count_nonzero(self.leave.cells) >= 90
                and self.body.cells.sum() >= 700 and self.enter.cells.sum() >= 180,
                "bad_wait_reference")

    def sample(self, image):
        body = texture(image, BODY)
        header = texture(image, HEADER)
        at_body, err_body = self.body.fit(body)
        at_header, err_header = self.enter.fit(header)
        visible, err_visible = self.leave.fit(header)
        return (at_body, at_header, max(err_body, err_header),
                visible, err_visible, float(np.mean(np.abs(self.black - body))))

    def analyze(self, samples, opening_refs):
        entering, ready, exiting = [], [], []
        rain = None
        rain_confirmations = 0
        for time, image in samples:
            if rain is not None:
                # Only this prefix is needed. The full opening comparison
                # separately checks hashes through the subsequent waits.
                if time - rain >= 600_000_000:
                    break
                rain_confirmations += int(opening_refs.observe(image)[0] == "rain")
                if rain_confirmations >= 3:
                    break
                continue
            stage, _, _ = opening_refs.observe(image)
            if stage == "rain":
                rain = time
                rain_confirmations = 1
                continue
            body, header, err, visible, art_error, dark = self.sample(image)
            if not ready and .12 <= body <= .89 and abs(header - body) <= .20 and err <= .24:
                entering.append((time, body))
            if dark <= 12 and art_error <= .22:
                if .80 <= visible <= 1.18:
                    ready.append(time)
                    exiting = []
                elif ready and .10 <= visible < .78:
                    exiting.append((time, visible))
        require(rain_confirmations >= 3, "preroll.rain_missing")
        require(ready and ready[-1] - ready[0] >= 70_000_000, "preroll.wait_missing")
        require(ordered(entering, 1), "preroll.title_fade_missing")
        require(ordered(exiting, -1), "preroll.wait_exit_missing")
        return dict(wait_first_ms=round(ready[0] / 1e6, 1), wait_last_ms=round(ready[-1] / 1e6, 1),
                    rain_first_ms=round(rain / 1e6, 1), wait_samples=len(ready),
                    enter_samples=len(entering), exit_samples=len(exiting))


def compare(root, opening_refs, preroll, *, independent=False, manifest_version=1):
    root = private(root)
    runs = []
    streams = []

    def analyze(samples, refs):
        # Bind exactly the observed prefix, not timestamps or unrelated
        # post-rain frames that can differ even with a replayed prefix.
        stream = []
        streams.append(stream)

        def observed():
            for ns, image in samples:
                stream.append(digest(image.tobytes()))
                yield ns, image

        return preroll.analyze(observed(), refs)

    for role in ROLES:
        folder = root / role
        if not folder.is_dir():
            return dict(status="NOT_RUN", side=role)
        try:
            runs.append(opening_pair.inspect(folder, role, opening_refs,
                                             analyze=analyze if independent else preroll.analyze,
                                             manifest_version=manifest_version))
        except (OSError, ValueError, TypeError, KeyError, IndexError, RecursionError) as exc:
            why = modal_pair.reason(exc)
            return dict(status="FAIL" if role == "port" and why.startswith("preroll.") else "ENVIRONMENT_BLOCKED",
                        side=role, first=why)
    if runs[0][0] == runs[1][0]:
        return dict(status="ENVIRONMENT_BLOCKED", first="same_run")
    if independent and (len(streams) != 2 or streams[0] == streams[1]):
        return dict(status="ENVIRONMENT_BLOCKED", first="replayed_opening")
    return dict(status="PASS", scope="title_wait_visual", original=runs[0][1], port=runs[1][1])


def compare_bound(root, refs, *, manifest_version=1):
    """Matrix gate binding private captures to the verified Wait reference."""
    root, refs = private(root), private(refs)
    for role in ROLES:
        folder = root / role
        path = folder / "manifest.json"
        if not path.is_file():
            return dict(status="NOT_RUN", side=role)
        require(not folder.is_symlink(), "linked_capture")

    paths = [refs / (name + ".png") for name in ("title", "pause", "wait", "wait_atlas")]
    if not all(p.is_file() for p in paths):
        return dict(status="NOT_RUN", first="missing_wait_references")
    require(all(not p.is_symlink() for p in paths), "linked_wait_reference")
    title, pause, wait = (read_image(p) for p in paths[:3])
    # Reproduce the original private calibration, not the port's screen.
    # The verified 240x352 atlas has a static 44px header and 28px tiles.
    atlas = paths[3]
    require(atlas.stat().st_size <= 2_000_000, "invalid_wait_atlas")
    with Image.open(atlas) as art:
        require(art.format == "PNG" and art.size == (240, 352) and art.mode in ("RGB", "RGBA")
                and not getattr(art, "is_animated", False), "invalid_wait_atlas")
        expected = Image.new("RGB", (640, 480))
        expected.paste(art.convert("RGB").crop((0, 0, 240, 72)), (384, 392))
    require(expected.tobytes() == wait.tobytes(), "unbound_wait")
    return compare(root, opening_pair.References(title, pause), Preroll(title, wait),
                   independent=True, manifest_version=manifest_version)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    for name in ("title", "pause", "wait"):
        parser.add_argument("--" + name, required=True, type=Path)
    args = parser.parse_args()
    try:
        title, pause, wait = (read_image(private(path)) for path in (args.title, args.pause, args.wait))
        report = compare(args.root, opening_pair.References(title, pause), Preroll(title, wait))
    except (OSError, ValueError, RuntimeError) as exc:
        report = dict(status="ENVIRONMENT_BLOCKED", first=modal_pair.reason(exc))
    print(json.dumps(report, allow_nan=False))
    return {"PASS": 0, "FAIL": 1}.get(report["status"], 2)


if __name__ == "__main__":
    raise SystemExit(main())
