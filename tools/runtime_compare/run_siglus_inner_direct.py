"""Bounded owner-authorized normal original or port launch on Windows.

No input, raw media output, launcher replacement or license handling.
"""
import ctypes as C
from ctypes import wintypes as W
import hashlib
import os
from pathlib import Path
import re
import subprocess
import sys
from time import monotonic, sleep

from native.normal_launch_bridge import (
    _ENV, _already_owned_job, _physical, _read_only_image, _image_identity,
)
from native.siglus_normal_launch import WindowsMetadata, _image
from native.windows_game_input import DIALOG_REASONS, observe_owned_window, observe_owned_dialog_reason
from native.windows_client_pixels import UNOBSERVED, VISIBLE_PIXELS, observe_owned_client_pixels
from run_hy_paired_natural import GODOT_BINARIES, _Job

_RESULT = re.compile(
    r"process_created identity=(verified|unobserved) window=(visible|dialog|hidden|absent|unobserved) "
    r"state=(exited|running_at_cutoff) exit_code=(none|[0-9]{1,10}) "
    r"dialog_reason=([a-z_]+) frame=(not_observed|visible_client_pixels)"
)
_REFUSALS = {"NORMAL_INNER_JOB_UNVERIFIED", "NORMAL_INNER_IMAGE_UNVERIFIED",
             "NORMAL_INNER_WORKER_UNAVAILABLE", "NORMAL_INNER_DIRECT_CLEANUP_UNVERIFIED",
             "NORMAL_INNER_OBSERVATION_UNVERIFIED", "NORMAL_INNER_LAUNCH_REFUSED"}
_MAX_SECONDS = 75
_PAIR_MAX_SECONDS = 600
_PORT_STATES = {"running", "not_observed", "startup_refused", "configuration_required",
                "configuration_invalid", "resource_decode_failed", "conflicting"}
_MAX_LOG_BYTES = 128 * 1024


def _environment():
    return {k: v for k, v in os.environ.items() if k.upper() in _ENV}


def _port_status(log):
    # This file stays in the private workspace and is deleted there. Only
    # the finite status token can leave it, not title, path, script or text.
    try:
        with _physical(log).open("rb") as stream:
            raw = stream.read(_MAX_LOG_BYTES)
    except OSError:
        return "not_observed"
    state = "not_observed"
    for line in raw.splitlines():
        current = None
        if line.startswith(b"[Urgal] Running [siglus] "):
            current = "running"
        elif line.startswith(b"ERROR: Could not start siglus: "):
            current = "startup_refused"
            if b"urgal_siglus_core: Siglus open failed:" in line:
                if any(reason in line for reason in (
                    b"Gameexe.dat requires explicit resource configuration",
                    b"Scene.pck requires valid explicit resource configuration",
                )):
                    current = "configuration_required"
                elif b"invalid or unreadable explicit resource configuration" in line:
                    current = "configuration_invalid"
                elif any(reason in line for reason in (
                    b"gameexe header decode failed", b"scene_pck: lzss unpack",
                )):
                    current = "resource_decode_failed"
        elif line == b"ERROR: No matching engine found.":
            current = "startup_refused"
        if current is not None:
            if state not in ("not_observed", current):
                return "conflicting"
            state = current
    return state


def _sample(process, target, seconds, *, port_log=None):
    source = WindowsMetadata()
    qualified, window = None, "unobserved"
    reason, attempts, next_read = "not_observed", 0, 0
    frame, previous_sample, next_sample = UNOBSERVED, None, 0
    deadline = monotonic() + seconds
    categories = {"dialog": "dialog", "hidden": "hidden", "absent": "absent",
                  "foreground_expected": "visible", "background_expected": "visible",
                  "foreground_other": "visible", "background_other": "visible"}
    rank = ("unobserved", "absent", "hidden", "dialog", "visible")
    while True:
        code = process.poll()
        if code is not None:
            state, exit_code = "exited", str(code & 0xffffffff)
            break
        try:
            current = source.identity(process.pid)
            if (current is not None and current.image == _image(target)
                    and (qualified == current or (qualified is None
                         and source.parents().get(process.pid) == os.getpid()))):
                qualified = current
                observed = observe_owned_window(process.pid, size=None)
                if source.identity(process.pid) == qualified:
                    value = categories.get(observed, "unobserved")
                    if rank.index(value) > rank.index(window):
                        window = value
                    if (value == "dialog" and attempts < 3 and monotonic() >= next_read
                            and reason in ("not_observed", "text_unavailable", "unclassified", "multiple_dialogs")):
                        attempts += 1
                        candidate = observe_owned_dialog_reason(process.pid)
                        if source.identity(process.pid) == qualified and candidate in DIALOG_REASONS:
                            reason = candidate
                        next_read = monotonic() + .5
                    if frame == UNOBSERVED and monotonic() >= next_sample:
                        sample = None
                        if value == "visible" and (port_log is None or _port_status(port_log) == "running"):
                            sample = observe_owned_client_pixels(
                                process.pid, lambda: process.poll() is None
                                and source.identity(process.pid) == qualified)
                        if sample is not None and sample == previous_sample:
                            frame = VISIBLE_PIXELS
                        previous_sample, next_sample = sample, monotonic() + .5
            else:
                previous_sample = None
        except (OSError, ValueError, TypeError):
            previous_sample = None  # Do not bridge an unverified process epoch.
        if monotonic() >= deadline:
            state, exit_code = "running_at_cutoff", "none"
            break
        sleep(min(.1, max(0, deadline - monotonic())))
    return (f"process_created identity={'verified' if qualified is not None else 'unobserved'} "
            f"window={window} state={state} exit_code={exit_code} dialog_reason={reason} frame={frame}")


def _port_command(target, port):
    project, game, session = port
    project, game = _physical(project, directory=True), _physical(game, directory=True)
    session = _physical(session.parent, directory=True) / session.name
    session.mkdir(mode=0o700)
    env = _environment()
    for name in ("APPDATA", "LOCALAPPDATA", "USERPROFILE", "HOME", "TEMP", "TMP"):
        directory = session / name.lower()
        directory.mkdir()
        env[name] = str(directory)
    log = session / "godot.log"
    return [str(target), "--path", str(project), "--log-file", str(log),
            "--", "--game-dir=" + str(game)], project, env, log


def _worker(target, pin, job, seconds, port=None):
    if not _already_owned_job(job):
        return "NORMAL_INNER_JOB_UNVERIFIED"
    try:
        target = _physical(target)
        with _read_only_image(target) as image:
            before = _image_identity(target, image)
            if hashlib.file_digest(image, "sha256").hexdigest() != pin or _image_identity(target, image) != before:
                return "NORMAL_INNER_IMAGE_UNVERIFIED"
            if not _already_owned_job(job):
                return "NORMAL_INNER_JOB_UNVERIFIED"
            try:
                if port is None:
                    argv, cwd, env, log = [str(target)], target.parent, _environment(), None
                else:
                    argv, cwd, env, log = _port_command(target, port)
                process = subprocess.Popen(argv, cwd=cwd, env=env,
                                           stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                           stderr=subprocess.DEVNULL, close_fds=True)
            except OSError as error:
                code = getattr(error, "winerror", None)
                return ("NORMAL_INNER_LAUNCH_REFUSED" if code is None
                        else f"NORMAL_INNER_LAUNCH_REFUSED os_error={int(code) & 0xffffffff}")
            try:
                result = _sample(process, target, seconds, port_log=log)
            except Exception:
                result = "NORMAL_INNER_OBSERVATION_UNVERIFIED"
            finally:
                try:
                    if process.poll() is None:
                        process.kill()
                    process.wait(timeout=5)
                except (OSError, subprocess.SubprocessError):
                    result = "NORMAL_INNER_DIRECT_CLEANUP_UNVERIFIED"
            if _image_identity(target, image) != before:
                return "NORMAL_INNER_IMAGE_UNVERIFIED"
            if log is not None and _RESULT.fullmatch(result):
                status = _port_status(log)
                if status != "running":
                    result = result.replace("frame=visible_client_pixels", "frame=not_observed")
                result += f" launch={status}"
            return result
    except (OSError, ValueError, TypeError):
        return "NORMAL_INNER_IMAGE_UNVERIFIED"


def _valid_result(value, port=False):
    if value in _REFUSALS or re.fullmatch(r"NORMAL_INNER_LAUNCH_REFUSED os_error=[0-9]{1,10}", value):
        return True
    if port:
        value, sep, state = value.rpartition(" launch=")
        if not sep or state not in _PORT_STATES or (state != "running" and "frame=visible_client_pixels" in value):
            return False
    match = _RESULT.fullmatch(value)
    if match is None:
        return False
    identity, window, state, code, reason, frame = match.groups()
    return (reason in DIALOG_REASONS
            and (reason == "not_observed" or identity == "verified" and window in ("dialog", "visible"))
            and (frame == UNOBSERVED or identity == "verified" and window == "visible")
            and (identity == "verified" or window == "unobserved")
            and ((state == "exited" and code != "none" and int(code) <= 0xffffffff)
                 or (state == "running_at_cutoff" and code == "none")))


class _Accounting(C.Structure):
    _fields_ = [("times", C.c_int64 * 4), ("page_faults", C.c_uint32),
                ("total", C.c_uint32), ("active", C.c_uint32), ("terminated", C.c_uint32)]


def _drained(job):
    query = job.api.QueryInformationJobObject
    query.restype = W.BOOL
    query.argtypes = [W.HANDLE, C.c_int, C.c_void_p, W.DWORD, C.POINTER(W.DWORD)]
    deadline = monotonic() + 8
    while monotonic() < deadline:
        stats, written = _Accounting(), W.DWORD()
        if not query(job.handle, 1, C.byref(stats), C.sizeof(stats), C.byref(written)) or written.value != C.sizeof(stats):
            return False
        if stats.active == 0:
            return True
        sleep(.05)
    return False


def _run_worker(job, target, pin, seconds, port=None, *, pair=None):
    if pair is not None:
        from run_siglus_paired_owned import valid_pair_result
    unavailable = "SIGLUS_PAIR_WORKER_UNAVAILABLE" if pair is not None else "NORMAL_INNER_WORKER_UNAVAILABLE"
    cleanup = "SIGLUS_PAIR_CLEANUP_UNVERIFIED" if pair is not None else "NORMAL_INNER_DIRECT_CLEANUP_UNVERIFIED"
    result, worker = unavailable, None
    try:
        argv = [sys.executable, "-B", "-E", "-s", str(Path(__file__).resolve()),
                "--paired-worker" if pair is not None else "--worker", str(target), pin, str(job.handle), str(seconds)]
        if pair is not None:
            argv.extend(map(str, pair))
        if port is not None:
            argv.extend(map(str, port))
        worker = subprocess.Popen(argv, cwd=Path(__file__).resolve().parent, env=_environment(),
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL, **job.options())
        if job.add(worker.pid):
            stdout, _ = worker.communicate(b"go\n", timeout=seconds + 15)
            if worker.returncode == 0 and len(stdout) <= (512 if pair is not None else 256):
                candidate = stdout.decode("ascii").strip()
                if (valid_pair_result(candidate) if pair is not None else _valid_result(candidate, port is not None)):
                    result = candidate
    except (OSError, subprocess.SubprocessError, ValueError):
        pass
    finally:
        # Terminate the caller's own Job once, then reap worker. Job
        # accounting is checked after this Popen scope relinquishes handles.
        if not job.api.TerminateJobObject(job.handle, 2):
            result = cleanup
        if worker is not None:
            try:
                if worker.poll() is None:
                    worker.kill()
                worker.wait(timeout=5)
                worker.stdin.close()
                worker.stdout.close()
            except (OSError, subprocess.SubprocessError):
                result = cleanup
    return result


def run_direct(target, pin, *, seconds=_MAX_SECONDS, port=None):
    if os.name != "nt" or not isinstance(target, Path) or not re.fullmatch(r"[0-9a-f]{64}", pin):
        return "NORMAL_INNER_IMAGE_UNVERIFIED"
    if type(seconds) is not int or not 1 <= seconds <= _MAX_SECONDS:
        return "NORMAL_INNER_OBSERVATION_UNVERIFIED"
    try:
        job = _Job()
    except OSError:
        return "NORMAL_INNER_JOB_UNVERIFIED"
    try:
        result = _run_worker(job, target, pin, seconds, port)
        if not _drained(job):
            result = "NORMAL_INNER_DIRECT_CLEANUP_UNVERIFIED"
    finally:
        closed = job.api.CloseHandle(job.handle)
    return result if closed else "NORMAL_INNER_DIRECT_CLEANUP_UNVERIFIED"


def run_port(godot, project, game, session, *, seconds=_MAX_SECONDS):
    # Same independently pinned official Godot GUI binary as the existing
    # Windows native comparison. Do not accidentally start its console wrapper.
    name = "Godot_v4.7-stable_win64.exe"
    if godot.name != name or godot.stat().st_size != GODOT_BINARIES[name][0]:
        return "NORMAL_INNER_IMAGE_UNVERIFIED"
    return run_direct(godot, GODOT_BINARIES[name][1], seconds=seconds,
                      port=(project, game, session))


def run_pair(target, pin, godot, project, scratch, tree):
    """Reuse the same already-assigned owned Job for the actual paired player."""
    if os.name != "nt" or not isinstance(target, Path) or not re.fullmatch(r"[0-9a-f]{64}", pin):
        return "SIGLUS_PAIR_IMAGE_UNVERIFIED"
    try:
        job = _Job()
    except OSError:
        return "SIGLUS_PAIR_JOB_UNVERIFIED"
    try:
        result = _run_worker(job, target, pin, _PAIR_MAX_SECONDS, pair=(godot, project, scratch, tree))
        if not _drained(job):
            result = "SIGLUS_PAIR_CLEANUP_UNVERIFIED"
    finally:
        closed = job.api.CloseHandle(job.handle)
    return result if closed else "SIGLUS_PAIR_CLEANUP_UNVERIFIED"


if __name__ == "__main__":
    # This worker cannot launch before membership in the parent's explicit
    # Job and the gate sent after assignment. No standalone stock CLI.
    pair_mode = len(sys.argv) == 10 and sys.argv[1] == "--paired-worker"
    if not (pair_mode or len(sys.argv) in (6, 9) and sys.argv[1] == "--worker") or sys.stdin.buffer.readline() != b"go\n":
        raise SystemExit(2)
    try:
        target, pin, job, seconds = sys.argv[2:6]
        port = tuple(map(Path, sys.argv[6:])) if len(sys.argv) == 9 else None
        seconds = int(seconds)
        if not 1 <= seconds <= (_PAIR_MAX_SECONDS if pair_mode else _MAX_SECONDS) or not re.fullmatch(r"[0-9a-f]{64}", pin):
            raise ValueError()
        if pair_mode:
            from run_siglus_paired_owned import run_pair_worker, valid_pair_result
            result = run_pair_worker(Path(target), pin, int(job), tuple(sys.argv[6:]))
            print(result if valid_pair_result(result) else "SIGLUS_PAIR_WORKER_UNAVAILABLE", flush=True)
        else:
            result = _worker(Path(target), pin, int(job), seconds, port)
            print(result if _valid_result(result, port is not None) else "NORMAL_INNER_WORKER_UNAVAILABLE", flush=True)
    except Exception:
        print("SIGLUS_PAIR_WORKER_UNAVAILABLE" if pair_mode else "NORMAL_INNER_WORKER_UNAVAILABLE", flush=True)
