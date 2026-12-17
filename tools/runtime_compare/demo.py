#!/usr/bin/env python3
"""Create two generated pairs under the chosen output directory; no game data."""
import argparse
import json
from pathlib import Path

from compare import load_profile

ROOT = Path(__file__).parent
HY = [
    ("scene.ready", 0, {"scene": "title"}),
    ("dialogue.waiting", 370000, {"style": "letter"}),
]
ENTIS = [
    ("scene.ready", 0, {"scene": "title"}),
    ("menu.selection", 225000, {"entry": "new_game"}),
    ("dialogue.waiting", 570000, {"can_advance": True}),
]
CASES = {"hy_sr_generated": HY, "entis_yosuga_generated": ENTIS}


def demo_rows(p, side):
    yield {"schema": 1, **p[side], "status": "ready"}
    for name, t, fields in CASES[p["id"]]:
        yield {"event": name, "t_us": t + (11000 if t and side == "right" else 0),
               "fields": dict(fields)}
    yield {"end": True}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    for name in CASES:
        with (ROOT / "profiles" / f"{name}.json").open("rb") as inp:
            profile = load_profile(inp)
        for side in ("left", "right"):
            with (args.output / f"{name}.{side}.jsonl").open("x", encoding="utf-8") as out:
                for record in demo_rows(profile, side):
                    out.write(json.dumps(record, separators=(",", ":")) + "\n")


if __name__ == "__main__":
    main()
