#!/usr/bin/env python3
"""Require reviewed CI entry points, neutral core scripts, and pinned actions."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys
import tomllib


CORE = {"asset-free-runtime.yml", "platform-probes.yml", "siglus-core-ci.yml", "ethornell-core-ci.yml", "urgal-android-apk.yml", "native-public-contract.yml"}
APPROVED_ORIGINAL = {
    "manual-opening-draft.yml", "native-runtime-profile.yml",
    "seed-opening-original-cache.yml", "windows-original-opening.yml",
    "verify-private-asset-release.yml",
}
# Only the reviewed same-repository, same-revision calls are allowed.
LOCAL_CALLS = {
    "asset-free-runtime.yml": {
        "./.github/workflows/urgal-android-apk.yml",
        "./.github/workflows/platform-probes.yml",
        "./.github/workflows/siglus-core-ci.yml",
        "./.github/workflows/ethornell-core-ci.yml",
        "./.github/workflows/native-public-contract.yml",
    },
}
BUDGETS = {
    # Allow the reviewed host lifecycle and explicit no-authored-form guards,
    # but do not use that exception to add persistent player state.
    "engines/kogado_hy/main_player.gd": 2578,
    "apps/entis/godot_port/scripts/adv_player.gd": 5292,
    "apps/entis/godot_port/scripts/csx_host.gd": 7302,
    "apps/entis/godot_port/scripts/csx_vm.gd": 3509,
}
ACTION = re.compile(r"^\s*(?:-\s+)?uses:\s*(\S+)", re.MULTILINE)
PERMISSIONS = re.compile(r"^permissions:[ \t]*\n((?:[ \t][^\n]*\n|\n)*)", re.MULTILINE)
FULL_PIN = re.compile(r"[a-zA-Z0-9._/-]+@[0-9a-f]{40}")
ENGINE = re.compile(r"siglus|kogado|entis|symphonic|yosuga|ethornell|buriko", re.I)


def workflow_errors(root: Path) -> tuple[list[str], int]:
    workflows = {
        path.name: path for path in (root / ".github/workflows").iterdir()
        if path.is_file() and path.suffix in (".yml", ".yaml")
    }
    expected = CORE | APPROVED_ORIGINAL
    errors = [
        *(f"unreviewed standalone workflow: {p}" for p in sorted(workflows.keys() - expected)),
        *(f"documented workflow missing: {p}" for p in sorted(expected - workflows.keys())),
    ]
    pins = 0
    for name, path in sorted(workflows.items()):
        source = path.read_text(encoding="utf-8")
        scope = PERMISSIONS.search(source)
        defaults = [line.split("#", 1)[0].strip() for line in scope[1].splitlines()] if scope else []
        if [rule for rule in defaults if rule] != ["contents: read"]:
            errors.append(f"{name}: expected top-level contents: read")
        if re.search(r"^\s*pull_request_target\s*:", source, re.MULTILINE):
            errors.append(f"{name}: pull_request_target is not used for runtime jobs")
        if (name in (CORE | {"native-runtime-profile.yml"}) - {"asset-free-runtime.yml"}
                and re.search(r"^  (pull_request|push):", source, re.MULTILINE)):
            errors.append(f"{name}: automatic public checks belong to Runtime CI only")
        for ref in ACTION.findall(source):
            if ref in LOCAL_CALLS.get(name, set()):
                continue
            if not FULL_PIN.fullmatch(ref):
                errors.append(f"{name}: unpinned external action {ref}")
            else:
                pins += 1
        if name in CORE and (re.search(r"\bsecrets\.", source) or re.search(r"^\s*secrets\s*:", source, re.MULTILINE)):
            errors.append(f"{name}: original-resource secret referenced in a core CI workflow")
    return errors, pins


def source_errors(root: Path) -> list[str]:
    errors: list[str] = []
    for part in ("addons/urgal_core", "core/launcher"):
        for path in sorted((root / part).rglob("*.gd")):
            for n, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                hit = ENGINE.search(line)
                if hit:
                    errors.append(f"{path.relative_to(root)}:{n}: engine/game-specific identifier {hit[0]}")
    for rel, limit in BUDGETS.items():
        count = len((root / rel).read_bytes().splitlines())
        if count > limit:
            errors.append(f"{rel}: keep the {limit}-line maximum; extract state/behavior instead ({count} lines)")
    player = root / "engines/kogado_hy/main_player.gd"
    declarations = re.findall(r"^(?:@onready\s+)?var\s+", player.read_text(encoding="utf-8"), re.MULTILINE)
    if len(declarations) > 129:
        errors.append("Hy MainPlayer: move additional persistent state into its owning controller")
    src = root / "native/cores/siglus/src"
    lib = src / "lib.rs"
    require_named = {"fixture", "synthetic_psb"}
    gate = re.compile(r'#\[cfg\(any\(test,\s*feature\s*=\s*"test-fixtures"\)\)\]')
    declaration = re.compile(
        r"(?m)^[ \t]*(?:pub(?:\([^)]*\))?\s+)?mod\s+(fixture\w*|synthetic_\w*)\s*[;{]"
    )
    any_test_audio = re.compile(r'"[^"\r\n]*_test\.wav"|se_click\.wav')
    for path in sorted(src.rglob("*.rs")):
        if path.relative_to(src).parts[0] == "bin" or path.stem in require_named:
            continue
        code = path.read_text(encoding="utf-8")
        gated = set()
        for match in declaration.finditer(code):
            # Require a simple direct cfg. More complex feature combinations
            # must be reviewed explicitly instead of guessed by a regex.
            preceding = code[:match.start()].rstrip().rsplit("\n", 1)[-1].strip()
            if gate.fullmatch(preceding) or preceding == "#[cfg(test)]":
                gated.add(match[1])
            else:
                errors.append(f"Rust {match[1]}: require explicit test/fixture gating")
        if path == lib:
            for module in require_named.difference(gated):
                errors.append(f"Rust {module}: missing expected fixture gate")
        if any_test_audio.search(code):
            errors.append(f"{path.relative_to(root)}: keep test audio filenames outside the production core")
    return errors


def new_tool_errors(root: Path, base: str) -> list[str]:
    if not re.fullmatch(r"[0-9a-f]{40}", base) or base == "0" * 40:
        return ["tool admission requires an exact comparison base"]
    receipt = subprocess.run(
        ["git", "diff", "--name-only", "--diff-filter=A", "--no-renames", "-z", base, "HEAD", "--", "tools/"],
        cwd=root, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30, check=False,
    )
    if receipt.returncode:
        return ["tool admission cannot verify the comparison history"]
    guide = (root / "docs/CI.md").read_text(encoding="utf-8")
    admissions = guide.partition("\n## Durable tool admissions\n")[2].split("\n## ", 1)[0]
    accepted = set(re.findall(r"^- `(tools/[^`\r\n]+)`: [^\r\n]+$", admissions, re.MULTILINE))
    # Include nonstandard script extensions and no-extension leaf tools.
    # Documentation and editor UID metadata do not introduce runnable tools.
    additions = (os.fsdecode(p) for p in receipt.stdout.split(b"\0") if p)
    return [
        f"{path}: temporary tools do not belong in the tree; document a durable entry under CI tool admissions"
        for path in additions if Path(path).suffix.lower() not in {".md", ".rst", ".uid"} and path not in accepted
    ]


# The native workspaces are built independently, including their optional
# engine adapters. Cargo.lock exposes transitive packages under their real names.
NATIVE_RUNTIME_LOCKS = (
    "native/runtime2/Cargo.lock",
    "native/runtime2/android-adapter/Cargo.lock",
    "native/runtime2/entis-adapter/Cargo.lock",
    "native/runtime2/ethornell-adapter/Cargo.lock",
)
LEGACY_NATIVE_CORES = {"urgal-core-host", "urgal-siglus-core", "urgal-ethornell-core"}


def native_runtime_dependency_errors(root: Path) -> list[str]:
    errors = []
    for rel in NATIVE_RUNTIME_LOCKS:
        try:
            with (root / rel).open("rb") as lock:
                packages = tomllib.load(lock)["package"]
        except (OSError, KeyError, tomllib.TOMLDecodeError) as error:
            errors.append(f"{rel}: cannot check native runtime dependencies: {error}")
            continue
        for package in packages:
            name = package["name"]
            normalized = name.lower().replace("_", "-")
            family = normalized.split("-", 1)[0]
            if family in {"godot", "gdnative", "gdext"} or normalized in LEGACY_NATIVE_CORES:
                errors.append(f"{rel}: legacy runtime dependency {name}")
    return errors


def check(root: Path, comparison_base: str | None = None) -> int:
    errors, pins = workflow_errors(root)
    errors += source_errors(root)
    errors += native_runtime_dependency_errors(root)
    if comparison_base is not None:
        errors += new_tool_errors(root, comparison_base)
    if errors:
        print("\n".join(errors), file=sys.stderr)
        return 1
    print(f"CI layout PASS: {len(CORE)} core pipelines, {len(APPROVED_ORIGINAL)} approved-original utilities, {pins} pinned action uses")
    print("Source boundaries PASS: neutral shared GDScript, bounded large files, feature-gated Rust fixture modules, independent native runtime lockfiles")
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--compare-base", help="require explicit admissions for new tracked tools")
    args = parser.parse_args()
    raise SystemExit(check(Path(__file__).resolve().parent.parent, args.compare_base))
