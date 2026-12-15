#!/usr/bin/env python3
"""Private Option input-ownership archive replay; no captures shipped."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import sys

import numpy as np
from PIL import Image

COLUMNS = ["label", "before_monotonic_ms", "after_monotonic_ms",
           "config_near", "title_near", "closer_to_config"]
PHASES = (
    "title", "!title_down", "!title_release", "open_mixed", "pointer_moved",
    "!early_return_down", "config_visible", "config_settled",
    "!early_return_release", "config_after_unowned_input",
    "!fresh_return_down", "fresh_return_down_config", "!fresh_return_release",
    "close_mixed", "title_again", "title_no_reopen",
)
SCREENS = tuple(s for s in PHASES if not s.startswith("!"))
GAP_MS = 125
DWELL_MS = {"config_settled": 500, "config_after_unowned_input": 500,
            "title_no_reopen": 1000}
ANCHOR_MAX_FRAME_MS = 70

class Blocked(Exception):
    """Evidence missing or structurally unsound."""
class Mismatch(Exception):
    """Complete observation contradicted the expected behavior."""

def require(condition, message, error=Blocked):
    if not condition:
        raise error(message)

def numeric(v):
    return type(v) is int or (type(v) is float and math.isfinite(v))


def unique_keys(items):
    result = {}
    for key, value in items:
        require(key not in result, "duplicate manifest key: " + key)
        result[key] = value
    return result

def members(doc):
    require(type(doc) is dict and doc.get("score_columns") == COLUMNS,
            "unknown archive schema")
    area = doc.get("area")
    require(type(area) is int and 50000 < area < 640*480, "invalid ROI area")
    rows = doc.get("samples")
    require(type(rows) is list and 25 <= len(rows) <= 4000,
            "absent or invalid samples")
    groups = {p.lstrip("!"): [] for p in PHASES}
    index = 0
    previous = None
    for row in rows:
        require(type(row) is list and len(row) in (3, 6), "bad sample shape")
        label = row[0]
        require(type(label) is str and label in groups, "unexpected role")
        current = PHASES[index]
        if label != current.lstrip("!"):
            require(index + 1 < len(PHASES) and groups[current.lstrip("!")]
                    and label == PHASES[index+1].lstrip("!"),
                    "missing/reordered/replayed role: " + label)
            index += 1
            current = PHASES[index]
        is_event = current.startswith("!")
        start, end = row[1:3]
        require(numeric(start) and numeric(end) and 0 <= start < end <= 60_000
                and end-start <= ANCHOR_MAX_FRAME_MS,
                "invalid monotonic interval: " + label)
        if previous is not None:
            gap = start-previous[2]
            require(0 <= gap <= GAP_MS or label == "title_release",
                    "clipped/out-of-order sample intervals")
            # Title is deliberately held for about 110 ms before release.
            if label == "title_release":
                require(0 < gap <= 250, "invalid Title release bracket")
        if is_event:
            require(len(row) == 3 and not groups[label], "duplicate/bad input")
        else:
            require(len(row) == 6 and all(numeric(v) and 0 <= v <= 1 for v in row[3:]),
                    "nonfinite or out-of-range frame score")
            if label in ("pointer_moved", "fresh_return_down_config"):
                require(not groups[label], "duplicate positional anchor")
        groups[label].append(row)
        previous = row
    require(index == len(PHASES)-1, "clipped terminal evidence")
    for label, min_ms in DWELL_MS.items():
        dwell = groups[label]
        require(len(dwell) >= 5 and dwell[-1][1]-dwell[0][2] >= min_ms,
                "clipped "+label+" dwell")
    return area, groups

def title(row):
    return row[4] > .91 and row[5] < .05

def config(row):
    return row[3] > .91 and row[5] > .95

def mixed(row, lo=.20, hi=.80):
    return lo <= row[5] <= hi and row[3] > .08 and row[4] > .08

def assess(groups):
    first = lambda key: groups[key][0]
    last = lambda key: groups[key][-1]
    require(title(last("title")), "start is not stable Title")
    require(mixed(last("open_mixed"), hi=.60), "missing opening wipe bracket")
    require(mixed(last("pointer_moved"), hi=.75), "Return moved too late/early")
    after_down = first("config_visible")
    # This bracket is about sampled pixels, not the tick at which native
    # dispatch becomes ready. If the capture cannot bracket it, rerun privately.
    require(mixed(after_down, lo=.12, hi=.88),
            "early Return down not visually bracketed before stable Config")
    checks = (
        (config(last("config_visible")), "Config did not become visible"),
        (not any(map(title,groups["config_visible"])),
         "Title returned while the early press was held"),
        (all(map(config,groups["config_settled"])),
         "Config changed while the early press was held"),
        (all(map(config,groups["config_after_unowned_input"])),
         "stale release changed Config"),
        (config(last("fresh_return_down_config")), "fresh down acted before release"),
        (mixed(last("close_mixed")), "fresh release did not produce closing wipe"),
        (not any(map(title,groups["close_mixed"])), "close mixed role after Title"),
        (not any(map(config,groups["title_again"])), "Config returned during close"),
        (title(last("title_again")), "fresh release never reached Title"),
        (all(map(title,groups["title_no_reopen"])), "Title reopened during the follow-up dwell"),
    )
    for ok, reason in checks:
        require(ok, reason, Mismatch)

def read_rgb(path):
    require(path.is_file() and not path.is_symlink(), "missing/bad PNG " + path.name)
    require(path.stat().st_size <= 4*1024*1024, "oversized PNG " + path.name)
    with Image.open(path) as image:
        require(image.format == "PNG" and image.size == (640, 480),
                "expected unscaled 640x480 PNG " + path.name)
        return np.asarray(image.convert("RGB"),dtype=np.int16)

def mask_refs(title_ref, config_ref):
    require(not title_ref.samefile(config_ref), "aliased controls")
    tit,cfg = read_rgb(title_ref),read_rgb(config_ref)
    mask = np.max(np.abs(tit-cfg),axis=2)>90
    mask[:45,:]=False
    mask[385:,:]=False
    mask[285:360,:150]=False  # Ignore Title Option and cursor vicinity.
    return mask,tit[mask],cfg[mask]

def score(im, mask, tit, cfg):
    selected = im[mask]
    dt=np.max(np.abs(selected-tit),axis=1)
    dc=np.max(np.abs(selected-cfg),axis=1)
    return np.array([(dc<48).mean(),(dt<48).mean(),(dc<dt).mean()])

def replay(folder, title_ref, config_ref):
    folder = folder.resolve(strict=True)
    manifest = folder/"metrics.json"
    require(manifest.is_file() and not manifest.is_symlink()
            and manifest.stat().st_size <= 2_000_000, "missing/bad metrics archive")
    area, groups = members(json.loads(manifest.read_text(), object_pairs_hook=unique_keys))
    mask,tit,cfg = mask_refs(title_ref,config_ref)
    require(area == int(mask.sum()), "archive ROI does not match controls")
    signatures = {}
    for role in SCREENS:
        p = folder/(role+".png")
        for control in (title_ref,config_ref):
            require(not p.samefile(control), "capture is a control alias")
        im = read_rgb(p)
        signatures[role] = hashlib.sha256(im.tobytes()).hexdigest()
        expected = np.asarray(groups[role][-1][3:])
        require(np.max(np.abs(score(im,mask,tit,cfg)-expected)) <= 1/area,
                "retained frame mismatches role scores: "+role)
    # Stable endpoints and adjacent opening samples may be visually identical.
    # Opening/closing are distinguished by the anchored timeline. Cross-runtime
    # mixed-image replay is rejected in compare().
    return folder,manifest,groups,signatures

def compare(original, port):
    o,om,og,oh = original
    p,pm,pg,ph = port
    require(o != p and not om.samefile(pm), "paired manifests aliased")
    require({oh[r] for r in ("open_mixed","close_mixed")}.isdisjoint(
             {ph[r] for r in ("open_mixed","close_mixed")}),
            "paired runs replayed mixed footage")
    try:
        assess(og)
    except Mismatch as exc:
        raise Blocked("original baseline not established: "+str(exc)) from exc
    assess(pg)
    return {name: {
        "pre_down_mix": groups["pointer_moved"][-1][5],
        "post_down_mix": groups["config_visible"][0][5],
        "down_enqueue_ms": groups["early_return_down"][0][1:3],
        "stale_release_enqueue_ms": groups["early_return_release"][0][1:3],
        "fresh_release_enqueue_ms": groups["fresh_return_release"][0][1:3],
        "first_mixed_close_sample_ms": groups["close_mixed"][-1][1:3],
        "observed_dwell_ms": {role: round(groups[role][-1][1] - groups[role][0][2], 3)
                              for role in DWELL_MS},
    } for name, groups in (("original",og),("port",pg))}

def main(argv=None):
    p=argparse.ArgumentParser(description=__doc__)
    for runtime in ("original","port"):
        for suffix in ("","-title","-config"):
            p.add_argument("--"+runtime+suffix,type=Path,required=True)
    a=p.parse_args(argv)
    try:
        result = compare(replay(a.original,a.original_title,a.original_config),
                replay(a.port,a.port_title,a.port_config))
    except Mismatch as exc:
        print("MISMATCH:",exc,file=sys.stderr)
        return 1
    except (Blocked,OSError,ValueError) as exc:
        print("ENVIRONMENT_BLOCKED:",exc,file=sys.stderr)
        return 2
    print("ARCHIVE_PASS: sampled post-wipe Return input ownership (not a first-ready-tick proof)")
    print(json.dumps(result,sort_keys=True))
    return 0

if __name__=="__main__":
    sys.exit(main())
