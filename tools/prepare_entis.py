#!/usr/bin/env python3
"""Stage the canonical Urgal plugin into Entis's separate Godot resource root."""
import argparse
import hashlib
import json
import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "addons/urgal_core"
TARGET = ROOT / "apps/entis/godot_port/addons/urgal_core"
MARKER = ".urgal-generated.json"


def require_local(path):
    for component in (path, *path.parents):
        if component == ROOT:
            return
        if component.is_symlink():
            raise ValueError(f"Refusing symlink: {component}")
    raise ValueError(f"Outside repository: {path}")


def inventory(directory):
    result = {}
    for path in sorted(directory.rglob("*")):
        if path.is_symlink():
            raise ValueError(f"Refusing symlink: {path}")
        if path.is_dir():
            continue
        if not path.is_file():
            raise ValueError(f"Unexpected file type: {path}")
        if path.suffix in (".uid", ".import") or path == directory / MARKER:
            continue  # Editor sidecars are local to each project.
        key = path.relative_to(directory).as_posix()
        result[key] = hashlib.sha256(path.read_bytes()).hexdigest()
    return result


def stage(check):
    for directory in (SOURCE, TARGET):
        require_local(directory)
    if not (TARGET.parents[1] / "project.godot").is_file():
        raise ValueError("Entis project not found")
    if not (SOURCE / "plugin.cfg").is_file():
        raise ValueError("Canonical Urgal Core not found")
    expected = inventory(SOURCE)
    if TARGET.exists():
        actual = inventory(TARGET)
        marker = TARGET / MARKER
        if not marker.is_file():
            raise ValueError(f"Not a generated directory; move aside first: {TARGET}")
        previous = json.loads(marker.read_text(encoding="utf-8"))
        if actual == expected == previous:
            print("Entis Urgal Core is current")
            return
        if any(previous.get(key) != value for key, value in actual.items()):
            raise ValueError(f"Local edits in {TARGET}; move aside before regenerating")
    if check:
        raise ValueError("Entis plugin missing or stale; run python3 tools/prepare_entis.py")

    TARGET.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=TARGET.parent, prefix=".urgal-stage-") as tmp:
        staged = Path(tmp) / "new"
        for name in expected:
            output = staged / name
            output.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(SOURCE / name, output)
        if inventory(staged) != expected:
            raise ValueError("Core changed during preparation; retry")
        (staged / MARKER).write_text(json.dumps(expected, sort_keys=True) + "\n", encoding="utf-8")
        old = Path(tmp) / "old"
        if TARGET.exists():
            TARGET.rename(old)
        try:
            staged.rename(TARGET)
        except OSError:
            if old.exists():
                old.rename(TARGET)
            raise
    print(f"Staged {len(expected)} Urgal Core files for Entis")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="verify without writing")
    try:
        stage(parser.parse_args().check)
    except (OSError, ValueError) as exc:
        sys.exit(str(exc))
