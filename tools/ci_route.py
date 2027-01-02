#!/usr/bin/env python3
"""Route the asset-free checks from one exact cumulative Git comparison."""
from __future__ import annotations

import argparse
import copy
import fnmatch
import json
import os
from pathlib import Path
import re
import subprocess


SHA = re.compile(r"[0-9a-f]{40}")
POLICY = Path(__file__).with_name("ci_route_policy.json")
RUNTIME_FLAGS = ("run_quick_guards", "run_full_regression", "run_codec_sanitizers")
CORE_LANES = ("siglus", "ethornell", "native_public", "native2")
NATIVE2_FEATURES = ("siglus_upstream", "ethornell_upstream", "flutter", "android")
# Reviewed standalone generated Flutter shell files. Unknown additions do not
# silently inherit a reduced route: explicitly classify them before skipping.
NATIVE2_FLUTTER_FILES = frozenset({
    "apps/urgal2_flutter/.gitignore",
    "apps/urgal2_flutter/build_linux.sh",
    "apps/urgal2_flutter/ci_install_linux_deps.sh",
    "apps/urgal2_flutter/ci_linux.sh",
    "apps/urgal2_flutter/lib/library.dart",
    "apps/urgal2_flutter/lib/main.dart",
    "apps/urgal2_flutter/lib/session.dart",
    "apps/urgal2_flutter/live_shell_x11.py",
    "apps/urgal2_flutter/pubspec.lock",
    "apps/urgal2_flutter/pubspec.yaml",
    "apps/urgal2_flutter/test/library_test.dart",
    "apps/urgal2_flutter/test/session_test.dart",
    "apps/urgal2_flutter/test_live_shell_x11.py",
})
# The actual Flutter Entis witness reuses these exact native-generated
# inputs. Their own native2 gate remains mandatory, and changing them must
# also replay the shell witness. Other source-only semantic files stay isolated.
NATIVE2_FLUTTER_ENTIS_WITNESS = frozenset({
    "native/runtime2/spikes/entis-window-player-x11.py",
    "native/runtime2/spikes/hy-window-player-x11.py",
    "native/runtime2/entis-adapter/tests/fixtures/native_owner_scene.hex",
    "native/runtime2/entis-adapter/tests/fixtures/native_owner_scene.rgba.hex",
})
# Exact generated Android host and separate adapter inputs. Unknown additions
# remain conservative; shared root GPU/session/manifest and Flutter lock cover
# both shells. No legacy product Android lane is selected by these exact files.
NATIVE2_ANDROID_HOST_FILES = frozenset({
    "apps/urgal2_flutter/lib/android_generated.dart",
    "apps/urgal2_flutter/android_host/test/generated_reconcile_test.dart",
    "apps/urgal2_flutter/android_host/app/src/main/kotlin/org/urgal/player/preview/native2/MainActivity.kt",
    "apps/urgal2_flutter/android_host/app/src/main/kotlin/org/urgal/player/preview/native2/NativeGeneratedBridge.kt",
    "apps/urgal2_flutter/android_host/app/src/main/kotlin/org/urgal/player/preview/native2/GeneratedNativePlugin.kt",
})
NATIVE2_ANDROID_ADAPTER_FILES = frozenset({
    "native/runtime2/android-adapter/" + name for name in (
        "Cargo.toml", "Cargo.lock", "src/lib.rs", "src/lifetime.rs", "src/direct_ethornell.rs",
        "build_android.sh", "build_generated_apk.sh", "check_generated_apk.py",
        "observe_generated_avd.py", "prepare_android_sdk.sh", "start_generated_avd.sh",
        "test_android_infra.py",
    )
})
NATIVE2_ANDROID_FILES = NATIVE2_ANDROID_HOST_FILES | NATIVE2_ANDROID_ADAPTER_FILES
NATIVE2_DIRECT_ANDROID_OWNER = frozenset({
    "native/runtime2/android-adapter/src/direct_ethornell.rs",
    "native/runtime2/tests/android_direct_ethornell.rs",
})
NATIVE2_SHARED_ETHORNELL_OWNER = "native/runtime2/src/ethornell_player.rs"
# Only the shared engine source/manifest is an Android shipping dependency;
# exact independent tests, lock and oracle driver remain desktop-only.
def android_ethornell_dependency(path: str) -> bool:
    return (path == NATIVE2_SHARED_ETHORNELL_OWNER or
            path.startswith("native/runtime2/ethornell-adapter/src/") or
            path == "native/runtime2/ethornell-adapter/Cargo.toml")
def android_entis_dependency(path: str) -> bool:
    # Native2 Android embeds the shared Entis VM and generated owner scene;
    # the independent AVD oracle reads the expected frame bytes, too.
    return (path.startswith("native/runtime2/entis-adapter/src/") or
            path in {
                "native/runtime2/entis-adapter/Cargo.toml",
                "native/runtime2/entis-adapter/tests/fixtures/native_owner_scene.hex",
                "native/runtime2/entis-adapter/tests/fixtures/native_owner_scene.rgba.hex",
            })


NATIVE2_SHARED_SHELL_FILES = frozenset({"apps/urgal2_flutter/pubspec.yaml", "apps/urgal2_flutter/pubspec.lock"})
# Exact isolated, dependency-free P4 paths; an unclassified future file
# must still select the shared upstream gates rather than guessing isolation.
NATIVE2_SEMANTICS_FILES = frozenset({
    "native/runtime2/hy/calendar.rs",
    "native/runtime2/hy/text.rs",
    "native/runtime2/hy/image.rs",
    "native/runtime2/hy/vm.rs",
    "native/runtime2/hy/source_oracle/arithmetic.gd",
    "native/runtime2/hy/source_oracle/arithmetic_profiles.py",
    "native/runtime2/hy/source_oracle/test_arithmetic_profiles.py",
    "native/runtime2/hy/source_oracle/calendar.gd",
    "native/runtime2/hy/source_oracle/calendar.rs",
    "native/runtime2/hy/source_oracle/generate_calendar.py",
    "native/runtime2/hy/source_oracle/generate_text.py",
    "native/runtime2/hy/source_oracle/text.gd",
    "native/runtime2/hy/source_oracle/text.rs",
    "native/runtime2/hy/source_oracle/generate_named.py",
    "native/runtime2/hy/source_oracle/named.gd",
    "native/runtime2/hy/source_oracle/named.rs",
    "native/runtime2/hy/source_oracle/banks.gd",
    "native/runtime2/hy/source_oracle/banks.rs",
    "native/runtime2/hy/source_oracle/generate_banks.py",
    "native/runtime2/hy/source_oracle/generate_system.py",
    "native/runtime2/hy/source_oracle/system.gd",
    "native/runtime2/hy/source_oracle/system.rs",
    "native/runtime2/hy/source_oracle/choice.gd",
    "native/runtime2/hy/source_oracle/choice.rs",
    "native/runtime2/hy/source_oracle/cross.gd",
    "native/runtime2/hy/source_oracle/cross.rs",
    "native/runtime2/hy/source_oracle/cross_text.gd",
    "native/runtime2/hy/source_oracle/cross_text.rs",
    "native/runtime2/hy/source_oracle/generate_choice.py",
    "native/runtime2/hy/source_oracle/generate_cross.py",
    "native/runtime2/hy/source_oracle/generate_cross_text.py",
    "native/runtime2/hy/source_oracle/generate_presentation.py",
    "native/runtime2/hy/source_oracle/generate_strings.py",
    "native/runtime2/hy/source_oracle/generate_timer.py",
    "native/runtime2/hy/source_oracle/presentation.gd",
    "native/runtime2/hy/source_oracle/presentation.rs",
    "native/runtime2/hy/source_oracle/strings.gd",
    "native/runtime2/hy/source_oracle/strings.rs",
    "native/runtime2/hy/source_oracle/timer.gd",
    "native/runtime2/hy/source_oracle/timer.rs",
    "native/runtime2/hy/strings.rs",
    "native/runtime2/hy/timer.rs",
    "native/runtime2/hy/source_oracle/generate_arithmetic.py",
    "native/runtime2/tests/hy_calendar.rs",
    "native/runtime2/entis-adapter/.gitignore",
    "native/runtime2/entis-adapter/Cargo.toml",
    "native/runtime2/entis-adapter/Cargo.lock",
    "native/runtime2/entis-adapter/src/lib.rs",
    "native/runtime2/entis-adapter/src/image.rs",
    "native/runtime2/entis-adapter/src/container.rs",
    "native/runtime2/entis-adapter/src/storage.rs",
    "native/runtime2/entis-adapter/src/pure_vm.rs",
    "native/runtime2/entis-adapter/tests/generated_container.rs",
    "native/runtime2/entis-adapter/tests/generated_storage.rs",
    "native/runtime2/entis-adapter/tests/generated_execution.rs",
    "native/runtime2/entis-adapter/tests/container_oracle/generate.py",
    "native/runtime2/entis-adapter/tests/container_oracle/generate_storage.py",
    "native/runtime2/entis-adapter/tests/container_oracle/generate_execution.py",
    "native/runtime2/entis-adapter/tests/container_oracle/oracle.gd",
    "native/runtime2/entis-adapter/tests/container_oracle/probe.rs",
    "native/runtime2/entis-adapter/tests/container_oracle/run.py",
    "native/runtime2/entis-adapter/tests/generated_image.rs",
    "native/runtime2/entis-adapter/tests/oracle/generate.py",
    "native/runtime2/entis-adapter/tests/oracle/oracle.gd",
    "native/runtime2/entis-adapter/tests/oracle/probe.rs",
    "native/runtime2/entis-adapter/tests/oracle/run.py",
    "native/runtime2/hy/audio.rs",
    "native/runtime2/hy/avg.rs",
    "native/runtime2/hy/flow.rs",
    "native/runtime2/hy/generated.rs",
    "native/runtime2/hy/generated_fixture/bytes.rs",
    "native/runtime2/hy/generated_fixture/choice_owner.gd",
    "native/runtime2/hy/generated_fixture/choice_owner.rs",
    "native/runtime2/hy/generated_fixture/generate.py",
    "native/runtime2/hy/mod.rs",
    "native/runtime2/hy/scene.rs",
    "native/runtime2/hy/session.rs",
    "native/runtime2/hy/source_oracle/audio.gd",
    "native/runtime2/hy/source_oracle/audio.rs",
    "native/runtime2/hy/source_oracle/avg.gd",
    "native/runtime2/hy/source_oracle/avg.rs",
    "native/runtime2/hy/source_oracle/extended.gd",
    "native/runtime2/hy/source_oracle/extended.rs",
    "native/runtime2/hy/source_oracle/flow.gd",
    "native/runtime2/hy/source_oracle/flow.rs",
    "native/runtime2/hy/source_oracle/generate_audio.py",
    "native/runtime2/hy/source_oracle/generate_avg.py",
    "native/runtime2/hy/source_oracle/generate_extended.py",
    "native/runtime2/hy/source_oracle/generate_flow.py",
    "native/runtime2/hy/source_oracle/generate_scene.py",
    "native/runtime2/hy/source_oracle/generate_session.py",
    "native/runtime2/hy/source_oracle/generate_stage.py",
    "native/runtime2/hy/source_oracle/generate_view.py",
    "native/runtime2/hy/source_oracle/generate_world.py",
    "native/runtime2/hy/source_oracle/run.sh",
    "native/runtime2/hy/source_oracle/scene.gd",
    "native/runtime2/hy/source_oracle/scene.rs",
    "native/runtime2/hy/source_oracle/session.gd",
    "native/runtime2/hy/source_oracle/session.rs",
    "native/runtime2/hy/source_oracle/stage.gd",
    "native/runtime2/hy/source_oracle/stage.rs",
    "native/runtime2/hy/source_oracle/view.gd",
    "native/runtime2/hy/source_oracle/view.rs",
    "native/runtime2/hy/source_oracle/world.gd",
    "native/runtime2/hy/source_oracle/world.rs",
    "native/runtime2/hy/stage.rs",
    "native/runtime2/hy/view.rs",
    "native/runtime2/spikes/hy-window-player-x11.py",
    "native/runtime2/spikes/hy-system-recovery-x11.py",
    "native/runtime2/spikes/test_hy_window_player_x11.py",
    "native/runtime2/tests/hy_generated.rs",
    "native/runtime2/entis-adapter/src/host_scene.rs",
    "native/runtime2/entis-adapter/tests/container_oracle/opacity_probe.gd",
    "native/runtime2/entis-adapter/tests/container_oracle/opacity_probe.rs",
    "native/runtime2/entis-adapter/tests/container_oracle/run_opacity_probe.py",
    "native/runtime2/entis-adapter/tests/fixtures/blank_alpha_fma_scene.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_alpha_fma_scene.rgba.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_alpha_inherited_scene.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_alpha_inherited_scene.rgba.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_alpha_tie_scene.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_alpha_tie_scene.rgba.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_bitmap_alpha_scene.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_bitmap_alpha_scene.rgba.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_bitmap_fill_scene.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_bitmap_fill_scene.rgba.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_child_scene.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_child_scene.rgba.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_clipped_scene.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_clipped_scene.rgba.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_scene.hex",
    "native/runtime2/entis-adapter/tests/fixtures/blank_scene.rgba.hex",
    "native/runtime2/entis-adapter/tests/fixtures/opacity_reference.rs",
    "native/runtime2/spikes/install-test-godot48.sh",
    "native/runtime2/tests/entis_blank_gpu.rs",
    "native/runtime2/tests/entis_native_owner.rs",
    "native/runtime2/spikes/entis-window-player-x11.py",
    "native/runtime2/spikes/test_entis_window_player_x11.py",
    "native/runtime2/entis-adapter/tests/fixtures/native_owner_scene.hex",
    "native/runtime2/entis-adapter/tests/fixtures/native_owner_scene.rgba.hex",
})


def glob_matches(path: str, pattern: str) -> bool:
    """Subset of Actions path globs used by the current policy: * or **."""
    parts = re.split(r"(\*\*|\*)", pattern)
    result = [{"*": "[^/]*", "**": ".*"}.get(piece, re.escape(piece)) for piece in parts]
    return re.fullmatch("".join(result), path) is not None


def matches_any(path: str, patterns: list[str]) -> bool:
    return any(glob_matches(path, pattern) for pattern in patterns)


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
    if paths is None:
        return True
    non_docs = [path for path in paths if not path.endswith(".md")]
    return bool(non_docs) and (not filters or any(matches_any(path, filters) for path in non_docs))


def group_rules(policy: dict, group: str) -> dict:
    rules = copy.deepcopy(policy[group])
    if group == "android":
        # Preview is a real lane only after its source lands. Do not claim a
        # job exists on branches without the lane definition.
        for lane, additions in policy["public"]["optional_android_consumers"].items():
            if lane in rules:
                paths = rules[lane]["pull_request"]["paths"]
                paths.extend(path for path in additions if path not in paths)
    return rules


def git_query(*args: str) -> subprocess.CompletedProcess[bytes] | None:
    try:
        return subprocess.run(["git", *args], check=False, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, timeout=30)
    except (OSError, subprocess.TimeoutExpired):
        return None


def comparison_paths(left: str, right: str, *, pull_request: bool) -> list[str] | None:
    """Unique merge-base for PRs, exact old/new tips for pushes; no rename folding."""
    if any(not isinstance(sha, str) or not SHA.fullmatch(sha) or sha == "0" * 40
           for sha in (left, right)):
        return None
    for sha in (left, right):
        found = git_query("cat-file", "-e", sha + "^{commit}")
        if found is None or found.returncode:
            return None
    if pull_request:
        merge = git_query("merge-base", "--all", left, right)
        if merge is None or merge.returncode:
            return None
        bases = merge.stdout.decode("ascii", errors="replace").splitlines()
        if len(bases) != 1 or not SHA.fullmatch(bases[0]):
            return None
        left = bases[0]
    check = git_query("diff", "--check", left, right, "--")
    if check is None:
        return None
    if check.returncode:
        raise SystemExit("Git diff --check did not pass:\n" +
                         os.fsdecode(check.stdout + check.stderr))
    process = git_query("diff", "--name-only", "--no-renames", "-z", left, right, "--")
    if process is None or process.returncode:
        print("Git comparison unavailable; all applicable asset-free checks will run.")
        return None
    return [os.fsdecode(item) for item in process.stdout.split(b"\0") if item]


def changed_paths(event_name: str, payload: dict) -> tuple[str, list[str] | None]:
    try:
        if event_name == "pull_request":
            ref = payload["pull_request"]
            base, head = ref["base"], ref["head"]
            return base["ref"], comparison_paths(base["sha"], head["sha"], pull_request=True)
        if event_name == "push":
            branch = payload["ref"].removeprefix("refs/heads/")
            return branch, comparison_paths(payload["before"], payload["after"], pull_request=False)
    except (KeyError, TypeError, AttributeError):
        # Malformed/missing event history cannot authorize a skip.
        return "main", None
    if event_name == "workflow_dispatch":
        return "", []
    raise SystemExit(f"Unsupported CI event {event_name!r}")


def runtime_scope(policy: dict, event_name: str, paths: list[str] | None,
                  manual: str) -> dict[str, bool]:
    if event_name == "workflow_dispatch":
        if manual not in ("quick-guards", "full-regression"):
            raise SystemExit(f"Unsupported workflow_dispatch regression_mode: {manual!r}")
        full = manual == "full-regression"
        return dict(zip(RUNTIME_FLAGS, (True, full, full)))
    if event_name not in ("pull_request", "push"):
        raise SystemExit(f"Unsupported Runtime CI event {event_name!r}")
    if paths is None:
        return dict.fromkeys(RUNTIME_FLAGS, True)
    non_docs = [path.removeprefix("apps/entis/") for path in paths
                if not path.endswith(".md")]
    if not non_docs:
        return dict.fromkeys(RUNTIME_FLAGS, False)
    # Preserve the old shell case semantics: * matches across slash here.
    codec = any(fnmatch.fnmatchcase(path, pattern) for path in non_docs
                for pattern in policy["public"]["runtime_codec_case_paths"])
    return dict(zip(RUNTIME_FLAGS, (True, True, codec)))


def public_plan(policy: dict, event: str, branch: str, paths: list[str] | None,
                manual: str = "full-regression", *, runtime_only_dispatch: bool = False) -> dict:
    """Exact public caller plan; no protected-original lane is reachable here."""
    android, platform = (group_rules(policy, group) for group in ("android", "platform"))
    core = policy["public"]["core_paths"]
    if set(core) != set(CORE_LANES):
        raise SystemExit("Public core lane schema is incomplete")
    # runtime2 is an independent Cargo workspace, not consumed by the
    # legacy host. Remove only its exact path from legacy dependency routing.
    # A mixed cumulative diff retains every legacy selection it had before.
    native2_paths = core["native2"]
    legacy_paths = (None if paths is None else
                    [path for path in paths if not matches_any(path, native2_paths)
                     and path not in NATIVE2_FLUTTER_FILES | NATIVE2_ANDROID_HOST_FILES])
    runtime = runtime_scope(policy, event, legacy_paths, manual)
    runtime_only = event == "workflow_dispatch" and runtime_only_dispatch
    full = paths is None or (event == "workflow_dispatch" and manual == "full-regression"
                             and not runtime_only)
    non_docs = [path for path in (paths or []) if not path.endswith(".md")]
    if event != "workflow_dispatch" and non_docs:
        controls = policy["public"]["control_plane_paths"]
        # Until every consumer is explicitly mapped, new/unclassified source
        # takes the full public set rather than guessing it can be skipped.
        known = list(policy["public"]["runtime_only_paths"])
        known += [pattern for patterns in core.values() for pattern in patterns]
        known += [pattern for group in (android, platform) for rule in group.values()
                  for event_name in ("pull_request", "push")
                  for pattern in rule.get(event_name, {}).get("paths", [])]
        known_engines = ("kogado_hy", "entis_gls", "siglus", "ethornell")
        def unknown(path: str) -> bool:
            if path.startswith("engines/") and path.count("/") >= 2:
                if path.split("/")[1] not in known_engines:
                    return True
            return path not in NATIVE2_FLUTTER_FILES | NATIVE2_ANDROID_HOST_FILES and not matches_any(path, known)
        full = (full or any(matches_any(path, controls) for path in non_docs)
                or any(unknown(path) for path in non_docs))
    legacy_non_docs = [path for path in (legacy_paths or []) if not path.endswith(".md")]
    native2_only = event != "workflow_dispatch" and bool(non_docs) and not legacy_non_docs and not full
    if full:
        runtime = dict.fromkeys(RUNTIME_FLAGS, True)
    # Main pushes use the PR dependency closure as well as any existing
    # push-specific lane. A direct accepted main edit cannot miss packaging.
    def picked(rule: dict, lane: str) -> bool:
        if full:
            return True
        if event == "workflow_dispatch" or not legacy_non_docs:
            return False
        return (selects(rule, event, branch, legacy_non_docs, "", lane) or
                (event == "push" and branch == "main" and
                 selects(rule, "pull_request", branch, legacy_non_docs, "", lane)))
    native2_source = [path for path in non_docs if matches_any(path, native2_paths)]
    upstream_source = [path for path in native2_source if path not in NATIVE2_SEMANTICS_FILES | NATIVE2_ANDROID_ADAPTER_FILES | NATIVE2_DIRECT_ANDROID_OWNER]
    flutter_source = [path for path in non_docs if path in NATIVE2_FLUTTER_FILES | NATIVE2_FLUTTER_ENTIS_WITNESS]
    android_source = [path for path in non_docs
                      if path in NATIVE2_ANDROID_FILES | NATIVE2_SHARED_SHELL_FILES | NATIVE2_DIRECT_ANDROID_OWNER
                      or android_ethornell_dependency(path) or android_entis_dependency(path)]
    semantics_only = native2_only and not upstream_source and not flutter_source and not android_source
    # The desktop bundles both direct engine adapters. Exact engine-only
    # files select their own lane and the desktop consumer. Shared Ethornell
    # source also selects the generated Android consumer. Pure Android direct
    # transaction source selects its own offscreen Ethornell test gate.
    # The Siglus X11 driver also provides
    # the real window-owner test helper imported by the Ethornell driver.
    siglus_specific = {
        "native/runtime2/src/siglus.rs",
        "native/runtime2/src/siglus_time.rs",
        "native/runtime2/src/siglus_direct.rs",
        "native/runtime2/src/siglus_generated.rs",
        "native/runtime2/src/siglus_window.rs",
    }
    ethornell_specific = {
        "native/runtime2/src/ethornell_window.rs",
        NATIVE2_SHARED_ETHORNELL_OWNER,
        "native/runtime2/spikes/ethornell-window-player-x11.py",
    }
    desktop_test_shared = {
        "native/runtime2/spikes/siglus-window-player-x11.py",
        "apps/urgal2_flutter/live_shell_x11.py",
    }
    ethornell_source = [path for path in upstream_source
                         if path.startswith("native/runtime2/ethornell-adapter/")
                         or path in ethornell_specific]
    siglus_source = [path for path in upstream_source if path not in ethornell_source]
    shared_native = any(path not in siglus_specific | desktop_test_shared for path in siglus_source)
    # Root manifest/lock/entry are now consumed by both native engine windows.
    # Keep unknown/shared routing including Android conservative.
    direct_desktop = bool(siglus_source or ethornell_source)
    shared_desktop_test = any(path in desktop_test_shared for path in non_docs)
    direct_android_owner = any(path in NATIVE2_DIRECT_ANDROID_OWNER for path in non_docs)
    return {
        "version": 5,
        "scope": ("full" if full else "runtime-full" if runtime_only and manual == "full-regression"
                  else "quick" if event == "workflow_dispatch"
                  else "native2-semantics-only" if semantics_only else "native2-only" if native2_only
                  else "applicable" if non_docs else "docs"),
        "runtime": runtime,
        # An embedded native2 dependency is expensive; require its gate for
        # native2 source and conservative full routes, not unrelated legacy edits.
        "native2_features": {
            "siglus_upstream": full or (event != "workflow_dispatch" and (bool(siglus_source) or shared_desktop_test)),
            "ethornell_upstream": full or (event != "workflow_dispatch" and
                                            (bool(ethornell_source) or shared_native or shared_desktop_test or direct_android_owner)),
            "flutter": full or (event != "workflow_dispatch" and
                                (bool(flutter_source) or direct_desktop)),
            "android": full or (event != "workflow_dispatch" and
                                (bool(android_source) or shared_native)),
        },
        "android": {lane: picked(rule, lane) for lane, rule in android.items()},
        "platform": {lane: picked(rule, lane) for lane, rule in platform.items()},
        "core": {lane: full or (event != "workflow_dispatch" and
                  (bool(non_docs) if lane == "native2" else
                   any(matches_any(path, patterns) for path in legacy_non_docs)))
                 for lane, patterns in core.items()},
    }


def expected_groups(policy: dict, plan: dict) -> dict[str, bool]:
    schemas = {
        "runtime": set(RUNTIME_FLAGS), "android": set(policy["android"]),
        "platform": set(policy["platform"]), "core": set(CORE_LANES),
    }
    if (not isinstance(plan, dict) or set(plan) != {"version", "scope", "native2_features", *schemas}
            or plan.get("version") != 5
            or plan.get("scope") not in ("full", "quick", "runtime-full", "applicable", "native2-only", "native2-semantics-only", "docs")):
        raise ValueError("Unknown CI route plan")
    features = plan.get("native2_features")
    if (not isinstance(features, dict) or set(features) != set(NATIVE2_FEATURES) or
            any(type(v) is not bool for v in features.values())):
        raise ValueError("Incomplete or malformed native2 feature route flags")
    for group, lanes in schemas.items():
        flags = plan.get(group)
        if not isinstance(flags, dict) or set(flags) != lanes or any(type(v) is not bool for v in flags.values()):
            raise ValueError(f"Incomplete or malformed {group} route flags")
    if plan["runtime"]["run_full_regression"] and not plan["runtime"]["run_quick_guards"]:
        raise ValueError("Full runtime must include quick guards")
    if plan["runtime"]["run_codec_sanitizers"] and not plan["runtime"]["run_full_regression"]:
        raise ValueError("Codec sanitizers must include full runtime")
    if (any(features.values()) and not plan["core"]["native2"] or
            plan["scope"] == "full" and not all(features.values()) or
            plan["scope"] == "native2-only" and not any(features.values()) or
            plan["scope"] == "native2-semantics-only" and any(features.values())):
        raise ValueError("Native2 feature scope omitted its required host gate")
    if plan["scope"] == "full" and not all(v for group in schemas for v in plan[group].values()):
        raise ValueError("Full CI plan omitted a public lane")
    if plan["scope"] == "docs" and any(v for group in schemas for v in plan[group].values()):
        raise ValueError("Documentation scope cannot contain heavy lanes")
    if plan["scope"] == "applicable" and (not plan["runtime"]["run_full_regression"] or
                                          not plan["core"]["native2"]):
        raise ValueError("Source-changing scope must include full runtime and native2")
    if plan["scope"] in ("native2-only", "native2-semantics-only") and (
            not plan["core"]["native2"] or
            any(v for group in ("runtime", "android", "platform") for v in plan[group].values()) or
            any(v for lane, v in plan["core"].items() if lane != "native2")):
        raise ValueError("Independent native2 scope cannot omit native2 or include legacy lanes")
    if plan["scope"] == "quick" and (
            plan["runtime"] != dict(zip(RUNTIME_FLAGS, (True, False, False))) or
            any(v for group in ("android", "platform", "core") for v in plan[group].values())):
        raise ValueError("Quick scope cannot satisfy a full lane")
    if plan["scope"] == "runtime-full" and (
            not all(plan["runtime"].values()) or
            any(v for group in ("android", "platform", "core") for v in plan[group].values())):
        raise ValueError("Runtime-only dispatch cannot satisfy a public lane")
    return {**{group: any(plan[group].values()) for group in ("runtime", "android", "platform")},
            **plan["core"], **{f"native2_{name}": enabled for name, enabled in features.items()}}


def admit_runtime_phase(policy: dict, plan: dict, flag: str, selected: str) -> None:
    """Validate the emitted typed plan before a heavy runtime worker uses tools."""
    groups = expected_groups(policy, plan)
    if (flag not in ("run_full_regression", "run_codec_sanitizers") or
            selected != "true" or not groups["runtime"] or not plan["runtime"][flag]):
        raise ValueError("Unselected or malformed independent runtime phase")


def validate_group_results(policy: dict, plan: dict, results: dict) -> None:
    expected = expected_groups(policy, plan)
    if not isinstance(results, dict) or set(results) != set(expected):
        raise ValueError("CI result omitted a public group")
    failures = {group: results[group] for group, required in expected.items()
                if results[group] != ("success" if required else "skipped")}
    if failures:
        raise ValueError(f"CI groups did not meet selected scope: {failures}")


# Job-level acceptance for each reusable public group. The
# generated private-bundle control is a step of route, not a private run.
PUBLIC_JOB_LANES = {
    "android": {
        "debug-apk": ("urgal", "siglus_packaging", "ethornell_preview"),
        "entis-debug-apk": ("entis",),
        "ndk-build": ("bionic",),
        "native-run": ("bionic",),
        "lot-gdextension": ("bionic",),
    },
    "platform": {
        "hy-native": ("hypack",),
        "virtual-mixer": ("audio",),
        "synthetic-glx": ("glx",),
        "synthetic": ("win32",),
        "copyarea": ("copyarea",),
        "synthetic-input": ("wine_input",),
        "rgb565-source": ("rgb565",),
        "synthetic-pointer": ("xrecord",),
        "diagnostic": ("directsound",),
        "canary": ("windows_desktop",),
        "endpoint": ("windows_render",),
        "codec": ("windows_entis",),
        "windows-save": ("windows_save", "windows_siglus"),
    },
    "siglus": {"siglus-rust-core": ("siglus",), "siglus-wgpu-godot-diff": ("siglus",)},
    "ethornell": {"embedded-core": ("ethornell",), "existing-gpu-host": ("ethornell",),
                  "android-core": ("ethornell",)},
    "native_public": {"cache_canary_seed": ("native_public",), "contract": ("native_public",)},
}


def selected_jobs(policy: dict, plan: dict, group: str) -> dict[str, bool]:
    expected_groups(policy, plan)
    lanes = {group: plan["core"][group]} if group in CORE_LANES else plan[group]
    jobs = PUBLIC_JOB_LANES[group]
    covered = {lane for members in jobs.values() for lane in members}
    if group == "platform":
        covered.add("private_bundle")
    if covered != set(lanes):
        raise ValueError(f"Reusable {group} lane schema differs from its actual jobs")
    # Siglus validates the exact caller plan inside each worker and again at
    # its strict result. It has no standalone route job or synthetic result.
    expected = {} if group == "siglus" else {"route": True}
    expected.update({job: any(lanes[lane] for lane in members) for job, members in jobs.items()})
    return expected


def validate_job_results(policy: dict, plan: dict, group: str, results: dict) -> None:
    expected = selected_jobs(policy, plan, group)
    if not isinstance(results, dict) or set(results) != set(expected):
        raise ValueError(f"Reusable {group} result omitted an expected job")
    failures = {job: results[job] for job, enabled in expected.items()
                if results[job] != ("success" if enabled else "skipped")}
    if failures:
        raise ValueError(f"Reusable {group} jobs did not meet selected scope: {failures}")


def apk_modes(lanes: dict[str, bool], *, reusable: bool) -> list[str]:
    # Standalone workflows retain the historical single debug APK choice.
    # Unified full acceptance builds each selected package independently.
    modes = [name for name in ("urgal", "siglus_packaging", "ethornell_preview") if lanes[name]]
    return modes if reusable else modes[-1:]


def write_outputs(outputs: dict[str, bool | str]) -> None:
    lines = [f"{name}={str(value).lower() if type(value) is bool else value}"
             for name, value in outputs.items()]
    print("\n".join(lines))
    if os.environ.get("GITHUB_OUTPUT"):
        with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
            print(*lines, sep="\n", file=output)



def admit_caller(plan: dict, env: dict[str, str]) -> None:
    """Admit only reviewed, asset-free routes; preserve the manual pilot boundary."""
    event = env.get("GITHUB_EVENT_NAME")
    ref = env.get("GITHUB_REF", "")
    if env.get("GITHUB_REPOSITORY") != "SMlc666/urgal":
        raise ValueError("Reusable public route requires canonical repository")
    if event == "workflow_dispatch":
        owner = env.get("GITHUB_REPOSITORY_OWNER", "").casefold()
        if (ref != "refs/heads/main" or owner != "smlc666" or
                env.get("GITHUB_ACTOR", "").casefold() != owner or
                env.get("GITHUB_TRIGGERING_ACTOR", "").casefold() != owner or
                plan["scope"] != "full"):
            raise ValueError("Full reusable dispatch requires the repository owner on main")
    elif not ((event == "push" and ref == "refs/heads/main") or
              (event == "pull_request" and re.fullmatch(r"refs/pull/[1-9][0-9]*/merge", ref))):
        raise ValueError("Reusable public route requires PR or main push")
    elif plan["scope"] not in ("full", "applicable", "native2-only", "native2-semantics-only"):
        raise ValueError("Automatic callable group requires selected public scope")

def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("group", choices=("android", "platform", "runtime", "all", "verify", "emit", "verify-jobs"))
    parser.add_argument("--lane-group", choices=tuple(PUBLIC_JOB_LANES))
    parser.add_argument("--require-full", action="store_true")
    parser.add_argument("--require-any-lane")
    parser.add_argument("--admit-caller", action="store_true")
    parser.add_argument("--emit-caller", action="store_true")
    parser.add_argument("--runtime-only-dispatch", action="store_true")
    args = parser.parse_args()
    policy = json.loads(POLICY.read_text(encoding="utf-8"))
    if args.group in ("emit", "verify-jobs"):
        if args.lane_group is None:
            parser.error("--lane-group is required")
        plan = json.loads(os.environ["CI_SCOPE_JSON"])
        selected_jobs(policy, plan, args.lane_group)
        if args.admit_caller:
            admit_caller(plan, os.environ)
            if not expected_groups(policy, plan)[args.lane_group]:
                raise ValueError("Unselected public group must not be called")
        if args.require_any_lane is not None:
            lanes = args.require_any_lane.split(",")
            if args.lane_group != "platform" or not args.admit_caller or not all(lane in plan["platform"] for lane in lanes) or len(lanes) != len(set(lanes)) or not any(plan["platform"][lane] for lane in lanes):
                raise ValueError("Selected Platform worker does not match typed plan")
        if args.require_full and plan["scope"] != "full":
            raise ValueError("Manual reusable pilot requires full public scope")
        if args.group == "verify-jobs":
            results = json.loads(os.environ["CI_JOB_RESULTS_JSON"])
            validate_job_results(policy, plan, args.lane_group, results)
            print(f"Every selected {args.lane_group} job passed.")
        else:
            picked = ({args.lane_group: plan["core"][args.lane_group]}
                      if args.lane_group in CORE_LANES else dict(plan[args.lane_group]))
            if args.lane_group == "android":
                picked["apk_matrix"] = json.dumps(apk_modes(picked, reusable=True) or ["urgal"])
            write_outputs(picked)
        return
    if args.group == "verify":
        validate_group_results(policy, json.loads(os.environ["CI_SCOPE_JSON"]),
                               json.loads(os.environ["CI_GROUP_RESULTS_JSON"]))
        print("All selected public CI groups passed.")
        return
    if args.group == "runtime":
        # Compatibility entrypoint for the existing shell runner and its
        # exact synthetic Git scope tests. Same comparison/route authority.
        event = os.environ["EVENT_NAME"]
        manual = os.environ.get("REGRESSION_MODE") or "full-regression"
        paths = None
        if event == "pull_request":
            paths = comparison_paths(os.environ.get("PR_BASE_SHA", ""), os.environ.get("PR_HEAD_SHA", ""),
                                     pull_request=True)
        elif event == "push":
            paths = comparison_paths(os.environ.get("PUSH_BEFORE_SHA", ""), os.environ.get("PUSH_AFTER_SHA", ""),
                                     pull_request=False)
        write_outputs(runtime_scope(policy, event, paths, manual))
        return
    event_name = os.environ["GITHUB_EVENT_NAME"]
    payload = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text(encoding="utf-8"))
    branch, paths = changed_paths(event_name, payload)
    if args.group == "all":
        plan = public_plan(policy, event_name, branch, paths,
                           os.environ.get("REGRESSION_MODE") or "full-regression",
                           runtime_only_dispatch=args.runtime_only_dispatch)
        groups = expected_groups(policy, plan)
        outputs = {"scope_json": json.dumps(plan, separators=(",", ":"), sort_keys=True)}
        if args.emit_caller:
            outputs.update(plan["runtime"])
            outputs.update({f"run_{group}_group": enabled for group, enabled in groups.items()})

        write_outputs(outputs)
        return
    rules = group_rules(policy, args.group)
    manual = os.environ.get("CI_LANE", "")
    if event_name == "workflow_dispatch" and (manual not in rules or not rules[manual].get(event_name)):
        raise SystemExit(f"No manual lane named {manual!r} in {args.group}")
    picked = {lane: selects(rule, event_name, branch, paths, manual, lane)
              for lane, rule in rules.items()}
    write_outputs(picked)
    if args.group == "android":
        write_outputs({"apk_matrix": json.dumps(apk_modes(picked, reusable=False) or ["urgal"])})
    for lane, enabled in picked.items():
        if enabled:
            print(f"Selected {args.group}/{lane}")


if __name__ == "__main__":
    main()
