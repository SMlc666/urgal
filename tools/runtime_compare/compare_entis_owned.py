"""Capture and compare the checked-in Entis title route in one owned session."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from adapters import entis_yosuga_native as native
from compare import Refused, compare, load_profile, read_trace

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent


def command(argv, timeout, *, env=None, capture=False, diagnostics=False):
    return subprocess.run(argv, cwd=ROOT, env=env, timeout=timeout, check=False,
                          stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE if capture else subprocess.DEVNULL,
                          stderr=subprocess.PIPE if diagnostics else subprocess.DEVNULL)


def compare_owned(game, godot, run, *, prior_original_trace=None):
    profile_path = HERE / "profiles" / "entis_yosuga_title_r1.json"
    with profile_path.open("rb") as f:
        profile = load_profile(f)
    candidate = command(["git", "rev-parse", "HEAD^{tree}"], 10, capture=True)
    tree = candidate.stdout.strip().decode("ascii", errors="replace")
    if candidate.returncode or not re.fullmatch(r"[0-9a-f]{40}", tree):
        return {"status": "not_run", "first": {"kind": "unverified_port_tree"}}, 2
    clean = command(["git", "diff", "--quiet", "HEAD", "--"], 10)
    if clean.returncode:
        return {"status": "not_run", "first": {"kind": "unverified_port_tree"}}, 2
    profile["right"]["fingerprint"] = tree
    for relative, expected in (("yosuga.exe", native.EXE_SHA256),
                               ("system/yosuga.csx", native.CSX_SHA256)):
        with (game / relative).open("rb") as f:
            if hashlib.file_digest(f, "sha256").hexdigest() != expected:
                return {"status": "not_run", "first": {"kind": "unsupported_game_build"}}, 2
    trace_dir = run / "port"
    trace_dir.mkdir()
    # The original executable and Godot port start on this exact authored
    # fixture. The original trace contains no memory bytes or game assets.
    native_route = None
    if prior_original_trace is None:
        original = command([sys.executable, "-B", str(HERE / "capture_entis_title.py"),
                            str(game), "--new-game"], 115, capture=True, diagnostics=True)
        source_trace = original.stdout
        if not original.returncode:
            path = HERE / "profiles" / "entis_yosuga_new_game_r2.json"
            with path.open("rb") as f:
                route = load_profile(f)
            records = read_trace(route, "left", io.BytesIO(source_trace))
            if len(records) != 2 or [(r["event"], r["fields"]) for r in records] != [
                    ("scene.ready", {"scene": "title"}), ("scene.entered", {"scene": "00_Z000"})]:
                return {"status": "not_run", "first": {"kind": "native_route_unverified"}}, 2
            native_route = records
            print("NATIVE_ENTIS_ROUTE=" + json.dumps(native_route, separators=(",", ":")), flush=True)
            # The unmodified Windows port build lacks the media codec. Compare
            # only the independently declared title checkpoint on this host.
            rows = [{"schema": 1, **route["left"], "status": "ready"}, records[0], {"end": True}]
            source_trace = ("".join(json.dumps(row, separators=(",", ":"))+"\n" for row in rows)).encode()
    else:
        # Used to cross-check an existing authenticated native receipt on Linux.
        with prior_original_trace.open("rb") as f:
            source_trace = f.read(8193)
        if len(source_trace) > 8192:
            return {"status": "not_run", "first": {"kind": "native_trace_too_large"}}, 2
        original = None
    if original is not None and original.returncode:
        outcome = compare(profile, io.BytesIO(source_trace), io.BytesIO())
        diagnostic = original.stderr.decode("ascii", errors="replace").strip()
        if outcome["first"] and re.fullmatch(r"(?:native|unsupported)_[a-z0-9_]{1,60}", diagnostic):
            outcome["first"]["native_reason"] = diagnostic
        return outcome, 2
    if command([sys.executable, str(ROOT / "tools/prepare_entis_player.py")], 55).returncode:
        return {"status": "not_run", "first": {"kind": "port_prepare_failed"}}, 2
    env = os.environ | {"URGAL_SR_DIR": "", "KOGADO_SR_DIR": "", "YOSUGA_GAME_DIR": ""}
    for name in ("HOME", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "XDG_CONFIG_HOME",
                 "XDG_DATA_HOME", "XDG_CACHE_HOME"):
        location = run / name.lower()
        location.mkdir()
        env[name] = str(location)
    base = [str(godot), "--headless", "--audio-driver", "Dummy", "--path", str(ROOT)]
    if command(base + ["--editor", "--import", "--quit"], 115, env=env).returncode:
        return {"status": "not_run", "first": {"kind": "port_import_failed"}}, 2
    env |= {"URGAL_RUNTIME_TRACE_DIR": trace_dir.as_posix(), "URGAL_RUNTIME_TRACE_BUILD": tree}
    port = command(base + ["--max-fps", "90", "--quit-after", "4500", "--",
                            f"--game-dir={game}"], 85, env=env)
    if port.returncode or not (trace_dir / "runtime.jsonl").is_file():
        return {"status": "not_run", "first": {"kind": "port_trace_unavailable"}}, 2
    with (trace_dir / "runtime.jsonl").open("rb") as right:
        outcome = compare(profile, io.BytesIO(source_trace), right)
    outcome["original"] = "provided_receipt" if prior_original_trace is not None else "owned_windows_capture"
    outcome["port_tree"] = tree
    if native_route is not None:
        outcome["observed_native_route"] = native_route
        outcome["native_route_port"] = "not_compared"
    return outcome, {"pass": 0, "diff": 1, "not_run": 2}[outcome["status"]]


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("game", type=Path)
    cli.add_argument("godot", type=Path)
    cli.add_argument("run", type=Path)
    cli.add_argument("--prior-original-trace", type=Path)
    a = cli.parse_args()
    try:
        summary, rc = compare_owned(a.game.resolve(strict=True), a.godot.resolve(strict=True),
                                    a.run.resolve(strict=True),
                                    prior_original_trace=a.prior_original_trace)
    except (OSError, Refused, ValueError, subprocess.TimeoutExpired):
        summary, rc = {"status": "not_run", "first": {"kind": "capture_unavailable"}}, 2
    print(json.dumps(summary, sort_keys=True, separators=(",", ":")))
    return rc


if __name__ == "__main__":
    sys.exit(main())
