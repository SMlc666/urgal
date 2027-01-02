#!/usr/bin/env python3
"""Strict public clean-upstream and direct adapter generated fixture gate."""
import hashlib
import os
from pathlib import Path
import re
import subprocess
import tempfile

UPSTREAM = "https://github.com/xmoezzz/ethornell-rs.git"
REV = "1bb067313b1d9b2460221fac26c205f69b6ee948"
UPSTREAM_LOCK_SHA = "144ef534790615c580d50208741a210cb6bec2ed141b021090b10131efcca714"
UPSTREAM_FIXTURE_SHA = "a57c9b45283d6c1b3686fb0ff2a651999410e4b161ca79b926821056df4843e0"
ADAPTER_LOCK_SHA = "33eba8464374d2d710bcdf640414d72723716e32847b7a965b3ba7f02b2448d1"
CARGO = ("cargo", "+1.101.0")
OFFICIAL = "host_owns_device_encoder_and_submission"
SESSION = "public_sessions_have_independent_saves_clocks_frames_and_pcm"
DIRECT = "direct_target_uses_upstream_generated_save_bootstrap_and_pcm"
TIMED = "direct_target_replays_portable_authored_timed_fixture"
TIMED_VULKAN_RECEIPT = (
    "ETHORNELL_PORTABLE_TIMED_REPLAY_PASS backend=Vulkan type=Cpu "
    "steps=13 frames=12 pixels=5760000 changed=1,3,4,5,6,7,8,9,10,12 "
    "retained=2,11 closed=1"
)
CACHED = "generated_cached_transition_and_fused_bitmap_replay"
CACHED_VULKAN_RECEIPT = (
    "ETHORNELL_CACHED_TRANSITION_PASS backend=Vulkan pixels=76800 "
    "cached=112,3,3,255 fused=111,2,2,255"
)
ADAPTER = Path(__file__).resolve().parent


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def require_hash(path, expected):
    require(hashlib.sha256(path.read_bytes()).hexdigest() == expected,
            f"unexpected source hash: {path.name}")


def command(args, cwd, env, timeout):
    result = subprocess.run(args, cwd=cwd, env=env, text=True, errors="replace",
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            timeout=timeout, check=False)
    print(result.stdout, end="", flush=True)
    require(result.returncode == 0, f"command failed: {args[0]} return={result.returncode}")
    return result.stdout


def validate_test_receipt(out, expected):
    """Exactly one selected, executed, passed test; reject skip/filter-only."""
    lines = out.splitlines()
    summaries = [line for line in lines if line.startswith("test result:")]
    require(sum(line == "running 1 test" for line in lines) == 1
            and sum(line == f"test {expected} ... ok" for line in lines) == 1
            and len(summaries) == 1
            and re.fullmatch(
                r"test result: ok\. 1 passed; 0 failed; 0 ignored; 0 measured; [0-9]+ filtered out; finished in [0-9]+(?:\.[0-9]+)?s",
                summaries[0]) is not None,
            f"missing exact executed fixture receipt: {expected}")


def validate_timed_replay(out):
    require(out.splitlines().count(TIMED_VULKAN_RECEIPT) == 1,
            "no exact Vulkan portable timed replay witness")


def validate_cached_replay(out):
    require(out.splitlines().count(CACHED_VULKAN_RECEIPT) == 1,
            "no exact Vulkan cached and fused transition witness")


def cargo_fixture(cwd, env, selection, name):
    # Cargo targets exactly one integration binary. libtest --exact refuses
    # accidental substring matches; the receipt refuses zero/ignored tests.
    out = command([*CARGO, "test", "--locked", *selection, name,
                   "--", "--exact", "--test-threads=1", "--show-output"],
                  cwd, env, timeout=900)
    validate_test_receipt(out, name)
    return out


def main():
    env = os.environ.copy()
    env.update(CARGO_TERM_COLOR="never", CARGO_NET_GIT_FETCH_WITH_CLI="true",
               GIT_TERMINAL_PROMPT="0", WGPU_BACKEND="vulkan",
               EGL_PLATFORM="surfaceless", LIBGL_ALWAYS_SOFTWARE="1",
               URGAL_ETHORNELL_REQUIRE_SOFTWARE_VULKAN="1")
    version = command(["rustc", "+1.101.0", "--version"], ADAPTER, env, 15)
    require(version.startswith("rustc 1.101.0 "), "wrong Rust toolchain")
    icds = list(Path("/usr/share/vulkan/icd.d").glob("lvp_icd*.json"))
    require(len(icds) == 1 and icds[0].is_file() and icds[0].stat().st_size > 0,
            "one signed Mesa lavapipe ICD is required")
    env.update(VK_DRIVER_FILES=str(icds[0]), VK_ICD_FILENAMES=str(icds[0]))
    fonts = command(["fc-list", ":lang=ja", "file"], ADAPTER, env, 15).splitlines()
    require(any(Path(line.removesuffix(": ")).is_file() for line in fonts),
            "Japanese font unavailable")
    require_hash(ADAPTER / "Cargo.lock", ADAPTER_LOCK_SHA)
    with tempfile.TemporaryDirectory(prefix="native2-ethornell-", dir=env.get("RUNNER_TEMP")) as tmp:
        root = Path(tmp)
        runtime = root / "xdg"
        runtime.mkdir(mode=0o700)
        env["XDG_RUNTIME_DIR"] = str(runtime)
        # Same optional caller-provided target directory as P1; otherwise
        # temporary only. Never accept prior test receipts or target binaries.
        env.setdefault("CARGO_TARGET_DIR", str(root / "target"))
        require(Path(env["CARGO_TARGET_DIR"]).is_absolute(), "target directory not absolute")
        upstream = root / "upstream"
        upstream.mkdir()
        command(["git", "init", "--quiet"], upstream, env, 15)
        command(["git", "fetch", "--depth=1", "--no-tags", UPSTREAM, REV],
                upstream, env, 180)
        command(["git", "checkout", "--quiet", "--detach", "FETCH_HEAD"], upstream, env, 30)
        require(command(["git", "rev-parse", "HEAD"], upstream, env, 15).strip() == REV,
                "wrong upstream source")
        require(command(["git", "status", "--porcelain"], upstream, env, 15) == "",
                "upstream source not clean")
        require_hash(upstream / "Cargo.lock", UPSTREAM_LOCK_SHA)
        require_hash(upstream / "crates/ethornell-vm/tests/embedded.rs", UPSTREAM_FIXTURE_SHA)
        selection = ["-p", "ethornell-vm", "--no-default-features", "--features", "embedded",
                     "--test", "embedded"]
        cargo_fixture(upstream, env, selection, OFFICIAL)
        cargo_fixture(upstream, env, selection, SESSION)
        require_hash(upstream / "Cargo.lock", UPSTREAM_LOCK_SHA)
        require(command(["git", "status", "--porcelain"], upstream, env, 15) == "",
                "upstream test changed source")
        direct = cargo_fixture(ADAPTER, env, ["--test", "upstream_embedded"], DIRECT)
        # The downstream test requests real Vulkan software wgpu, checks
        # actual adapter metadata and waits for its submitted command.
        require(direct.splitlines().count(
            "ETHORNELL_DIRECT_GPU backend=Vulkan type=Cpu adapter=llvmpipe") == 1,
            "no actual software Vulkan adapter witness")
        timed = cargo_fixture(ADAPTER, env, ["--test", "upstream_embedded"], TIMED)
        validate_timed_replay(timed)
        command([*CARGO, "clippy", "--locked", "--all-targets", "--features", "generated-player",
                 "--", "-D", "warnings"], ADAPTER, env, 900)
        interactive = cargo_fixture(ADAPTER, env, ["--features", "generated-player", "--test", "interactive_player"],
                                    "generated_interactive_enter_controls_real_storage_and_close")
        require(interactive.splitlines().count(
            "ETHORNELL_INTERACTIVE_GENERATED_PASS backend=Vulkan pixels=153600 input_to_store=1 closed=1") == 1,
            "no actual generated interactive GPU/store/close witness")
        colored = cargo_fixture(ADAPTER, env, ["--features", "generated-player", "--test", "interactive_player"],
                                 "generated_authored_visual_changes_only_after_ordinary_enter")
        require(colored.splitlines().count(
            "ETHORNELL_AUTHORED_COLOR_PASS backend=Vulkan pixels=153600 input_to_store=1 closed=1") == 1,
            "no actual authored color/input/store/close witness")
        require(colored.splitlines().count(
            "ETHORNELL_AUTHORED_DEADLINE_PASS backend=Vulkan retained_pixels=76800 due_pixels=76800") == 1,
            "no actual pre-deadline retained and due-frame GPU witness")
        cached = cargo_fixture(ADAPTER, env, ["--features", "generated-player", "--test", "interactive_player"],
                                CACHED)
        validate_cached_replay(cached)
        require_hash(ADAPTER / "Cargo.lock", ADAPTER_LOCK_SHA)
    print(f"ETHORNELL_NATIVE2_GATE=PASS upstream={REV} official=2 direct=1", flush=True)


if __name__ == "__main__":
    main()
