"""Asset-free structural and executable aggregate controls for Windows CI."""
from pathlib import Path
import os
import re
import subprocess
import tempfile
import textwrap
import unittest
from unittest import mock

from ci_windows_siglus_artifact import PHASE_FILES, artifact_receipt, source_receipt

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = (ROOT / ".github/workflows/platform-probes.yml").read_text()
HELPER = (ROOT / "tools/runtime_compare/windows_save_contract.ps1").read_text()


def section(first, following=None):
    text = WORKFLOW.split(f"  {first}:\n", 1)[1]
    if following:
        return text.split(f"  {following}:\n", 1)[0]
    return re.split(r"(?m)^  [a-z0-9_-]+:\n", text, maxsplit=1)[0]


class WindowsNativePhases(unittest.TestCase):
    def test_windows_route_requires_every_legacy_gate(self):
        phases = section("windows-save-phases", "windows-siglus-build")
        producers = section("windows-siglus-build", "windows-siglus-gui")
        gui = section("windows-siglus-gui", "windows-save")
        self.assertIn("needs: route", phases)
        self.assertIn("needs.route.outputs.windows_save == 'true' || needs.route.outputs.windows_siglus == 'true'", phases)
        self.assertIn("'[\"saves\",\"clock\"]' || '[\"saves\"]'", phases)
        self.assertIn("cargo test --locked --manifest-path native/cores/host/Cargo.toml", phases)
        self.assertIn("$mode.CheckSiglusClock = $true", phases)
        self.assertIn("needs: route", producers)
        self.assertIn("phase: [fixture, normal, configured]", producers)
        self.assertIn("needs: [route, windows-siglus-build]", gui)
        self.assertIn("phase: [normal, configured]", gui)
        for mode in ("GeneratedSiglusNormal", "GeneratedSiglusConfigured"):
            self.assertIn(f"$mode.{mode} = $true", gui)
        for marker in ("WINDOWS_HY_SAVES=PASS", "WINDOWS_SIGLUS_CLOCK=PASS",
                       "WINDOWS_SIGLUS_PRODUCT_PORT=PASS", "WINDOWS_SIGLUS_CONFIGURED_PORT=PASS",
                       "WINDOWS_SIGLUS_BUILD_INTERMEDIATES=REMOVED CORE_EXPORT=VERIFIED"):
            self.assertIn(marker, phases + gui)
            self.assertIn(marker, HELPER)
        for job in (phases, producers, gui):
            self.assertIn("fail-fast: false", job)
            self.assertIn("persist-credentials: false", job)
            for forbidden in ("cache@", "secrets.", "continue-on-error"):
                self.assertNotIn(forbidden, job)
        for job in (phases, gui):
            self.assertIn("Count -ne 1", job)
            self.assertIn("if (Test-Path -LiteralPath $scratch)", job)
            self.assertIn("Tee-Object -Variable receipt", job)

    def test_render_endpoint_duplicate_is_bounded_nonaccepting_settle_state(self):
        script = (ROOT / "tools/runtime_compare/windows_render/run.ps1").read_text()
        endpoint = (ROOT / "tools/runtime_compare/windows_render/verify_default_render.cs").read_text()
        states = re.search(r"\$settlingStates = @\(([^\n]+)\)", script)
        self.assertIsNotNone(states)
        settling = set(re.findall(r"'([^']+)'", states.group(1)))
        self.assertEqual(settling, {"cable_inactive", "no_render_endpoints", "no_cable_match",
                                    "unexpected_vendor_endpoint_pair"})
        accepted = re.search(r"\$selection -notin @\(([^\n]+)\)", script)
        self.assertIsNotNone(accepted)
        success = set(re.findall(r"'([^']+)'", accepted.group(1)))
        self.assertEqual(success, {"selected", "already_default"})
        self.assertTrue(settling.isdisjoint(success))
        self.assertIn("foreach ($phase in @('initial', 'services_refreshed'))", script)
        self.assertIn("foreach ($n in 1..24)", script)
        self.assertIn("Start-Sleep -Milliseconds 500", script)
        self.assertIn("if ($selection -notin $settlingStates) { break }", script)
        self.assertIn("if ($phase -ne 'initial' -or $selection -notin $settlingStates) { break }", script)
        refresh = script.index("Restart-Service -Name AudioEndpointBuilder")
        for guard in ("$devices.Count -ne 1", "$problem.Data -ne 0",
                      "@($ids.Data) -contains 'VBAudioVACWDM'"):
            self.assertLess(script.index(guard), refresh)
        self.assertEqual(script.count("Restart-Service -Name AudioEndpointBuilder"), 1)
        self.assertIn('WINDOWS_RENDER_OBSERVATION=$selection phase=$phase sample=$n $counts', script)
        self.assertIn("$observation -cne $previous", script)
        self.assertLess(endpoint.index("if (adapterMatched != 2 || multichannel != 1 || standard != 1)"),
                        endpoint.index("var select = Bind<Select>"))
        self.assertIn("if (only == null)", endpoint)
        self.assertIn("if (only != null) return \"cable_ambiguous\"", endpoint)
        self.assertIn("BothDefaultRolesAreCable()", script)
        self.assertIn("first_checked_failure=all_probed_gates_passed", script)
        # Generated admission sequences under the extracted state policy:
        # duplicates never select, even after the permitted refresh; actual
        # Windows API behavior itself is not simulated or claimed here.
        def model(initial, refreshed, clean_pnp):
            samples, refreshes = 0, 0
            for phase, observations in enumerate((initial, refreshed)):
                for state in observations[:24]:
                    samples += 1
                    if state not in settling:
                        return state in success, samples, refreshes
                if phase == 0 and clean_pnp:
                    refreshes += 1
                else:
                    return False, samples, refreshes
            return False, samples, refreshes
        dup = "unexpected_vendor_endpoint_pair"
        self.assertEqual(model([dup, "selected"], [], False), (True, 2, 0))
        self.assertEqual(model([dup]*24, [dup, "already_default"], True), (True, 26, 1))
        self.assertEqual(model([dup]*24, [dup]*24, True), (False, 48, 1))
        self.assertEqual(model([dup]*24, ["selected"], False), (False, 24, 0))
        self.assertEqual(model([dup, "cable_ambiguous"], ["selected"], True), (False, 2, 0))
        self.assertEqual(model(["selector_unavailable"], ["selected"], True), (False, 1, 0))

    def test_exact_run_transfer_keeps_product_and_fixture_variants_separate(self):
        producers = section("windows-siglus-build", "windows-siglus-gui")
        gui = section("windows-siglus-gui", "windows-save")
        self.assertIn("if-no-files-found: error", producers)
        self.assertIn("retention-days: 1", producers)
        self.assertIn("tools/ci_windows_siglus_artifact.py seal $phase $stage", producers)
        self.assertIn("BUILD_PHASE", producers)
        self.assertIn("urgal-win-siglus-target-$phase", producers)
        self.assertIn("urgal-win-siglus-output-$phase", producers)
        self.assertIn("urgal_core_get_api", producers)
        self.assertIn("-GeneratedInputRoot $inputs", gui)
        self.assertIn("tools/ci_windows_siglus_artifact.py verify fixture $fixtureInput", HELPER)
        self.assertIn("tools/ci_windows_siglus_artifact.py verify $phase $coreInput", HELPER)
        self.assertIn("Check transferred production core export", HELPER)
        self.assertIn("if (Test-Path -LiteralPath $target) { throw", producers)
        self.assertIn("if (Test-Path -LiteralPath $stage) { throw", producers)
        self.assertIn("if (Test-Path -LiteralPath $inputs) { throw", gui)
        self.assertIn("actions/upload-artifact@", producers)
        self.assertEqual(gui.count("actions/download-artifact@"), 2)
        for part in ("github.run_id", "github.run_attempt"):
            self.assertIn(part, producers)
            self.assertEqual(gui.count(part), 2)
        self.assertNotIn("run-id:", gui)
        self.assertNotIn("github-token:", gui)
        self.assertNotIn("cargo ", gui)
        self.assertIn("cargo build --locked --release --no-default-features --lib", producers)
        self.assertIn("$flags = @('--features', 'configured-only-resources')", producers)
        self.assertIn("cargo build --locked --release --features test-fixtures --bin siglus_fixture_gen", producers)
        self.assertIn("--engine siglus_explore_silent --out $stage", producers)

    def test_required_aggregate_is_strict(self):
        aggregate = section("windows-save")
        self.assertIn("needs: [route, route-tests, windows-save-phases, windows-siglus-build, windows-siglus-gui]", aggregate)
        self.assertIn("fromJSON(inputs.scope_json).platform.windows_save == true || fromJSON(inputs.scope_json).platform.windows_siglus == true", aggregate)
        self.assertIn("name: Windows Godot 4.7 native contracts (asset-free)", aggregate)
        code = textwrap.dedent(aggregate.split("        run: |\n", 1)[1])
        for siglus, expected in (("true", "success"), ("false", "skipped")):
            base = dict(ROUTE_RESULT="success", PHASE_RESULT="success", SIGLUS_SELECTED=siglus,
                        BUILD_RESULT=expected, GUI_RESULT=expected)
            def invoke(values):
                return subprocess.run(["bash", "-c", code], env={**os.environ, **values},
                                      capture_output=True).returncode
            self.assertEqual(invoke(base), 0)
            for key, right in base.items():
                for wrong in ("failure", "cancelled", "skipped", "success", ""):
                    if wrong != right:
                        with self.subTest(key=key, value=wrong, siglus=siglus):
                            self.assertNotEqual(invoke({**base, key: wrong}), 0)

    def test_original_build_and_fixture_boundaries(self):
        for contract in ("if (@($modes | Where-Object { $_ }).Count -gt 1)",
                         "cargo build --locked --release --no-default-features --lib",
                         "$flags = @('--features', 'configured-only-resources')",
                         "cargo build --locked --release --features test-fixtures --bin siglus_fixture_gen",
                         "cargo test --locked --release --features test-fixtures --test native_clock_isolation",
                         "Build-SiglusCore -Strict:$PrepareStrictSiglus\n        Clear-PreparationBuilds",
                         "Test-Path -LiteralPath $path",
                         "if (-not $prepared) { Remove-Item -LiteralPath $Scratch -Force -Recurse }",
                         "Local Reader sparse-file seek and bounded reads beyond 2 GiB",
                         "protected backup did not keep its original bytes",
                         "protected destination did not keep its original bytes",
                         "WINDOWS_SIGLUS_NORMAL=PASS CORE_EXPORT=VERIFIED LAUNCHER=RUNNING VIEWPORT_RECT=VISIBLE",
                         "FIXTURE_UNCHANGED=PASS", "MALFORMED=REFUSED"):
            self.assertIn(contract, HELPER)


class WindowsSiglusArtifacts(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.stage = Path(self.temp.name)
        self.identity = dict(schema=1, run="52", attempt="1", sha="a"*40,
                             siglus_pin="b"*40, phase="fixture")

    def seed(self, phase="fixture"):
        for filename in PHASE_FILES[phase]:
            (self.stage / filename).write_bytes(b"generated fixture or test DLL")
        identity = {**self.identity, "phase": phase}
        artifact_receipt(self.stage, phase, "seal", identity)
        return identity

    def test_verify_checks_run_source_pin_attempt_and_bytes(self):
        self.seed()
        self.assertGreater(artifact_receipt(self.stage, "fixture", "verify", self.identity), 0)
        for field, different in dict(run="54", attempt="2", sha="c"*40, siglus_pin="d"*40).items():
            with self.subTest(field=field), self.assertRaises(ValueError):
                artifact_receipt(self.stage, "fixture", "verify", {**self.identity, field: different})
        f = self.stage / "Scene.pck"
        f.write_bytes(b"G"+f.read_bytes()[1:])
        with self.assertRaises(ValueError):
            artifact_receipt(self.stage, "fixture", "verify", self.identity)

    def test_normal_cannot_be_used_as_configured(self):
        identity = self.seed("normal")
        self.assertGreater(artifact_receipt(self.stage, "normal", "verify", identity), 0)
        with self.assertRaises(ValueError):
            artifact_receipt(self.stage, "configured", "verify", {**identity, "phase": "configured"})

    def test_refuse_extra_missing_overlimit_or_linked_files(self):
        self.seed()
        extra = self.stage / "unreviewed.dat"
        extra.write_bytes(b"test")
        with self.assertRaises(ValueError):
            artifact_receipt(self.stage, "fixture", "verify", self.identity)
        extra.unlink()
        f = self.stage / "Scene.pck"
        f.unlink()
        with self.assertRaises(ValueError):
            artifact_receipt(self.stage, "fixture", "verify", self.identity)
        with f.open("wb") as stream:
            stream.truncate(PHASE_FILES["fixture"]["Scene.pck"] + 1)
        with self.assertRaises(ValueError):
            artifact_receipt(self.stage, "fixture", "verify", self.identity)
        f.unlink()
        try:
            f.symlink_to(self.stage / "Gameexe.dat")
        except OSError as exc:
            self.skipTest(f"symlink creation unavailable: {exc}")
        with self.assertRaises(ValueError):
            artifact_receipt(self.stage, "fixture", "verify", self.identity)

    def test_source_must_be_checked_out_and_run_attempt_present(self):
        env = dict(GITHUB_RUN_ID="52", GITHUB_RUN_ATTEMPT="1", GITHUB_SHA="a"*40)
        with mock.patch.dict(os.environ, env), mock.patch(
            "subprocess.check_output", side_effect=["a"*40+"\n", "b"*40+"\n"]
        ):
            self.assertEqual(source_receipt("fixture"), self.identity)
        with mock.patch.dict(os.environ, env), mock.patch(
            "subprocess.check_output", return_value="f"*40+"\n"
        ), self.assertRaises(ValueError):
            source_receipt("fixture")
        with mock.patch.dict(os.environ, {**env, "GITHUB_RUN_ATTEMPT": "0"}), self.assertRaises(ValueError):
            source_receipt("fixture")


if __name__ == "__main__":
    unittest.main()
