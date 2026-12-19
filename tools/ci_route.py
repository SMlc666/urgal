#!/usr/bin/env python3
"""Select the previous asset-free checks by event/paths without sharing secrets."""
from __future__ import annotations

import argparse
import fnmatch
import json
import os
from pathlib import Path
import re
import subprocess


SHA = re.compile(r"[0-9a-f]{40}")
POLICY = Path(__file__).with_name("ci_route_policy.json")


def glob_matches(path: str, pattern: str) -> bool:
    """Subset of Actions path globs used by the current policy: * or **."""
    result = []
    parts = re.split(r"(\*\*|\*)", pattern)
    for piece in parts:
        result.append({"*": "[^/]*", "**": ".*"}.get(piece, re.escape(piece)))
    return re.fullmatch("".join(result), path) is not None


def selects(rule: dict, name: str, branch: str, paths: list[str] | None,
            manual: str, lane: str) -> bool:
    if name == "workflow_dispatch":
        return manual == lane and bool(rule.get(name))
    selector = rule.get(name)
    if selector is None:
        return False
    if selector.get("branches") and not any(
        fnmatch.fnmatchcase(branch, pattern) for pattern in selector["branches"]
    ):
        return False
    filters = selector.get("paths")
    # Missing history is not enough information to declare a check unneeded.
    return paths is None or not filters or any(
        glob_matches(path, glob) for path in paths for glob in filters
    )


def changed_paths(event_name: str, payload: dict) -> tuple[str, list[str] | None]:
    if event_name == "pull_request":
        ref = payload["pull_request"]
        base, head = ref["base"], ref["head"]
        branch, left, right = base["ref"], base["sha"], head["sha"]
        sep = "..."
    elif event_name == "push":
        branch = payload["ref"].removeprefix("refs/heads/")
        left, right = payload["before"], payload["after"]
        sep = ".."
    else:
        return "", []
    if any(not SHA.fullmatch(sha) or sha == "0" * 40 for sha in (left, right)):
        return branch, None
    process = subprocess.run(
        ["git", "diff", "--name-only", "--no-renames", "-z", left + sep + right, "--"],
        check=False, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30,
    )
    if process.returncode != 0:
        print("Git comparison unavailable; all branch-eligible asset-free checks will run.")
        return branch, None
    return branch, [os.fsdecode(item) for item in process.stdout.split(b"\0") if item]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("group", choices=("android", "platform"))
    args = parser.parse_args()
    rules = json.loads(POLICY.read_text(encoding="utf-8"))[args.group]
    event_name = os.environ["GITHUB_EVENT_NAME"]
    payload = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text(encoding="utf-8"))
    manual = os.environ.get("CI_LANE", "")
    if event_name == "workflow_dispatch" and (manual not in rules or not rules[manual].get(event_name)):
        raise SystemExit(f"No manual lane named {manual!r} in {args.group}")
    branch, paths = changed_paths(event_name, payload)
    with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
        for lane, rule in rules.items():
            picked = selects(rule, event_name, branch, paths, manual, lane)
            print(f"{lane}={'true' if picked else 'false'}", file=output)
            if picked:
                print(f"Selected {args.group}/{lane}")


if __name__ == "__main__":
    main()
