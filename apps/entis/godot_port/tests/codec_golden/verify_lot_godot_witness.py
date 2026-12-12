#!/usr/bin/env python3
"""Drive the isolated Godot fixture extension and compare published SDK pixels."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from verify_lot_worker_witness import FILTERS, HERE, sha, sources

# Normal official RGB DCT 4:1:1, deliberately outside the LOT allowlist.
DCT_CONTROL = "d1196e55c2210252fdab5179aa3b244da07e1670a6b783a5676072cdab14317b"
RESULT = "LOT_GODOT_RESULT "


def checked_source(path, expected):
    path = Path(path).resolve(strict=True)
    if not 64 <= path.stat().st_size <= 2 * 1024 * 1024 or sha(path.read_bytes()) != expected:
        raise ValueError("The test input is not the pinned SDK authored fixture")
    return path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", type=Path, required=True)
    parser.add_argument("--extension", type=Path, required=True)
    parser.add_argument("--ordinary-sdk-control", required=True)
    parser.add_argument("--case", action="append", metavar="ID=PATH", required=True)
    parser.add_argument("--filter", action="append", choices=FILTERS)
    parser.add_argument("--rendered", action="store_true",
                        help="use the active desktop/X display and check actual texture readback")
    args = parser.parse_args()
    ordinary = checked_source(args.ordinary_sdk_control, DCT_CONTROL)
    cases = sources()
    requested = {}
    for spec in args.case:
        raw_id, path = spec.split("=", 1)
        case_id = int(raw_id)
        if case_id not in cases or case_id in requested:
            parser.error(f"out-of-scope or repeated SDK fixture ID {case_id}")
        requested[case_id] = checked_source(path, cases[case_id]["sha256"])
    godot = args.godot.resolve(strict=True)
    extension = args.extension.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="lot-godot-fixture-") as tmp:
        project = Path(tmp)
        for item in ("project.godot", "probe.gd"):
            shutil.copyfile(HERE / "lot_godot_witness" / item, project / item)
        # A template (plus .gdignore) prevents the ordinary editor scanning
        # the game project from discovering/loading this test extension.
        shutil.copyfile(HERE / "lot_godot_witness" / "lot_fixture.gdextension.in",
                        project / "lot_fixture.gdextension")
        shutil.copyfile(extension, project / "libyzk_lot_fixture_witness.so")
        (project / ".godot").mkdir()
        (project / ".godot" / "extension_list.cfg").write_text("res://lot_fixture.gdextension\n")
        # Normal Godot executable uses its own configuration; keep this
        # isolated from the real user's project and shared Godot log files.
        env = os.environ | {f"XDG_{x.upper()}_HOME": str(project / x) for x in ("cache", "config", "data")}
        for key in ("XDG_CACHE_HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME"):
            Path(env[key]).mkdir()
        mode_flags = ("--audio-driver", "Dummy") if args.rendered else ("--headless",)
        for case_id, fixture in requested.items():
            entry = cases[case_id]
            for mode in args.filter or FILTERS:
                command = (godot, *mode_flags, "--path", project, "--script", "res://probe.gd",
                           "--", fixture, mode, ordinary)
                run = subprocess.run(command, env=env, capture_output=True, text=True, timeout=70)
                rows = [json.loads(line.removeprefix(RESULT)) for line in run.stdout.splitlines()
                        if line.startswith(RESULT)]
                if run.returncode or run.stderr or len(rows) != 1:
                    raise ValueError(f"{case_id}/{mode}: Godot exit={run.returncode}\n"
                                     f"stdout:\n{run.stdout}\nstderr:\n{run.stderr}")
                actual = rows[0]
                expected = [frame["display"] for frame in entry["profiles"][mode]["frames"]]
                want_audio = bool(entry.get("pcm_sha256"))
                if (actual["pictures"] != expected or actual["replacement"] != expected[5]
                        or actual["filter"] != int(mode)
                        or (actual["width"], actual["height"]) != (entry["info"][4], abs(entry["info"][5]))
                        or actual["has_audio"] != want_audio
                        or actual["audio_samples"] != (11200 if want_audio else 0)
                        or actual["readback"] != args.rendered
                        or not 0 < actual["high_water"] <= 64 * 1024 * 1024
                        or any(actual[name] != 1 for name in ("active_canceled", "active_superseded", "active_closed"))):
                    detail = {k: v for k, v in actual.items() if k != "pictures"}
                    raise ValueError(f"{case_id}/{mode}: nonmatching reference/ownership:"
                                     f"\nwant pixels={expected}\ngot pixels={actual['pictures']}\n{detail}")
                print(json.dumps(dict(id=case_id, filter=int(mode), pictures=8, readback=args.rendered,
                                      high_water=actual["high_water"], active_canceled=1,
                                      active_superseded=1, active_closed=1, sdk_audio_metadata=want_audio)))
            checked_source(fixture, entry["sha256"])
        checked_source(ordinary, DCT_CONTROL)


if __name__ == "__main__":
    main()
