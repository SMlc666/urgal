#!/usr/bin/env python3
"""Run the already-discovered codec fixture methods on two bounded Linux workers."""
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import time

WORKERS = 2
METHOD = re.compile(r"[A-Za-z_]\w*(?:\.[A-Za-z_]\w*){2,}\Z", re.ASCII)
RAN_ONE = re.compile(rb"Ran 1 test in [0-9.]+s\Z")
ENV_DIRS = ("HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_CONFIG_HOME",
            "XDG_STATE_HOME", "TMPDIR", "TMP", "TEMP")


def passed(path):
    # The unittest summary is at EOF. Keep the full log on disk and do
    # not allocate an arbitrarily large subprocess output in the scheduler.
    with path.open("rb") as log:
        size = log.seek(0, os.SEEK_END)
        log.seek(max(0, size - 8192))
        lines = log.read().splitlines()
    return bool(lines) and lines[-1] == b"OK" and sum(bool(RAN_ONE.fullmatch(row)) for row in lines) == 1


def exited(proc):
    # Keep the leader unreaped until we accept its result, or signal its
    # owned process group on failure. Its group id cannot be reused meanwhile.
    return os.waitid(os.P_PID, proc.pid, os.WEXITED | os.WNOHANG | os.WNOWAIT)


def group_signal(proc, sig):
    try:
        os.killpg(proc.pid, sig)
    except ProcessLookupError:
        pass


def session_quiet(proc):
    # The unreaped timeout leader pins the session identity. Query only its
    # own session, never commands or unrelated processes. A live descendant
    # in another group of that session is also an unqualified close.
    try:
        row = subprocess.run(
            ["ps", "--sid", str(proc.pid), "-o", "pid=,pgid=,stat="],
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            timeout=3, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return False
    if row.returncode:
        return False
    leader = False
    for line in row.stdout.splitlines():
        fields = line.split()
        if len(fields) != 3 or not fields[0].isdigit() or not fields[1].isdigit():
            return False
        pid, group = map(int, fields[:2])
        dead = fields[2].startswith((b"Z", b"X"))
        if not dead:
            return False
        if pid == proc.pid:
            leader = group == proc.pid
    return leader


def wait_quiet(processes, seconds):
    # Keep leaders unreaped while qualifying the owned session close.
    remaining = set(processes)
    until = time.monotonic() + seconds
    while remaining:
        for proc in list(remaining):
            if exited(proc) is not None and session_quiet(proc):
                remaining.remove(proc)
        if not remaining or time.monotonic() >= until:
            break
        time.sleep(0.1)
    return remaining


def show(method, log_path, status, elapsed):
    print(f"--- Codec method {method} status={status} elapsed_ms={elapsed} ---", flush=True)
    with log_path.open("rb") as log:
        shutil.copyfileobj(log, sys.stdout.buffer, length=65536)
    sys.stdout.buffer.write(b"\n")
    sys.stdout.buffer.flush()


def execute(methods, root, seconds):
    if not methods or len(set(methods)) != len(methods) or any(not METHOD.fullmatch(m) for m in methods):
        raise ValueError("expected a nonempty, unique list of full unittest method IDs")
    root.mkdir()
    pending = iter(enumerate(methods))
    active = {}
    interrupted = 0
    completed = 0
    started = time.monotonic()

    def interrupt(sig, _frame):
        nonlocal interrupted
        interrupted = sig

    previous_signals = {sig: signal.signal(sig, interrupt) for sig in (signal.SIGINT, signal.SIGTERM)}
    exhausted = False
    try:
        while active or not exhausted:
            if interrupted:
                return 128 + interrupted
            # Reap all available results before admitting another method.
            for proc, (method, log_path, began) in list(active.items()):
                result = exited(proc)
                if result is None:
                    continue
                if result.si_code != os.CLD_EXITED:
                    return 128 + result.si_status
                if result.si_status:
                    return result.si_status
                if not passed(log_path):
                    return 1
                if not session_quiet(proc):
                    print(f"FAIL codec method {method}: owned session did not close", flush=True)
                    return 1
                proc.wait()
                del active[proc]
                completed += 1
                show(method, log_path, "pass", round((time.monotonic() - began) * 1000))
            while len(active) < WORKERS and not exhausted and not interrupted:
                item = next(pending, None)
                if item is None:
                    exhausted = True
                    break
                index, method = item
                folder = root / f"{index:03d}"
                folder.mkdir()
                env = os.environ.copy()
                for name in ENV_DIRS:
                    directory = folder / name
                    directory.mkdir()
                    env[name] = str(directory)
                log_path = folder / "method.log"
                with log_path.open("wb") as log:
                    proc = subprocess.Popen(
                        ["timeout", "--kill-after=5s", f"{seconds}s", sys.executable,
                         "-B", "-m", "unittest", "-v", method],
                        stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT,
                        env=env, start_new_session=True)
                active[proc] = (method, log_path, time.monotonic())
            if active:
                time.sleep(0.05)
        if interrupted:
            return 128 + interrupted
        if completed != len(methods):
            return 1
        print(f"PASS codec method batch: methods={completed} workers={WORKERS} "
              f"wall_ms={round((time.monotonic() - started) * 1000)}", flush=True)
        return 0
    finally:
        cleanup_failed = False
        try:
            if active:
                # No more tasks are dispatched. Cover test and its owned Godot
                # descendants, even when a failed unittest leader already exited.
                for proc in active:
                    try:
                        group_signal(proc, signal.SIGTERM)
                    except OSError:
                        cleanup_failed = True
                remaining = wait_quiet(active, 5)
                for proc in remaining:
                    try:
                        group_signal(proc, signal.SIGKILL)
                    except OSError:
                        cleanup_failed = True
                # An escaped process group is not signalled as if it were
                # our leader group. Its unclosed session defeats acceptance.
                if wait_quiet(remaining, 2):
                    cleanup_failed = True
                for proc, (method, log_path, began) in active.items():
                    try:
                        proc.wait(timeout=5)
                    except (OSError, subprocess.TimeoutExpired):
                        cleanup_failed = True
                    show(method, log_path, f"failed_or_cancelled_{proc.returncode}",
                         round((time.monotonic() - began) * 1000))
        finally:
            for sig, previous in previous_signals.items():
                signal.signal(sig, previous)
        if cleanup_failed:
            raise RuntimeError("codec worker process cleanup failed")


def main():
    if len(sys.argv) != 3 or sys.argv[2] not in ("120", "240"):
        raise SystemExit("usage: run_codec_method_batch.py private-test-directory 120|240")
    return execute(sys.stdin.read().splitlines(), Path(sys.argv[1]).resolve(), int(sys.argv[2]))


if __name__ == "__main__":
    raise SystemExit(main())
