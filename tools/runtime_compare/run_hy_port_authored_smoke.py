"""Run the fixed Hy Godot authoring checks on one authenticated staged fixture."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

from compare import Refused
from owned_explorer_pipe import walk_owned_actions
from title_channel import HY_POINTER_ADAPTER, _HY_POINTER_EVENTS, start_hy_authored_pointer_port
from native.hy_sr_dispatch import EXE_SHA256
from native.hy_first_l_optics import PACK_DIGEST, PACK_SIZE

ROOT = Path(__file__).resolve().parents[2]
MAX_RECEIPT = 64 * 1024
HOME_KEYS = ("HOME", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "XDG_CONFIG_HOME",
             "XDG_DATA_HOME", "XDG_CACHE_HOME", "TEMP", "TMP", "TMPDIR")
CLEF_PIN_PREFIX = "HY_CLEF_BMP_SHA256="
CLEF_PIN_PATTERN = CLEF_PIN_PREFIX + r"[0-9a-f]{64}"
ACTOR = "res://tests/kogado_hy/test_hy_actor_story_weather.gd"
ACTOR_DIAGNOSTIC_PREFIX = "HY_ACTOR_WEATHER_FAILURE="
ACTOR_DIAGNOSTICS = frozenset({
    "fixture_environment", "boot", "entry", "target_unavailable", "simple_select", "bindings",
    "roi_invalid", "roi_overlap", "guard_overlap", "wait_changed", "submission_missing",
    "rain_mask_escape", "phase_independence", "guard_changed", "clock_cadence",
    "simple_effect_changed", "eye_phases_short", "eye_pixels_short", "feather_phases_short",
    "feather_pixels_short", "rain_pixels_short", "phase_count",
})
CASES = (
    ("clef_pin", "res://tools/runtime_compare/drivers/hy_song_clef_pin.gd", "env", (), (CLEF_PIN_PATTERN,)),
    ("hover", "res://tests/kogado_hy/test_hy_ui_sounds.gd", "env", (), (
        r"HY_AUTHORED_TITLE_HOVER=playback_active", r"HY_AUTHORED_TITLE_HOVER=playback_muted",
    )),
    ("title_mix", "res://tools/runtime_compare/drivers/hy_title_mix.gd", "arg", (), (
        r"HY_TITLE_SOFTWARE_MIX=pass",
    )),
    ("actor_normal", ACTOR, "env", (), (r"ACTOR_WEATHER simple=false changes=[^\r\n]+",)),
    ("actor_simple", ACTOR, "env", ("--simple",), (r"ACTOR_WEATHER simple=true changes=[^\r\n]+",)),
    ("dialogue_crop", "res://tests/kogado_hy/test_hy_meswin_story_x.gd", "env", (), (
        r"MES_X_AUTHORED crop=[^\r\n]+ phases=6\+6 submits=[1-9][0-9]*",
    )),
    ("a01_skip", "res://tests/kogado_hy/test_hy_authored_skip_live.gd", "env", (), (
        r"HY_A01_AUTHORED_SKIP=ctrl_release_and_unread",
    )),
)


def isolated_env(run, name, fixture=None):
    # No test/trace selector or cache passphrase reaches the child.
    env = {key: value for key, value in os.environ.items()
           if not key.startswith(("URGAL_", "KOGADO_", "YOSUGA_", "SR_OPENING_"))}
    table = run / name
    table.mkdir()
    for key in HOME_KEYS:
        location = table / key.lower()
        location.mkdir()
        env[key] = str(location)
    if fixture is not None:
        env["URGAL_SR_DIR"] = str(fixture)
    return env


def invoke(args, root, run, env, *, timeout, capture=False):
    with tempfile.TemporaryFile(dir=run) as receipt:
        result = subprocess.run(args, cwd=root, env=env, stdin=subprocess.DEVNULL,
                                stdout=receipt if capture else subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL, timeout=timeout, check=False)
        receipt.seek(0)
        return result.returncode, receipt.read(MAX_RECEIPT + 1) if capture else b""


def _pointer_actions(fields):
    scene, selection = fields["scene"], fields["selection"]
    if scene == "title" and selection == "none":
        return {"free_play", "start"}
    if scene == "song_select" and re.fullmatch(r"SR(?:0[1-9]|1[0-9]|20)", selection):
        return {"back", "exit", "next"}
    if scene == "story_wait" and selection == "none":
        return set()
    raise Refused("explore_view")


def _pointer_only(game, godot, tree, root):
    profile = {"right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree}, "events": _HY_POINTER_EVENTS}
    try:
        with start_hy_authored_pointer_port(godot, profile, game, port_tree=tree, project=root) as port:
            states, frontier = walk_owned_actions(profile, port, {"scene": "title", "selection": "none"},
                                                 _pointer_actions)
    except (OSError, ValueError, subprocess.SubprocessError):
        return "POINTER_UNVERIFIED", 2
    return {"status": "not_run", "first": {"kind": "original_not_run"}, "original": "not_run",
            "right": {"status": "observed", "catalog_complete": False, "verified_steps": len(states) - 1,
                      "frontier": frontier}}, 3


def outcome(game, godot, run, codec, *, continuous_pointer=False, root=ROOT):
    installed = root / "native/bin/windows/urgal_native.dll"
    if (game != run / "game" or godot != run / "godot/Godot_v4.7-stable_win64_console.exe"
            or codec != run / "urgal-native/Release/urgal_native.dll"
            or not godot.is_file() or not codec.is_file() or installed.exists()):
        return "FIXTURE_UNVERIFIED", 2
    with (game / "SR.exe").open("rb") as exe:
        if hashlib.file_digest(exe, "sha256").hexdigest() != EXE_SHA256:
            return "FIXTURE_UNVERIFIED", 2
    pack = game / "SR.pak"
    if pack.resolve(strict=True) != pack or pack.stat().st_size != PACK_SIZE:
        return "FIXTURE_UNVERIFIED", 2
    with pack.open("rb") as data:
        if hashlib.file_digest(data, "sha256").hexdigest() != PACK_DIGEST:
            return "FIXTURE_UNVERIFIED", 2
    bootstrap = isolated_env(run, "port-setup")
    code, receipt = invoke(["git", "rev-parse", "HEAD^{tree}"], root, run, bootstrap,
                           timeout=10, capture=True)
    tree = receipt.strip().decode("ascii", errors="replace")
    if (code or re.fullmatch(r"[0-9a-f]{40}", tree) is None or invoke(
            ["git", "diff", "--quiet", "HEAD", "--"], root, run, bootstrap, timeout=10)[0]):
        return "PORT_TREE_UNVERIFIED", 2
    if invoke([sys.executable, str(root / "tools/prepare_entis_player.py")],
              root, run, bootstrap, timeout=55)[0]:
        return "PORT_PREPARE_FAILED", 2
    base = [str(godot), "--headless", "--audio-driver", "Dummy", "--path", str(root)]
    if invoke(base + ["--editor", "--import", "--quit"], root, run, bootstrap, timeout=120)[0]:
        return "PORT_IMPORT_FAILED", 2
    installed.parent.mkdir(parents=True, exist_ok=True)
    # Delete the test binary on success and failure; the job removes the staged data.
    try:
        shutil.copyfile(codec, installed)
        if continuous_pointer:
            return _pointer_only(game, godot, tree, root)
        for name, script, delivery, extras, required in CASES:
            env = isolated_env(run, name, game if delivery == "env" else None)
            user_args = (str(game),) if delivery == "arg" else extras
            argv = base + ["--script", script] + (["--", *user_args] if user_args else [])
            try:
                code, receipt = invoke(argv, root, run, env, timeout=105, capture=True)
            except subprocess.TimeoutExpired:
                return name.upper() + "_TIMEOUT", 2
            # Port logs can contain private paths. Publish only literal outcome labels.
            lines = receipt.decode("utf-8", errors="replace").splitlines()
            bounded = len(receipt) <= MAX_RECEIPT
            diagnostics = [line.removeprefix(ACTOR_DIAGNOSTIC_PREFIX) for line in lines
                           if script == ACTOR and line.startswith(ACTOR_DIAGNOSTIC_PREFIX)]
            if code or not bounded or diagnostics or not all(
                    sum(re.fullmatch(marker, line, re.IGNORECASE) is not None for line in lines) == 1
                    for marker in required):
                if bounded and len(diagnostics) == 1 and diagnostics[0] in ACTOR_DIAGNOSTICS:
                    print("HY_PORT_AUTHORED_ACTOR_DIAG=" + name + ":" + diagnostics[0], flush=True)
                return name.upper() + "_FAILED", 1
            if name == "clef_pin":
                # Emit the sole lowercase SHA-256 from this specific case only;
                # all other child content remains private.
                pins = [line for line in lines if line.startswith(CLEF_PIN_PREFIX)]
                if len(pins) != 1 or re.fullmatch(CLEF_PIN_PATTERN, pins[0]) is None:
                    return "CLEF_PIN_FAILED", 1
                print(pins[0], flush=True)
            print("HY_PORT_AUTHORED_CASE=" + name + ":PASS", flush=True)
    finally:
        installed.unlink(missing_ok=True)
    print("HY_PORT_AUTHORED_TREE=" + tree, flush=True)
    return "PASS", 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("game", "godot", "run", "codec"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--continuous-pointer", action="store_true",
                        help="sample scoped owned Godot offers instead of running the fixed smoke suite")
    a = parser.parse_args()
    try:
        label, code = outcome(*(path.resolve(strict=True) for path in (a.game, a.godot, a.run, a.codec)),
                              continuous_pointer=a.continuous_pointer)
    except (OSError, subprocess.SubprocessError, ValueError):
        label, code = "PORT_HOST_UNAVAILABLE", 2
    if a.continuous_pointer:
        if code == 3:
            print(json.dumps(label, sort_keys=True, separators=(",", ":")))
        else:
            print('{"first":{"kind":"port_pointer_unverified"},"status":"not_run"}')
    else:
        print("HY_PORT_AUTHORED_SMOKE=" + label)
    return code


if __name__ == "__main__":
    sys.exit(main())
