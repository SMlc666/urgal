#!/usr/bin/env python3
"""Exercise real production native Ethornell with only authored ARC20/BP controls."""
from __future__ import annotations

import argparse
import hashlib
import os
import re
import queue
import threading
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
TONE = ROOT / "third_party/ethornell-rs/crates/ethornell-vm/testdata/sine-440hz-10007-frames.ogg"
TONE_SHA = "2fffea1406534113711883b13680a38218a3ee9d61d1ef34ebd42a3496914e99"
WINDOWS_FONT_SHA = "68a3fc98800b2a27b371f2fb79991daf3633bd89309d4ffaa6946fd587f375b5"
PASS = "ETHORNELL_NORMAL_LAUNCH=PASS"
GPU_PASS = "ETHORNELL_NORMAL_GPU_LAUNCH=PASS"
WINDOWS = os.name == "nt"


def run(args: list[object], *, env=None, capture=False, timeout=1800) -> str:
    try:
        result = subprocess.run(
            [str(x) for x in args], check=False, cwd=ROOT, env=env,
            stdout=subprocess.PIPE if capture else None,
            stderr=subprocess.STDOUT if capture else None,
            text=True, timeout=timeout,
        )
    except subprocess.TimeoutExpired as exc:
        # These subprocesses are real source-authored fixture gates. A timeout
        # must retain their original error instead of losing captured output.
        # Python may supply bytes here even with text=True.
        partial = exc.output
        if partial:
            print(partial.decode("utf-8", errors="replace") if isinstance(partial, bytes)
                  else partial, file=sys.stderr)
        raise
    if result.returncode:
        if result.stdout:
            print(result.stdout, file=sys.stderr)
        raise RuntimeError(f"{args[0]} exited with status {result.returncode}")
    return result.stdout or ""


def verify_writer_sessions(proof: Path, core: Path, game: Path, scratch: Path, env: dict[str, str]) -> None:
    """Two actual independent native VM processes, not mock mutex calls."""
    save = scratch / "writer-save"
    independent = scratch / "independent-writer-save"
    args = [str(proof), "--writer-scope", str(core), str(game)]

    def start_holder() -> subprocess.Popen[str]:
        holder = subprocess.Popen([*args, str(save), "hold"], cwd=ROOT, env=env,
                                  text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT)
        result: queue.Queue[bool] = queue.Queue(1)
        def ready() -> None:
            for line in holder.stdout:
                if line.strip() == "WRITER_READY":
                    result.put(True)
                    return
            result.put(False)
        thread = threading.Thread(target=ready, daemon=True)
        thread.start()
        try:
            if not result.get(timeout=30):
                raise RuntimeError("Native writer process failed before ready")
            thread.join(timeout=2)
            return holder
        except BaseException:
            holder.kill()
            holder.wait(timeout=10)
            thread.join(timeout=2)
            if holder.stdin:
                holder.stdin.close()
            if holder.stdout:
                holder.stdout.close()
            raise

    def attempt(root: Path, mode: str) -> None:
        receipt = run([*args, root, mode], env=env, capture=True, timeout=60)
        if f"WRITER_{mode.upper()}=PASS" not in receipt:
            raise RuntimeError("Actual independent writer receipt absent")

    for abrupt in (False, True):
        holder = start_holder()
        try:
            attempt(save, "busy")
            attempt(independent, "open")
            if abrupt:
                holder.kill()  # own generated fixture process; OS must release
                holder.communicate(timeout=10)
            else:
                output, _ = holder.communicate("release\n", timeout=30)
                if holder.returncode or "WRITER_OPEN=PASS" not in output:
                    raise RuntimeError("Owned writer did not retire cleanly")
        finally:
            if holder.poll() is None:
                holder.kill()
                holder.communicate(timeout=10)
        attempt(save, "open")
    print("ETHORNELL_WRITER_SESSIONS=PASS SAME_ROOT=BUSY INDEPENDENT_ROOT=OPEN CLEAN_AND_ABRUPT_EXIT=REACQUIRED")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", type=Path, required=True)
    parser.add_argument("--scratch", type=Path, required=True)
    parser.add_argument("--debug", action="store_true", help="local same-product build without release optimizations")
    parser.add_argument("--gpu-normal", action="store_true",
                        help="also verify the ordinary hardware launcher on a real Linux Vulkan device")
    args = parser.parse_args()
    if args.gpu_normal and WINDOWS:
        raise ValueError("The actual Vulkan launcher lane currently runs on Linux")

    scratch = args.scratch.resolve()
    if scratch == ROOT or scratch.is_relative_to(ROOT) or scratch.exists():
        raise ValueError("Use a fresh scratch directory outside the project")
    scratch.mkdir(parents=True)
    if hashlib.sha256(TONE.read_bytes()).hexdigest() != TONE_SHA:
        raise ValueError("Authored test tone hash mismatch")
    godot = args.godot.resolve(strict=True)
    if not run([godot, "--version"], capture=True).startswith("4.7.stable.official"):
        raise ValueError("Expected verified Godot 4.7")
    env = dict(os.environ)
    env["YOSUGA_GAME_DIR"] = env["URGAL_SR_DIR"] = env["KOGADO_SR_DIR"] = ""
    if WINDOWS:
        env["APPDATA"] = str(scratch / "data")
        env["LOCALAPPDATA"] = str(scratch / "cache")
    else:
        env["XDG_DATA_HOME"] = str(scratch / "data")
        env["XDG_CACHE_HOME"] = str(scratch / "cache")
    for dirname in ("data", "cache"):
        (scratch / dirname).mkdir()
    if WINDOWS:
        # The ordinary font finder uses LOCALAPPDATA; retain the exact public
        # OFL font installed by the Windows job in the isolated test profile.
        font = Path(env["ETHORNELL_TEST_PROPORTIONAL_FONT"]).resolve(strict=True)
        if hashlib.sha256(font.read_bytes()).hexdigest() != WINDOWS_FONT_SHA:
            raise ValueError("Pinned Windows OFL test font hash mismatch")
        font_dir = scratch / "cache/Microsoft/Windows/Fonts"
        font_dir.mkdir(parents=True)
        shutil.copy2(font, font_dir / "NotoSansCJKjp-Regular.otf")
    target = scratch / "rust-target"
    manifest = ROOT / "native/cores/ethornell/Cargo.toml"
    graph = run(["cargo", "tree", "--locked", "--manifest-path", manifest,
                 "-e", "normal", "--prefix", "none"], env=env, capture=True)
    if re.search(r"(?m)^(?:wgpu(?:-[\w-]+)?|winit|cpal|ruffle_[\w_]+|raw-window-handle) v[0-9]", graph):
        raise RuntimeError("Native wrapper inherited a standalone graphics or audio-device dependency")
    run(["cargo", "fmt", "--manifest-path", manifest, "--", "--check"], env=env)
    run(["cargo", "clippy", "--locked", "--manifest-path", manifest, "--target-dir", target,
         "--no-deps", "--all-targets", "--", "-D", "warnings"], env=env)
    run(["cargo", "build", "--locked", "--manifest-path", manifest, "--target-dir", target,
         "--lib", *([] if args.debug else ["--release"])], env=env)
    build = scratch / "native"
    run(["cmake", "-S", "native", "-B", build, "-DCMAKE_BUILD_TYPE=Release",
         "-DBUILD_TESTING=ON", "-DURGAL_CODEC_USE_HIGHWAY=OFF",
         *(["-A", "x64"] if WINDOWS else [])], env=env)
    run(["cmake", "--build", build, "--config", "Release", "--target",
         "urgal_native", "test_ethornell_core_bridge", "--parallel", "4"], env=env)
    binary_dir = ROOT / "native/bin" / ("windows" if WINDOWS else "linux")
    binary_dir.mkdir(parents=True, exist_ok=True)
    if WINDOWS:
        shutil.copy2(build / "Release/urgal_native.dll", binary_dir)
    profile = "debug" if args.debug else "release"
    core_name = "urgal_ethornell_core.dll" if WINDOWS else "liburgal_ethornell_core.so"
    standard_core = binary_dir / core_name
    if standard_core.exists():
        raise RuntimeError("Use a checkout without a preinstalled Ethornell core for the native path test")
    core = scratch / "reference-core" / core_name
    core.parent.mkdir()
    shutil.copy2(target / profile / core_name, core)
    proof = build / ("Release/test_ethornell_core_bridge.exe" if WINDOWS else "test_ethornell_core_bridge")
    run([proof, core, TONE], env=env, timeout=60)
    # Same exact authored fixture for normal launcher, two patch conditions.
    game = scratch / "game"
    run([proof, "--fixture", game, TONE], env=env, timeout=60)
    verify_writer_sessions(proof, core, game, scratch, env)
    patch = game / "patches/blue"
    patch.mkdir(parents=True)
    run([proof, "--fixture", patch / "overlay", TONE, "blue"], env=env, timeout=60)
    (patch / "urgal_patch.toml").write_text(
        'schema_version = 1\nid = "blue_patch"\nengine = "ethornell"\n'
        '[[file_overlays]]\npath = "overlay"\nmount_point = ""\npriority = 100\n',
        encoding="utf-8",
    )
    run([sys.executable, "-B", ROOT / "tools/prepare_entis_player.py"], env=env)
    imported = run([godot, "--headless", "--audio-driver", "Dummy", "--path", ROOT,
                    "--editor", "--import", "--quit"], env=env, capture=True, timeout=180)
    if any(marker in imported for marker in ("SCRIPT ERROR:", "Parse Error:", "native registration was stopped")):
        raise RuntimeError("Native project import failed:\n" + imported)
    contract = run([godot, "--headless", "--audio-driver", "Dummy", "--path", ROOT,
                    "--script", "res://tests/ethornell/affine_draw_plan_contract.gd"],
                   env=env, capture=True, timeout=30)
    print(contract, end="")
    if "AFFINE_PLAN_CONTRACT=PASS RETIREMENT_ACK=PASS" not in contract or "SCRIPT ERROR" in contract:
        raise RuntimeError("Affine packet/retirement contract failed")
    handoff = run([godot, "--headless", "--audio-driver", "Dummy", "--path", ROOT,
                   "--script", "res://tests/ethornell/native_affine_handoff.gd",
                   "--", core, game], env=env, capture=True, timeout=30)
    print(handoff, end="")
    if ("ETHORNELL_NATIVE_AFFINE_HANDOFF=PASS ACTUAL_GDEXT_IR SAME_OWNER_GENERATION "
            "STRING_KEY_REQUIRED WRONG_GENERATION_REFUSED GPU_NOT_RUN" not in handoff
            or "SCRIPT ERROR" in handoff or "ObjectDB instance" in handoff):
        raise RuntimeError("Actual native affine admission failed")
    provenance = run([godot, "--headless", "--audio-driver", "Dummy", "--path", ROOT,
                      "--script", "res://tests/test_native_render_texture_provenance.gd", "--",
                      core, game, "ethornell", scratch / "provenance"], env=env, capture=True, timeout=45)
    print(provenance, end="")
    if ("NATIVE_TEXTURE_PACKET_PROVENANCE=PASS ENGINE=ethornell" not in provenance
            or "SCRIPT ERROR" in provenance or "ObjectDB instance" in provenance):
        raise RuntimeError("Actual Ethornell texture provenance contract failed")
    # Standalone C++ fixture programs keep their ordinary argv paths.
    # Only the actual Godot launcher consumes a Unicode directory.
    launcher_core = scratch / "core,引擎" / core_name
    launcher_core.parent.mkdir()
    shutil.copy2(core, launcher_core)
    for mode in ("disabled", "selected"):
        receipt = run([godot, "--headless", "--audio-driver", "Dummy", "--path", ROOT,
                       "--script", "res://tests/ethornell/normal_native_launch.gd", "--",
                       game, scratch / mode, mode, launcher_core.parent], env=env, capture=True, timeout=60)
        print(receipt, end="")
        if PASS not in receipt or "SAME_ROOT_RETAINED=PASS" not in receipt or "ObjectDB instance" in receipt or "SCRIPT ERROR" in receipt:
            raise RuntimeError(f"Native BGI {mode} launcher acceptance failed")
    if args.gpu_normal:
        shutil.copy2(core, standard_core)
        # Reuse the already-built real core, actual launcher and same
        # authored native ARC20/BP fixture, not a separate projected path.
        xdg = scratch / "gpu-xdg"
        xdg.mkdir(mode=0o700)
        env["XDG_RUNTIME_DIR"] = str(xdg)
        for mode in ("disabled", "selected"):
            receipt = run(["xvfb-run", "-a", "-s", "-screen 0 1280x720x24 +extension GLX +render -noreset",
                           godot, "--rendering-method", "mobile", "--rendering-driver", "vulkan",
                           "--audio-driver", "Dummy", "--path", ROOT,
                           "--script", "res://tests/ethornell/normal_native_gpu_launch.gd", "--",
                           game, scratch / ("gpu-" + mode), mode], env=env, capture=True, timeout=120)
            print(receipt, end="")
            if any(marker not in receipt for marker in (GPU_PASS, "GPU_EXACT", "CPU_SUBMISSIONS=0",
                                                        "SAME_ROOT_RETAINED=PASS")):
                raise RuntimeError(f"Native BGI {mode} hardware launcher acceptance failed")
            if "ObjectDB instance" in receipt or "SCRIPT ERROR" in receipt:
                raise RuntimeError("Native BGI hardware launcher leaked or failed")
    print("ETHORNELL_NATIVE_CI=PASS ORIGINAL_GAME=NOT_RUN CPU_AUTHORED=PASS INPUT=PASS PCM=PASS SAVE=PASS PATCH_PROJECTION=PASS")



if __name__ == "__main__":
    main()
