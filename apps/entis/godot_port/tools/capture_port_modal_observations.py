#!/usr/bin/env python3
"""Normalize the non-pixel subset of a successful --story-only modal smoke."""
import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

from compare_runtime_observations import BYTE_LIMIT, reject_duplicate_keys

MARKERS = (
    ("voice_parent_blocked", "popup_open", "item_interactive", "parent_bgm_enabled"),
    ("voice_parent_blocked", "popup_open", "slider_editable", "parent_slider_enabled"),
    ("escape_to_config", "first_cancel", "item_interactive", "parent_bgm_enabled"),
    ("escape_to_config", "first_cancel", "slider_editable", "parent_slider_enabled"),
    ("escape_to_story", "second_cancel", "item_interactive", "story_config_enabled"),
)
DONE = "PASS original modal input ownership:"
MAX_LINE = 64 * 1024


def capture(lines, build, input_sha256):
    if re.fullmatch("[0-9a-f]{40}", build) is None:
        raise ValueError("port build must be an exact commit SHA")
    seen = {}
    relevant_order = list(dict.fromkeys(row[0] for row in MARKERS))
    end = 0
    last_step = 0
    for raw in lines:
        if len(raw) > MAX_LINE:
            raise ValueError("oversized log line")
        if raw.startswith(DONE):
            end += 1
        elif raw.startswith(("FAIL ", "SCRIPT ERROR")):
            raise ValueError("smoke reported a failure")
        elif raw.startswith("UI_AUDIT "):
            if end:
                raise ValueError("observations occur after the end marker")
            record = json.loads(raw.removeprefix("UI_AUDIT "), object_pairs_hook=reject_duplicate_keys)
            if not isinstance(record, dict) or record.get("schema") != 1 or type(record.get("step")) is not int or record["step"] != last_step + 1:
                raise ValueError("audit sequence gap or wrong schema")
            last_step = record["step"]
            event = record.get("event")
            if event in relevant_order:
                if len(seen) == len(relevant_order) or event != relevant_order[len(seen)]:
                    raise ValueError(f"unexpected modal checkpoint: {event}")
                seen[event] = record
            elif event == "title_ready":
                raise ValueError("use --story-only, not a mixed Title and Story capture")
    if end != 1 or list(seen) != relevant_order:
        raise ValueError("modal capture is incomplete")
    observations = []
    for event, checkpoint, field, metric in MARKERS:
        record = seen[event]
        value = record.get(field)
        if record.get("mode") != "story" or type(value) is not bool:
            raise ValueError(f"missing Story boolean: {checkpoint}/{metric}")
        observations.append(dict(checkpoint=checkpoint, channel="behavior", metric=metric, value=value))
    return dict(schema=1, case="story-modal-pointer-policy", engine="port", build=build,
                input_sha256=input_sha256, complete=True, observations=observations)


def bounded(path):
    with path.open("rb") as stream:
        data = stream.read(BYTE_LIMIT + 1)
    if len(data) > BYTE_LIMIT:
        raise ValueError("input exceeds 4 MiB")
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("recipe", type=Path)
    parser.add_argument("--commit", required=True)
    args = parser.parse_args()
    try:
        recipe = bounded(args.recipe)
        if not recipe.strip():
            raise ValueError("empty input recipe")
        result = capture(bounded(args.log).decode("utf-8").splitlines(), args.commit, hashlib.sha256(recipe).hexdigest())
    except (OSError, ValueError) as error:
        print(f"INCOMPLETE: {error}", file=sys.stderr)
        return 2
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
