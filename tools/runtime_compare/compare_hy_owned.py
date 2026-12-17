"""Compare one owned Hy original run and one authored Godot session."""
import argparse
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

from bind_hy_letter_profile import bind_port_tree, port_wait_plan, VOICED_FLAG, VOICED_STOPS
from capture_hy_inline import CAPTURE_TIMEOUT
from compare import compare, load_profile, Refused
from compare_entis_owned import command, ROOT, HERE
from normalize_observation import project
from native.hy_sr_codepage import FLAG


def not_run(reason):
    return {"status":"not_run","first":{"kind":reason}}, 2


def settled_wait_gap(left, right):
    # Both streams have already passed the exact two-wait comparison.
    # These are observer-clock intervals, not first-glyph or scanout times.
    def gap(rows):
        first, second = rows[1:3]
        return (second["t_us"] - first["t_us"] + 500) // 1000
    return {"original_ms": gap(left), "port_ms": gap(right)}


VOICED_INK = re.compile(r"HY_PORT_VOICED_CPU_INK lower_us=([0-9]{1,7}) upper_us=([0-9]{1,7})")


def port_voiced_ink_receipt(path):
    """Accept one fixed bounded offscreen CPU ink bracket, never the log."""
    text = port_fixed_log(path)
    if text is None:
        return None
    rows = [match for line in text.splitlines() if (match := VOICED_INK.fullmatch(line))]
    if len(rows) != 1:
        return None
    lower, upper = map(int, rows[0].groups())
    if not (0 <= lower <= upper <= 2_000_000):
        return None
    return {"lower_us": lower, "upper_us": upper}


PORT_PACING = re.compile(r"HY_PORT_PACING cell_delay_units=(?:[0-9]{1,4}|[12][0-9]{4}|30000)"
                         r" user_delay_percent=(?:[0-9]{1,2}|100) total_chars=[0-9]{1,4} skip_at_wait=[01]")


def port_fixed_log(path):
    # A private read for consumers that whitelist individual scalar receipts.
    try:
        with path.open("rb") as stream:
            data = stream.read(65537)
    except OSError:
        return None
    if len(data) > 65536:
        return None
    return data.decode("utf-8", errors="replace")


def port_pacing_receipt(path):
    text = port_fixed_log(path)
    if text is None:
        return None
    lines = [line for line in text.splitlines() if PORT_PACING.fullmatch(line)]
    return lines[0] if len(lines) == 1 else None


def compare_owned(game, godot, run, codec, *, advance=False, adapted=False, voiced=False, measure_voiced=False):
    if measure_voiced and not voiced:
        return not_run("voiced_probe_requires_voiced_route")
    if voiced and not (advance and adapted):
        return not_run("compatibility_fixture_unverified")
    if adapted and (not advance or game != run / "game"):
        return not_run("compatibility_fixture_unverified")
    candidate = command(["git", "rev-parse", "HEAD^{tree}"], 10, capture=True)
    tree = candidate.stdout.strip().decode("ascii", errors="replace")
    if candidate.returncode or not re.fullmatch(r"[0-9a-f]{40}", tree):
        return not_run("unverified_port_tree")
    if command(["git", "diff", "--quiet", "HEAD", "--"], 10).returncode:
        return not_run("unverified_port_tree")
    profile = load_profile(io.BytesIO(json.dumps(bind_port_tree(tree, advance=advance, adapted=adapted, voiced=voiced)).encode()))
    try:
        argv = [sys.executable, "-B", str(HERE / "capture_hy_inline.py"), str(game), tree]
        if advance:
            argv.append("--advance-once")
        if adapted:
            argv.append(FLAG)
        if voiced:
            argv.append(VOICED_FLAG)
        advances = len(VOICED_STOPS) - 1 if voiced else int(advance)
        # A terminated Windows capture child is not required to close every
        # descendant's inherited stdout handle before its receipt is readable.
        with tempfile.TemporaryFile(dir=run) as capture_stdout:
            native = subprocess.run(argv, cwd=ROOT, stdin=subprocess.DEVNULL,
                                    stdout=capture_stdout, timeout=CAPTURE_TIMEOUT + 100 * advances, check=False)
            capture_stdout.seek(0)
            original_trace = capture_stdout.read(65537)
        if len(original_trace) > 65536:
            return not_run("original_trace_unavailable")
    except subprocess.TimeoutExpired:
        return not_run("original_host_timeout")
    if native.returncode:
        # The child prints only a fixed reason and stage markers on stderr.
        return not_run("original_trace_unavailable")
    print("HY_COMPATIBILITY_WAIT=OBSERVED" if adapted else "HY_ORIGINAL_WAIT=OBSERVED", flush=True)
    if command([sys.executable, str(ROOT / "tools/prepare_entis_player.py")], 55).returncode:
        return not_run("port_prepare_failed")
    prospect = {"HOME": "home", "USERPROFILE": "home", "APPDATA": "appdata",
                "LOCALAPPDATA": "localappdata", "XDG_CONFIG_HOME": "config",
                "XDG_DATA_HOME": "data", "XDG_CACHE_HOME":"cache",
                "URGAL_RUNTIME_TRACE_DIR": "trace", "URGAL_PRIVATE_HY_SAVES":"saves"}
    env = os.environ | {"URGAL_SR_DIR":"", "KOGADO_SR_DIR":"", "YOSUGA_GAME_DIR":"",
                        "URGAL_RUNTIME_TRACE_EVENTS":"hy.wait.presented",
                        "URGAL_HY_WAIT_ROUTE":json.dumps(port_wait_plan(profile), separators=(",", ":")),
                        "URGAL_HY_MEASURE_VOICED_INK":"1" if measure_voiced else "",
                        "URGAL_PRIVATE_HY_GAME":str(game), "URGAL_RUNTIME_TRACE_BUILD":tree}
    for key, name in prospect.items():
        destination = run / name
        destination.mkdir(exist_ok=True)
        env[key] = destination.as_posix()
    base = [str(godot), "--headless", "--audio-driver", "Dummy", "--path", str(ROOT)]
    # Keep the native codec out of headless editor import; only the game
    # process needs it. This also matches the established Linux CI order.
    installed = ROOT / "native/bin/windows/urgal_native.dll"
    if codec.name != installed.name or not codec.is_relative_to(run) or installed.exists():
        return not_run("port_codec_unverified")
    if command(base + ["--editor", "--import", "--quit"], 120, env=env).returncode:
        return not_run("port_import_failed")
    installed.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(codec, installed)
    driver = HERE / "drivers" / "hy_start_wait.gd"
    port = command(base + ["--log-file", str(run / "godot.log"), "--script", str(driver)],
                   80 + 25 * advances, env=env)
    if port.returncode:
        return not_run("port_wait_unavailable")
    with (run / "trace/runtime.jsonl").open("rb") as f:
        rows = project(profile, "right", f)
    right = io.BytesIO("".join(json.dumps(row) + "\n" for row in rows).encode())
    outcome = compare(profile, io.BytesIO(original_trace), right)
    if advance and not voiced and outcome["status"] == "pass":
        pacing = port_pacing_receipt(run / "godot.log")
        print(pacing or "HY_PORT_PACING=UNAVAILABLE", flush=True)
        gap = "compatibility_settled_wait_gap_ms" if adapted else "settled_wait_gap_ms"
        outcome[gap] = settled_wait_gap(
            [json.loads(line) for line in original_trace.splitlines()], rows)
    if measure_voiced and outcome["status"] == "pass":
        ink = port_voiced_ink_receipt(run / "godot.log")
        if ink is None:
            print("HY_PORT_VOICED_CPU_INK=UNAVAILABLE", flush=True)
        else:
            outcome["port_voiced_offscreen_cpu_ink_us"] = ink
    outcome["port_tree"] = tree
    return outcome, {"pass":0, "diff":1, "not_run":2}[outcome["status"]]


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    for name in ("game", "godot", "run", "codec"):
        cli.add_argument(name, type=Path)
    cli.add_argument("--advance-once", action="store_true")
    cli.add_argument(FLAG, action="store_true")
    cli.add_argument(VOICED_FLAG, action="store_true")
    cli.add_argument("--measure-voiced-ink", action="store_true")
    a = cli.parse_args()
    if a.ja_jp_compatibility and not a.advance_once:
        cli.error("the compatibility experiment requires --advance-once")
    if a.voiced_letter and not a.ja_jp_compatibility:
        cli.error("the voiced route requires the explicit compatibility flag")
    if a.measure_voiced_ink and not a.voiced_letter:
        cli.error("the offscreen ink witness requires --voiced-letter")
    try:
        outcome, code = compare_owned(*(f.resolve(strict=True) for f in (a.game, a.godot, a.run, a.codec)),
                                      advance=a.advance_once, adapted=a.ja_jp_compatibility, voiced=a.voiced_letter,
                                      measure_voiced=a.measure_voiced_ink)
    except (OSError, ValueError, subprocess.TimeoutExpired, Refused):
        outcome, code = not_run("capture_unavailable")
    if a.ja_jp_compatibility:
        outcome["original_execution"] = "ja_jp_compatibility_experiment"
    print(json.dumps(outcome, sort_keys=True, separators=(",",":")))
    return code


if __name__ == "__main__":
    sys.exit(main())
