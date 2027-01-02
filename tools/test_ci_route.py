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

from check_ci_layout import NATIVE_RUNTIME_LOCKS, native_runtime_dependency_errors

from ci_route import (android_entis_dependency, POLICY, NATIVE2_SEMANTICS_FILES, NATIVE2_FLUTTER_FILES, NATIVE2_FLUTTER_ENTIS_WITNESS, NATIVE2_ANDROID_FILES, NATIVE2_ANDROID_HOST_FILES, NATIVE2_ANDROID_ADAPTER_FILES, NATIVE2_SHARED_SHELL_FILES, comparison_paths, expected_groups, glob_matches,
                      admit_caller, admit_runtime_phase, apk_modes, group_rules, public_plan, selected_jobs, selects, validate_group_results, validate_job_results)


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
        block = block.split("\n      - uses: actions/checkout@", 1)[0]
        check = textwrap.dedent(block.split("        run: |\n", 1)[1])
        env = dict(os.environ, SCOPE_RESULT="success", RUN_QUICK_GUARDS="false",
                   RUN_FULL_REGRESSION="false", RUN_CODEC_SANITIZERS="false",
                   QUICK_GUARDS_RESULT="skipped", FULL_REGRESSION_RESULT="skipped",
                   CODEC_SANITIZERS_RESULT="skipped", CODEC_ARM64_RESULT="skipped",
                   PUBLIC_ROUTING_PILOT="false", PILOT_SCOPE="",
                   PILOT_ANDROID_RESULT="skipped", PILOT_PLATFORM_RESULT="skipped",
                   PILOT_SIGLUS_RESULT="skipped", PILOT_ETHORNELL_RESULT="skipped",
                   PILOT_NATIVE_PUBLIC_RESULT="skipped")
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


    def test_reusable_strict_groups_and_manual_only_children(self):
        root = POLICY.parents[1]
        plan = public_plan(self.rules, "workflow_dispatch", "", [], "full-regression")
        for group, file in (("android", "urgal-android-apk.yml"), ("platform", "platform-probes.yml"),
                            ("siglus", "siglus-core-ci.yml"), ("ethornell", "ethornell-core-ci.yml"),
                            ("native_public", "native-public-contract.yml")):
            with self.subTest(group=group):
                jobs = selected_jobs(self.rules, plan, group)
                self.assertTrue(all(jobs.values()))
                workflow = (root / ".github/workflows" / file).read_text()
                self.assertIn("  workflow_call:\n    inputs:\n      scope_json:", workflow)
                if group != "native_public":
                    self.assertIn("  workflow_dispatch:", workflow)
                else:
                    self.assertNotIn("  workflow_dispatch:", workflow)
                self.assertNotRegex(workflow, r"(?m)^  (pull_request|push):")
                summary = workflow.split("  reusable-result:\n", 1)[1]
                expected_if = "if: always()" if group == "native_public" else "if: always() && inputs.scope_json != ''"
                if group in ("siglus", "platform"):
                    expected_if = "if: always() && (inputs.scope_json != '' || github.event_name != 'workflow_dispatch')"
                self.assertIn(expected_if, summary)
                self.assertIn("needs: [" + ", ".join("route-tests" if group == "platform" and job == "route" else job for job in jobs) + "]", summary)
                self.assertIn(f"verify-jobs --lane-group {group}", summary)
                actual = dict.fromkeys(jobs, "success")
                validate_job_results(self.rules, plan, group, actual)
                for job in jobs:
                    for bad in ("failure", "cancelled", "skipped", ""):
                        with self.assertRaises(ValueError):
                            validate_job_results(self.rules, plan, group, {**actual, job: bad})
                with self.assertRaises(ValueError):
                    validate_job_results(self.rules, plan, group, {})
                docs = public_plan(self.rules, "pull_request", "main", ["docs/CI.md"])
                direct = selected_jobs(self.rules, docs, group)
                docs_actual = {job: "success" if enabled else "skipped" for job, enabled in direct.items()}
                validate_job_results(self.rules, docs, group, docs_actual)
                for job in set(direct) - {"route"}:
                    with self.assertRaises(ValueError):
                        validate_job_results(self.rules, docs, group, {**docs_actual, job: "success"})
                for mode, env in (("emit", {"CI_SCOPE_JSON": json.dumps(plan)}),
                                  ("verify-jobs", {"CI_SCOPE_JSON": json.dumps(plan),
                                                   "CI_JOB_RESULTS_JSON": json.dumps(actual)})):
                    process = subprocess.run(["python3", "-B", str(POLICY.with_name("ci_route.py")),
                                              mode, "--lane-group", group, "--require-full"], cwd=root,
                                             env={**os.environ, **env}, capture_output=True, text=True)
                    self.assertEqual(process.returncode, 0, process.stderr)
                    if mode == "emit" and group == "android":
                        self.assertIn('apk_matrix=["urgal", "siglus_packaging", "ethornell_preview"]', process.stdout)
                rejected = subprocess.run(["python3", "-B", str(POLICY.with_name("ci_route.py")),
                                           "emit", "--lane-group", group, "--require-full"],
                                          cwd=root, env={**os.environ, "CI_SCOPE_JSON": json.dumps(docs)},
                                          capture_output=True)
                self.assertNotEqual(rejected.returncode, 0)

    def test_full_pilot_apk_matrix_keeps_both_and_direct_selection_unchanged(self):
        for urgal in (False, True):
            for siglus in (False, True):
                lanes = {"urgal": urgal, "siglus_packaging": siglus, "ethornell_preview": False}
                expected = [name for name, enabled in lanes.items() if enabled]
                self.assertEqual(apk_modes(lanes, reusable=True), expected)
                self.assertEqual(apk_modes(lanes, reusable=False), expected[-1:])
        workflow = (POLICY.parents[1] / ".github/workflows/urgal-android-apk.yml").read_text()
        self.assertIn("package: ${{ fromJSON(needs.route.outputs.apk_matrix) }}", workflow)
        self.assertIn("SIGLUS_PACKAGING: ${{ matrix.package == 'siglus_packaging' }}", workflow)
        self.assertIn("github.event.pull_request.head.repo.full_name == github.repository", workflow)
        self.assertIn("Authorize optional diagnostic build", workflow)

    def test_actual_runtime_callers_use_the_single_typed_plan(self):
        root = POLICY.parents[1]
        workflow = (root / ".github/workflows/asset-free-runtime.yml").read_text()
        self.assertIn("name: Runtime CI result", workflow)
        self.assertIn("default: false", workflow.split("public_routing_pilot:", 1)[1].split("permissions:", 1)[0])
        for group, name in (("android", "urgal-android-apk.yml"), ("platform", "platform-probes.yml"),
                            ("siglus", "siglus-core-ci.yml"), ("ethornell", "ethornell-core-ci.yml"),
                            ("native_public", "native-public-contract.yml")):
            start = f"  public-{group.replace('_', '-')}:"
            block = re.split(
                r"\n  \w[\w-]*:\n",workflow.split(start,1)[1],maxsplit=1)[0]
            self.assertIn(f"if: needs.scope.outputs.run_{group}_group == 'true'", block)
            self.assertIn(f"uses: ./.github/workflows/{name}", block)
            self.assertIn("scope_json: ${{ needs.scope.outputs.scope_json }}", block)
            self.assertNotIn("secrets:", block)
            child = (root / ".github/workflows" / name).read_text()
            self.assertIn(f"emit --lane-group {group} --admit-caller", child)
            self.assertIn(f"verify-jobs --lane-group {group} --admit-caller", child)
        self.assertEqual(workflow.count("uses: ./.github/workflows/"),5)
        self.assertIn("cancel-in-progress: ${{ github.event_name == 'pull_request' }}",workflow)
        self.assertIn("format('run-{0}', github.run_id)",workflow)

    def test_actual_pilot_dispatch_scope_only_owner_main_full(self):
        root = POLICY.parents[1]
        workflow = (root / ".github/workflows/asset-free-runtime.yml").read_text()
        block = workflow.split("      - name: Select quick guards and full regression\n", 1)[1]
        block = block.split("\n  public-android:", 1)[0]
        check = textwrap.dedent(block.split("        run: |\n", 1)[1])
        with tempfile.TemporaryDirectory() as temp:
            event = Path(temp) / "event.json"
            event.write_text("{}")
            output = Path(temp) / "output"
            env = dict(os.environ, EVENT_NAME="workflow_dispatch", REGRESSION_MODE="full-regression",
                       PUBLIC_ROUTING_PILOT="true", OWNER="SMlc666", GITHUB_REPOSITORY="SMlc666/urgal",
                       GITHUB_REF="refs/heads/main", GITHUB_ACTOR="SMlc666", GITHUB_TRIGGERING_ACTOR="SMlc666",
                       GITHUB_EVENT_NAME="workflow_dispatch", GITHUB_EVENT_PATH=str(event),
                       GITHUB_OUTPUT=str(output))
            cases = (({}, True, True),
                     ({"REGRESSION_MODE": "quick-guards"}, False, False),
                     ({"GITHUB_REPOSITORY": "external/urgal"}, False, False),
                     ({"GITHUB_REF": "refs/heads/another"}, False, False),
                     ({"GITHUB_ACTOR": "other"}, False, False),
                     ({"GITHUB_TRIGGERING_ACTOR": "other"}, False, False),
                     ({"GITHUB_EVENT_NAME": "pull_request"}, False, False),
                     ({"PUBLIC_ROUTING_PILOT": "false", "REGRESSION_MODE": "quick-guards"}, True, True),
                     ({"PUBLIC_ROUTING_PILOT": "false"}, True, True))
            for changes, passed, plan in cases:
                output.write_text("")
                proc = subprocess.run(["bash", "-c", check], cwd=root / "apps/entis",
                                      env={**env, **changes}, capture_output=True, text=True)
                self.assertEqual(proc.returncode == 0, passed, (changes, proc.stderr))
                data = output.read_text()
                self.assertEqual("scope_json=" in data, plan)
                if plan:
                    parsed = json.loads(data.splitlines()[0].partition("=")[2])
                    groups = expected_groups(self.rules, parsed)
                    for group, selected in groups.items():
                        self.assertIn(f"run_{group}_group={str(selected).lower()}", data)
                    if changes.get("PUBLIC_ROUTING_PILOT") != "false":
                        self.assertEqual(parsed["scope"], "full")
                        self.assertTrue(all(groups.values()))
                    else:
                        self.assertEqual(parsed["scope"], "quick" if changes.get("REGRESSION_MODE") else "runtime-full")
                        self.assertEqual([group for group in groups if groups[group]], ["runtime"])


    def test_native_public_generated_steps_match_and_protected_manual_stays_separate(self):
        root = POLICY.parents[1] / ".github/workflows"
        protected = (root / "native-runtime-profile.yml").read_text()
        public = (root / "native-public-contract.yml").read_text()
        self.assertNotIn("  workflow_call:", protected)
        self.assertNotRegex(protected, r"(?m)^  (pull_request|push):")
        self.assertIn("  workflow_dispatch:", protected)
        for forbidden in ("secrets.", "secrets:", "hy_cache_relay:", "entis_cache_seed:",
                          "read_sealed_hy_logs:", "capture:", "PRIVATE_ASSETS"):
            self.assertNotIn(forbidden, public)
        self.assertIn("permissions:\n  contents: read", public)
        self.assertNotIn("workflow_dispatch:", public)
        old_seed = protected.split("  cache_canary_seed:\n",1)[1].split("  contract:\n",1)[0]
        new_seed = public.split("  cache_canary_seed:\n",1)[1].split("  contract:\n",1)[0]
        self.assertEqual(old_seed.split("    runs-on:",1)[1], new_seed.split("    runs-on:",1)[1])
        old_contract = protected.split("  contract:\n",1)[1].split("  hy_cache_relay:\n",1)[0]
        new_contract = public.split("  contract:\n",1)[1].split("  reusable-result:\n",1)[0].rstrip()+"\n"
        old_steps = old_contract.split("    runs-on:",1)[1]
        self.assertEqual(old_steps.count("        if: github.event_name == 'pull_request'\n"), 4)
        self.assertEqual(old_steps.replace("        if: github.event_name == 'pull_request'\n", ""),
                         new_contract.split("    runs-on:",1)[1])
        self.assertIn("if: needs.route.outputs.selected == 'true' && needs.cache_canary_seed.result == 'success'", public)

    def test_core_reusable_call_gates_and_preserves_independent_manual_jobs(self):
        root = POLICY.parents[1]
        plan = public_plan(self.rules, "workflow_dispatch", "", [], "full-regression")
        for group, file in (("siglus","siglus-core-ci.yml"), ("ethornell","ethornell-core-ci.yml"),
                            ("native_public","native-public-contract.yml")):
            workflow = (root / ".github/workflows" / file).read_text()
            block = workflow.split("      - name: Admit selected asset-free caller\n",1)[1]
            script = block.split("        run: ",1)[1].splitlines()[0]
            env = dict(os.environ, CI_SCOPE_JSON=json.dumps(plan), GITHUB_REPOSITORY_OWNER="SMlc666",
                       GITHUB_REPOSITORY="SMlc666/urgal", GITHUB_REF="refs/heads/main",
                       GITHUB_ACTOR="SMlc666", GITHUB_TRIGGERING_ACTOR="SMlc666",
                       GITHUB_EVENT_NAME="workflow_dispatch")
            with tempfile.TemporaryDirectory() as temp:
                output = Path(temp) / "outputs"
                env["GITHUB_OUTPUT"] = str(output)
                cases = (({}, True), ({"GITHUB_ACTOR":"other"},False),
                         ({"GITHUB_TRIGGERING_ACTOR":"other"},False),
                         ({"GITHUB_REPOSITORY":"fork/urgal"},False),
                         ({"GITHUB_REF":"refs/heads/other"},False),
                         ({"GITHUB_EVENT_NAME":"pull_request"},False),
                         ({"GITHUB_EVENT_NAME":"pull_request","GITHUB_REF":"refs/pull/12/merge"},True),
                         ({"GITHUB_EVENT_NAME":"pull_request_target","GITHUB_REF":"refs/pull/12/merge"},False),
                         ({"GITHUB_EVENT_NAME":"push","GITHUB_ACTOR":"not-owner"},True),
                         ({"GITHUB_EVENT_NAME":"push","GITHUB_REF":"refs/heads/other"},False),
                         ({"CI_SCOPE_JSON":"{}"},False),
                         ({"CI_SCOPE_JSON":"","GITHUB_EVENT_NAME":"push"},False),
                         ({"CI_SCOPE_JSON":json.dumps(public_plan(self.rules,"push","main",[]))},False))
                for changes, expected in cases:
                    output.write_text("")
                    proc = subprocess.run(["bash","-c",script], cwd=root, env={**env, **changes},
                                          capture_output=True, text=True)
                    self.assertEqual(proc.returncode == 0, expected, (group, changes, proc.stderr))
                    self.assertEqual(f"{group}=true" in output.read_text(), expected)
            if group == "ethornell":
                self.assertIn("if: inputs.scope_json != '' || github.event_name != 'workflow_dispatch'", workflow)
                for job in set(selected_jobs(self.rules, plan, group)) - {"route"}:
                    header = workflow.split(f"  {job}:\n",1)[1].split("    runs-on:",1)[0]
                    self.assertIn("needs: route", header)
                    self.assertIn("github.event_name == 'workflow_dispatch' && inputs.scope_json == '' && needs.route.result == 'skipped'",header)
                    self.assertIn("needs.route.result == 'success' && needs.route.outputs.selected == 'true'",header)

    def test_platform_route_checks_do_not_gate_automatic_worker_allocation(self):
        root = POLICY.parents[1]
        workflow = (root / ".github/workflows/platform-probes.yml").read_text()
        route = workflow.split("\n  route:\n", 1)[1].split("\n  hy-native:\n", 1)[0]
        self.assertIn("if: inputs.scope_json == '' && github.event_name == 'workflow_dispatch'", route)
        self.assertIn("steps: &platform_route_steps", route)
        self.assertIn("steps: *platform_route_steps", route)
        self.assertIn("test_windows_native_phases.py", route)
        self.assertIn("test_private_release_assets.py", route)
        workers = dict(zip(
            ("hy-native", "virtual-mixer", "synthetic-glx", "synthetic", "copyarea",
             "synthetic-input", "rgb565-source", "synthetic-pointer", "diagnostic",
             "canary", "endpoint", "codec", "windows-save-phases", "windows-siglus-build", "windows-siglus-gui"),
            ("hypack", "audio", "glx", "win32", "copyarea", "wine_input", "rgb565",
             "xrecord", "directsound", "windows_desktop", "windows_render", "windows_entis",
             "windows_save", "windows_siglus", "windows_siglus")))
        for job, lane in workers.items():
            body = re.split(r"\n  [a-z][\w-]*:\n", workflow.split(f"\n  {job}:\n", 1)[1], maxsplit=1)[0]
            self.assertNotIn("needs: route-tests", body)
            self.assertIn(f"fromJSON(inputs.scope_json).platform.{lane} == true", body)
            self.assertIn("needs.route.result == 'success'", body)
            self.assertIn("id: admit", body)
            checkout = body.index("uses: actions/checkout@")
            admission = body.index("- name: Admit exact selected automatic Platform lane")
            self.assertLess(checkout, admission)
            self.assertEqual(body[checkout:admission].count("- name:"), 0)
            self.assertIn("--admit-caller --require-any-lane", body)
            if job == "windows-siglus-gui":
                self.assertIn("needs.windows-siglus-build.result == 'success'", body)
            if job == "canary":
                for line in body.splitlines():
                    if "if:" in line and "!cancelled()" in line and line.startswith("        "):
                        self.assertIn("steps.admit.outcome == 'success'", line)
        summary = workflow.split("\n  reusable-result:\n", 1)[1]
        self.assertIn('"route":"${{ needs.route-tests.result }}"', summary)
        self.assertIn("verify-jobs --lane-group platform --admit-caller", summary)
        partial = public_plan(self.rules, "pull_request", "main", ["tools/hosted_synthetic/x11_rgb565_source.c"])
        full = public_plan(self.rules, "workflow_dispatch", "", [], "full-regression")
        self.assertTrue(partial["platform"]["rgb565"])
        self.assertFalse(partial["platform"]["windows_siglus"])
        base = dict(os.environ, GITHUB_EVENT_NAME="pull_request", GITHUB_REF="refs/pull/12/merge",
                    GITHUB_REPOSITORY="SMlc666/urgal", GITHUB_REPOSITORY_OWNER="SMlc666",
                    GITHUB_ACTOR="contributor", GITHUB_TRIGGERING_ACTOR="contributor",
                    CI_SCOPE_JSON=json.dumps(partial))
        cases = (
            ("rgb565", {}, True), ("windows_siglus", {}, False), ("unknown", {}, False),
            ("rgb565,unknown", {}, False), ("rgb565,rgb565", {}, False),
            ("rgb565", {"GITHUB_REPOSITORY": "fork/urgal"}, False),
            ("rgb565", {"GITHUB_REF": "refs/heads/branch"}, False),
            ("rgb565", {"CI_SCOPE_JSON": ""}, False),
            ("rgb565", {"CI_SCOPE_JSON": json.dumps({**partial, "platform": {**partial["platform"], "rgb565":"true"}})}, False),
            ("rgb565", {"GITHUB_EVENT_NAME": "push", "GITHUB_REF": "refs/heads/main"}, True),
            ("windows_save,windows_siglus", {"GITHUB_EVENT_NAME": "workflow_dispatch",
             "GITHUB_REF":"refs/heads/main", "GITHUB_ACTOR":"SMlc666", "GITHUB_TRIGGERING_ACTOR":"SMlc666",
             "CI_SCOPE_JSON": json.dumps(full)}, True),
        )
        for lane, changes, expected in cases:
            with self.subTest(lane=lane, changes=changes):
                proc = subprocess.run(["python3","-B",str(POLICY.with_name("ci_route.py")), "emit",
                    "--lane-group", "platform", "--admit-caller", "--require-any-lane", lane],
                    cwd=root, env={**base, **changes}, capture_output=True, text=True)
                self.assertEqual(proc.returncode == 0, expected, proc.stderr)

    def test_siglus_workers_admit_before_build_without_artificial_route_success(self):
        root = POLICY.parents[1]
        workflow = (root / ".github/workflows/siglus-core-ci.yml").read_text()
        self.assertNotIn("\n  route:\n", workflow)
        self.assertNotIn("needs.route", workflow)
        self.assertEqual(workflow.count("emit --lane-group siglus --admit-caller"), 2)
        phase_ids = ("siglus-rust-core", "siglus-wgpu-phase")
        adm = "      - name: Admit selected asset-free caller\n"
        commands = []
        for job in phase_ids:
            body = re.split(r"\n  [a-z][\w-]*:\n", workflow.split(f"\n  {job}:\n", 1)[1], maxsplit=1)[0]
            self.assertIn("if: ${{ !cancelled() }}", body)
            self.assertLess(body.index("- name: Checkout repository"), body.index(adm))
            self.assertLess(body.index(adm), body.index("- name: Materialize and verify"))
            block = body.split(adm, 1)[1].split("\n      - ", 1)[0]
            self.assertIn("if: inputs.scope_json != '' || github.event_name != 'workflow_dispatch'", block)
            self.assertIn("CI_SCOPE_JSON: ${{ inputs.scope_json }}", block)
            commands.append(block.split("        run: ", 1)[1].splitlines()[0])
        summary = workflow.split("\n  reusable-result:\n", 1)[1]
        self.assertIn("if: always() && (inputs.scope_json != '' || github.event_name != 'workflow_dispatch')", summary)
        self.assertIn("needs: [siglus-rust-core, siglus-wgpu-godot-diff]", summary)
        self.assertNotIn('"route"', summary)
        final = summary.split("        run: ", 1)[1].splitlines()[0]
        full = public_plan(self.rules, "workflow_dispatch", "", [], "full-regression")
        partial = public_plan(self.rules, "pull_request", "main", ["third_party/siglus_rs"])
        unselected = public_plan(self.rules, "pull_request", "main", ["docs/CI.md"])
        malformed = {**partial, "core": {**partial["core"], "siglus": "true"}}
        unknown = {**partial, "core": {**partial["core"], "unrecognized": True}}
        jobs = {"siglus-rust-core": "success", "siglus-wgpu-godot-diff": "success"}
        base = dict(os.environ, GITHUB_EVENT_NAME="pull_request", GITHUB_REF="refs/pull/12/merge",
                    GITHUB_REPOSITORY="SMlc666/urgal", GITHUB_REPOSITORY_OWNER="SMlc666",
                    GITHUB_ACTOR="contributor", GITHUB_TRIGGERING_ACTOR="contributor",
                    CI_SCOPE_JSON=json.dumps(partial), CI_JOB_RESULTS_JSON=json.dumps(jobs))
        cases = (
            ({}, True),
            ({"GITHUB_REPOSITORY": "fork/urgal"}, False),
            ({"GITHUB_REF": "refs/heads/fork-work"}, False),
            ({"GITHUB_EVENT_NAME": "pull_request_target"}, False),
            ({"GITHUB_EVENT_NAME": "push", "GITHUB_REF": "refs/heads/main"}, True),
            ({"GITHUB_EVENT_NAME": "push", "GITHUB_REF": "refs/heads/other"}, False),
            ({"CI_SCOPE_JSON": ""}, False),
            ({"CI_SCOPE_JSON": json.dumps(unselected)}, False),
            ({"CI_SCOPE_JSON": json.dumps(malformed)}, False),
            ({"CI_SCOPE_JSON": json.dumps(unknown)}, False),
            ({"GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_REF": "refs/heads/main",
              "GITHUB_ACTOR": "SMlc666", "GITHUB_TRIGGERING_ACTOR": "SMlc666",
              "CI_SCOPE_JSON": json.dumps(full)}, True),
            ({"GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_REF": "refs/heads/main",
              "GITHUB_ACTOR": "SMlc666", "GITHUB_TRIGGERING_ACTOR": "other",
              "CI_SCOPE_JSON": json.dumps(full)}, False),
        )
        with tempfile.TemporaryDirectory() as temp:
            base["GITHUB_OUTPUT"] = str(Path(temp) / "output")
            for cmd in [*commands, final]:
                for delta, allowed in cases:
                    proc = subprocess.run(["bash", "-c", cmd], cwd=root, env={**base, **delta},
                                          capture_output=True, text=True)
                    self.assertEqual(proc.returncode == 0, allowed, (delta, proc.stderr))
            invalid_jobs = [{}, {**jobs, "route": "success"}, *(
                {**jobs, job: bad} for job in jobs for bad in ("failure", "cancelled", "skipped", "")
            )]
            for target in invalid_jobs:
                proc = subprocess.run(["bash", "-c", final], cwd=root, capture_output=True,
                                      env={**base, "CI_JOB_RESULTS_JSON": json.dumps(target)})
                self.assertNotEqual(proc.returncode, 0, target)

    def test_actual_top_typed_result_covers_every_public_group(self):
        root = POLICY.parents[1]
        workflow = (root / ".github/workflows/asset-free-runtime.yml").read_text()
        block = workflow.split("      - name: Verify the complete typed public result\n",1)[1]
        receiver = block.split("CI_GROUP_RESULTS_JSON: >-\n",1)[1].splitlines()[0].strip()
        expected = expected_groups(self.rules, public_plan(self.rules,"workflow_dispatch","",[],"full-regression"))
        results = json.loads(re.sub(r"\$\{\{[^}]+\}\}", "success", receiver))
        self.assertEqual(set(results), set(expected))
        self.assertIn("needs.scope.outputs.run_runtime_group == 'true' && steps.runtime_outcome.outcome || 'skipped'", receiver)
        for group in set(expected)-{"runtime"}:
            self.assertIn(f'"{group}":"${{{{ needs.public-{group.replace("_","-")}.result }}}}"', receiver)
        plan=public_plan(self.rules,"workflow_dispatch","",[],"full-regression")
        command=["python3","-B","tools/ci_route.py","verify"]
        env=dict(os.environ, CI_SCOPE_JSON=json.dumps(plan))
        for change in ({}, *({group:status} for group in expected for status in ("failure","cancelled","skipped",""))):
            run=subprocess.run(command,cwd=root,env={**env,"CI_GROUP_RESULTS_JSON":json.dumps({**results,**change})},
                               capture_output=True)
            self.assertEqual(run.returncode == 0, not change, change)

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

    def test_independent_native2_route_is_strict_without_legacy_coverage_loss(self):
        native = "native/runtime2/src/gpu.rs"
        for event in ("pull_request", "push"):
            with self.subTest(event=event):
                plan = public_plan(self.rules, event, "main",
                                   [native, "native/runtime2/Cargo.lock", "docs/CI.md"])
                self.assertEqual(plan["scope"], "native2-only")
                groups = expected_groups(self.rules, plan)
                self.assertEqual({name for name, enabled in groups.items() if enabled},
                                 {"native2", "native2_siglus_upstream", "native2_ethornell_upstream", "native2_flutter", "native2_android"})
                actual = {name: "success" if enabled else "skipped" for name, enabled in groups.items()}
                validate_group_results(self.rules, plan, actual)
                for status in ("failure", "skipped", "cancelled", ""):
                    with self.assertRaises(ValueError):
                        validate_group_results(self.rules, plan, {**actual, "native2": status})
                with self.assertRaises(ValueError):
                    validate_group_results(self.rules, plan,
                                           {k:v for k,v in actual.items() if k != "native2"})
                malformed = copy.deepcopy(plan)
                malformed["core"]["native2"] = False
                with self.assertRaises(ValueError):
                    expected_groups(self.rules, malformed)
                malformed = copy.deepcopy(plan)
                malformed["core"]["siglus"] = True
                with self.assertRaises(ValueError):
                    expected_groups(self.rules, malformed)
                for legacy in ("native/cores/siglus/src/lib.rs",
                               "native/cores/ethornell/src/render_plan.rs",
                               "addons/urgal_core/render/urgal_rd_affine_executor.gd",
                               "apps/entis/godot_port/scripts/csx_host.gd"):
                    prior = public_plan(self.rules, event, "main", [legacy])
                    mixed = public_plan(self.rules, event, "main", [legacy, native])
                    self.assertFalse(prior["native2_features"]["siglus_upstream"])
                    self.assertTrue(mixed["native2_features"]["siglus_upstream"])
                    self.assertEqual({k: v for k, v in mixed.items() if k != "native2_features"},
                                     {k: v for k, v in prior.items() if k != "native2_features"})
                    self.assertTrue(mixed["core"]["native2"])
                for control in ("tools/ci_route.py", ".github/workflows/asset-free-runtime.yml",
                                "new_unknown.data"):
                    full = public_plan(self.rules, event, "main", [native, control])
                    self.assertEqual(full["scope"], "full")
                    self.assertTrue(all(expected_groups(self.rules, full).values()))
        for paths in ([native], None, [native, "engines/kogado_hy/run.gd"]):
            plan = public_plan(self.rules, "pull_request", "main", paths)
            self.assertTrue(plan["native2_features"]["siglus_upstream"])
            for value in (None, "true", 1):
                malformed = copy.deepcopy(plan)
                malformed["native2_features"]["siglus_upstream"] = value
                with self.assertRaises(ValueError):
                    expected_groups(self.rules, malformed)
        for paths in ([native], None):
            plan = public_plan(self.rules, "pull_request", "main", paths)
            plan["native2_features"] = dict.fromkeys(plan["native2_features"], False)
            with self.assertRaises(ValueError):
                expected_groups(self.rules, plan)
        docs = public_plan(self.rules, "pull_request", "main", ["native/runtime2/README.md"])
        self.assertFalse(any(expected_groups(self.rules, docs).values()))
        self.assertFalse(docs["native2_features"]["siglus_upstream"])
        manual = public_plan(self.rules, "workflow_dispatch", "", [], "full-regression",
                             runtime_only_dispatch=True)
        self.assertFalse(expected_groups(self.rules, manual)["native2"])

    def test_native2_job_requires_real_locked_backend_witnesses(self):
        workflow = (POLICY.parents[1] / ".github/workflows/asset-free-runtime.yml").read_text()
        lane = workflow.split("  public-native2:\n", 1)[1].split("  public-native2-siglus-upstream:\n", 1)[0]
        self.assertIn("needs.scope.outputs.run_native2_group == 'true'", lane)
        self.assertNotIn("continue-on-error", lane)
        self.assertIn('CARGO_TARGET_DIR=%s/native2-target', lane)
        self.assertIn("bash tools/asset_free_ci_guard.sh", lane)
        self.assertIn("toolchain: 1.101.0", lane)
        for command in ("fmt --all -- --check", "clippy --locked --all-targets -- -D warnings",
                        "test --locked --all-targets", "build --locked"):
            self.assertIn("cargo +1.101.0 " + command, lane)
        for backend in ("Vulkan", "Gl"):
            self.assertIn(f"gpu PASS backend={backend} type=Cpu adapter=.*llvmpipe.* frames=3 pixels_checked=384", lane)
        self.assertIn("audio PASS backend=Null rate=48000 frames=1024", lane)
        self.assertIn("APT::Update::Error-Mode=any", lane)
        self.assertNotIn("siglus-upstream", lane)
        self.assertNotIn("ethornell-adapter/ci_gate.py", lane)

    def test_native2_engine_routes_require_independent_parallel_results(self):
        siglus_files = ("native/runtime2/src/siglus.rs",
                        "native/runtime2/src/siglus_time.rs", "native/runtime2/src/siglus_direct.rs",
                        "native/runtime2/src/siglus_generated.rs", "native/runtime2/src/siglus_window.rs")
        eth_files = ("native/runtime2/ethornell-adapter/Cargo.toml",
                     "native/runtime2/ethornell-adapter/Cargo.lock",
                     "native/runtime2/ethornell-adapter/src/lib.rs",
                     "native/runtime2/ethornell-adapter/tests/upstream_embedded.rs",
                     "native/runtime2/ethornell-adapter/ci_gate.py",
                     "native/runtime2/ethornell-adapter/src/generated_player.rs",
                     "native/runtime2/ethornell-adapter/tests/interactive_player.rs",
                     "native/runtime2/src/ethornell_window.rs",
                     "native/runtime2/src/ethornell_player.rs",
                     "native/runtime2/spikes/ethornell-window-player-x11.py")
        shared_files = ("native/runtime2/Cargo.toml", "native/runtime2/Cargo.lock",
                        "native/runtime2/src/main.rs", "native/runtime2/spikes/siglus-window-player-x11.py",
                        "native/runtime2/src/gpu.rs", "native/runtime2/src/audio.rs",
                        "native/runtime2/src/session.rs", "native/runtime2/new_unknown.rs")
        eng = ("native2_siglus_upstream", "native2_ethornell_upstream")
        for event in ("pull_request", "push"):
            for path, expected in (*((p, (True, False)) for p in siglus_files),
                                   *((p, (False, True)) for p in eth_files),
                                   *((p, (True, True)) for p in shared_files)):
                with self.subTest(event=event, path=path):
                    for extra in ([], ["native/cores/siglus/src/lib.rs"]):
                        plan = public_plan(self.rules, event, "main", [path, *extra])
                        flags = expected_groups(self.rules, plan)
                        self.assertEqual(tuple(flags[g] for g in eng), expected)
                        self.assertTrue(flags["native2"] and flags["native2_flutter"])
                        if path in siglus_files + eth_files or path == "native/runtime2/spikes/siglus-window-player-x11.py":
                            self.assertEqual(flags["native2_android"], path in (
                                "native/runtime2/ethornell-adapter/Cargo.toml",
                                "native/runtime2/ethornell-adapter/src/lib.rs",
                                "native/runtime2/ethornell-adapter/src/generated_player.rs",
                                "native/runtime2/src/ethornell_player.rs"))
                        self.assertEqual(plan["scope"], "applicable" if extra else "native2-only")
                        actual = {g: "success" if v else "skipped" for g,v in flags.items()}
                        validate_group_results(self.rules, plan, actual)
                        for group, enabled in zip(eng, expected):
                            for bad in ("failure", "cancelled", "", "skipped" if enabled else "success"):
                                with self.assertRaises(ValueError):
                                    validate_group_results(self.rules, plan, {**actual, group: bad})
                            with self.assertRaises(ValueError):
                                validate_group_results(self.rules, plan, {k:v for k,v in actual.items() if k != group})
        full = public_plan(self.rules, "pull_request", "main", None)
        for feature in full["native2_features"]:
            bad = copy.deepcopy(full)
            bad["native2_features"][feature] = False
            with self.assertRaises(ValueError):
                expected_groups(self.rules, bad)
        legacy = public_plan(self.rules, "pull_request", "main", ["native/cores/siglus/src/lib.rs"])
        self.assertFalse(any(legacy["native2_features"].values()))
        for event, ref in (("pull_request", "refs/pull/123/merge"), ("push", "refs/heads/main")):
            plan = public_plan(self.rules, event, "main", [siglus_files[0]])
            env = {"GITHUB_EVENT_NAME": event, "GITHUB_REF":ref, "GITHUB_REPOSITORY":"SMlc666/urgal"}
            admit_caller(plan, env)
            with self.assertRaises(ValueError):
                admit_caller(plan, {**env, "GITHUB_REPOSITORY":"unknown/fork"})

    def test_native2_p4_exact_isolated_routes_preserve_strict_combined_coverage(self):
        root = POLICY.parents[1]
        reviewed = set(NATIVE2_SEMANTICS_FILES)
        self.assertEqual(reviewed, {
            str(path.relative_to(root)) for prefix in ("native/runtime2/hy", "native/runtime2/entis-adapter")
            for path in (root / prefix).rglob("*")
            if path.is_file() and not path.name.endswith(".md") and "target" not in path.parts
        } | {"native/runtime2/tests/hy_calendar.rs", "native/runtime2/tests/hy_generated.rs",
             "native/runtime2/spikes/hy-window-player-x11.py",
             "native/runtime2/spikes/hy-system-recovery-x11.py", "native/runtime2/spikes/test_hy_window_player_x11.py",
             "native/runtime2/tests/entis_blank_gpu.rs",
             "native/runtime2/tests/entis_native_owner.rs",
             "native/runtime2/spikes/entis-window-player-x11.py",
             "native/runtime2/spikes/test_entis_window_player_x11.py",
             "native/runtime2/spikes/install-test-godot48.sh"})
        engines = {"native2_siglus_upstream", "native2_ethornell_upstream"}
        unknown = ("native/runtime2/hy/future.rs",
                   "native/runtime2/entis-adapter/src/future.rs",
                   "native/runtime2/tests/unknown.rs",
                   "native/runtime2/src/session.rs")
        for event, ref in (("pull_request", "refs/pull/123/merge"), ("push", "refs/heads/main")):
            for path in sorted(reviewed - NATIVE2_FLUTTER_ENTIS_WITNESS):
                with self.subTest(event=event, path=path):
                    plan = public_plan(self.rules, event, "main", [path, "docs/CI.md"])
                    shipping = android_entis_dependency(path)
                    self.assertEqual(plan["scope"], "native2-only" if shipping else "native2-semantics-only")
                    flags = expected_groups(self.rules, plan)
                    expected_groups_for_path = {"native2", "native2_android"} if shipping else {"native2"}
                    self.assertEqual({g for g, enabled in flags.items() if enabled}, expected_groups_for_path)
                    exact = {g: "success" if enabled else "skipped" for g, enabled in flags.items()}
                    validate_group_results(self.rules, plan, exact)
                    admit_caller(plan, {"GITHUB_EVENT_NAME": event, "GITHUB_REF": ref,
                                       "GITHUB_REPOSITORY": "SMlc666/urgal"})
                    tested_groups = engines | {"native2"} | ({"native2_android"} if shipping else set())
                    for group in tested_groups:
                        for bad in ("failure", "cancelled", "", "skipped" if flags[group] else "success"):
                            with self.assertRaises(ValueError):
                                validate_group_results(self.rules, plan, {**exact, group: bad})
                        with self.assertRaises(ValueError):
                            validate_group_results(self.rules, plan, {k: v for k, v in exact.items() if k != group})
                    for legacy in ("native/cores/siglus/src/lib.rs", "apps/entis/godot_port/scripts/csx_host.gd"):
                        mixed = public_plan(self.rules, event, "main", [path, legacy])
                        prior = public_plan(self.rules, event, "main", [legacy])
                        if shipping:
                            self.assertTrue(expected_groups(self.rules, mixed)["native2_android"])
                            self.assertEqual(
                                {g:v for g,v in expected_groups(self.rules, mixed).items() if g != "native2_android"},
                                {g:v for g,v in expected_groups(self.rules, prior).items() if g != "native2_android"})
                        else:
                            self.assertEqual(mixed, prior)
            for path in unknown:
                plan = public_plan(self.rules, event, "main", [path, *reviewed])
                self.assertEqual(plan["scope"], "native2-only")
                self.assertTrue(all(expected_groups(self.rules, plan)[g] for g in engines | {"native2"}))
            for control in ("tools/ci_route.py", ".github/workflows/asset-free-runtime.yml", "new_unknown.data"):
                full = public_plan(self.rules, event, "main", [control, *reviewed])
                self.assertEqual(full["scope"], "full")
                self.assertTrue(all(expected_groups(self.rules, full).values()))
            for path, expected in (
                    ("native/runtime2/src/siglus.rs", { "native2", "native2_siglus_upstream", "native2_flutter", "native2_android" }),
                    ("native/runtime2/ethornell-adapter/src/lib.rs", { "native2", "native2_ethornell_upstream", "native2_flutter", "native2_android" })):
                plan = public_plan(self.rules, event, "main", [path, *reviewed])
                self.assertEqual({g for g, enabled in expected_groups(self.rules, plan).items() if enabled}, expected)
            semantics = public_plan(self.rules, event, "main", [p for p in reviewed - NATIVE2_FLUTTER_ENTIS_WITNESS if not android_entis_dependency(p)])
            for feature in semantics["native2_features"]:
                malformed = copy.deepcopy(semantics)
                malformed["native2_features"][feature] = True
                with self.assertRaises(ValueError):
                    expected_groups(self.rules, malformed)
            for group, lane in (("core", "native2"), ("core", "siglus"), ("runtime", "run_quick_guards")):
                malformed = copy.deepcopy(semantics)
                malformed[group][lane] = not malformed[group][lane]
                with self.assertRaises(ValueError):
                    expected_groups(self.rules, malformed)

    def test_native2_entis_shell_witness_reuses_exact_native_fixture_routes(self):
        self.assertTrue(NATIVE2_FLUTTER_ENTIS_WITNESS <= NATIVE2_SEMANTICS_FILES)
        self.assertEqual(len(NATIVE2_FLUTTER_ENTIS_WITNESS), 4)
        for event, ref in (("pull_request", "refs/pull/123/merge"), ("push", "refs/heads/main")):
            for path in sorted(NATIVE2_FLUTTER_ENTIS_WITNESS):
                with self.subTest(event=event, path=path):
                    plan = public_plan(self.rules, event, "main", [path])
                    self.assertEqual(plan["scope"], "native2-only")
                    flags = expected_groups(self.rules, plan)
                    required = {"native2", "native2_flutter"}
                    if android_entis_dependency(path):
                        required.add("native2_android")
                    self.assertEqual({g for g, v in flags.items() if v}, required)
                    exact = {g: "success" if v else "skipped" for g, v in flags.items()}
                    validate_group_results(self.rules, plan, exact)
                    admit_caller(plan, {"GITHUB_EVENT_NAME": event, "GITHUB_REF": ref,
                                       "GITHUB_REPOSITORY": "SMlc666/urgal"})
                    for group in required:
                        for bad in ("failure", "cancelled", "skipped", ""):
                            with self.assertRaises(ValueError):
                                validate_group_results(self.rules, plan, {**exact, group: bad})
                        with self.assertRaises(ValueError):
                            validate_group_results(self.rules, plan, {k: v for k, v in exact.items() if k != group})

    def test_native2_p4_foundation_requires_exact_same_run_test_receipts(self):
        workflow = (POLICY.parents[1] / ".github/workflows/asset-free-runtime.yml").read_text()
        lane = workflow.split("  public-native2:\n", 1)[1].split("  public-native2-siglus-upstream:\n", 1)[0]
        self.assertIn('cargo +1.101.0 test --locked --all-targets | tee "$RUNNER_TEMP/native2-foundation-tests.txt"', lane)
        self.assertIn('grep -Fx "test $test ... ok" "$RUNNER_TEMP/native2-foundation-tests.txt"', lane)
        self.assertIn("cargo +1.101.0 fmt --manifest-path entis-adapter/Cargo.toml --all -- --check", lane)
        self.assertIn("cargo +1.101.0 clippy --manifest-path entis-adapter/Cargo.toml --locked --offline --all-targets -- -D warnings", lane)
        self.assertIn("cargo +1.101.0 test --manifest-path entis-adapter/Cargo.toml --locked --offline --test generated_image | tee", lane)
        self.assertIn('grep -Fx "test $test ... ok" "$RUNNER_TEMP/native2-entis-tests.txt"', lane)
        self.assertIn("6 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out;", lane)
        self.assertIn("authored_table_truncates_at_first_nul_before_cp932_unit_count", lane)
        self.assertIn("cargo +1.101.0 test --manifest-path entis-adapter/Cargo.toml --locked --offline --test generated_container | tee", lane)
        self.assertIn('grep -Fx "test $test ... ok" "$RUNNER_TEMP/native2-entis-container-tests.txt"', lane)
        self.assertIn("5 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out;", lane)
        for receipt in (
                "sr01_image_admits_exact_generated_halt_and_reserved_string",
                "sr01_image_text_table_feeds_authored_novel_commit",
                "sr01_function_body_admission_respects_padding_and_signed_immediates",
                "sr01_image_rejects_malformed_size_count_overlap_and_records_transactionally",
                "sr01_image_accepts_nonoverlapping_reversed_tables_and_exact_count_limits",
                "initialized_primitive_storage_and_duplicate_lookup",
                "exact_pure_instance_defaults_and_case_sensitive_constructor",
                "explicit_host_and_constructor_refusal_after_code_admission",
                "descriptor_errors_and_physical_section_precedence",
                "unresolved_placeholders_tail_and_bounded_depth"):
            self.assertIn(receipt, lane)
        self.assertIn("78 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out;", lane)
        self.assertIn("cargo +1.101.0 test --manifest-path entis-adapter/Cargo.toml --locked --offline --test generated_storage | tee", lane)
        self.assertIn('grep -Fx "test $test ... ok" "$RUNNER_TEMP/native2-entis-storage-tests.txt"', lane)
        for receipt in ("sr01_vm_relative_call_preserves_stack_and_live_return_register",
                        "sr01_vm_branch_targets_are_signed_opcode_relative_and_condition_pop_is_exact",
                        "sr01_vm_bounds_and_fault_order_match_generated_recursive_fixture",
                        "sr01_vm_growth_limits_and_unsupported_ops_are_explicit",
                        "sr01_vm_generated_stack_vectors_match_independent_materialized_oracle",
                        "sr01_vm_nested_relative_return_is_lifo_and_does_not_prevalidate_saved_pc",
                        "executes_all_scalar_arithmetic_selectors_and_types",
                        "executes_scalar_unary_compare_and_source_defaults",
                        "branches_preserve_source_taken_condition_and_stack_behavior",
                        "admitted_storage_refs_conststr_and_missing_names",
                        "source_error_order_and_explicit_unsupported_stop",
                        "sr01_vm_arithmetic_matches_signed_source_vectors",
                        "sr01_vm_arithmetic_consumes_before_pushing_at_full_stack",
                        "sr01_vm_calendar_dispatches_bound_valid_states_and_preserves_reset",
                        "sr01_vm_calendar_limits_and_unqualified_states_are_explicit",
                        "sr01_vm_text_bound_host_commits_once_and_consumes_separate_click",
                        "sr01_vm_text_novel_deferred_analysis_and_unbound_are_explicit",
                        "sr01_named_call_restores_popped_cells_and_truncated_register",
                        "sr01_named_call_failures_and_first_exact_definition_are_distinct",
                        "sr01_named_call_uses_declared_record_geometry_not_body_length",
                        "sr01_slot_banks_signed32_bounds_and_reset_preserve_values",
                        "sr01_slot_banks_underflow_full_read_and_external_bank_refusal",
                        "sr01_system_flags_explicit_shared_profile_boolean_dirty_semantics",
                        "sr01_system_flags_underflow_full_read_invalid_wide_index_and_dirty_latch",
                        "sr01_string_variables_canonical_interpolation_and_dynamic_named_call",
                        "sr01_string_interpolation_nonrecursive_wide_index_and_display_template",
                        "sr01_string_unicode_scalar_expansion_limit_and_original_template_fallback",
                        "sr01_cross_image_calls_restore_exact_image_and_nested_same_image_frame",
                        "sr01_cross_image_admission_failure_and_reset_do_not_install_wrong_image",
                        "sr01_cross_image_capacity_preflight_never_calls_resolver",
                        "sr01_cross_image_text_exact_digest_and_generation_restore",
                        "sr01_choice_authored_operands_mask_navigation_and_one_shot_receipt",
                        "sr01_choice_underflow_full_stack_and_reset_epoch_remain_distinct",
                        "sr01_hosted_timer_requires_negative_unlock_and_separate_resume_delivery",
                        "sr01_timer_analysis_signed_charge_underflow_and_reset_generation",
                        "sr01_text_visibility_novel_motion_uses_nonzero_delivery_not_batch_ticks",
                        "sr01_text_mode_confirm_override_and_separate_release_delivery",
                        "sr01_text_position_exact_cp932_cells_rows_and_invalid_coordinates",
                        "scalar_store_mutates_named_references_without_reindexing",
                         "scalar_store_coercion_error_order_and_dictionary_capacity",
                        "script_call_frames_and_reference_ownership",
                         "script_frame_scopes_defaults_and_limits",
                        "scalar_local_declarations_and_initializer_latch",
                        "scalar_local_reference_writes_and_capacity",
                        "live_array_elements_and_retained_owner_identity",
                        "live_array_growth_index_failures_and_explicit_cycle_stop",
                        "live_hash_typed_keys_and_grouped_data_ownership",
                        "live_hash_capacity_mixed_alias_and_cycle_refusals",
                        "compound_array_add_shallow_ownership_and_error_side_effects",
                        "compound_numeric_defaults_truthiness_and_explicit_comparison_boundary",
                        "compound_structural_equality_is_type_strict_and_owner_aware",
                        "compound_text_formatting_escapes_order_and_bounds",
                        "script_exception_unwinds_frame_stack_and_lexical_ownership",
                        "script_exception_ordinary_errors_and_scope_limits",
                        "pure_object_fields_placeholder_order_and_reference_identity",
                        "pure_object_named_and_indexed_capacities_and_constructor_boundaries",
                        "pure_member_dispatch_current_owner_and_inheritance",
                        "pure_member_null_errors_get_type_and_checked_declaration_cap",
                        "pure_constructor_shared_state_and_isolated_continuation",
                        "pure_constructor_failures_and_nested_budget",
                        "runtime_storage_constructors_preserve_order_and_live_initial_aliases",
                        "runtime_storage_failure_keeps_prior_effects_and_stops_entry",
                        "pure_startup_prologues_and_named_entry_replacement",
                        "pure_startup_first_prologue_failure_and_sync_budget"):
            self.assertIn(receipt, lane)
        self.assertIn("cargo +1.101.0 test --manifest-path entis-adapter/Cargo.toml --locked --offline --test generated_execution | tee", lane)
        self.assertIn('grep -Fx "test $test ... ok" "$RUNNER_TEMP/native2-entis-execution-tests.txt"', lane)
        self.assertIn("61 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out;", lane)
        # Every actual source-declared test is required in the selected same-run gate.
        generated_hy = (POLICY.parents[1] / "native/runtime2/tests/hy_calendar.rs").read_text()
        hy_names = re.findall(r"(?m)^#\[test\]\nfn ([A-Za-z0-9_]+)\(", generated_hy)
        self.assertEqual(len(hy_names), 78)
        for test in hy_names:
            self.assertIn(test, lane)
        oracle_dir = POLICY.parents[1] / "native/runtime2/hy/source_oracle"
        script = (oracle_dir / "run.sh").read_text()
        families = re.findall(r"(?m)^run_pair ([a-z_]+) ([0-9]+) ", script)
        self.assertEqual(len(families), 20)
        self.assertEqual({name for name, _ in families} | {"arithmetic"},
                         {p.stem.removeprefix("generate_") for p in oracle_dir.glob("generate_*.py")})
        self.assertEqual(sum(int(count) for _, count in families) + 6933, 8983)
        self.assertIn('cmp "$native" "$old"', script)
        self.assertIn("run_pair calendar 128 'CALENDAR|DISPLAY|RESET' HY_CALENDAR_ORACLE --display", script)
        self.assertIn("arithmetic_profiles.py", script)
        profiles = (oracle_dir / "arithmetic_profiles.py").read_text()
        self.assertIn("HY_LEGACY_ARITH_CASES=6933", profiles)
        self.assertIn("4.7.stable.official.5b4e0cb0f", profiles)
        self.assertIn("4.8.stable.official.6b1d9928d", profiles)
        self.assertIn("HY_ARITH_PROFILE=PASS godot=4.7 defined=6931 isolated_overflow=2", lane)
        self.assertIn("HY_ARITH_PROFILE=PASS godot=4.8 defined=6933", lane)
        self.assertIn("HY_ARITH_PROFILE_CRASH=PASS godot=4.7 case=650 opcode=0x14 signal=8 exit=SIGABRT", lane)
        self.assertIn("HY_ARITH_PROFILE_CRASH=PASS godot=4.7 case=1183 opcode=0x15 signal=8 exit=SIGABRT", lane)
        self.assertIn('cmp "$work/choice-owner-native.log" "$work/choice-owner-old.log"', script)
        self.assertIn('cmp "$work/choice-owner-expected.log" "$work/choice-owner-native.log"', script)
        self.assertIn("30fe56746ac7c484f2103f5e7106f99eab066f22486067d5910f2d39d0183b1c", script)
        self.assertIn("HY_GENERATED_CHOICE_DIFFERENTIAL=PASS branches=2 receipts=2", script)
        self.assertIn("9 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out;", lane)
        generated_owner = (POLICY.parents[1] / "native/runtime2/tests/hy_generated.rs").read_text()
        owner_names = re.findall(r"(?m)^#\[test\]\nfn ([A-Za-z0-9_]+)\(", generated_owner)
        self.assertEqual(len(owner_names), 8) # plus nested internal owner test
        for test in owner_names:
            self.assertIn(test, lane)
        for receipt in (
            "generated_hy_actual_scene_stage_read_and_input_require_exact_presentation",
            "generated_hy_suspended_reveal_never_commits_read_or_accepts_input",
            "generated_hy_suspended_stage_never_releases_or_dispatches",
            "generated_hy_held_ctrl_reports_only_its_actual_click_dispatch",
            "hy::generated::tests::generated_intermediate_stage_cannot_release_on_frozen_frame",
            "HY_SOURCE_DIFFERENTIAL=PASS families=21 cases=8983",
            'bash hy/source_oracle/run.sh "$GODOT_BIN" "$GODOT48_BIN"',
            "python3 -B -m unittest discover -s spikes -p test_hy_window_player_x11.py",
            "hy gpu encoder PASS backend=Vulkan type=Cpu",
            "hy gpu encoder PASS backend=Gl type=Cpu",
            "native2 generated Hy player PASS backend=vulkan full_frames=3 pixels_checked=268800 reads=2 clicks=2 focus_resume=1 resize=1 stale_input=0 closed=1",
            "native2 generated Hy player PASS backend=gl full_frames=3 pixels_checked=268800 reads=2 clicks=2 focus_resume=1 resize=1 stale_input=0 closed=1",
            "HY_GENERATED_BRANCH selected=0 asset=110 text=ONE actor=0",
            "HY_GENERATED_BRANCH selected=2 asset=120 text=NEXT actor=1",
            "HY_GENERATED_CHOICE_DIFFERENTIAL=PASS branches=2 receipts=2",
            "window::bootstrap_tests::generated_hy_choice_input_is_one_edge_and_retires_without_replay ... ok",
            'spikes/hy-window-player-x11.py "$bin" vulkan choice',
            'spikes/hy-window-player-x11.py "$bin" gl choice',
            "native2 generated Hy choice PASS backend=vulkan branches=2 full_frames=11 pixels_checked=883200 reads=4 choices=2 stale_input=0 closed=2",
            "native2 generated Hy choice PASS backend=gl branches=2 full_frames=11 pixels_checked=883200 reads=4 choices=2 stale_input=0 closed=2",
        ):
            self.assertIn(receipt, lane)
        self.assertIn("fixture_renderer::tests::generated_scissor_matches_existing_even_odd_and_single_pixel_geometry ... ok", lane)
        self.assertIn("external_owner_uses_the_shared_session_and_target_gate ... ok", lane)
        self.assertIn('cargo +1.101.0 test --locked --doc | tee "$RUNNER_TEMP/native2-foundation-doc-tests.txt"', lane)
        self.assertIn(r"src/session\.rs - session::Session", lane)
        self.assertIn(r"src/target_gate\.rs - target_gate::TargetGate", lane)
        self.assertIn("2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out;", lane)
        self.assertIn("Restore pinned Godot 4.7 archive for test-only Entis oracle", lane)
        self.assertIn("godot-4.7-linux-x86_64-0b1a6c54c2c619c12e169fe9241edda4b81080b519451cec2984bf0d2c6cb73c", lane)
        self.assertIn("run: bash apps/entis/godot_port/tools/install_ci_godot.sh", lane)
        self.assertIn('GODOT="$GODOT_BIN" python3 -B tests/container_oracle/run.py --runtime-storage | tee', lane)
        self.assertIn('GODOT="$GODOT_BIN" python3 -B tests/container_oracle/run.py --startup | tee', lane)
        self.assertIn("ENTIS_CSX_RUNTIME_STORAGE_DIFFERENTIAL=PASS cases=92 accepted=81 rejected=11", lane)
        self.assertIn("ENTIS_CSX_STARTUP_DIFFERENTIAL=PASS cases=15 receipts=178", lane)
        self.assertNotIn("tests/oracle/run.py", lane)
        self.assertNotIn("continue-on-error", lane)

    def test_native2_entis_generated_owner_requires_real_shared_target_receipts(self):
        root = POLICY.parents[1]
        workflow=(root/".github/workflows/asset-free-runtime.yml").read_text()
        lane=workflow.split("  public-native2:\n",1)[1].split("  public-native2-siglus-upstream:\n",1)[0]
        self.assertIn("test generated_entis_owner_only_accepts_current_prepared_frame_and_anchored_input ... ok",lane)
        self.assertIn('GODOT="$GODOT48_BIN" python3 -B tests/container_oracle/run.py --native-owner-geometry | tee',lane)
        self.assertIn("ENTIS_CSX_NATIVE_OWNER_DIFFERENTIAL=PASS cases=1 steps=85 revisions=3 pixels=144 final_stage=2",lane)
        self.assertEqual(lane.count("cargo +1.101.0 test --locked --test entis_native_owner -- --ignored --show-output | tee"),2)
        self.assertIn("test generated_entis_owner_actual_gpu_resize_and_retirement ... ok",lane)
        self.assertIn("submissions=5 redraws=3 resized=1 retired=2 pixels=4896 physical_present=false cpu_frame_upload=false",lane)
        self.assertIn("python3 -B -m unittest discover -s spikes -p test_entis_window_player_x11.py",lane)
        for backend in ("vulkan","gl"):
            self.assertIn(f'python3 -B spikes/entis-window-player-x11.py "$bin" {backend} | tee',lane)
            self.assertIn(f"native2 generated Entis player PASS backend={backend} full_frames=4 pixels_checked=364800 redraws=3 input=2 focus_resume=1 resize=1 stale_input=0 closed=1",lane)
        self.assertNotIn("continue-on-error",lane)
        renderer=(root/"native/runtime2/src/entis.rs").read_text()
        self.assertIn("pub struct SceneEncoder",renderer)
        self.assertIn("pub struct WindowRenderer",renderer)
        gpu=(root/"native/runtime2/tests/entis_blank_gpu.rs").read_text()
        self.assertIn("SceneEncoder::new",gpu)
        self.assertNotIn("struct AlphaPlanEncoder",gpu)
        self.assertNotIn("struct SolidPlanEncoder",gpu)

    def test_native2_entis_versioned_source_and_gpu_gate_is_exact(self):
        root = POLICY.parents[1]
        workflow = (root / ".github/workflows/asset-free-runtime.yml").read_text()
        lane = workflow.split("  public-native2:\n", 1)[1].split("  public-native2-siglus-upstream:\n", 1)[0]
        source=(root / "native/runtime2/entis-adapter/tests/generated_execution.rs").read_text()
        import re
        names=re.findall(r"^#\[test\]\nfn ([a-z0-9_]+)\(",source,re.M)
        self.assertEqual(len(names),61)
        self.assertEqual(len(set(names)),61)
        self.assertTrue(all(name in lane for name in names))
        self.assertIn("cargo +1.101.0 test --manifest-path entis-adapter/Cargo.toml --locked --offline --lib | tee",lane)
        for name in ("native_bitmap_cells_overwrite_clear_limit_and_reset","native_bitmap_stored_alpha_and_effective_opacity"):
            self.assertIn(f"test host_scene::tests::{name} ... ok",lane)
        self.assertIn("Restore pinned Godot 4.7 archive",lane)
        self.assertIn("Restore pinned Godot 4.8 archive",lane)
        self.assertIn("bash spikes/install-test-godot48.sh",lane)
        installer=(root/"native/runtime2/spikes/install-test-godot48.sh").read_text()
        self.assertIn('readonly archive_sha256="df6cc1aa1dab73ae61bfe9607a4cbcd8e9d8312f1c2792bc7234c2c3bb3b8893"',installer)
        self.assertIn('readonly expected_version="4.8.stable.official.6b1d9928d"',installer)
        self.assertIn("sha256sum --check --status",installer)
        self.assertEqual(lane.count("godot-4.8-linux-x86_64-df6cc1aa1dab73ae61bfe9607a4cbcd8e9d8312f1c2792bc7234c2c3bb3b8893"),2)
        self.assertIn("success() && github.repository == 'SMlc666/urgal' && github.event_name == 'push' && github.ref == 'refs/heads/main' && steps.godot48_cache.outputs.cache-hit != 'true'",lane)
        for flag, receipt in [
            ("--execution","ENTIS_CSX_EXECUTION_DIFFERENTIAL=PASS cases=11204 steps=48726 halted=10847 errors=356 running=1"),
            ("--window-updates","ENTIS_CSX_WINDOW_UPDATES_DIFFERENTIAL=PASS cases=132 steps=738 halted=120 errors=12 redraw_revisions=122"),
            ("--host-scene","ENTIS_CSX_HOST_SCENE_DIFFERENTIAL=PASS cases=93 steps=1094 halted=93 errors=0 running=0"),
            ("--observe-4.7-geometry","ENTIS_CSX_4_7_GEOMETRY_OBSERVATION=PASS cases=118 rgba_only_differences=58"),
        ]:
            self.assertIn(f'GODOT="$GODOT_BIN" python3 -B tests/container_oracle/run.py {flag} | tee',lane)
            self.assertIn(receipt,lane)
        for flag,receipt in [
            ("--observe-4.8-execution","ENTIS_CSX_4_8_EXECUTION_OBSERVATION=PASS cases=11204 abs_nan_sign_differences=2"),
            ("--host-geometry","ENTIS_CSX_HOST_GEOMETRY_DIFFERENTIAL=PASS cases=118 steps=6515 halted=118 frames=123 pixels=6960"),
        ]:
            self.assertIn(f'GODOT="$GODOT48_BIN" python3 -B tests/container_oracle/run.py {flag} | tee',lane)
            self.assertIn(receipt,lane)
        self.assertIn('GODOT="$GODOT48_BIN" GODOT47="$GODOT_BIN" python3 -B tests/container_oracle/run_opacity_probe.py --observe-4.7 | tee',lane)
        self.assertIn("ENTIS_SOURCE_OPACITY_PROBE=PASS cases=98304 rational_differences=20 stored_alpha=257 bitmap_cases=98304",lane)
        self.assertIn("ENTIS_SOURCE_OPACITY_4_7_OBSERVATION=PASS op_differences=91917 stored_differences=128 bitmap_differences=94593",lane)
        self.assertEqual(lane.count("cargo +1.101.0 test --locked --test entis_blank_gpu -- --ignored --show-output | tee"),2)
        self.assertIn("native2-entis-gpu-vulkan.txt",lane)
        self.assertIn("native2-entis-gpu-gl.txt",lane)
        self.assertIn("test generated_entis_blank_scene_gpu_owner_exact_legacy_pixels ... ok",lane)
        self.assertIn("test generated_entis_opacity_gpu_exact_source_byte_probe ... ok",lane)
        self.assertIn("authored_redraws=8 submissions=8 pixels=462 physical_present=false",lane)
        self.assertIn("generated_cases=196608 cpu_frame_upload=false",lane)
        self.assertNotIn("continue-on-error",lane)

    def test_native2_combined_hy_entis_profiles_share_one_verified_installer_and_save_last(self):
        workflow = (POLICY.parents[1] / ".github/workflows/asset-free-runtime.yml").read_text()
        lane = workflow.split("  public-native2:\n", 1)[1].split("  public-native2-siglus-upstream:\n", 1)[0]
        installer = "      - name: Install exact official Godot 4.8 test-only source profile"
        restore = "      - name: Restore pinned Godot 4.8 archive"
        save = "      - name: Save exact test-only Godot 4.8 archive after successful canonical main"
        self.assertEqual(lane.count(installer), 1)
        self.assertEqual(lane.count(restore), 1)
        self.assertEqual(lane.count(save), 1)
        self.assertEqual(lane.count("bash spikes/install-test-godot48.sh"), 1)
        for gate in ("Require actual generated Entis runtime storage and startup differential",
                     "Require actual generated Hy old-source differential",
                     "Require actual Entis generated Vulkan and surfaceless GL byte and scene witnesses",
                     "Require actual generated Hy owner GPU and X11 full-frame/input witnesses",
                     "Require actual generated Hy choice branches on both owned X11 backends"):
            position = lane.index("      - name: "+gate)
            self.assertLess(lane.index(installer), position)
            self.assertLess(position, lane.index(save))
        self.assertEqual(lane.rsplit("      - name:", 1)[1].splitlines()[0].strip(),
                         "Save exact test-only Godot 4.8 archive after successful canonical main")
        self.assertIn('bash hy/source_oracle/run.sh "$GODOT_BIN" "$GODOT48_BIN"', lane)

    def test_native2_bounded_apt_uses_same_canonical_signed_source_from_all_workdirs(self):
        root = POLICY.parents[1]
        workflow = (root / ".github/workflows/asset-free-runtime.yml").read_text()
        common = "build-essential libclang-dev mesa-vulkan-drivers libgl1-mesa-dri libegl1 libegl-mesa0 libgles2 "
        lanes = {
            "public-native2": ("native/runtime2", 11, common + "strace xvfb xauth xdotool libx11-6 libxkbcommon-x11-0 curl unzip x11-apps x11-utils"),
            "public-native2-siglus-upstream": ("native/runtime2", 11, common + "libx11-6 libxkbcommon-x11-0 xvfb xauth xdotool x11-apps"),
            "public-native2-ethornell-upstream": ("native/runtime2", 11, common + "fonts-noto-cjk fontconfig libx11-6 libxkbcommon-x11-0 xvfb xauth xdotool x11-apps"),
            "public-native2-android": (".", 12, "build-essential libclang-dev python3-pil acl"),
        }
        self.assertEqual(workflow.count("NATIVE2_APT_SOURCE=CANONICAL_NOBLE_DIRECT"), 4)
        self.assertEqual(workflow.count("Dir::Etc::sourcelist=/etc/apt/sources.list.d/ubuntu.sources"), 2)
        with tempfile.TemporaryDirectory() as tmp:
            temporary = Path(tmp)
            sudo = temporary / "sudo"
            sudo.write_text("#!/usr/bin/env python3\nimport json,os,sys\na=sys.argv[1:]\nwith open(os.environ['APT_TEST_LOG'],'a') as f: f.write(json.dumps(a)+'\\n')\nif 'update' in a: sys.exit(int(os.environ['APT_TEST_STATUS']))\n")
            sudo.chmod(0o755)
            log = temporary / "argv.jsonl"
            for name, (workdir, minutes, specs) in lanes.items():
                with self.subTest(lane=name):
                    lane = workflow.split(f"  {name}:\n", 1)[1]
                    lane = re.split(r"^  [a-z0-9-]+:\n", lane, maxsplit=1, flags=re.M)[0]
                    self.assertIn(f"working-directory: {workdir}", lane)
                    step = lane.split("      - name: Install signed", 1)[1]
                    self.assertIn(f"timeout-minutes: {minutes}", step)
                    body = step.split("        run: |\n", 1)[1].split("      - name:", 1)[0]
                    body = body.split("          test -c /dev/kvm", 1)[0]
                    script = textwrap.dedent(body)
                    self.assertNotIn("continue-on-error", body)
                    expected_auth = ["-o", f"Dir::Etc::sourcelist={root / 'tools/ci_wine_input.sources'}",
                                     "-o", "Dir::Etc::sourceparts=-", "-o", "Acquire::AllowInsecureRepositories=false",
                                     "-o", "Acquire::AllowWeakRepositories=false", "-o", "APT::Get::AllowUnauthenticated=false",
                                     "-o", "Acquire::Languages=none",
                                     "-o", "Acquire::Retries=2",
                                     "-o", "Acquire::http::Timeout=45",
                                     "-o", "Acquire::https::Timeout=45"]
                    update_prefix = ["timeout", "--kill-after=5s", "180s", "apt-get", *expected_auth]
                    install_prefix = ["timeout", "--kill-after=5s", "360s", "apt-get", *expected_auth]
                    expected_update = [*update_prefix, "-o", "APT::Update::Error-Mode=any", "update"]
                    expected_install = [*install_prefix, "install", "--no-install-recommends", "-y", *specs.split()]
                    for status in (0, 124):
                        log.write_text("")
                        env = {**os.environ, "PATH": str(temporary) + os.pathsep + os.environ["PATH"],
                               "GITHUB_WORKSPACE": str(root), "APT_TEST_LOG": str(log), "APT_TEST_STATUS": str(status)}
                        result = subprocess.run(["bash", "-c", script], cwd=root / workdir, env=env,
                                                text=True, capture_output=True, timeout=10, check=False)
                        self.assertEqual(result.returncode, status, result.stderr)
                        self.assertIn("NATIVE2_APT_SOURCE=CANONICAL_NOBLE_DIRECT", result.stdout)
                        actual = [json.loads(line) for line in log.read_text().splitlines()]
                        self.assertEqual(actual, [expected_update, expected_install] if status == 0 else [expected_update])

    def test_native2_desktop_window_gate_requires_real_backend_and_input_receipts(self):
        root = POLICY.parents[1]
        workflow = (root / ".github/workflows/asset-free-runtime.yml").read_text()
        lane = workflow.split("  public-native2:\n", 1)[1].split("  public-native2-siglus-upstream:\n", 1)[0]
        self.assertIn("needs.scope.outputs.run_native2_group == 'true'", lane)
        self.assertIn("APT::Update::Error-Mode=any", lane)
        self.assertIn("APT::Get::AllowUnauthenticated=false", lane)
        self.assertIn("xvfb xauth xdotool libx11-6 libxkbcommon-x11-0", lane)
        self.assertIn("cargo +1.101.0 clippy --locked --all-targets --features desktop-window -- -D warnings", lane)
        self.assertIn("cargo +1.101.0 build --locked --features desktop-window", lane)
        self.assertIn("VK_DRIVER_FILES=", lane)
        self.assertIn("VK_ICD_FILENAMES=", lane)
        self.assertIn("EGL_PLATFORM=x11 LIBGL_ALWAYS_SOFTWARE=1", lane)
        self.assertEqual(lane.count("timeout --kill-after=5s 45s xvfb-run -a"), 2)
        for arg, backend in (("vulkan", "Vulkan"), ("gl", "Gl")):
            self.assertIn(f'bash spikes/window-smoke-x11.sh "$bin" {arg} | tee', lane)
            self.assertIn(f"window PASS backend={backend} type=Cpu adapter=.*llvmpipe.* presents=120 "
                          "resizes=([2-9]|[1-9][0-9]+) confirm_edges=2 recoveries=[0-9]+", lane)
        self.assertNotIn("continue-on-error", lane)
        self.assertNotIn("secrets.", lane)
        driver = (root / "native/runtime2/spikes/window-smoke-x11.sh").read_text()
        self.assertIn("window READY present=1 focused=(true|false)", driver)
        self.assertIn("latest observed focus is not true", driver)
        self.assertIn("window CONFIRM edge=1 present=", driver)
        self.assertIn("window CONFIRM edge=2 present=", driver)
        self.assertIn("width=480 height=280 present=", driver)
        self.assertIn("width=360 height=220 present=", driver)
        self.assertEqual(driver.count("timeout 3 xdotool key Return"), 2)
        self.assertEqual(driver.count("timeout 3 xdotool windowsize"), 2)
        # The new window gate participates in the already mandatory foundation
        # group. Window/shared paths still select the two upstream groups.
        for path in ("native/runtime2/src/window.rs", "native/runtime2/spikes/window-smoke-x11.sh"):
            plan = public_plan(self.rules, "pull_request", "main", [path])
            selected = expected_groups(self.rules, plan)
            self.assertEqual({g for g, v in selected.items() if v},
                             {"native2", "native2_siglus_upstream", "native2_ethornell_upstream", "native2_flutter", "native2_android"})
            actual = {g: "success" if v else "skipped" for g, v in selected.items()}
            validate_group_results(self.rules, plan, actual)
            for status in ("failure", "cancelled", "skipped"):
                with self.assertRaises(ValueError):
                    validate_group_results(self.rules, plan, {**actual, "native2": status})

    def test_native2_player_process_requires_actual_protocol_and_both_backends(self):
        root = POLICY.parents[1]
        workflow = (root / ".github/workflows/asset-free-runtime.yml").read_text()
        lane = workflow.split("  public-native2:\n", 1)[1].split("  public-native2-siglus-upstream:\n", 1)[0]
        for name in ("positive_canonical_ids_and_matching_close_or_eof",
                     "malformed_overlap_partial_and_long_input_are_refused"):
            self.assertIn(f"test player_protocol::tests::{name} ... ok", lane)
        self.assertEqual(lane.count("timeout --kill-after=5s 120s xvfb-run -a"), 2)
        self.assertIn('spikes/hy-system-recovery-x11.py "$bin"', lane)
        for backend in ("vulkan", "gl"):
            self.assertIn(f'python3 -B spikes/window-player-x11.py "$bin" {backend} | tee', lane)
            self.assertIn(f"native2 player PASS backend={backend} close=1 eof=1 refused=2", lane)
        driver = (root / "native/runtime2/spikes/window-player-x11.py").read_text()
        self.assertIn('str(binary), "window-player", "--session-id", str(session), "--generated"', driver)
        self.assertIn("subprocess.Popen", driver)
        self.assertIn("URGAL/1 READY", driver)
        self.assertIn("URGAL/1 CLOSED", driver)
        self.assertIn("URGAL/1 ERROR", driver)
        self.assertIn("process.wait(timeout=", driver)
        self.assertNotIn("shell=True", driver)
        for path in ("native/runtime2/src/player_protocol.rs", "native/runtime2/spikes/window-player-x11.py"):
            plan = public_plan(self.rules, "pull_request", "main", [path])
            self.assertEqual({g for g, selected in expected_groups(self.rules, plan).items() if selected},
                             {"native2", "native2_siglus_upstream", "native2_ethornell_upstream", "native2_flutter", "native2_android"})

    def test_native2_engine_jobs_preserve_exact_witness_commands(self):
        workflow = (POLICY.parents[1] / ".github/workflows/asset-free-runtime.yml").read_text()
        sig = workflow.split("  public-native2-siglus-upstream:\n",1)[1].split("  public-native2-ethornell-upstream:\n",1)[0]
        eth = workflow.split("  public-native2-ethornell-upstream:\n",1)[1].split("  public-native2-flutter:\n",1)[0]
        for lane, group in ((sig, "native2_siglus_upstream"), (eth, "native2_ethornell_upstream")):
            self.assertIn("needs: scope", lane)
            self.assertIn(f"needs.scope.outputs.run_{group}_group == 'true'", lane)
            self.assertIn(f"expected_groups(policy, plan)['{group}'] is True", lane)
            self.assertLess(lane.index("Admit selected independent engine route before tools"),
                            lane.index("Install exact Rust"))
            self.assertIn("toolchain: 1.101.0", lane)
            self.assertIn("APT::Update::Error-Mode=any", lane)
            self.assertNotIn("continue-on-error", lane)
            self.assertNotIn("secrets.", lane)
        self.assertIn("plan['native2_features']['siglus_upstream']", sig)
        self.assertIn('[[ "$RUN_SIGLUS_UPSTREAM" == true ]]', sig)
        self.assertNotIn("exit 0", sig)
        self.assertIn("metadata --locked --format-version 1 --features siglus-upstream", sig)
        self.assertIn("check --locked --features siglus-upstream --all-targets", sig)
        self.assertIn("--features embedded --test embedded sessions_share_a_gpu_and_keep_separate_mixers", sig)
        self.assertIn("-- --exact --test-threads=1 | tee", sig)
        self.assertIn("test sessions_share_a_gpu_and_keep_separate_mixers ... ok", sig)
        self.assertIn("SIGLUS_FIXTURE_MODULE", sig)
        self.assertIn("crates/siglus_scene_vm/tests/support/scene_fixture.rs", sig)
        self.assertIn("--features siglus-upstream-fixture --bin urgal-native-runtime", sig)
        self.assertIn("test siglus::direct::native2_direct_generated_sessions ... ok", sig)
        self.assertIn("Siglus native2 generated downstream direct host test passed.", sig)
        self.assertIn("1 passed; 0 failed; 0 ignored; 0 measured;", sig)
        for marker in (
            "9868ea9edd73240aea8e4e5d6aa15ab58a524c146aab5e7d854bf46db23230d5",
            "features=desktop-window,siglus-upstream-fixture",
            "siglus::generated::tests::generated_save_roots_are_distinct_while_live",
            "siglus::window::tests::generated_engine_target_blit_and_input_offscreen",
            "siglus::window::tests::generated_pointer_uses_the_same_stretched_target_geometry",
            "native2 direct Siglus player PASS backend=vulkan target_pixels=57600 presented_window=1 input=2 saved=1 closed=1",
        ):
            self.assertIn(marker, sig)
        self.assertIn('[[ "$RUN_ETHORNELL_UPSTREAM" == true ]]', eth)
        self.assertIn("fonts-noto-cjk fontconfig", eth)
        self.assertIn("python3 -B ethornell-adapter/ci_gate.py", eth)
        self.assertIn("ETHORNELL_NATIVE2_GATE=PASS upstream=1bb067313b1d9b2460221fac26c205f69b6ee948 official=2 direct=1", eth)
        for marker in (
            "ETHORNELL_INTERACTIVE_GENERATED_PASS backend=Vulkan pixels=153600 input_to_store=1 closed=1",
            "features=desktop-window,ethornell-upstream",
            "ethornell_window::tests::generated_ethornell_owner_stages_real_input_and_renders_directly",
            "native2 direct Ethornell player PASS backend=vulkan presented_window=1 input_to_store=1 closed=1",
        ):
            self.assertIn(marker, eth)
        for lane, engine in ((sig, "siglus"), (eth, "ethornell")):
            self.assertIn("clippy --locked --all-targets", lane)
            self.assertIn('URGAL2_GENERATED_XVFB=1 EGL_PLATFORM=x11', lane)
            self.assertIn("timeout --kill-after=5s 90s xvfb-run -a", lane)
            self.assertIn(f"python3 -B spikes/{engine}-window-player-x11.py", lane)
            self.assertIn("xvfb xauth xdotool x11-apps", lane)
        eth_gate = (POLICY.parents[1] / "native/runtime2/ethornell-adapter/ci_gate.py").read_text()
        self.assertIn('["--features", "generated-player", "--test", "interactive_player"]', eth_gate)
        self.assertIn("generated_interactive_enter_controls_real_storage_and_close", eth_gate)
        self.assertIn("no actual generated interactive GPU/store/close witness", eth_gate)
        self.assertIn("generated_authored_visual_changes_only_after_ordinary_enter", eth_gate)
        self.assertIn("ETHORNELL_AUTHORED_COLOR_PASS backend=Vulkan pixels=153600 input_to_store=1 closed=1", eth_gate)
        self.assertIn("ETHORNELL_AUTHORED_DEADLINE_PASS backend=Vulkan retained_pixels=76800 due_pixels=76800", eth_gate)
        self.assertIn("direct_ethornell::tests::generated_store_waits_for_authored_transition_and_real_owner_deadline", eth)
        self.assertIn("2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out;", eth)
        self.assertIn("direct_ethornell::tests::actual_encoded_upstream_frame_abandonment_is_not_retryable", eth)
        self.assertIn("native2-ethornell-android-owner.txt", eth)
        self.assertIn("public-native2, public-native2-siglus-upstream, public-native2-ethornell-upstream, public-native2-flutter, public-native2-android]", workflow)

    def test_native2_flutter_exact_isolation_and_strict_parallel_result(self):
        root = POLICY.parents[1]
        reviewed = set(NATIVE2_FLUTTER_FILES)
        self.assertEqual(reviewed | NATIVE2_ANDROID_HOST_FILES, {
            str(path.relative_to(root)) for path in (root / "apps/urgal2_flutter").rglob("*")
            if path.is_file() and not path.name.endswith(".md") and "build" not in path.parts
        })
        for event in ("pull_request", "push"):
            for path in sorted(reviewed):
                plan = public_plan(self.rules, event, "main", [path])
                self.assertEqual(plan["scope"], "native2-only")
                flags = expected_groups(self.rules, plan)
                expected = {"native2", "native2_flutter"}
                if path in NATIVE2_SHARED_SHELL_FILES:
                    expected.add("native2_android")
                if path == "apps/urgal2_flutter/live_shell_x11.py":
                    # Both independent engine window drivers import the same
                    # actual X11/color/owner helper, not just the shell test.
                    expected.update(("native2_siglus_upstream", "native2_ethornell_upstream"))
                self.assertEqual({g for g, v in flags.items() if v}, expected)
                actual = {g: "success" if v else "skipped" for g, v in flags.items()}
                validate_group_results(self.rules, plan, actual)
                for state in ("failure", "cancelled", "skipped", ""):
                    with self.assertRaises(ValueError):
                        validate_group_results(self.rules, plan, {**actual, "native2_flutter": state})
                with self.assertRaises(ValueError):
                    validate_group_results(self.rules, plan, {k: v for k, v in actual.items() if k != "native2_flutter"})
            for path in ("native/runtime2/Cargo.toml", "native/runtime2/Cargo.lock",
                         "native/runtime2/src/main.rs", "native/runtime2/src/gpu.rs",
                         "native/runtime2/src/session.rs", "native/runtime2/src/window.rs",
                         "native/runtime2/src/player_protocol.rs", "native/runtime2/new_unknown.rs",
                         "native/runtime2/ethornell-adapter/src/lib.rs", "native/runtime2/src/siglus_direct.rs",
                         "native/runtime2/src/siglus_window.rs", "native/runtime2/src/ethornell_window.rs"):
                self.assertTrue(expected_groups(self.rules, public_plan(self.rules, event, "main", [path]))["native2_flutter"])
            for path in ("native/runtime2/hy/calendar.rs", "native/runtime2/entis-adapter/src/storage.rs",
                         "native/cores/siglus/src/lib.rs"):
                self.assertFalse(expected_groups(self.rules, public_plan(self.rules, event, "main", [path]))["native2_flutter"])
            for path in ("apps/urgal2_flutter/new_unknown.dart", "tools/ci_route.py", ".github/workflows/asset-free-runtime.yml", "unknown.file"):
                plan = public_plan(self.rules, event, "main", [path])
                self.assertEqual(plan["scope"], "full")
                self.assertEqual(len(expected_groups(self.rules, plan)), 11)
                self.assertTrue(all(expected_groups(self.rules, plan).values()))
            legacy = "native/cores/siglus/src/lib.rs"
            prior = public_plan(self.rules, event, "main", [legacy])
            mixed = public_plan(self.rules, event, "main", [legacy, *reviewed])
            self.assertEqual({k:v for k,v in mixed.items() if k != "native2_features"},
                             {k:v for k,v in prior.items() if k != "native2_features"})
            self.assertTrue(expected_groups(self.rules, mixed)["native2_flutter"])
            helper = public_plan(self.rules, event, "main", ["apps/urgal2_flutter/live_shell_x11.py"])
            self.assertEqual({g for g, v in expected_groups(self.rules, helper).items() if v},
                             {"native2", "native2_flutter", "native2_siglus_upstream", "native2_ethornell_upstream"})
            exact = {g: "success" if v else "skipped" for g, v in expected_groups(self.rules, helper).items()}
            for engine in ("native2_siglus_upstream", "native2_ethornell_upstream"):
                with self.assertRaises(ValueError):
                    validate_group_results(self.rules, helper, {**exact, engine: "skipped"})
        for mode in ("quick-guards", "full-regression"):
            manual = public_plan(self.rules, "workflow_dispatch", "", [], mode, runtime_only_dispatch=True)
            self.assertFalse(expected_groups(self.rules, manual)["native2_flutter"])
        docs = public_plan(self.rules, "pull_request", "main", ["apps/urgal2_flutter/README.md"])
        self.assertFalse(any(expected_groups(self.rules, docs).values()))
        selected = public_plan(self.rules, "pull_request", "main", ["apps/urgal2_flutter/lib/main.dart"])
        for bad in (False, "true", None):
            malformed = copy.deepcopy(selected)
            malformed["native2_features"]["flutter"] = bad
            with self.assertRaises(ValueError):
                expected_groups(self.rules, malformed)
        malformed = copy.deepcopy(selected)
        malformed["version"] = 3
        with self.assertRaises(ValueError):
            expected_groups(self.rules, malformed)

    def test_native2_android_exact_isolation_and_strict_parallel_result(self):
        root = POLICY.parents[1]
        self.assertEqual(NATIVE2_ANDROID_ADAPTER_FILES, {
            str(path.relative_to(root)) for path in (root / "native/runtime2/android-adapter").rglob("*")
            if path.is_file() and path.suffix != ".md" and "target" not in path.parts
        })
        for event, ref in (("pull_request", "refs/pull/123/merge"), ("push", "refs/heads/main")):
            for path in sorted(NATIVE2_ANDROID_FILES):
                plan = public_plan(self.rules, event, "main", [path])
                self.assertEqual(plan["scope"], "native2-only")
                flags = expected_groups(self.rules, plan)
                expected = {"native2", "native2_android"}
                if path == "native/runtime2/android-adapter/src/direct_ethornell.rs":
                    expected.add("native2_ethornell_upstream")
                self.assertEqual({g for g,v in flags.items() if v}, expected)
                admit_caller(plan, {"GITHUB_EVENT_NAME": event, "GITHUB_REF": ref, "GITHUB_REPOSITORY": "SMlc666/urgal"})
                exact = {g: "success" if v else "skipped" for g,v in flags.items()}
                validate_group_results(self.rules, plan, exact)
                for bad in ("failure", "cancelled", "skipped", ""):
                    with self.assertRaises(ValueError):
                        validate_group_results(self.rules, plan, {**exact, "native2_android": bad})
                with self.assertRaises(ValueError):
                    validate_group_results(self.rules, plan, {k:v for k,v in exact.items() if k != "native2_android"})
                legacy = "native/cores/siglus/src/lib.rs"
                prior = public_plan(self.rules, event, "main", [legacy])
                mixed = public_plan(self.rules, event, "main", [legacy, path])
                extra_groups = {"native2_android"} | ({"native2_ethornell_upstream"} if path == "native/runtime2/android-adapter/src/direct_ethornell.rs" else set())
                self.assertEqual({g:v for g,v in expected_groups(self.rules, mixed).items() if g not in extra_groups},
                                 {g:v for g,v in expected_groups(self.rules, prior).items() if g not in extra_groups})
            for path in ("apps/urgal2_flutter/pubspec.lock", "native/runtime2/src/lib.rs", "native/runtime2/src/session.rs", "native/runtime2/src/fixture_renderer.rs", "native/runtime2/Cargo.lock", "native/runtime2/android-adapter/unknown.rs", "native/runtime2/ethornell-adapter/src/lib.rs", "native/runtime2/ethornell-adapter/src/generated_player.rs", "native/runtime2/src/ethornell_player.rs", "native/runtime2/ethornell-adapter/Cargo.toml", "native/runtime2/entis-adapter/src/storage.rs", "native/runtime2/entis-adapter/src/host_scene.rs", "native/runtime2/entis-adapter/Cargo.toml", "native/runtime2/entis-adapter/tests/fixtures/native_owner_scene.hex", "native/runtime2/entis-adapter/tests/fixtures/native_owner_scene.rgba.hex"):
                self.assertTrue(expected_groups(self.rules, public_plan(self.rules, event, "main", [path]))["native2_android"])
            for path in ("apps/urgal2_flutter/lib/main.dart", "native/runtime2/hy/calendar.rs", "native/runtime2/ethornell-adapter/tests/interactive_player.rs", "native/runtime2/ethornell-adapter/Cargo.lock", "native/runtime2/src/ethornell_window.rs", "native/runtime2/src/siglus_direct.rs", "native/cores/siglus/src/lib.rs"):
                self.assertFalse(expected_groups(self.rules, public_plan(self.rules, event, "main", [path]))["native2_android"])
            self.assertEqual({g for g,v in expected_groups(self.rules, public_plan(self.rules, event, "main", ["native/runtime2/tests/android_direct_ethornell.rs"])).items() if v},
                             {"native2", "native2_ethornell_upstream", "native2_android"})
            for path in ("apps/urgal2_flutter/android_host/unknown.kt", "tools/ci_route.py"):
                self.assertTrue(all(expected_groups(self.rules, public_plan(self.rules, event, "main", [path])).values()))
        for mode in ("quick-guards", "full-regression"):
            self.assertFalse(expected_groups(self.rules, public_plan(self.rules, "workflow_dispatch", "", [], mode, runtime_only_dispatch=True))["native2_android"])
        selected = public_plan(self.rules, "pull_request", "main", ["apps/urgal2_flutter/lib/android_generated.dart"])
        for bad in (False, "true", None):
            malformed = copy.deepcopy(selected)
            malformed["native2_features"]["android"] = bad
            with self.assertRaises(ValueError):
                expected_groups(self.rules, malformed)
        malformed = copy.deepcopy(selected)
        malformed["version"] = 4
        with self.assertRaises(ValueError):
            expected_groups(self.rules, malformed)

    def test_native2_android_gate_keeps_actual_build_and_emulator_receipts(self):
        root = POLICY.parents[1]
        workflow = (root / ".github/workflows/asset-free-runtime.yml").read_text()
        lane = workflow.split("  public-native2-android:\n", 1)[1].split("  quick-guards:\n", 1)[0]
        self.assertIn("needs.scope.outputs.run_native2_android_group == 'true'", lane)
        self.assertIn("expected_groups(policy, plan)['native2_android']", lane)
        self.assertLess(lane.index("Admit selected generated Android route before tools"), lane.index("Install exact Rust"))
        for witness in ("toolchain: 1.101.0", "python3-pil", "sha256sum -c --strict", "prepare_android_sdk.sh", "build_generated_apk.sh", "ANDROID_ADAPTER_BUILD=PASS", "ANDROID_GENERATED_APK=PASS abis=2", "start_generated_avd.sh", "ANDROID_AVD_GENERATED_VULKAN=PASS api=36 abi=x86_64 cycles=20"):
            self.assertIn(witness, lane)
        self.assertNotIn("continue-on-error", lane)
        self.assertNotIn("secrets.", lane)
        self.assertIn('"native2_android":"${{ needs.public-native2-android.result }}"', workflow)
        source = root / "native/runtime2/android-adapter"
        self.assertIn('emu avd name', (source / "start_generated_avd.sh").read_text())
        self.assertIn('verify_avd_name', (source / "observe_generated_avd.py").read_text())
        self.assertIn('timeout 20m', (source / "start_generated_avd.sh").read_text())
        self.assertIn("ANDROID_GENERATED_APK_JNI=PASS profile=combined-generated abis=2 symbols=7", lane)
        self.assertIn("ANDROID_AVD_ETHORNELL_GENERATED_VULKAN=PASS api=36 abi=x86_64 cycles=2", lane)
        self.assertIn('--engine ethornell --cycles 2', (source / "start_generated_avd.sh").read_text())
        self.assertIn('--engine entis --cycles 2', (source / "start_generated_avd.sh").read_text())
        self.assertIn("ANDROID_AVD_ENTIS_GENERATED_VULKAN=PASS api=36 abi=x86_64 cycles=2 receipts=[0-9]+ screen_frames=10 logical_cells=480$", lane)
        self.assertIn("timeout-minutes: 38", lane)

    def test_native2_android_artifact_requires_same_hash_and_only_two_files_after_avd(self):
        from hashlib import sha256
        root = POLICY.parents[1]
        workflow = (root / ".github/workflows/asset-free-runtime.yml").read_text()
        lane = workflow.split("  public-native2-android:\n", 1)[1].split("  quick-guards:\n", 1)[0]
        stage = lane.split("      - name: Stage the same verified generated Android APK for download\n", 1)[1].split("      - name: Upload only the verified generated Android preview APK\n", 1)[0]
        upload = lane.split("      - name: Upload only the verified generated Android preview APK\n", 1)[1]
        self.assertLess(lane.index("ANDROID_AVD_GENERATED_VULKAN=PASS"), lane.index("Stage the same verified generated Android APK for download"))
        self.assertLess(lane.index("ANDROID_AVD_ETHORNELL_GENERATED_VULKAN=PASS"), lane.index("Stage the same verified generated Android APK for download"))
        self.assertLess(lane.index("ANDROID_AVD_ENTIS_GENERATED_VULKAN=PASS"), lane.index("Stage the same verified generated Android APK for download"))
        self.assertIn("if: success()", stage)
        self.assertIn("if: success()", upload)
        self.assertIn("NATIVE2_ANDROID_APK_SHA256=%s", lane)
        self.assertIn("if-no-files-found: error", upload)
        self.assertIn("uses: actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02", upload)
        self.assertIn("name: Urgal-Native2-generated-Android-${{ github.run_id }}-${{ github.run_attempt }}", upload)
        paths = upload.split("          path: |\n", 1)[1].split("          if-no-files-found:", 1)[0].splitlines()
        self.assertEqual([line.strip() for line in paths],
                         ["${{ steps.android_artifact.outputs.directory }}/Urgal-Native2-Generated-Preview.apk",
                          "${{ steps.android_artifact.outputs.directory }}/SHA256SUMS"])
        # Generated transport bytes only: this is not an APK or AVD witness.
        code = textwrap.dedent(stage.split("        run: |\n", 1)[1])
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            candidate = directory / "input.bin"
            payload = b"generated exact transport control"
            candidate.write_bytes(payload)
            digest = sha256(payload).hexdigest()
            output = directory / "outputs"
            def stage_bytes(path, expected):
                output.write_text("")
                return subprocess.run(["bash", "-c", code], cwd=root,
                  env=dict(os.environ, RUNNER_TEMP=temp, GITHUB_OUTPUT=str(output),
                           NATIVE2_ANDROID_APK=str(path), NATIVE2_ANDROID_APK_SHA256=expected),
                  capture_output=True, check=False, text=True)
            result = stage_bytes(candidate, digest)
            self.assertEqual(result.returncode, 0, result.stderr)
            staged = Path(output.read_text().strip().split("=", 1)[1])
            self.assertEqual({p.name for p in staged.iterdir()}, {"Urgal-Native2-Generated-Preview.apk", "SHA256SUMS"})
            self.assertEqual((staged / "Urgal-Native2-Generated-Preview.apk").read_bytes(), payload)
            self.assertEqual((staged / "SHA256SUMS").read_text(), f"{digest}  Urgal-Native2-Generated-Preview.apk\n")
            link = directory / "link.bin"
            link.symlink_to(candidate)
            for path, expected in ((candidate, "0" * 64), (candidate, "bad"), (link, digest),
                                   (directory / "missing", digest)):
                self.assertNotEqual(stage_bytes(path, expected).returncode, 0)
                self.assertEqual(output.read_text(), "")

    def test_native2_flutter_gate_keeps_actual_locked_bundle_and_live_receipts(self):
        root = POLICY.parents[1]
        workflow = (root / ".github/workflows/asset-free-runtime.yml").read_text()
        lane = workflow.split("  public-native2-flutter:\n", 1)[1].split("  public-native2-android:\n", 1)[0]
        self.assertIn("needs: scope", lane)
        self.assertIn("needs.scope.outputs.run_native2_flutter_group == 'true'", lane)
        self.assertLess(lane.index("Admit selected independent Flutter route before tools"),
                        lane.index("Install exact Rust"))
        self.assertIn("expected_groups(policy, plan)['native2_flutter']", lane)
        self.assertIn("bash tools/asset_free_ci_guard.sh", lane)
        self.assertIn("toolchain: 1.101.0", lane)
        self.assertIn("bash apps/urgal2_flutter/ci_install_linux_deps.sh", lane)
        self.assertIn("timeout-minutes: 11", lane.split("      - name: Install signed official Ubuntu GTK and X11 dependencies", 1)[1].split("      - name:", 1)[0])
        self.assertIn("bash apps/urgal2_flutter/ci_linux.sh", lane)
        self.assertNotIn("continue-on-error", lane)
        self.assertNotIn("secrets.", lane)
        self.assertIn('"native2_flutter":"${{ needs.public-native2-flutter.result }}"', workflow)
        shell = root / "apps/urgal2_flutter"
        install = (shell / "ci_install_linux_deps.sh").read_text()
        build = (shell / "build_linux.sh").read_text()
        actual = (shell / "ci_linux.sh").read_text()
        for marker in ("APT::Update::Error-Mode=any", "APT::Get::AllowUnauthenticated=false", "libgtk-3-dev", "xvfb", "fonts-noto-cjk fontconfig", "Noto Sans CJK JP", "gsettings-desktop-schemas"):
            self.assertIn(marker, install)
        self.assertIn('/tools/ci_wine_input.sources"', install)
        self.assertIn('Dir::Etc::sourcelist="$source_list"', install)
        self.assertIn('Dir::Etc::sourceparts=-', install)
        self.assertIn('Acquire::AllowInsecureRepositories=false', install)
        self.assertIn('Acquire::AllowWeakRepositories=false', install)
        self.assertIn('Acquire::Retries=2', install)
        self.assertIn('Acquire::http::Timeout=45', install)
        self.assertIn('Acquire::https::Timeout=45', install)
        self.assertNotIn('/etc/apt/sources.list.d/ubuntu.sources', install)
        self.assertIn('180s apt-get "${apt_options[@]}" -o APT::Update::Error-Mode=any update', install)
        self.assertIn('360s apt-get "${apt_options[@]}" install --no-install-recommends -y', install)
        packages = install.split('install --no-install-recommends -y', 1)[1].split('\n# The direct Ethornell fixture', 1)[0].replace(chr(92), '').split()
        self.assertEqual(packages, ('build-essential clang libclang-dev cmake ninja-build pkg-config libgtk-3-dev liblzma-dev '
                                   'mesa-vulkan-drivers libgl1-mesa-dri libegl1 libegl-mesa0 libgles2 libx11-6 libxkbcommon-x11-0 '
                                   'xvfb xauth xdotool x11-apps x11-utils openbox fonts-noto-cjk fontconfig gsettings-desktop-schemas gdb').split())
        schema = "gsettings list-schemas | grep -Fx 'org.gnome.desktop.interface'"
        self.assertIn(schema, install)
        self.assertLess(install.index("install --no-install-recommends -y"), install.index(schema))
        self.assertNotIn(schema + " ||", install)
        with tempfile.TemporaryDirectory() as tmp:
            fake = Path(tmp) / "gsettings"
            fake.write_text('#!/bin/sh\n[ "$*" = list-schemas ] || exit 2\nprintf "%s\\n" "$TEST_SCHEMA"\n')
            fake.chmod(0o755)
            for value, passed in (("org.gnome.desktop.interface", True), ("org.gnome.desktop.other", False),
                                  ("org.gnome.desktop.interface.invalid", False)):
                result = subprocess.run(["bash", "-e", "-o", "pipefail", "-c", schema],
                                        env={**os.environ, "PATH": tmp + os.pathsep + os.environ["PATH"],
                                             "TEST_SCHEMA": value}, capture_output=True, text=True, check=False)
                self.assertEqual(result.returncode == 0, passed)
        sources = (root / 'tools/ci_wine_input.sources').read_text()
        stanzas = [dict(line.split(': ', 1) for line in section.splitlines()
                        if line and not line.startswith('#')) for section in sources.strip().split('\n\n')]
        for stanza in stanzas:
            self.assertEqual(stanza['Signed-By'], '/usr/share/keyrings/ubuntu-archive-keyring.gpg')
            self.assertEqual(stanza['Components'], 'main restricted universe multiverse')
        self.assertEqual([(x['URIs'], x['Suites']) for x in stanzas], [
            ('http://archive.ubuntu.com/ubuntu/', 'noble noble-updates noble-backports'),
            ('http://security.ubuntu.com/ubuntu/', 'noble-security')])
        for marker in ("git -C", "pubspec.lock", "--enforce-lockfile", "flutter analyze --no-pub",
                       "flutter test --no-pub", "flutter build linux --release --no-pub",
                       "--locked --release --features \"$features\"", "features=desktop-window,siglus-upstream-fixture,ethornell-upstream",
                       "+16: All tests passed!", "9868ea9edd73240aea8e4e5d6aa15ab58a524c146aab5e7d854bf46db23230d5"):
            self.assertIn(marker, build)
        self.assertIn('clippy --manifest-path "$native_manifest" --locked --release --all-targets --features "$features" -- -D warnings', build)
        self.assertIn("42e2c5ae1fb14b1653570b17d5f7b30d11cc3fb412d03e695ef8150bb8abf468", actual)
        self.assertIn("sha256sum -c --strict", actual)
        self.assertIn("for backend in vulkan gl", actual)
        self.assertIn("xvfb-run -a", actual)
        self.assertIn("starts=2 input_flips=2 shell_close=1 native_close=1 reopened_count=2", actual)
        self.assertIn("timeout --kill-after=5s 240s xvfb-run -a", actual)
        self.assertIn("siglus=2 ethornell=2 shell_close=2 native_close=2 reopened_counts=2,2,2", actual)
        self.assertIn("starts=2 full_frames=6 pixels_checked=460800 shell_close=1 native_close=1 reopened_count=2 inactive_history=unchanged selection_refused=2", actual)

    def test_unified_route_preserves_core_filters_and_adds_package_consumers(self):
        for lane, paths in {"siglus": ["native/cores/siglus/**", "third_party/siglus_rs"],
                            "ethornell": ["native/cores/ethornell/**", "third_party/ethornell-rs"],
                            "native_public": [".github/workflows/native-runtime-profile.yml",
                                              "tools/runtime_compare/**", "native/**", "urgal.gdextension"]}.items():
            self.assertTrue(set(paths) <= set(self.rules["public"]["core_paths"][lane]))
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
        self.assertTrue(shared["android"]["ethornell_preview"])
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

    def test_heavy_runtime_phases_admit_exact_selection_before_tools(self):
        modes = (
            public_plan(self.rules, "pull_request", "main", None),
            public_plan(self.rules, "workflow_dispatch", "", [], "full-regression",
                        runtime_only_dispatch=True),
            public_plan(self.rules, "workflow_dispatch", "", [], "quick-guards",
                        runtime_only_dispatch=True),
            public_plan(self.rules, "pull_request", "main", ["docs/CI.md"]),
            public_plan(self.rules, "pull_request", "main", ["native/runtime2/hy/calendar.rs"]),
            public_plan(self.rules, "pull_request", "main", ["engines/kogado_hy/main_player.gd"]),
        )
        phases = ("run_full_regression", "run_codec_sanitizers")
        for plan in modes:
            for phase in phases:
                if plan["runtime"][phase]:
                    admit_runtime_phase(self.rules, plan, phase, "true")
                else:
                    with self.assertRaises(ValueError):
                        admit_runtime_phase(self.rules, plan, phase, "true")
                for output in ("", "false", "True", True, None):
                    with self.assertRaises(ValueError):
                        admit_runtime_phase(self.rules, plan, phase, output)
            for phase in ("unknown", "", "run_quick_guards"):
                with self.assertRaises(ValueError):
                    admit_runtime_phase(self.rules, plan, phase, "true")
        malformed = copy.deepcopy(modes[0])
        malformed["runtime"]["run_full_regression"] = "true"
        with self.assertRaises(ValueError):
            admit_runtime_phase(self.rules, malformed, "run_full_regression", "true")

    def test_heavy_runtime_jobs_run_identical_quick_guards_before_tools(self):
        workflow = (POLICY.parents[1] / ".github/workflows/asset-free-runtime.yml").read_text()
        quick = workflow.split("\n  quick-guards:\n", 1)[1].split("\n  full-regression:", 1)[0]
        full = workflow.split("\n  full-regression:\n", 1)[1].split("\n  codec-sanitizers:", 1)[0]
        codec = workflow.split("\n  codec-sanitizers:\n", 1)[1].split("\n  codec-arm64:", 1)[0]
        self.assertIn("run: &runtime_quick_guards |", quick)
        for command in (
                "python3 -B ../../tools/check_ci_layout.py",
                "python3 -B -m unittest discover -s ../../tools -p test_ci_route.py",
                "python3 ../../tests/test_prepare_entis.py",
                "./godot_port/tests/asset_free_ci_guard_smoke.sh",
                "./godot_port/tests/native_real_resource_runner_guard_smoke.sh --policy-only",
                "./godot_port/tests/asset_readonly_guard_failure_smoke.sh",
                "python3 -B ./godot_port/tests/profile_story_lifecycle_test.py",
                "python3 -B -m unittest discover -s godot_port/tests/codec_golden -v",
                "python3 -B ./godot_port/tests/runtime_observations_smoke.py",
                "./godot_port/tests/tone_pixel_asset_guard_smoke.sh",
                "./godot_port/tests/runtime_ci_scope_smoke.sh",
                "./godot_port/tests/play_launcher_smoke.sh"):
            self.assertIn(command, quick)
        for lane, flag, first_tool in (
                (full, "run_full_regression", "Prepare current signed Ubuntu Noble Mesa dependency plan"),
                (codec, "run_codec_sanitizers", "Install native compiler and sanitizer runtimes")):
            self.assertIn("needs: scope", lane)
            self.assertNotIn("needs.quick-guards", lane)
            self.assertIn(f"CI_RUNTIME_FLAG: {flag}", lane)
            self.assertIn(f"CI_RUNTIME_SELECTED: ${{{{ needs.scope.outputs.{flag} }}}}", lane)
            self.assertIn("run: *runtime_quick_guards", lane)
            self.assertLess(lane.index("Admit exact selected runtime phase before tools"),
                            lane.index("run: *runtime_quick_guards"))
            self.assertLess(lane.index("run: *runtime_quick_guards"), lane.index(first_tool))
        self.assertIn("run: &runtime_phase_admit |", full)
        self.assertIn("bash tools/asset_free_ci_guard.sh", full)
        self.assertIn("run: *runtime_phase_admit", codec)
        final = workflow.split("    name: Runtime CI result", 1)[1].split("\n  build-and-test-shards:", 1)[0]
        self.assertIn("needs: [scope, quick-guards, full-regression, codec-sanitizers", final)
        self.assertIn('[[ "$RUN_QUICK_GUARDS" == true && "$QUICK_GUARDS_RESULT" != success ]]', final)
        self.assertIn('[[ "$RUN_FULL_REGRESSION" == true && "$FULL_REGRESSION_RESULT" != success ]]', final)
        self.assertIn('[[ "$RUN_CODEC_SANITIZERS" == true && "$CODEC_SANITIZERS_RESULT" != success ]]', final)

    def test_runtime_mesa_cache_requires_fresh_plan_and_full_regression(self):
        for event in ("pull_request", "push"):
            plan = public_plan(self.rules, event, "main", ["tools/ci_wine32_apt.sh"])
            self.assertEqual(plan["scope"], "full")
        workflow = (POLICY.parents[1] / ".github/workflows/asset-free-runtime.yml").read_text()
        runtime = workflow.split("\n  full-regression:\n", 1)[1].split("\n  codec-sanitizers:", 1)[0]
        self.assertIn("run: bash tools/ci_wine32_apt.sh plan runtime-mesa", runtime)
        self.assertIn("run: bash tools/ci_wine32_apt.sh install runtime-mesa", runtime)
        self.assertEqual(runtime.count("path: ${{ runner.temp }}/urgal-runtime-mesa-apt-restore-v1"), 2)
        self.assertEqual(runtime.count("key: urgal-apt-noble-x64-runtime-mesa-debs-v1-${{ steps.mesa_plan.outputs.fingerprint }}"), 2)
        self.assertIn("steps.mesa_plan.outputs.qualified == 'true'", runtime)
        seed = runtime.split("id: mesa_publish", 1)[1]
        self.assertIn("if: success() && github.repository == 'SMlc666/urgal' && github.event_name == 'push' && github.ref == 'refs/heads/main'", seed)
        self.assertIn("steps.mesa_install.outputs.cache_ready == 'true'", seed)
        self.assertIn("if: steps.mesa_publish.outcome == 'success'", seed)
        self.assertLess(runtime.index("check_android_pack.py"),
                        runtime.index("id: mesa_publish"))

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
                         {"siglus_packaging", "ethornell_preview"})
        self.assertEqual(self.selected("android", "pull_request",
                                       paths=["native/cores/build_android_core.sh"]),
                         {"siglus_packaging", "ethornell_preview"})
        self.assertEqual(self.selected("android", "pull_request", paths=["addons/urgal_core/engine/model.gd"]),
                         {"urgal", "ethornell_preview"})
        self.assertEqual(self.selected("android", "pull_request", branch="experiment",
                                       paths=["native/cores/siglus/build_android.sh"]), set())

    def test_android_java_grant_boundary_reaches_all_consumers(self):
        for path in ("addons/urgal_core/platform/android_java_value.gd",
                     "addons/urgal_core/platform/android_tree_grant.gd"):
            self.assertEqual(self.selected("android", "pull_request", paths=[path]),
                             {"urgal", "ethornell_preview", "entis"})

    def test_ethornell_preview_selects_both_ordinary_and_preview_when_needed(self):
        self.assertEqual(self.selected("android", "workflow_dispatch", manual="ethornell_preview"),
                         {"ethornell_preview"})
        self.assertEqual(self.selected("android", "pull_request",
                                       paths=["engines/ethornell/ethornell_engine.gd"]),
                         {"urgal", "ethornell_preview"})
        self.assertEqual(self.selected("android", "pull_request",
                                       paths=["native/cores/ethornell/build_android.sh"]),
                         {"ethornell_preview"})
        self.assertEqual(self.selected("android", "pull_request", branch="experiment",
                                       paths=["engines/ethornell/ethornell_engine.gd"]), set())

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
            "tools/ci_cargo_fresh.py",
            "tools/test_siglus_gpu_phases.py",
        )
        filters = self.rules["public"]["core_paths"]["siglus"]
        self.assertEqual(len(filters), len(set(filters)))
        self.assertNotRegex(header, r"(?m)^  (pull_request|push):")
        for event in ("pull_request", "push"):
            for path in dependencies:
                with self.subTest(event=event, path=path):
                    self.assertTrue(public_plan(self.rules, event, "main", [path])["core"]["siglus"])
            self.assertFalse(public_plan(self.rules, event, "main", ["docs/GENERAL.md"])["core"]["siglus"])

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
        filters = self.rules["public"]["core_paths"]["ethornell"]
        self.assertEqual(len(filters), len(set(filters)))
        self.assertNotRegex(header, r"(?m)^  (pull_request|push):")
        for event in ("pull_request", "push"):
            for path in dependencies:
                with self.subTest(event=event, path=path):
                    self.assertTrue(public_plan(self.rules, event, "main", [path])["core"]["ethornell"])
            self.assertFalse(public_plan(self.rules, event, "main", ["docs/GENERAL.md"])["core"]["ethornell"])

    def test_engine_core_ci_uses_one_main_push_and_pr_without_duplicate_branch_push(self):
        workflows = POLICY.parents[1] / ".github/workflows"
        top = (workflows / "asset-free-runtime.yml").read_text().split("\npermissions:",1)[0]
        self.assertRegex(top, r"(?m)^  push:\n    branches: \[main\]")
        self.assertIn("  pull_request:",top)
        self.assertNotRegex(top,r"(?m)^    paths:")
        for lane, dependency in (("siglus","third_party/siglus_rs"),("ethornell","third_party/ethornell-rs")):
            header = (workflows / f"{lane}-core-ci.yml").read_text().split("\npermissions:",1)[0]
            self.assertNotRegex(header,r"(?m)^  (pull_request|push):")
            self.assertIn("  workflow_dispatch:",header)
            self.assertIn("  workflow_call:",header)
            for event, ref in (("pull_request", "main"),("pull_request","other-base"),("push","main")):
                for path in (dependency,"native/cores/host/src/vfs.rs",f".github/workflows/{lane}-core-ci.yml"):
                    self.assertTrue(public_plan(self.rules,event,ref,[path])["core"][lane])
            with self.assertRaises(ValueError):
                admit_caller(public_plan(self.rules, "push", "main", [dependency]), {
                    "GITHUB_EVENT_NAME":"push", "GITHUB_REPOSITORY":"SMlc666/urgal",
                    "GITHUB_REF":"refs/heads/scratch/fix",
                })

    def test_push_routes_full_old_to_new_interval_not_last_commit_only(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            def git(*args):
                return subprocess.check_output(["git", "-C", directory, *args], text=True).strip()
            git("init","-q")
            git("config","user.name","CI fixture")
            git("config","user.email","fixture@example.invalid")
            file = root / "README.md"
            file.write_text("base\n")
            git("add",".")
            git("commit","-qm","base")
            before = git("rev-parse","HEAD")
            engine = root / "native/cores/siglus/src/lib.rs"
            engine.parent.mkdir(parents=True)
            engine.write_text("fn main() {}\n")
            git("add",".")
            git("commit","-qm","source")
            file.write_text("docs last\n")
            git("add",".")
            git("commit","-qm","docs")
            after = git("rev-parse","HEAD")
            original = Path.cwd()
            try:
                os.chdir(directory)
                paths = comparison_paths(before, after, pull_request=False)
            finally:
                os.chdir(original)
            plan = public_plan(self.rules,"push","main",paths)
            self.assertTrue(plan["core"]["siglus"])
            self.assertTrue(plan["android"]["siglus_packaging"])
            self.assertTrue(plan["core"]["native_public"])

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
                     "tools/ci_windows_siglus_artifact.py",
                     "tools/test_windows_native_phases.py",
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
            pilot = directory / "asset-free-runtime.yml"
            pilot.write_text("permissions:\n  contents: read\njobs:\n  android:\n    uses: ./.github/workflows/urgal-android-apk.yml\n")
            self.assertEqual(workflow_errors(root), ([], 0))
            pilot.write_text(pilot.read_text() + "    secrets: inherit\n")
            self.assertTrue(any("secret referenced" in error for error in workflow_errors(root)[0]))
            pilot.write_text("permissions:\n  contents: read\njobs:\n  original:\n    uses: ./.github/workflows/native-runtime-profile.yml\n")
            self.assertTrue(any("unpinned" in error for error in workflow_errors(root)[0]))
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

    def test_native_runtime_lockfiles_exclude_legacy_runtime_dependencies(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for rel in NATIVE_RUNTIME_LOCKS:
                lock = root / rel
                lock.parent.mkdir(parents=True, exist_ok=True)
                lock.write_text('[[package]]\nname = "wgpu"\nversion = "30.0.1"\n')
            self.assertEqual(native_runtime_dependency_errors(root), [])
            for rel, name in zip(
                NATIVE_RUNTIME_LOCKS, ("godot", "godot-core", "gdnative", "urgal_core_host"),
                strict=True,
            ):
                lock = root / rel
                with lock.open("a") as stream:
                    stream.write(f'[[package]]\nname = "{name}"\nversion = "1.0.0"\n')
            self.assertEqual(len(native_runtime_dependency_errors(root)), 4)
            lock.unlink()
            self.assertTrue(any("cannot check" in error for error in native_runtime_dependency_errors(root)))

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
