#!/usr/bin/env python3
"""Bounded process observations for the isolated Linux Story lifecycle smoke.

The shell runner owns asset isolation and manifests. This profiler runs only
against its staged copy, with independent user data for each short batch.
"""
import argparse
import json
import os
from pathlib import Path
import re
import resource
import signal
import subprocess
import sys
import tempfile
import time

MIB = 1024 * 1024
SESSIONS = 3
ROUNDS = 3
WALL_SECONDS = 90.0
CONTROL_WALL_SECONDS = 20.0
RSS_STOP_KIB = 512 * 1024
ADDRESS_LIMIT_BYTES = 3 * 1024 * MIB
LOG_LIMIT_BYTES = 16 * MIB
KIB_LINE = re.compile(r"^(VmRSS|VmHWM|Pss):\s+(\d+)\s+kB$", re.MULTILINE)
PROFILE_LINE = re.compile(
    r"^LIFECYCLE_PROFILE stage=(baseline|scene_loaded|instantiated|active|drained|final) session=(\d+) "
    r"objects=(\d+) resources=(\d+) nodes=(\d+) static_memory_bytes=(\d+) "
    r"static_memory_hwm_bytes=(\d+)$"
)


def mem_fields(path):
    try:
        data = path.read_text(encoding="ascii")
    except (OSError, UnicodeError):
        return {}
    return {key: int(value) for key, value in KIB_LINE.findall(data)}


def sample(pid):
    proc = Path(f"/proc/{pid}")
    status = mem_fields(proc / "status")
    if "VmRSS" not in status:
        return None
    return {"rss_kib": status["VmRSS"], "rss_hwm_kib": status.get("VmHWM"), "pss_kib": None}


def set_child_limits(address_bytes):
    for kind, cap in (
        (resource.RLIMIT_AS, address_bytes),
        (resource.RLIMIT_FSIZE, LOG_LIMIT_BYTES),
        (resource.RLIMIT_CORE, 0),
    ):
        _, hard = resource.getrlimit(kind)
        if hard != resource.RLIM_INFINITY:
            cap = min(cap, hard)
        resource.setrlimit(kind, (cap, cap))


def signal_group(child, sig):
    try:
        os.killpg(child.pid, sig)
    except ProcessLookupError:
        pass


def stop_child(child, immediate=False):
    if not immediate:
        signal_group(child, signal.SIGTERM)
    try:
        if not immediate:
            child.wait(timeout=1.0)
    except subprocess.TimeoutExpired:
        pass
    finally:
        # Also clean up other members of this isolated process group.
        signal_group(child, signal.SIGKILL)
        child.wait(timeout=2.0)


def measure(command, env, log_path, *, wall_seconds=WALL_SECONDS,
            rss_stop_kib=RSS_STOP_KIB, address_bytes=ADDRESS_LIMIT_BYTES):
    samples = []
    reason = None
    started = time.monotonic()
    with log_path.open("wb") as log:
        child = subprocess.Popen(
            command, env=env, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT,
            start_new_session=True, preexec_fn=lambda: set_child_limits(address_bytes),
        )
        try:
            while child.poll() is None:
                now = time.monotonic()
                if now - started >= wall_seconds:
                    reason = "wall_timeout"
                    stop_child(child)
                    break
                observation = sample(child.pid)
                if observation is not None:
                    observation["t_ms"] = round((now - started) * 1000)
                    if max(observation["rss_kib"], observation["rss_hwm_kib"] or 0) > rss_stop_kib:
                        samples.append(observation)
                        reason = "rss_stop"
                        stop_child(child, immediate=True)
                        break
                    # Check the early-stop condition before walking smaps.
                    observation["pss_kib"] = mem_fields(
                        Path(f"/proc/{child.pid}/smaps_rollup")
                    ).get("Pss")
                    samples.append(observation)
                time.sleep(0.1)
        finally:
            if child.poll() is None:
                stop_child(child, immediate=True)
    return child.pid, child.returncode, reason, samples


def summarize_host(samples):
    # PSS samples can be absent (kernel/access). Never report that as zero.
    def peak(field):
        return max((row[field] for row in samples if row[field] is not None), default=None)

    return {
        "samples": len(samples),
        "pss_samples": sum(row["pss_kib"] is not None for row in samples),
        "first_live": samples[0] if samples else None,
        "peak_sampled_rss_kib": peak("rss_kib"),
        "peak_observed_rss_hwm_kib": peak("rss_hwm_kib"),
        "peak_sampled_pss_kib": peak("pss_kib"),
        "last_live": samples[-1] if samples else None,
    }


def read_lifecycle_evidence(log_path, mode="story"):
    metrics = []
    completed = False
    failed = False
    completion_prefix = (
        f"PASS {SESSIONS} original-CSX Story sessions " if mode == "story"
        else f"PASS {SESSIONS} scene-only lifecycle controls"
    )
    with log_path.open(encoding="utf-8", errors="replace") as log:
        for line in log:
            row = PROFILE_LINE.fullmatch(line.rstrip("\n"))
            if row:
                stage, *values = row.groups()
                keys = ("session", "objects", "resources", "nodes", "static_memory_bytes", "static_memory_hwm_bytes")
                metrics.append({"stage": stage, **dict(zip(keys, map(int, values)))})
            elif line.startswith("FAIL "):
                failed = True
            elif line.startswith(completion_prefix):
                completed = True

    expected = [("baseline", 0)]
    for number in range(1, SESSIONS + 1):
        expected.extend((("scene_loaded", number), ("instantiated", number)))
        if mode == "story":
            expected.append(("active", number))
        expected.append(("drained", number))
    expected.append(("final", SESSIONS))
    actual = [(row["stage"], row["session"]) for row in metrics]
    return metrics, completed and not failed and actual == expected


def interrupted(signum, _frame):
    raise InterruptedError(f"profiling interrupted by signal {signum}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGHUP, interrupted)
    parser.add_argument("godot_bin")
    parser.add_argument("staged_game")
    args = parser.parse_args()
    if sys.platform != "linux":
        parser.error("requires Linux /proc")
    # This tool's writable scratch and source isolation come from the shell runner.
    scratch = os.environ.get("TMPDIR")
    if not scratch or not Path(scratch).is_dir():
        parser.error("run through the real-resource smoke runner in its isolated TMPDIR")
    print(json.dumps({
        "planned_story_rounds": ROUNDS, "planned_scene_only_controls": 1, "sessions_per_round": SESSIONS,
        "deadline_seconds_control": CONTROL_WALL_SECONDS,
        "deadline_seconds_per_round": WALL_SECONDS, "rss_stop_kib": RSS_STOP_KIB,
        "address_space_limit_bytes": ADDRESS_LIMIT_BYTES, "stdout_limit_bytes": LOG_LIMIT_BYTES,
        "scope": "Godot headless; no native/GPU attribution, no leak verdict",
    }), flush=True)

    for index in range(ROUNDS + 1):
        mode = "scene-only" if index == 0 else "story"
        with tempfile.TemporaryDirectory(prefix="story-profile-", dir=scratch) as folder:
            base = Path(folder)
            env = os.environ.copy()
            for name in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "TMPDIR"):
                directory = base / name.lower()
                directory.mkdir()
                env[name] = str(directory)
            env["Y2K_STORY_LIFECYCLE_SESSIONS"] = str(SESSIONS)
            env["Y2K_STORY_LIFECYCLE_PROFILE"] = "1"
            env["Y2K_STORY_LIFECYCLE_CONTROL"] = mode
            log_path = base / "child.log"
            command = [
                args.godot_bin, "--headless", "--audio-driver", "Dummy", "--path", ".",
                "--script", "res://tests/story_lifecycle_smoke.gd", "--", args.staged_game,
            ]
            pid, exit_code, reason, samples = measure(
                command, env, log_path,
                wall_seconds=CONTROL_WALL_SECONDS if mode == "scene-only" else WALL_SECONDS,
            )
            metrics, valid = read_lifecycle_evidence(log_path, mode)
            print(json.dumps({
                "round": index, "mode": mode, "pid": pid, "returncode": exit_code, "stop": reason,
                "godot": metrics, "host": summarize_host(samples),
            }), flush=True)
            if reason or exit_code != 0 or not valid or not samples:
                print(f"FAIL Story lifecycle profile round {index} stopped or lacked required evidence", file=sys.stderr)
                return 1
    print(f"PASS bounded Story lifecycle profile (one scene-only control + {ROUNDS} x {SESSIONS} Story sessions)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
