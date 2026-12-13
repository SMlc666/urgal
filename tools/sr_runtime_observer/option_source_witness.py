#!/usr/bin/env python3
"""Observe the source button at the sampled onset of a private Config wipe."""
import argparse
import hashlib
import json
from pathlib import Path

from PIL import Image, ImageChops

from option_pair import private, read_image

ROI = (565, 423, 634, 451)
MAX_GAP = 75
MIN_DISTINGUISHERS = 128
BROAD_PIXELS = 2000


class Blocked(ValueError):
    pass


def need(condition, reason):
    if not condition:
        raise Blocked(reason)


def number(value):
    # Finite bounded milliseconds; bool is not an input clock.
    return type(value) in (int, float) and -10000 <= value <= 10000


def fixed_ints(actual, expected):
    return (type(actual) is list and actual == expected
            and all(type(value) is int for value in actual))


def parse(doc):
    need(type(doc) is dict, "bad_manifest")
    need(type(doc.get("hover")) is int and doc["hover"] == 0
         and fixed_ints(doc.get("before"), [1, 2, 3]), "bad_control_indices")
    bracket = doc.get("release_command_ms")
    need(type(bracket) is list and len(bracket) == 2
         and all(map(number, bracket)) and bracket[0] == 0
         and 0 < bracket[1] <= MAX_GAP, "bad_release_bracket")
    frames = doc.get("frames")
    need(type(frames) is list and 5 <= len(frames) <= 240, "bad_frame_count")
    last_end = -10001
    for i, row in enumerate(frames):
        need(type(row) is list and len(row) == 3 and row[0] == f"f{i:03d}.png"
             and all(map(number, row[1:])) and last_end <= row[1] < row[2],
             "bad_frame_interval")
        need(row[2] < 0 if i < 4 else row[1] >= bracket[1], "frame_overlaps_release")
        last_end = row[2]
    need(-frames[3][2] <= MAX_GAP and frames[4][1] - bracket[1] <= MAX_GAP,
         "release_cadence_gap")
    return frames


def broad_changed(a, b):
    r, g, blue = ImageChops.difference(a, b).split()
    diff = ImageChops.lighter(ImageChops.lighter(r, g), blue)
    diff.paste(0, ROI)
    return sum(diff.histogram()[7:])


def samples_mask(hover, pressed):
    def pixels(image):
        return list(zip(*[iter(image.crop(ROI).tobytes())] * 3))

    indices = [i for i, (a, b) in enumerate(zip(pixels(hover), pixels(pressed)))
               if max(abs(x-y) for x, y in zip(a, b)) > 12]
    need(len(indices) >= MIN_DISTINGUISHERS, "indistinct_control")
    def sample(image):
        values = pixels(image)
        return tuple(values[i] for i in indices)

    return len(indices), sample


def evaluate(doc, reader):
    frames = parse(doc)
    controls = [reader(row[0]) for row in frames[:4]]
    hold = controls[-1]
    distinguishers, sample = samples_mask(controls[0], hold)
    hover, pressed = sample(controls[0]), sample(hold)
    need(all(sample(im) == pressed for im in controls[1:]), "unstable_pressed_control")
    need(all(broad_changed(im, hold) <= BROAD_PIXELS for im in controls[:-1]),
         "unstable_control_background")
    previous_hover = None
    for i, (name, start, stop) in enumerate(frames[4:], 4):
        need(start - frames[i - 1][2] <= MAX_GAP and stop - start <= MAX_GAP,
             "onset_cadence_gap")
        frame = reader(name)
        changed = broad_changed(frame, hold)
        current = sample(frame)
        if changed > BROAD_PIXELS:
            need(previous_hover is not None, "no_post_release_sample_before_onset")
            signature = hashlib.sha256()
            for im in (*controls, frame):
                signature.update(im.tobytes())
            state = "HOVER" if current == hover else "PRESSED" if current == pressed else "OTHER"
            return dict(distinguishers=distinguishers, broad_pixels=changed,
                        first_broad_index=i, preceding_matches_hover=previous_hover,
                        first_broad_state=state, witness_sha256=signature.hexdigest())
        previous_hover = current == hover
    raise Blocked("no_sampled_wipe_onset")


def unique_keys(pairs):
    result = {}
    for key, value in pairs:
        need(key not in result, "duplicate_manifest_key")
        result[key] = value
    return result


def read_capture(directory, seen):
    directory = Path(directory)
    need(not directory.is_symlink(), "aliased_capture_directory")
    directory = private(directory)

    def file(name, limit):
        path = directory / name
        need(not path.is_symlink() and path.is_file(), "invalid_capture_file")
        status = path.stat()
        identity = status.st_dev, status.st_ino
        need(0 < status.st_size <= limit and identity not in seen, "invalid_or_aliased_capture_file")
        seen.add(identity)
        return path

    manifest = json.loads(file("frames.json", 64000).read_text(encoding="utf-8"),
                          object_pairs_hook=unique_keys)
    paths = {row[0]: file(row[0], 2_000_000) for row in parse(manifest)}
    return evaluate(manifest, lambda name: read_image(paths[name]))


def compare(original, port):
    seen = set()
    try:
        native = read_capture(original, seen)
        migrated = read_capture(port, seen)
        need(native["witness_sha256"] != migrated["witness_sha256"], "identical_role_evidence")
        need(native["preceding_matches_hover"] and native["first_broad_state"] == "HOVER",
             "original_does_not_witness_hover_at_onset")
        match = migrated["preceding_matches_hover"] and migrated["first_broad_state"] == "HOVER"
        return dict(status="PASS" if match else "FAIL", original=native, port=migrated)
    except Blocked as exc:
        return dict(status="ENVIRONMENT_BLOCKED", reason=str(exc))
    except (OSError, ValueError, SyntaxError, Image.DecompressionBombError):
        return dict(status="ENVIRONMENT_BLOCKED", reason="invalid_private_capture")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--original", required=True)
    parser.add_argument("--port", required=True)
    args = parser.parse_args()
    result = compare(args.original, args.port)
    print(json.dumps(result, sort_keys=True))
    return {"PASS": 0, "FAIL": 1, "ENVIRONMENT_BLOCKED": 2}[result["status"]]


if __name__ == "__main__":
    raise SystemExit(main())
