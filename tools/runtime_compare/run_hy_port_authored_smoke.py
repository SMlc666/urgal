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
from owned_explorer_pipe import OWNED_CONTINUATION_ACTIONS, OwnedPortFailure, walk_owned_actions
from title_channel import (HY_POINTER_ADAPTER, HY_POINTER_REFUSALS, _HY_POINTER_EVENTS,
                           start_hy_authored_pointer_port)
from native.hy_sr_dispatch import EXE_SHA256
from native.hy_first_l_optics import PACK_DIGEST, PACK_SIZE

ROOT = Path(__file__).resolve().parents[2]
MAX_RECEIPT = 64 * 1024
HOME_KEYS = ("HOME", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "XDG_CONFIG_HOME",
             "XDG_DATA_HOME", "XDG_CACHE_HOME", "TEMP", "TMP", "TMPDIR")
_POINTER_PHASES = frozenset().union(*HY_POINTER_REFUSALS.values(), {
    "fixture_identity", "port_tree", "port_prepare", "port_import", "port_install",
    "port_launch", "port_response", "port_child_exit", "port_process_cleanup",
    "port_save_scope", "port_temp_cleanup", "port_codec_cleanup",
})
_PORT_STEPS = {"port_temp": "port_launch", "port_spawn": "port_launch", "port_offer_ready": "port_offer"}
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


def _pointer_actions(fields, *, story=False, rhythm_entry=False):
    scene, selection = fields["scene"], fields["selection"]
    if scene == "title" and selection == "none":
        return {"free_play", "start"}
    if scene == "story_wait" and selection == "none":
        return {"advance"} if story else set()
    if re.fullmatch(r"SR(?:0[1-9]|1[0-9]|20)", selection):
        if scene == "song_select":
            return {"back", "exit", "next", "play"} if rhythm_entry else {"back", "exit", "next"}
        if scene == "rhythm_ready" and rhythm_entry:
            return set()  # Nonterminal, but no verified further action while the pipe parks.
    raise Refused("explore_view")


def _pointer_only(game, godot, tree, root, progress=lambda _: None, *, acceptance_timing=False,
                  extended_continuation=False, rhythm_entry=False):
    profile = {"right": {"adapter": HY_POINTER_ADAPTER, "fingerprint": tree}, "events": _HY_POINTER_EVENTS}

    def record(step):
        progress(_PORT_STEPS.get(step, step))

    progress("port_launch")
    if (type(extended_continuation) is not bool or type(rhythm_entry) is not bool
            or acceptance_timing and extended_continuation
            or rhythm_entry and (acceptance_timing or extended_continuation)):
        return "POINTER_UNVERIFIED", 2
    scope = ({"rhythm_entry": True, "rhythm_window": True} if rhythm_entry else
             {"dialogue_timing": True} if not acceptance_timing else {})
    try:
        with start_hy_authored_pointer_port(godot, profile, game, port_tree=tree, project=root,
                                            diagnostic=True, progress=record,
                                            acceptance_timing=acceptance_timing, extended_continuation=extended_continuation,
                                            **scope) as port:
            if rhythm_entry and port.action_limit != OWNED_CONTINUATION_ACTIONS:
                raise Refused("explore_view")
            states, frontier = walk_owned_actions(
                profile, port, {"scene": "title", "selection": "none"},
                lambda fields: _pointer_actions(fields, story=not acceptance_timing, rhythm_entry=rhythm_entry),
                record, preferred_action="play" if rhythm_entry else None)
        if rhythm_entry:
            if (len(states) < 3 or port.history[-1] != "play" or frontier != "actions_unverified"
                    or states[-2]["scene"] != "song_select"
                    or states[-1] != {"scene": "rhythm_ready", "selection": states[-2]["selection"]}):
                progress("port_settlement" if "play" in port.history else "port_offer")
                return "POINTER_UNVERIFIED", 2
            return {"status": "not_run", "first": {"kind": "original_not_run"}, "original": "not_run",
                    "right": {"status": "observed", "catalog_complete": False, "verified_steps": len(states) - 1,
                              "frontier": frontier, "rhythm_ready": True,
                              "rhythm_window": port.closed_action_window}}, 3
        story_steps = port.history.count("advance")
        if story_steps and (acceptance_timing or story_steps >= len(states) - 1):
            raise Refused("explore_settlement")
        story = {"verified_story_advances": story_steps} if story_steps else {}
        if story_steps:
            samples = [item for item in port.acceptance_timings if item["action"] == "advance"]
            if len(samples) != story_steps:
                raise Refused("explore_settlement")
            story["dialogue_timing"] = [
                {**item["dialogue_phases"], "ready_us": item["duration_us"]}
                if item.get("status") == "observed" and item["dialogue_phases"]["status"] == "observed"
                else {"status": "unobserved"} for item in samples]
        timing = {"acceptance_timing": port.acceptance_timings} if acceptance_timing else {}
    except OwnedPortFailure as error:
        progress(error.args[0])
        return "POINTER_UNVERIFIED", 2
    except (OSError, ValueError, subprocess.SubprocessError):
        return "POINTER_UNVERIFIED", 2
    return {"status": "not_run", "first": {"kind": "original_not_run"}, "original": "not_run",
            "right": {"status": "observed", "catalog_complete": False, "verified_steps": len(states) - 1,
                      "frontier": frontier, **story, **timing}}, 3


def outcome(game, godot, run, codec, *, continuous_pointer=False, root=ROOT, progress=lambda _: None,
            acceptance_timing=False, extended_continuation=False, rhythm_entry=False):
    progress("fixture_identity")
    if (acceptance_timing and not continuous_pointer or type(extended_continuation) is not bool
            or type(rhythm_entry) is not bool
            or extended_continuation and (not continuous_pointer or acceptance_timing)
            or rhythm_entry and (not continuous_pointer or acceptance_timing or extended_continuation)):
        return "POINTER_UNVERIFIED", 2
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
    progress("port_tree")
    bootstrap = isolated_env(run, "port-setup")
    code, receipt = invoke(["git", "rev-parse", "HEAD^{tree}"], root, run, bootstrap,
                           timeout=10, capture=True)
    tree = receipt.strip().decode("ascii", errors="replace")
    if (code or re.fullmatch(r"[0-9a-f]{40}", tree) is None or invoke(
            ["git", "diff", "--quiet", "HEAD", "--"], root, run, bootstrap, timeout=10)[0]):
        return "PORT_TREE_UNVERIFIED", 2
    progress("port_prepare")
    if invoke([sys.executable, str(root / "tools/prepare_entis_player.py")],
              root, run, bootstrap, timeout=55)[0]:
        return "PORT_PREPARE_FAILED", 2
    base = [str(godot), "--headless", "--audio-driver", "Dummy", "--path", str(root)]
    progress("port_import")
    if invoke(base + ["--editor", "--import", "--quit"], root, run, bootstrap, timeout=120)[0]:
        return "PORT_IMPORT_FAILED", 2
    progress("port_install")
    installed.parent.mkdir(parents=True, exist_ok=True)
    # Delete the test binary on success and failure; the job removes the staged data.
    try:
        shutil.copyfile(codec, installed)
        if continuous_pointer:
            return _pointer_only(game, godot, tree, root, progress, acceptance_timing=acceptance_timing,
                                 extended_continuation=extended_continuation, rhythm_entry=rhythm_entry)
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
        try:
            installed.unlink(missing_ok=True)
        except OSError:
            progress("port_codec_cleanup")
            raise
    print("HY_PORT_AUTHORED_TREE=" + tree, flush=True)
    return "PASS", 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("game", "godot", "run", "codec"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--continuous-pointer", action="store_true",
                        help="sample scoped owned Godot offers instead of running the fixed smoke suite")
    parser.add_argument("--owned-acceptance-timing", action="store_true",
                        help="report engine-local acceptance-to-ready durations in continuous pointer mode")
    parser.add_argument("--owned-extended-continuation", action="store_true",
                        help="allow sixteen owned story actions instead of eight")
    parser.add_argument("--owned-rhythm-entry", action="store_true",
                        help="observe owned Play readiness and one bounded next-note window, no original comparison")
    a = parser.parse_args()
    if a.owned_rhythm_entry and (not a.continuous_pointer or a.owned_acceptance_timing or a.owned_extended_continuation):
        parser.error("--owned-rhythm-entry requires untimed default-budget --continuous-pointer")
    if a.owned_acceptance_timing and not a.continuous_pointer:
        parser.error("--owned-acceptance-timing requires --continuous-pointer")
    if a.owned_extended_continuation and (not a.continuous_pointer or a.owned_acceptance_timing):
        parser.error("--owned-extended-continuation requires --continuous-pointer without --owned-acceptance-timing")
    phase = "fixture_identity"

    def progress(step):
        nonlocal phase
        if type(step) is str and step in _POINTER_PHASES:
            phase = step

    try:
        label, code = outcome(*(path.resolve(strict=True) for path in (a.game, a.godot, a.run, a.codec)),
                              continuous_pointer=a.continuous_pointer, progress=progress,
                              acceptance_timing=a.owned_acceptance_timing,
                              extended_continuation=a.owned_extended_continuation,
                              rhythm_entry=a.owned_rhythm_entry)
    except (OSError, subprocess.SubprocessError, ValueError):
        label, code = "PORT_HOST_UNAVAILABLE", 2
    if a.continuous_pointer:
        report = label if code == 3 else {"status": "not_run", "first": {
            "kind": "port_pointer_unverified", "phase": phase}}
        print(json.dumps(report, sort_keys=True, separators=(",", ":")))
    else:
        print("HY_PORT_AUTHORED_SMOKE=" + label)
    return code


if __name__ == "__main__":
    sys.exit(main())
