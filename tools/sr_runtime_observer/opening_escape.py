"""Optional first-pause X11 Escape probe; timing starts before xdotool keydown."""
import json
import re
import time

from PIL import Image, ImageChops, ImageStat

from option_pair import digest, read_image, require


def capture_escape(host, out, refs, run):
    host.check()
    before = host.grab().convert("RGB")
    require(refs.observe(before)[0] == "pause", "not_at_first_book")
    host.check()
    frames, pending = [], {}
    release = None
    start = time.monotonic_ns()
    try:
        host.command("keydown", "Escape")
        down = time.monotonic_ns() - start
        while time.monotonic_ns() - start < 1_600_000_000:
            now = time.monotonic_ns()
            im = host.grab().convert("RGB")
            ns = time.monotonic_ns() - start
            raw = im.tobytes()
            key = digest(raw)
            pending.setdefault(key, raw)
            frames.append([ns, key])
            if ns > 80_000_000 and len(frames) > 2 and release is None:
                host.command("keyup", "Escape")
                release = time.monotonic_ns() - start
            time.sleep(max(0, .009 - (time.monotonic_ns() - now) / 1e9))
    finally:
        if release is None:
            host.command("keyup", "Escape")
    host.check()
    name = digest(before.tobytes())
    pending[name] = before.tobytes()
    for key, raw in pending.items():
        with (out / ("esc-" + key + ".png")).open("xb") as f:
            Image.frombytes("RGB", (640, 480), raw).save(f, format="PNG", compress_level=1)
    with (out / "esc.json").open("x") as f:
        json.dump(dict(run=run, before=name, down=down, release=release, frames=frames), f)


def measure_escape(base, frames):
    # Sample away from the pointer and travelling buttons. Relative luminance
    # distinguishes an actual shade from a row arriving over a still scene.
    margin = (570, 80, 630, 390)
    first = shade = settled = None
    before_first = before_settled = 0.0
    previous_ms = 0.0
    motion_samples = []
    last_motion_signature = None
    last_image = None
    motion_band = (0, 100, 470, 380)
    end = frames[-1][1]

    def lum(im):
        return ImageStat.Stat(im.crop(margin)).mean[0]

    def mae(im, ref, box):
        return ImageStat.Stat(ImageChops.difference(im.crop(box), ref.crop(box))).mean[0]

    require(lum(base) > 10, "flat_background")
    for ns, im in frames:
        ms = round(ns / 1e6, 1)
        if im is last_image:
            previous_ms = ms
            continue
        last_image = im
        ratio = lum(im) / lum(base)
        pred = base.point(lambda x: int(x * ratio))
        if first is None and mae(im, pred, (0, 100, 370, 124)) > 3:
            first = ms
            before_first = previous_ms
        if first is not None and settled is None:
            signature = im.crop(motion_band).tobytes()
            if signature != last_motion_signature:
                motion_samples.append(ms)
                last_motion_signature = signature
        if shade is None and abs(ratio - 1) > .08:
            shade = ms
        if settled is None and all(mae(im, end, b) < 1 for b in
                                   [(190, 100, 370, 124), (270, 356, 450, 380)]) and \
                mae(im, pred, (270, 356, 450, 380)) > 5:
            settled = ms
            before_settled = previous_ms
        previous_ms = ms
    require(first is not None and settled is not None and first < settled, "missing_slide")
    changes = [round(b - a, 1) for a, b in zip(motion_samples, motion_samples[1:])]
    return dict(first_row_ms=first, shade_ms=shade, first_and_last_in_place_ms=settled,
                first_row_sample_bounds_ms=[before_first, first],
                final_rows_sample_bounds_ms=[before_settled, settled],
                observed_slide_changes=len(motion_samples),
                observed_longest_change_gap_ms=max(changes, default=None),
                background_ratio=round(lum(end) / lum(base), 4),
                background_mae=round(mae(end, base, margin), 4), samples=len(frames))


def inspect_escape(path, refs, run):
    file = path / "esc.json"
    require(not file.is_symlink() and file.stat().st_size <= 32768, "escape_manifest")
    data = json.loads(file.read_bytes())
    require(data["run"] == run and type(data["down"]) is int and type(data["release"]) is int
            and 0 < data["down"] < data["release"] < 500_000_000, "escape_input")

    def load(name):
        require(re.fullmatch("[0-9a-f]{64}", name), "escape_key")
        image = read_image(path / ("esc-" + name + ".png"))
        require(digest(image.tobytes()) == name, "escape_changed")
        return image

    before = load(data["before"])
    require(refs.observe(before)[0] == "pause", "escape_not_at_pause")
    rows = data["frames"]
    require(isinstance(rows, list) and 10 <= len(rows) <= 200, "escape_frames")
    images, frames = {}, []
    prev = data["down"]
    gap = prev
    for ns, name in rows:
        require(type(ns) is int and prev < ns <= 2_000_000_000, "escape_clock")
        gap = max(gap, ns - prev)
        prev = ns
        if name not in images:
            images[name] = load(name).convert("L")
        frames.append((ns, images[name]))
    require(gap <= 150_000_000 and prev >= 1_500_000_000, "escape_sparse")
    return dict(measure_escape(before.convert("L"), frames), keydown_ms=round(data["down"] / 1e6, 1),
                max_gap_ms=round(gap / 1e6, 1))
