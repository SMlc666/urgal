"""Generated checks for the exact required Siglus CI build/test partition."""
import io
import os
from pathlib import Path
import re
import subprocess
import tempfile
import textwrap
import unittest

from ci_cargo_fresh import (
    FINGERPRINT_BUCKETS, MAX_RECORD, artifact_counts, fingerprint_diagnostics,
)

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = (ROOT / ".github/workflows/siglus-core-ci.yml").read_text()
PHASES = {
    "renderer": ["clippy", "build", "renderer"],
    "media": ["build", "media", "provenance", "raster", "saf"],
    "frontier": ["build", "frontier-host", "frontier", "message"],
}
TEST_STEPS = {
    "Check formatting and Clippy with wgpu-oracle feature": ("renderer", "clippy"),
    "Run upstream wgpu Oracle (Lavapipe) vs Godot 4.7 UrgalSiglusGodotRenderer diff": ("renderer", "renderer"),
    "Qualify generated CPU surface captures through the production launcher": ("media", "media"),
    "Verify exact native texture provenance through the real Siglus packet consumer": ("media", "provenance"),
    "Compare generated raster files through physical and delegated VFS": ("media", "raster"),
    "Qualify generated SAF read-provider and native CPU witness (desktop only)": ("media", "saf"),
    "Prepare fresh production host for the independent frontier phase": ("frontier", "frontier-host"),
    "Walk generated Siglus port waits with the production launcher": ("frontier", "frontier"),
    "Verify generated ordinary Siglus message continuation": ("frontier", "message"),
}


def step(name):
    anchor = f"      - name: {name}\n"
    if WORKFLOW.count(anchor) != 1:
        raise ValueError(f"Missing or duplicate workflow step: {name}")
    return re.split(r"(?m)^      - |^  [a-z][a-z0-9-]*:", WORKFLOW.split(anchor, 1)[1], 1)[0]


def script(name):
    return textwrap.dedent(step(name).split("        run: |\n", 1)[1])


def run(code, **variables):
    return subprocess.run(["bash", "-c", code], cwd=ROOT, env=dict(os.environ, **variables),
                          capture_output=True, text=True, check=False)


class SiglusGpuPhases(unittest.TestCase):
    def test_all_original_required_steps_are_partitioned_and_receipted(self):
        self.assertIn("phase: [renderer, media, frontier]", WORKFLOW)
        self.assertIn("fail-fast: false", WORKFLOW)
        self.assertIn("  siglus-wgpu-godot-diff:\n    name: Upstream wgpu Oracle vs Godot 4.7 Renderer Diff\n"
                      "    needs: siglus-wgpu-phase", WORKFLOW)
        self.assertNotIn("needs.route", WORKFLOW)
        actual = {"renderer": [], "media": [], "frontier": []}
        for name, (phase, marker) in TEST_STEPS.items():
            block = step(name)
            self.assertIn(f"        if: matrix.phase == '{phase}'", block)
            self.assertIn(f"printf '{marker}\\n' >>", block)
            actual[phase].append(marker)
        for phase, expected in PHASES.items():
            self.assertEqual(actual[phase], [marker for marker in expected if marker != "build"])

    def test_build_phase_keeps_exact_feature_variants(self):
        code = script("Build only the original targets required by this independent phase")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            stub = root / "cargo"
            stub.write_text("#!/usr/bin/env bash\nprintf '%s\\n' \"$*\" >> \"$TEST_CALLS\"\n")
            stub.chmod(0o755)
            for phase, bins in (
                ("renderer", "--bin siglus_wgpu_oracle --bin siglus_fixture_gen --bin siglus_upstream_oracle"),
                ("media", "--bin siglus_fixture_gen --bin siglus_upstream_oracle"),
                ("frontier", "--bin siglus_fixture_gen"),
            ):
                calls = root / "calls"
                calls.write_text("")
                (root / "siglus-gpu-phase-receipts").write_text("")
                result = run(code, PATH=f"{root}:{os.environ['PATH']}",
                             TEST_CALLS=str(calls), RUNNER_TEMP=directory,
                             SIGLUS_GPU_PHASE=phase, URGAL_PRODUCTION_TARGET="production-target")
                self.assertEqual(result.returncode, 0, result.stderr)
                prefix = "build --locked --release --manifest-path native/cores/siglus/Cargo.toml "
                expected = [prefix + "--features wgpu-oracle " + bins]
                if phase != "renderer":
                    expected.append(prefix + "--no-default-features --lib --target-dir production-target")
                self.assertEqual(calls.read_text().splitlines(), [line + " --message-format=json-render-diagnostics" for line in expected])
                self.assertIn("CI_CARGO_BUILD phase=" + phase + " variant=wgpu-fixtures cache_hit=unknown fresh=0 rebuilt=0", result.stdout)
                self.assertEqual((root / "siglus-gpu-phase-receipts").read_text(), "build\n")
            self.assertNotEqual(run(code, SIGLUS_GPU_PHASE="unknown").returncode, 0)

    def test_cargo_records_count_only_exact_boolean_and_drain_oversize(self):
        cargo = io.BytesIO(
            b'{"reason":"compiler-artifact","fresh":true}\n'
            b'{"reason":"compiler-artifact","fresh":"true"}\n'
            b'{"reason":"compiler-artifact","fresh":1}\n'
            b'{"reason":"build-script-executed"}\n'
            + b"x" * (2 * MAX_RECORD + 8) + b"\n"
            b'{"reason":"compiler-artifact","fresh":false}\n'
        )
        self.assertEqual(artifact_counts(cargo), (1, 1, 3))

    def test_cargo_stats_do_not_echo_fields_or_mask_real_failure(self):
        code = script("Build only the original targets required by this independent phase")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            stub = root / "cargo"
            stub.write_text(textwrap.dedent("""\
                #!/usr/bin/env bash
                echo '{"reason":"compiler-artifact","fresh":true,"package_id":"pretend-private-path"}'
                echo '{"reason":"compiler-artifact","fresh":false}'
                echo 'original stderr diagnostic' >&2
                exit 19
                """))
            stub.chmod(0o755)
            receipt = root / "siglus-gpu-phase-receipts"
            receipt.write_text("")
            result = run(code, PATH=f"{root}:{os.environ['PATH']}",
                         RUNNER_TEMP=directory, SIGLUS_GPU_PHASE="media",
                         SIGLUS_GPU_CACHE_HIT="true")
            self.assertEqual(result.returncode, 19)
            self.assertEqual(receipt.read_text(), "")
            self.assertIn("phase=media variant=wgpu-fixtures cache_hit=true fresh=1 rebuilt=1 ignored=0", result.stdout)
            self.assertIn("exit=19", result.stdout)
            self.assertNotIn("CI_CARGO_FINGERPRINT", result.stdout)
            self.assertNotIn("pretend-private-path", result.stdout)
            self.assertIn("original stderr diagnostic", result.stderr)

    def test_fingerprint_diagnostics_never_emit_trace_fields(self):
        legacy = b"  0.0123s INFO prepare{detail=/bogus/private}: cargo::core::compiler::fingerprint: "
        modern = b"  1.001s  INFO cargo::compiler::fingerprint: "
        original = (
            b"    Compiling one v1.0\n"
            b"\x1b[1;31merror[E3210]\x1b[0m: actual compiler error\n"
            b"  --> existing location\n"
            b"   |\n"
            b"note: existing note\n"
        )
        sample = (
            legacy + b"fingerprint dirty for package/path\n"
            + legacy + b"dirty: FeaturesChanged { old: /bogus/secret }\n"
            + modern + b"dirty: FsStatusOutdated(StaleItem(ChangedFile { path: /bogus/secret }))\n"
            + modern + b"dirty: FsStatusOutdated(StaleDepFingerprint { unit: hidden })\n"
            + modern + b"dirty: FsStatusOutdated(StaleItem(MissingFile { path: /bogus/secret }))\n"
            + modern + b"dirty: UnknownReason { path: MtimeFile }\n"
            + modern + b"err: failed to read fingerprint for /bogus/secret\n\n"
            + b"Caused by:\n    /bogus/continuation\nStack backtrace:\n    /bogus/stack\n"
            + original
            + modern + b"unrelated finite trace " + b"x" * (2 * MAX_RECORD) + b"\n"
            + b"custom ordinary stderr " + b"y" * (2 * MAX_RECORD) + b"\n"
        )
        stderr = io.BytesIO()
        counts = dict.fromkeys(FINGERPRINT_BUCKETS, 0)
        fingerprint_diagnostics(io.BytesIO(sample), stderr, counts)
        self.assertEqual(
            stderr.getvalue(), original
            + b"custom ordinary stderr " + b"y" * (2 * MAX_RECORD) + b"\n",
        )
        self.assertEqual(
            {key: value for key, value in counts.items() if value},
            {"trace": 8, "read_error": 1, "mtime": 1, "dependency": 1, "feature": 1,
             "missing": 1, "unknown": 1, "oversize": 2},
        )

    def test_fingerprint_mode_preserves_failure_and_reuses_exact_build(self):
        code = script("Build only the original targets required by this independent phase")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            stub = root / "cargo"
            stub.write_text(textwrap.dedent("""\
                #!/usr/bin/env bash
                [[ "$CARGO_LOG" == *cargo::compiler::fingerprint=info* ]] || exit 31
                printf '%s\\n' '{"reason":"compiler-artifact","fresh":false}'
                printf '%s\\n' '  0.0123s INFO cargo::compiler::fingerprint: dirty: ProfileConfigurationChanged' >&2
                printf '%s\\n' '  0.0125s INFO cargo::compiler::fingerprint: err: /bogus/nope' >&2
                printf '%s\\n' '' 'Caused by:' '    /bogus/private' 'error: existing real stderr' >&2
                exit 21
                """))
            stub.chmod(0o755)
            receipt = root / "siglus-gpu-phase-receipts"
            receipt.write_text("")
            result = run(code, PATH=f"{root}:{os.environ['PATH']}", RUNNER_TEMP=directory,
                         SIGLUS_GPU_PHASE="renderer", SIGLUS_CARGO_FINGERPRINT_DIAGNOSTICS="true")
            self.assertEqual(result.returncode, 21, result.stderr)
            self.assertEqual(receipt.read_text(), "")
            self.assertIn("CI_CARGO_FINGERPRINT phase=renderer variant=wgpu-fixtures trace=2", result.stdout)
            self.assertIn("profile=1", result.stdout)
            self.assertIn("exit=21", result.stdout)
            self.assertEqual(result.stderr, "error: existing real stderr\n")
        self.assertIn("default: false", WORKFLOW.split("permissions:", 1)[0])
        self.assertIn("inputs.fingerprint_diagnostics == true", WORKFLOW)

    def test_local_receipts_refuse_missing_duplicate_reordered_and_unknown_phase(self):
        code = script("Require every selected GPU phase test receipt")
        with tempfile.TemporaryDirectory() as directory:
            receipt = Path(directory) / "siglus-gpu-phase-receipts"
            for phase, expected in PHASES.items():
                valid = "\n".join(expected) + "\n"
                for records, success in (
                    (valid, True),
                    ("\n".join(expected[:-1]) + "\n", False),
                    (valid + expected[-1] + "\n", False),
                    ("\n".join(reversed(expected)) + "\n", False),
                ):
                    receipt.write_text(records)
                    self.assertEqual(run(code, RUNNER_TEMP=directory,
                                         SIGLUS_GPU_PHASE=phase).returncode == 0, success)
            self.assertNotEqual(run(code, RUNNER_TEMP=directory, SIGLUS_GPU_PHASE="unknown").returncode, 0)

    def test_aggregate_refuses_matrix_failure_and_incomplete_foreign_receipts(self):
        gate = script("Require success of every GPU acceptance phase")
        verify = script("Verify all three GPU phases completed on this exact source")
        for status in ("failure", "cancelled", "skipped", "success"):
            self.assertEqual(run(gate, PHASE_RESULT=status).returncode == 0, status == "success")
        with tempfile.TemporaryDirectory() as directory:
            env = dict(RUNNER_TEMP=directory, GITHUB_RUN_ID="123", GITHUB_SHA="a" * 40,
                       GITHUB_RUN_ATTEMPT="2")
            root = Path(directory) / "siglus-gpu-phase-download"
            for phase in PHASES:
                path = root / f"siglus-gpu-phase-123-{phase}" / "pass"
                path.parent.mkdir(parents=True)
                path.write_text(f"123\n{'a' * 40}\n1\n{phase}\n")
            self.assertEqual(run(verify, **env).returncode, 0)  # Prior successful same-run attempt.
            valid = path.read_text()
            path.unlink()
            self.assertNotEqual(run(verify, **env).returncode, 0)
            for invalid in (valid.replace("a" * 40, "b" * 40), valid.replace("123", "456"),
                            valid.replace("\n1\n", "\n3\n"), valid.replace("frontier", "media")):
                path.write_text(invalid)
                self.assertNotEqual(run(verify, **env).returncode, 0)
            path.write_text(valid)
            self.assertEqual(run(verify, **env).returncode, 0)

    def test_no_new_cargo_cache_keys_or_cached_acceptance(self):
        shared = "shared-key: siglus-real-targets-v1-${{ steps.siglus_source.outputs.revision }}-siglus-wgpu-godot-diff"
        self.assertEqual(WORKFLOW.count(shared), 1)
        self.assertIn("save-if: ${{ matrix.phase == 'media'", WORKFLOW)
        self.assertEqual(WORKFLOW.count("cache-workspace-crates: 'false'"), 2)
        self.assertIn("matrix.phase == 'media'", step("Stage signed public APT package seed for all-phase success"))
        aggregate = WORKFLOW.split("  siglus-wgpu-godot-diff:\n", 1)[1]
        self.assertLess(aggregate.index("Verify all three GPU phases completed"),
                        aggregate.index("Save verified public package bytes after all Siglus oracle checks"))
        self.assertIn("steps.apt_seed.outcome == 'success'",
                      step("Save verified public package bytes after all Siglus oracle checks"))


    def test_signed_plan_first_cache_and_only_canonical_complete_media_seed(self):
        plan = step("Prepare current signed Ubuntu Noble Siglus Oracle dependency plan")
        restore = step("Restore opaque signed-package cache candidates")
        install = step("Install Xvfb, Lavapipe (Mesa Vulkan), and audio dev libs")
        stage = step("Stage signed public APT package seed for all-phase success")
        publish = step("Save verified public package bytes after all Siglus oracle checks")
        self.assertIn("plan siglus-oracle", plan)
        self.assertIn("install siglus-oracle", install)
        self.assertLess(WORKFLOW.index("Prepare current signed Ubuntu Noble Siglus Oracle dependency plan"),
                        WORKFLOW.index("Restore opaque signed-package cache candidates"))
        self.assertLess(WORKFLOW.index("Restore opaque signed-package cache candidates"),
                        WORKFLOW.index("Install Xvfb, Lavapipe (Mesa Vulkan), and audio dev libs"))
        self.assertIn("steps.apt_plan.outputs.qualified == 'true'", restore)
        self.assertIn("urgal-siglus-oracle-apt-noble-x64-debs-v2-${{ steps.apt_plan.outputs.fingerprint }}", restore)
        self.assertIn("restore-keys: |\n            urgal-siglus-oracle-apt-noble-x64-debs-v2-\n            urgal-siglus-oracle-apt-noble-x64-debs-v1", restore)
        self.assertIn("WINE_APT_WORK: ${{ steps.apt_plan.outputs.work }}", install)
        self.assertIn("WINE_APT_QUALIFIED: ${{ steps.apt_plan.outputs.qualified }}", install)
        self.assertIn("WINE_APT_SEED_DIR: ${{ runner.temp }}/urgal-siglus-oracle-noble-apt-seed-v2", install)
        for block in (install, stage, publish):
            self.assertIn("github.repository == 'SMlc666/urgal' && github.event_name == 'push' && github.ref == 'refs/heads/main'", block)
        self.assertIn("matrix.phase == 'media'", install)
        self.assertIn("matrix.phase == 'media'", stage)
        self.assertIn("steps.apt_provision.outputs.cache_ready == 'true'", stage)
        self.assertIn("steps.apt_fingerprint.outputs.fingerprint != ''", publish)
        self.assertIn("steps.apt_seed.outcome == 'success'", publish)
        self.assertIn("urgal-siglus-oracle-apt-noble-x64-debs-v2-${{ steps.apt_fingerprint.outputs.fingerprint }}", publish)
        self.assertLess(WORKFLOW.index("Verify all three GPU phases completed"),
                        WORKFLOW.index("Admit complete canonical media package seed fingerprint"))

    def test_media_seed_fingerprint_receipt_is_optional_bounded_and_exact(self):
        code = script("Admit complete canonical media package seed fingerprint")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            path = root / "siglus-gpu-phase-download/siglus-gpu-phase-123-media/apt-fingerprint"
            path.parent.mkdir(parents=True)
            output = root / "outputs"
            for raw, expected in ((None, ""), ("a" * 64 + "\n", "fingerprint=" + "a" * 64 + "\n"),
                                  ("A" * 64 + "\n", ""), ("a" * 64, ""), ("a" * 64 + "\nx", ""),
                                  ("a" * 62 + " /\n", "")):
                output.write_text("")
                if raw is not None:
                    path.write_text(raw)
                else:
                    path.unlink(missing_ok=True)
                result = run(code, RUNNER_TEMP=directory, GITHUB_RUN_ID="123", GITHUB_OUTPUT=str(output))
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(output.read_text(), expected)
            path.unlink()
            target = root / "other"
            target.write_text("a" * 64 + "\n")
            path.symlink_to(target)
            output.write_text("")
            self.assertEqual(run(code, RUNNER_TEMP=directory, GITHUB_RUN_ID="123",
                                 GITHUB_OUTPUT=str(output)).returncode, 0)
            self.assertEqual(output.read_text(), "")


if __name__ == "__main__":
    unittest.main()
