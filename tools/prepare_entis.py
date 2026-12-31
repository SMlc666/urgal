#!/usr/bin/env python3
"""Stage shared Core dependencies and the CP932 table needed by standalone Entis."""
import argparse
from contextlib import contextmanager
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
STANDALONE_CORE = (
    "audio/urgal_pcm_generator_sink.gd",
    "input/urgal_win32_keys.gd",
    "platform/android_safe_area.gd",
    "platform/android_tree_grant.gd",
    "platform/android_java_value.gd",
    "save/save_sandbox.gd",
    "vfs/urgal_resource_path.gd",
)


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
    pages = ROOT / "assets/codepages"
    require_local(pages)
    if set(inventory(pages)) != {"cp932.tbl"}:
        raise ValueError("Expected only cp932.tbl in assets/codepages")
    # Keep the previous plugin until the independent table has also committed.
    with tempfile.TemporaryDirectory(dir=ROOT, prefix=".shared-platform-") as tmp:
        subset = Path(tmp)
        for name in STANDALONE_CORE:
            source = SOURCE / name
            require_local(source)
            destination = subset / name
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, destination)
        with staged_tree(subset, TARGET, check, "Entis shared Core files", "prepare_entis.py"):
            stage_tree(pages, TARGET.parents[1] / "assets/codepages", check, "Entis CP932", "prepare_entis.py")


def stage_tree(source, target, check, label, command):
    with staged_tree(source, target, check, label, command):
        pass


@contextmanager
def staged_tree(source, target, check, label, command):
    require_local(source)
    require_local(target)
    expected = inventory(source)
    if target.exists():
        actual = inventory(target)
        marker = target / MARKER
        if not marker.is_file():
            raise ValueError(f"Not a generated directory; move aside first: {target}")
        previous = json.loads(marker.read_text(encoding="utf-8"))
        if actual == expected == previous:
            print(f"{label} is current")
            yield
            return
        if any(previous.get(key) != value for key, value in actual.items()):
            raise ValueError(f"Local edits in {target}; move aside before regenerating")
    if check:
        raise ValueError(f"{label} missing or stale; run python3 tools/{command}")

    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=target.parent, prefix=".urgal-stage-") as tmp:
        staged = Path(tmp) / "new"
        for name in expected:
            output = staged / name
            output.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source / name, output)
        if inventory(staged) != expected:
            raise ValueError("Source changed during preparation; retry")
        (staged / MARKER).write_text(json.dumps(expected, sort_keys=True) + "\n", encoding="utf-8")
        old = Path(tmp) / "old"
        if target.exists():
            target.rename(old)
        try:
            staged.rename(target)
            yield
        except BaseException:
            if target.exists() and not staged.exists():
                target.rename(staged)
            if old.exists():
                old.rename(target)
            raise
    print(f"Staged {len(expected)} files for {label}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--check", action="store_true", help="verify without writing")
    modes.add_argument("--archive-inputs", action="store_true",
                       help="list Git archive paths for a clean standalone test checkout")
    options = parser.parse_args()
    if options.archive_inputs:
        # Outside the live checkout, the same preparation command still owns
        # copying the shared dependencies and the independent table.
        print("apps/entis/godot_port", "tools/prepare_entis.py", "assets/codepages/cp932.tbl",
              *(f"addons/urgal_core/{name}" for name in STANDALONE_CORE), sep="\n")
        return
    stage(options.check)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as exc:
        sys.exit(str(exc))
