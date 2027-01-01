from __future__ import annotations

import copy
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import textwrap
import unittest
from unittest import mock

from check_ci_layout import APPROVED_ORIGINAL, BUDGETS, CORE, new_tool_errors, source_errors, workflow_errors

from ci_route import (POLICY, comparison_paths, expected_groups, glob_matches,
                      group_rules, public_plan, selects, validate_group_results)


class CiRoutes(unittest.TestCase):
    rules = json.loads(POLICY.read_text(encoding="utf-8"))

    def selected(self, group, event, branch="main", paths=(), manual=""):
        return {
            lane for lane, rule in group_rules(self.rules, group).items()
            if selects(rule, event, branch, paths, manual, lane)
        }

    def test_runtime_generated_shards_are_disjoint_and_all_required(self):
        root = POLICY.parents[1]
        script = root / "tools/run_urgal_asset_free_ci.sh"
        def listed(shard):
            return subprocess.check_output(
                ["bash", str(script), "--list-generated-suites", shard],
                text=True, cwd=root,
            ).splitlines()
        shards = [listed(f"generated-{i}") for i in range(4)]
        self.assertTrue(all(shards))
        canonical = listed("all")
        self.assertEqual(canonical, [suite for shard in shards for suite in shard])
        self.assertEqual(len(canonical), len(set(canonical)), "duplicate suite selector")
        self.assertNotEqual(subprocess.run(
            ["bash", str(script), "--list-generated-suites", "generated-4"],
            cwd=root, capture_output=True,
        ).returncode, 0)
        self.assertNotEqual(subprocess.run(
            ["bash", str(script), "/nonexistent-godot", "generated-4"],
            cwd=root, capture_output=True,
        ).returncode, 0)
        workflow = (root / ".github/workflows/asset-free-runtime.yml").read_text(encoding="utf-8")
        self.assertIn("phase: [direct, generated-0, generated-1, generated-2, generated-3]", workflow)
        self.assertIn("fail-fast: false", workflow)
        self.assertIn("needs: [scope, build-and-test-shards]", workflow)
        self.assertIn("needs: scope\n    if: needs.scope.outputs.run_full_regression == 'true'", workflow)
        self.assertIn("always() && needs.scope.result == 'success' && needs.scope.outputs.run_full_regression == 'true'", workflow)
        self.assertIn('test "$SHARDS_RESULT" = success', workflow)
        self.assertIn("BUILD_AND_TEST_RESULT: ${{ needs.build-and-test.result }}", workflow)

    def test_runtime_shards_require_complete_exact_same_run_receipts(self):
        workflow = (POLICY.parents[1] / ".github/workflows/asset-free-runtime.yml").read_text(encoding="utf-8")
        def script(name):
            marker = f"      - name: {name}\n"
            block = workflow.split(marker, 1)[1].split("\n      - name:", 1)[0]
            return textwrap.dedent(block.split("        run: |\n", 1)[1])
        gate = script("Require every runtime shard")
        verify = script("Verify all five phases completed on this exact source")
        with tempfile.TemporaryDirectory() as directory:
            env = dict(os.environ, RUNNER_TEMP=directory, GITHUB_RUN_ID="123",
                       GITHUB_SHA="a" * 40, GITHUB_RUN_ATTEMPT="2")
            def ok(code, **extra):
                return subprocess.run(["bash", "-c", code], env=dict(env, **extra),
                                      capture_output=True).returncode == 0
            for status in ("failure", "cancelled", "skipped", "success"):
                self.assertEqual(ok(gate, SHARDS_RESULT=status), status == "success")
            root = Path(directory) / "runtime-phase-receipts"
            for phase in ("direct", "generated-0", "generated-1", "generated-2", "generated-3"):
                receipt = root / f"runtime-phase-123-{phase}" / "pass"
                receipt.parent.mkdir(parents=True)
                receipt.write_text(f"123\n{'a' * 40}\n1\n{phase}\n", encoding="utf-8")
            self.assertTrue(ok(verify), "same-run prior successful attempts are reusable")
            valid = receipt.read_text(encoding="utf-8")
            receipt.unlink()
            self.assertFalse(ok(verify), "missing phase")
            for invalid in (valid.replace("a" * 40, "b" * 40),
                            valid.replace("\n1\n", "\n3\n"),
                            valid.replace("generated-3", "generated-2"),
                            valid.replace("123", "456")):
                receipt.write_text(invalid, encoding="utf-8")
                self.assertFalse(ok(verify))
            receipt.write_text(valid, encoding="utf-8")
            self.assertTrue(ok(verify))

    def test_runtime_final_result_does_not_accept_unexpected_skips(self):
        workflow = (POLICY.parents[1] / ".github/workflows/asset-free-runtime.yml").read_text(encoding="utf-8")
        block = workflow.split("      - name: Require every selected phase to pass\n", 1)[1]
        block = block.split("\n  build-and-test-shards:", 1)[0]
        check = textwrap.dedent(block.split("        run: |\n", 1)[1])
        env = dict(os.environ, SCOPE_RESULT="success", RUN_QUICK_GUARDS="false",
                   RUN_FULL_REGRESSION="false", RUN_CODEC_SANITIZERS="false",
                   QUICK_GUARDS_RESULT="skipped", FULL_REGRESSION_RESULT="skipped",
                   CODEC_SANITIZERS_RESULT="skipped", CODEC_ARM64_RESULT="skipped")
        for label, quick, full, sanitized in (
                ("docs-only", "false", "false", "false"),
                ("quick-only", "true", "false", "false"),
                ("full", "true", "true", "false"),
                ("full-policy-or-unknown", "true", "true", "true")):
            selected = dict(RUN_QUICK_GUARDS=quick, RUN_FULL_REGRESSION=full,
                            RUN_CODEC_SANITIZERS=sanitized,
                            QUICK_GUARDS_RESULT="success" if quick == "true" else "skipped",
                            FULL_REGRESSION_RESULT="success" if full == "true" else "skipped",
                            CODEC_SANITIZERS_RESULT="success" if sanitized == "true" else "skipped",
                            CODEC_ARM64_RESULT="success" if sanitized == "true" else "skipped")
            for result in ("failure", "cancelled", "skipped", "success"):
                proc = subprocess.run(["bash", "-c", check],
                    env=dict(env, **selected, BUILD_AND_TEST_RESULT=result),
                    capture_output=True)
                with self.subTest(scope=label, result=result):
                    self.assertEqual(proc.returncode == 0,
                                     result == ("success" if full == "true" else "skipped"))
        for bad in (dict(RUN_FULL_REGRESSION=""), dict(RUN_QUICK_GUARDS=""),
                    dict(RUN_CODEC_SANITIZERS="unknown"),
                    dict(RUN_FULL_REGRESSION="true", RUN_QUICK_GUARDS="false"),
                    dict(RUN_CODEC_SANITIZERS="true", RUN_FULL_REGRESSION="false"),
                    dict(SCOPE_RESULT="failure")):
            proc = subprocess.run(["bash", "-c", check],
                env=dict(env, **bad, BUILD_AND_TEST_RESULT="skipped"), capture_output=True)
            self.assertNotEqual(proc.returncode, 0, bad)

    def test_unified_scope_docs_unknown_control_manual_and_results(self):
        cases = [
            ("docs", "pull_request", ["docs/CI.md", "native/cores/siglus/README.md"], "full-regression"),
            ("docs", "push", [], "full-regression"),
            ("full", "pull_request", None, "full-regression"),
            ("full", "pull_request", ["new_unclassified_engine.dat"], "full-regression"),
            ("full", "pull_request", ["engines/new_engine/core.gd"], "full-regression"),
            ("full", "pull_request", ["tools/ci_route_policy.json"], "full-regression"),
            ("full", "push", [".github/workflows/platform-probes.yml"], "full-regression"),
            ("full", "workflow_dispatch", [], "full-regression"),
            ("quick", "workflow_dispatch", [], "quick-guards"),
        ]
        for scope, event, paths, manual in cases:
            with self.subTest(event=event, paths=paths, manual=manual):
                plan = public_plan(self.rules, event, "main", paths, manual)
                self.assertEqual(plan["scope"], scope)
                picked = expected_groups(self.rules, plan)
                self.assertEqual(sum(picked.values()), len(picked) if scope == "full" else
                                 1 if scope == "quick" else 0)
                actual = {lane: "success" if enabled else "skipped" for lane, enabled in picked.items()}
                validate_group_results(self.rules, plan, actual)
                for lane, enabled in picked.items():
                    for status in ("failure", "cancelled", "skipped" if enabled else "success"):
                        with self.assertRaises(ValueError):
                            validate_group_results(self.rules, plan, {**actual, lane: status})
                with self.assertRaises(ValueError):
                    validate_group_results(self.rules, plan, {})
        plan = public_plan(self.rules, "workflow_dispatch", "main", [])
        plan["core"]["siglus"] = False
        with self.assertRaises(ValueError):
            expected_groups(self.rules, plan)
        plan = public_plan(self.rules, "workflow_dispatch", "main", [])
        del plan["android"]["urgal"]
        with self.assertRaises(ValueError):
            expected_groups(self.rules, plan)

    def test_unified_route_preserves_core_filters_and_adds_package_consumers(self):
        root = POLICY.parents[1]
        for lane, name in (("siglus", "siglus-core-ci"), ("ethornell", "ethornell-core-ci"),
                           ("native_public", "native-runtime-profile")):
            source = (root / ".github/workflows" / (name + ".yml")).read_text(encoding="utf-8")
            match = re.search(r"(?m)^  pull_request:\n    paths:\n((?:      - [^\n]+\n)+)", source)
            self.assertIsNotNone(match, lane)
            paths = [line.removeprefix("      - ").strip("\"'") for line in match[1].splitlines()]
            self.assertEqual(set(paths), set(self.rules["public"]["core_paths"][lane]))
        for event in ("pull_request", "push"):
            siglus = public_plan(self.rules, event, "main", ["native/cores/siglus/src/lib.rs"])
            self.assertEqual(siglus["scope"], "applicable")
            self.assertTrue(siglus["core"]["siglus"] and siglus["core"]["native_public"])
            self.assertTrue(siglus["android"]["siglus_packaging"])
            self.assertFalse(siglus["core"]["ethornell"])
            eth = public_plan(self.rules, event, "main", ["native/cores/ethornell/src/render_plan.rs"])
            self.assertTrue(eth["core"]["ethornell"] and eth["core"]["native_public"])
            self.assertFalse(eth["core"]["siglus"])
            entis = public_plan(self.rules, event, "main", ["apps/entis/godot_port/scripts/csx_host.gd"])
            self.assertTrue(entis["android"]["urgal"] and entis["android"]["entis"])
            self.assertTrue(entis["platform"]["windows_entis"])
        shared = public_plan(self.rules, "pull_request", "main",
                             ["addons/urgal_core/render/urgal_rd_affine_executor.gd"])
        self.assertTrue(shared["core"]["siglus"] and shared["core"]["ethornell"])
        self.assertNotIn("ethornell_preview", shared["android"])
        preview = copy.deepcopy(self.rules)
        preview["android"]["ethornell_preview"] = {
            "pull_request": {"branches": ["main"], "paths": ["engines/ethornell/**"]},
            "workflow_dispatch": True,
        }
        for path in ("native/cores/host/src/vfs.rs",
                     "addons/urgal_core/render/urgal_rd_affine_executor.gd"):
            plan = public_plan(preview, "pull_request", "main", [path])
            self.assertTrue(plan["android"]["ethornell_preview"])
        self.assertTrue(selects(group_rules(preview, "android")["ethornell_preview"],
                                "workflow_dispatch", "", [], "ethornell_preview", "ethornell_preview"))

    def test_unified_cli_outputs_validate_exact_top_group_results(self):
        entry = POLICY.with_name("ci_route.py")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            event = root / "event.json"
            event.write_text("{}")
            output = root / "output"
            for mode in ("quick-guards", "full-regression"):
                env = dict(os.environ, GITHUB_EVENT_NAME="workflow_dispatch",
                           GITHUB_EVENT_PATH=str(event), GITHUB_OUTPUT=str(output),
                           REGRESSION_MODE=mode)
                output.unlink(missing_ok=True)
                subprocess.run(["python3", "-B", str(entry), "all"], env=env,
                               check=True, capture_output=True)
                text = output.read_text().removeprefix("scope_json=").strip()
                plan = json.loads(text)
                flags = expected_groups(self.rules, plan)
                exact = {name: "success" if value else "skipped" for name, value in flags.items()}
                good = dict(env, CI_SCOPE_JSON=text, CI_GROUP_RESULTS_JSON=json.dumps(exact))
                subprocess.run(["python3", "-B", str(entry), "verify"], env=good,
                               check=True, capture_output=True)
                rejected = dict(good, CI_GROUP_RESULTS_JSON=json.dumps({**exact, "runtime": "cancelled"}))
                self.assertNotEqual(subprocess.run(["python3", "-B", str(entry), "verify"],
                    env=rejected, capture_output=True).returncode, 0)
    def test_exact_comparison_includes_more_than_first_300_files(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            def git(*args):
                return subprocess.check_output(["git", "-C", directory, *args], text=True).strip()
            git("init", "-q")
            git("config", "user.name", "CI fixture")
            git("config", "user.email", "fixture@example.invalid")
            (root / "base.md").write_text("base\n")
            git("add", ".")
            git("commit", "-qm", "base")
            base = git("rev-parse", "HEAD")
            for n in range(350):
                (root / f"a-{n:03}.md").write_text("doc\n")
            code = root / "z-code.gd"
            code.write_text("extends Node\n")
            git("add", ".")
            git("commit", "-qm", "wide patch")
            head = git("rev-parse", "HEAD")
            original = Path.cwd()
            try:
                os.chdir(directory)
                paths = comparison_paths(base, head, pull_request=True)
                self.assertIsNotNone(paths)
                self.assertEqual(len(paths), 351)
                self.assertIn("z-code.gd", paths)
                plan = public_plan(self.rules, "pull_request", "main", paths)
                self.assertEqual(plan["scope"], "full")
                self.assertIsNone(comparison_paths("f" * 40, head, pull_request=True))
                with mock.patch("ci_route.git_query", side_effect=[
                        subprocess.CompletedProcess([], 0, b"", b""),
                        subprocess.CompletedProcess([], 0, b"", b""),
                        subprocess.CompletedProcess([], 0, b"1" * 40 + b"\n" + b"2" * 40 + b"\n", b"")]):
                    self.assertIsNone(comparison_paths(base, head, pull_request=True))
            finally:
                os.chdir(original)

    def test_wine_package_dependencies_retain_the_real_platform_lane(self):
        for path in ("tools/ci_wine32_apt.sh", "tools/ci_signed_apt_cache.py", "tools/test_ci_signed_apt_cache.py"):
            for event in ("pull_request", "push"):
                self.assertIn("win32", self.selected("platform", event, paths=[path]))
                self.assertNotIn("win32", self.selected("platform", event, branch="experiment", paths=[path]))
        workflow = (POLICY.parents[1] / ".github/workflows/platform-probes.yml").read_text()
        wine = workflow.split("\n  synthetic:\n", 1)[1].split("\n  copyarea:\n", 1)[0]
        self.assertIn('run: bash tools/hosted_synthetic/run.sh "$GODOT_BIN" "$SYNTHETIC_WIN32_ROLE_ORDER"', wine)
        self.assertLess(wine.index("run: bash tools/hosted_synthetic/run.sh"), wine.index("uses: actions/cache/save@"))
        self.assertIn("if: success() && github.repository == 'SMlc666/urgal' && github.event_name == 'push' && github.ref == 'refs/heads/main'", wine)
        self.assertIn("steps.wine_install.outputs.cache_ready == 'true'", wine)

    def test_single_and_recursive_wildcards_differ(self):
        self.assertTrue(glob_matches("tools/a.mpg", "tools/*.mpg"))
        self.assertFalse(glob_matches("tools/demo/a.mpg", "tools/*.mpg"))
        self.assertTrue(glob_matches("tools/demo/a.mpg", "tools/**"))

    def test_selected_manual_checks_do_not_run_other_lanes(self):
        self.assertEqual(self.selected("android", "workflow_dispatch", manual="bionic"), {"bionic"})
        self.assertEqual(self.selected("platform", "workflow_dispatch", manual="win32"), {"win32"})

    def test_siglus_packaging_is_separate_from_ordinary_android_exports(self):
        self.assertEqual(self.selected("android", "workflow_dispatch", manual="urgal"), {"urgal"})
        self.assertEqual(self.selected("android", "workflow_dispatch", manual="siglus_packaging"),
                         {"siglus_packaging"})
        self.assertEqual(self.selected("android", "pull_request",
                                       paths=["native/cores/siglus/build_android.sh"]),
                         {"siglus_packaging"})
        self.assertEqual(self.selected("android", "pull_request",
                                       paths=["native/cores/host/src/vfs.rs"]),
                         {"siglus_packaging"})
        self.assertEqual(self.selected("android", "pull_request",
                                       paths=["native/cores/build_android_core.sh"]),
                         {"siglus_packaging"})
        self.assertEqual(self.selected("android", "pull_request", paths=["addons/urgal_core/engine/model.gd"]),
                         {"urgal"})
        self.assertEqual(self.selected("android", "pull_request", branch="experiment",
                                       paths=["native/cores/siglus/build_android.sh"]), set())

    def test_siglus_live_frontier_direct_dependencies_are_routed(self):
        # This is the real native/Godot lane; the generic runtime lane skips
        # these subprocess cases without its fixture generator and Godot env.
        workflow = POLICY.parents[1] / ".github/workflows/siglus-core-ci.yml"
        header = workflow.read_text(encoding="utf-8").split("\npermissions:", 1)[0]
        dependencies = (
            "native/cores/host/src/vfs.rs",
            "tools/runtime_compare/canvas_phase_window.py",
            "tools/runtime_compare/compare.py",
            "tools/runtime_compare/owned_explorer_pipe.py",
            "tools/runtime_compare/drivers/owned_canvas_window.gd",
            "tools/runtime_compare/drivers/owned_explorer_wire.gd",
            "tools/runtime_compare/drivers/owned_mixer_window.gd",
            "tools/runtime_compare/drivers/siglus_generated_frontier.gd",
            "tools/runtime_compare/siglus_generated_frontier.py",
            "tools/runtime_compare/test_siglus_generated_frontier.py",
            "tools/runtime_compare/test_siglus_selbtn_frontier.py",
            "tests/fixture_audio_retirement.gd",
            "scenes/urgal_main.tscn",
            "engines/builtin_launcher.gd",
            "core/launcher/urgal_launcher.gd",
            "project.godot",
            "urgal.gdextension",
            "native/src/urgal_core_loader.cpp",
            "tools/checkout_engine_ci_source.sh",
        )
        by_event = {}
        for event in ("pull_request", "push"):
            match = re.search(rf"(?m)^  {event}:\n    paths:\n((?:      - [^\n]+\n)+)", header)
            self.assertIsNotNone(match, f"missing {event} path filters")
            filters = [json.loads(line.removeprefix("      - "))
                       for line in match.group(1).splitlines()]
            self.assertEqual(len(filters), len(set(filters)), event)
            by_event[event] = set(filters)
            rule = {event: {"paths": filters}}
            for path in dependencies:
                with self.subTest(event=event, path=path):
                    self.assertTrue(selects(rule, event, "main", [path], "", "siglus"))
            self.assertFalse(selects(rule, event, "main", ["docs/GENERAL.md"], "", "siglus"))
        self.assertEqual(by_event["pull_request"], by_event["push"])

    def test_ethornell_core_routes_only_public_source_contract_dependencies(self):
        workflow = POLICY.parents[1] / ".github/workflows/ethornell-core-ci.yml"
        header = workflow.read_text(encoding="utf-8").split("\npermissions:", 1)[0]
        dependencies = (
            "third_party/ethornell-rs",
            "native/cores/ethornell/src/lib.rs",
            "native/cores/host/src/instance.rs",
            "native/cores/build_android_core.sh",
            "native/src/gdext/core_host_vfs.cpp",
            "addons/urgal_core/engine/patch_catalog.gd",
            "addons/urgal_core/audio/urgal_native_audio_host.gd",
            "tests/ethornell/normal_native_launch.gd",
            "tools/run_ethornell_native_ci.py",
            "tools/install_ci_godot_windows.ps1",
            ".gitmodules",
            "tools/checkout_engine_ci_source.sh",
            "tools/asset_free_ci_guard.sh",
            "apps/entis/godot_port/tests/asset_free_checkout_guard.sh",
            "apps/entis/godot_port/tests/asset_free_ci_guard_smoke.sh",
            ".github/workflows/ethornell-core-ci.yml",
        )
        by_event = {}
        for event in ("pull_request", "push"):
            match = re.search(rf"(?m)^  {event}:\n    paths:\n((?:      - [^\n]+\n)+)", header)
            self.assertIsNotNone(match, event)
            filters = [json.loads(line.removeprefix("      - "))
                       for line in match.group(1).splitlines()]
            self.assertEqual(len(filters), len(set(filters)), event)
            by_event[event] = set(filters)
            rule = {event: {"paths": filters}}
            for path in dependencies:
                self.assertTrue(selects(rule, event, "main", [path], "", "ethornell"))
            self.assertFalse(selects(rule, event, "main", ["docs/GENERAL.md"], "", "ethornell"))
        self.assertEqual(by_event["pull_request"], by_event["push"])

    def test_engine_core_ci_runs_main_push_and_pr_without_duplicate_branch_push(self):
        # Engine-core workflow jobs need one official PR run, the merged
        # main run, and an explicit full scratch-branch dispatch. Ordinary
        # branch pushes otherwise duplicate the same expensive native/GPU jobs.
        workflows = POLICY.parents[1] / ".github/workflows"
        core_dependencies = {
            "siglus": "third_party/siglus_rs",
            "ethornell": "third_party/ethornell-rs",
        }
        for lane, dependency in core_dependencies.items():
            with self.subTest(engine=lane):
                header = (workflows / f"{lane}-core-ci.yml").read_text(encoding="utf-8").split("\npermissions:", 1)[0]
                by_event = {}
                for event in ("pull_request", "push"):
                    match = re.search(rf"(?m)^  {event}:\n    paths:\n((?:      - [^\n]+\n)+)", header)
                    self.assertIsNotNone(match, f"missing {lane} {event} filters")
                    by_event[event] = {"paths": [json.loads(line.removeprefix("      - "))
                                                for line in match.group(1).splitlines()]}
                self.assertEqual(by_event["pull_request"]["paths"], by_event["push"]["paths"])
                # Explicitly inspect the declared GitHub branch filter, rather
                # than assuming the Python comparison selector applies it.
                self.assertRegex(header, r"(?m)^  push:\n    paths:\n(?:      - [^\n]+\n)+    branches: \[main\]\n  workflow_dispatch:$")
                by_event["push"]["branches"] = ["main"]
                by_event["workflow_dispatch"] = True
                for path in (dependency, "native/cores/host/src/vfs.rs", f".github/workflows/{lane}-core-ci.yml"):
                    self.assertTrue(selects(by_event, "push", "main", [path], "", lane))
                    self.assertTrue(selects(by_event, "pull_request", "main", [path], "", lane))
                    self.assertTrue(selects(by_event, "pull_request", "other-base", [path], "", lane))
                    self.assertFalse(selects(by_event, "push", "scratch/fix", [path], "", lane))
                self.assertFalse(selects(by_event, "push", "scratch/fix", None, "", lane))
                self.assertTrue(selects(by_event, "push", "main", None, "", lane))
                self.assertTrue(selects(by_event, "workflow_dispatch", "scratch/fix", [], lane, lane))
                for event in ("push", "pull_request"):
                    self.assertFalse(selects(by_event, event, "main", ["docs/GENERAL.md"], "", lane))

    def test_save_source_uses_the_windows_godot_contract(self):
        self.assertEqual(self.selected("platform", "pull_request", paths=["addons/urgal_core/save/save_sandbox.gd"]), {"windows_save", "windows_entis"})
        self.assertEqual(self.selected("platform", "push", paths=["addons/urgal_core/save/save_sandbox.gd"]), set())

    def test_entis_shared_save_uses_existing_native_windows_lane(self):
        for path in ("apps/entis/godot_port/scripts/csx_host.gd",
                     "apps/entis/godot_port/scripts/native_save_file_commit.gd",
                     "apps/entis/godot_port/tests/save_result_contract_smoke.gd",
                     "tests/test_entis_shared_save_commit.gd", "tools/prepare_entis.py",
                     "tools/prepare_entis_player.py", "native/include/urgal_local_file_io.hpp",
                     "native/src/gdext/core_host_bindings.cpp"):
            with self.subTest(path=path):
                self.assertIn("windows_entis", self.selected("platform", "pull_request", paths=[path]))
                self.assertNotIn("windows_entis", self.selected("platform", "push", paths=[path]))
        self.assertEqual(self.selected("platform", "workflow_dispatch", manual="windows_entis"), {"windows_entis"})
        workflow = (POLICY.parents[1] / ".github/workflows/platform-probes.yml").read_text(encoding="utf-8")
        self.assertIn("'entis-codec-smoke') -CheckSharedSave", workflow)
        private = (POLICY.parents[1] / ".github/workflows/native-runtime-profile.yml").read_text(encoding="utf-8")
        self.assertNotIn("-CheckSharedSave", private)
        self.assertEqual(private.count("windows_entis_codec/prepare.ps1 -Root $codecRoot -PrepareHostedRuntime"), 3)
        self.assertEqual(private.count("-PrepareHostedRuntime -NativeBridgeOnly"), 1)
        self.assertIn("$entisLightTitle = $env:GAME_PROFILE -ceq 'entis-yosuga'", private)
        self.assertIn("Remove-Item -LiteralPath $entisNativeTarget -Force", private)

    def test_the_windows_lock_lane_tracks_the_numbered_slot_harness(self):
        for path in ("tests/test_hy_portable_save.gd", "engines/kogado_hy/main_player.gd"):
            with self.subTest(path=path):
                self.assertEqual(self.selected("platform", "pull_request", paths=[path]), {"windows_save"})
        self.assertEqual(self.selected("platform", "workflow_dispatch", manual="windows_save"), {"windows_save"})

    def test_normal_windows_siglus_launch_reuses_the_native_contract_only_when_selected(self):
        for path in ("native/cores/siglus/Cargo.lock", "third_party/siglus_rs",
                     "native/cores/host/src/vfs.rs",
                     "native/tests/test_owned_read.cpp",
                     "engines/siglus/siglus_engine.gd", "core/launcher/urgal_launcher.gd",
                     "tools/runtime_compare/test_windows_client_pixels.py",
                     "tools/runtime_compare/run_siglus_inner_direct.py",
                     "tools/private_release_assets.py",
                     ".github/workflows/verify-private-asset-release.yml",
                     "tests/siglus/normal_launch_viewport_witness.gd"):
            with self.subTest(path=path):
                self.assertIn("windows_siglus", self.selected("platform", "pull_request", paths=[path]))
                self.assertNotIn("windows_siglus", self.selected("platform", "push", paths=[path]))
        self.assertEqual(self.selected("platform", "workflow_dispatch", manual="windows_siglus"),
                         {"windows_siglus"})
        self.assertNotIn("windows_siglus", self.selected("platform", "pull_request",
                                                        paths=["tests/test_hy_portable_save.gd"]))
        self.assertEqual(self.selected("platform", "workflow_dispatch", manual="windows_save"),
                         {"windows_save"})

    def test_private_bundle_generated_controls_are_routed_without_private_execution(self):
        rule = self.rules["platform"]["private_bundle"]
        expected_paths = (
            ".github/workflows/native-runtime-profile.yml",
            ".github/workflows/platform-probes.yml",
            ".github/workflows/verify-private-asset-release.yml",
            "tools/ci_route.py",
            "tools/ci_route_policy.json",
            "tools/pack_private_assets.py",
            "tools/private_release_assets.py",
            "tools/private_release_assets_requirements.txt",
            "tools/private_release_gdown_requirements.txt",
            "tools/private_release_seed.py",
            "tools/runtime_compare/stage_entis_original.py",
            "tools/runtime_compare/stage_hy_original.py",
            "tools/test_ci_route.py",
            "tools/test_private_release_assets.py",
        )
        self.assertEqual(set(rule), {"pull_request"})
        self.assertEqual(set(rule["pull_request"]["paths"]), set(expected_paths))
        for path in expected_paths:
            with self.subTest(path=path):
                self.assertIn("private_bundle", self.selected("platform", "pull_request", paths=[path]))
                self.assertNotIn("private_bundle", self.selected("platform", "pull_request",
                                                branch="experiment", paths=[path]))
                self.assertNotIn("private_bundle", self.selected("platform", "push", paths=[path]))
        self.assertEqual(self.selected("platform", "pull_request", paths=["tools/pack_private_assets.py"]),
                         {"private_bundle"})
        self.assertIn("private_bundle", self.selected("platform", "pull_request", paths=None))
        for path in ("docs/GENERAL.md", "native/cores/siglus/Cargo.lock", "tools/unrelated.py"):
            self.assertNotIn("private_bundle", self.selected("platform", "pull_request", paths=[path]))
        self.assertEqual(self.selected("platform", "workflow_dispatch", manual="private_bundle"), set())
        workflow = (POLICY.parents[1] / ".github/workflows/platform-probes.yml").read_text()
        route = workflow.split("\n  route:\n", 1)[1].split("\n  hy-native:\n", 1)[0]
        step = route.split("- name: Verify generated private Release packer and transport\n", 1)[1]
        self.assertIn("if: steps.select.outputs.private_bundle == 'true'", step)
        self.assertIn("--only-binary=:all: --require-hashes -r tools/private_release_assets_requirements.txt", step)
        self.assertIn("-I -B -m unittest discover", step)
        self.assertIn("-s tools -p test_private_release_assets.py", step)
        self.assertNotIn("secrets.", step)
        self.assertNotIn("private_release_assets.py native-profile", step)

    def test_a_general_doc_does_not_trigger_platform_probes(self):
        for group in ("android", "platform"):
            self.assertEqual(self.selected(group, "pull_request", paths=["docs/GENERAL.md"]), set())

    def test_branch_filters_and_original_triggers_survive(self):
        paths = ["tools/hosted_synthetic/check_glx_source.py"]
        self.assertEqual(self.selected("platform", "pull_request", branch="experiment", paths=paths), set())
        self.assertEqual(self.selected("platform", "pull_request", paths=paths), {"glx", "win32"})
        self.assertEqual(self.selected("platform", "push", paths=paths), {"win32"})
        self.assertEqual(self.selected("platform", "workflow_dispatch", manual="hypack"), set())

    def test_missing_history_does_not_skip_selected_main_branches(self):
        selected = self.selected("platform", "push", paths=None)
        self.assertEqual(selected, {"hypack", "win32"})

    def test_new_android_guide_is_not_an_apk_trigger(self):
        self.assertEqual(self.selected("android", "pull_request", paths=["docs/android-host.md"]), set())
        self.assertEqual(self.selected("android", "pull_request", paths=["engines/kogado_hy/mobile/hy_perf_probe.gd"]), {"urgal"})
        self.assertEqual(self.selected("android", "pull_request", paths=["tools/android_saf_probe/read_provider.gd"]), {"urgal"})
        self.assertEqual(self.selected("android", "pull_request", paths=["apps/entis/godot_port/tools/codec/codec.cpp"]), {"urgal", "entis", "bionic"})


class CiBoundaries(unittest.TestCase):
    def test_required_layout_refuses_permission_escalation_and_moving_refs(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            directory = root / ".github/workflows"
            directory.mkdir(parents=True)
            for name in CORE | APPROVED_ORIGINAL:
                (directory / name).write_text("permissions:\n  contents: read\n")
            assert workflow_errors(root) == ([], 0)
            p = directory / "asset-free-runtime.yml"
            p.write_text("permissions:\n  contents: read\n  actions: write\n"
                         "jobs:\n  app:\n    steps:\n      - uses: actions/checkout@v4\n")
            errors, _ = workflow_errors(root)
            self.assertTrue(any("top-level contents: read" in e for e in errors))
            self.assertTrue(any("unpinned" in e for e in errors))
            (directory / "one-off.yml").write_text("permissions:\n  contents: read\n")
            self.assertTrue(any("unreviewed standalone" in e for e in workflow_errors(root)[0]))

    def test_pr_tool_gate_requires_an_explicit_admission(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)

            def git(*args: str) -> str:
                return subprocess.check_output(
                    ["git", "-c", "user.name=CI fixture", "-c", "user.email=ci@example.invalid",
                     *args], cwd=root, text=True, stderr=subprocess.DEVNULL,
                ).strip()

            git("init", "-q")
            (root / "tools").mkdir()
            (root / "docs").mkdir()
            guide = root / "docs/CI.md"
            guide.write_text("# CI notes\n")
            (root / "tools/existing.py").touch()
            git("add", ".")
            git("commit", "-qm", "base")
            base = git("rev-parse", "HEAD")

            (root / "tools/ad_hoc.py").touch()
            (root / "tools/runtime_compare/native").mkdir(parents=True)
            nested_js = "tools/runtime_compare/native/observer.js"
            nested_py = "tools/runtime_compare/native/source_contract.py"
            for path in (nested_js, nested_py):
                (root / path).touch()
            (root / "tools/notes.md").touch()
            (root / "tools/existing.py").write_text("# maintained edit\n")
            git("add", ".")
            git("commit", "-qm", "added tool")
            errors = new_tool_errors(root, base)
            self.assertEqual(len(errors), 3)
            for path in ("tools/ad_hoc.py", nested_js, nested_py):
                self.assertTrue(any(e.startswith(f"{path}:") for e in errors))
            self.assertIn("cannot verify", new_tool_errors(root, "1" * 40)[0])

            guide.write_text("# CI notes\n\n## Durable tool admissions\n\n"
                             "- `tools/ad_hoc.py`: registered maintained fixture.\n"
                             f"- `{nested_js}`: maintained asset-free observer fixture.\n"
                             "\n## Other notes\n"
                             f"- `{nested_py}`: mention outside admission section.\n")
            git("add", ".")
            git("commit", "-qm", "admit only the reviewed tool and observer")
            remaining = new_tool_errors(root, base)
            self.assertEqual(len(remaining), 1)
            self.assertTrue(remaining[0].startswith(f"{nested_py}:"))

            guide.write_text(guide.read_text().replace(
                "\n## Other notes", f"- `{nested_py}`: reviewed source contract.\n\n## Other notes"))
            git("add", ".")
            git("commit", "-qm", "admit the independently reviewed contract")
            self.assertEqual(new_tool_errors(root, base), [])

    def test_generic_identifiers_and_production_fixture_leaks_are_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for p in BUDGETS:
                path = root / p
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("extends Node\n")
            generic = root / "addons/urgal_core/engine/model.gd"
            generic.parent.mkdir(parents=True)
            generic.write_text("extends Node\n")
            rust = root / "native/cores/siglus/src"
            rust.mkdir(parents=True)
            gated = '#[cfg(any(test, feature = "test-fixtures"))]\n'
            (rust / "lib.rs").write_text(gated + "pub mod fixture;\n" + gated + "pub mod synthetic_psb;\n")
            (rust / "engine_host.rs").touch()
            self.assertEqual(source_errors(root), [])
            generic.write_text('const GAME := "symphonic"\n')
            (rust / "lib.rs").write_text("pub mod fixture;\n" + gated + "pub mod synthetic_psb;\n")
            (rust / "renderer.rs").write_text('pub(crate) mod synthetic_new;\nconst AUDIO: &str = "music_test.wav";\n')
            errors = source_errors(root)
            self.assertTrue(any("engine/game-specific" in e for e in errors))
            self.assertTrue(any("Rust fixture: " in e for e in errors))
            self.assertTrue(any("Rust synthetic_new: " in e for e in errors))
            self.assertTrue(any("test audio filenames" in e for e in errors))


if __name__ == "__main__":
    unittest.main()
