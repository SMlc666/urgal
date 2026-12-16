"""One disposable, protected original-only ENV12 enabled monitor arm."""
import os
from pathlib import Path
import stat
import subprocess

from hosted_title_mix import Refused
from opening_a01_env12 import observe_owned_original
from opening_env12_audio_audit import QUIET, SIGNAL, UNMAPPED, Verdict
from opening_env12_audio_capture import _monitor, capture_arm
from opening_env12_audio_profile import (_directory, _file_stamp, check_private_copy, prepare)
from opening_escape_x11 import record_scope

INSTALLED = "urgal-opening-audio-monitor"
PRIVATE = ".env12-owned-monitor"
REFUSAL = {"status": "NOT_RUN", "stage": "env12_monitor_unverified"}
STAGES = {SIGNAL: "OWNED_MONITOR_SIGNAL", QUIET: "OWNED_MONITOR_NEAR_QUIET"}


def stage_monitor(temp, run):
    """Copy only the fixed compiled fixture to the authenticated private run."""
    if run.parent != temp or not run.is_absolute() or not run.name.startswith("urgal-opening-"):
        raise Refused("env_audio_scope")
    directory = os.open(run, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        if not _directory(directory):
            raise Refused("env_audio_scope")
        source = temp/INSTALLED
        _monitor(source, temp)
        with os.fdopen(os.open(source, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
            stamp = os.fstat(f.fileno())
            data = f.read(2*1024*1024 + 1)
            node = source.stat(follow_symlinks=False)
            if (not stat.S_ISREG(stamp.st_mode) or stamp.st_nlink != 1
                    or stamp.st_uid != os.geteuid() or stat.S_IMODE(stamp.st_mode) != 0o700
                    or not 0 < stamp.st_size == len(data) <= 2*1024*1024
                    or _file_stamp(stamp) != _file_stamp(node)):
                raise Refused("env_audio_monitor_unverified")
        with os.fdopen(os.open(PRIVATE, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                               0o700, dir_fd=directory), "wb") as f:
            f.write(data)
    finally:
        os.close(directory)


def prepare_enabled(run):
    """Called once, after the worker re-extracts the pinned pristine ZIP."""
    if not run.is_absolute() or not run.name.startswith("urgal-opening-"):
        raise Refused("env_audio_scope")
    root = os.open(run, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        if not _directory(root):
            raise Refused("env_audio_scope")
        game = os.open("game", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=root)
        try:
            if not _directory(game):
                raise Refused("env_audio_scope")
            ini = "SR.ini"
            with os.fdopen(os.open(ini, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=game), "rb") as f:
                stamp = os.fstat(f.fileno())
                if (not stat.S_ISREG(stamp.st_mode) or stamp.st_nlink != 1
                        or stamp.st_uid != os.geteuid() or stamp.st_mode & 0o077
                        or not 0 < stamp.st_size <= 4096):
                    raise Refused("env_audio_profile_unverified")
                enabled = prepare(f.read(4097))["enabled"]
                current = os.stat(ini, dir_fd=game, follow_symlinks=False)
                if _file_stamp(stamp) != _file_stamp(current):
                    raise Refused("env_audio_profile_unverified")
            staged = ".env12-enabled-ini"
            fd = os.open(staged, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                         0o600, dir_fd=game)
            try:
                with os.fdopen(fd, "wb") as f:
                    f.write(enabled.ini)
                os.replace(staged, ini, src_dir_fd=game, dst_dir_fd=game)
            finally:
                try:
                    os.unlink(staged, dir_fd=game)
                except FileNotFoundError:
                    pass
        finally:
            os.close(game)
    finally:
        os.close(root)
    check_private_copy(run, enabled)
    return enabled


def capture(obs, fixture, run, game, process, xid, enabled):
    """Attach only to the live in-memory PC956 success, never a stored row."""
    from opening_a01_room_ordinary import capture as ordinary

    def continuation(window, native, checkpoint, prefix):
        scope = object()

        def verify_owner():
            if (not obs.owned_anchor(process) or window.expected_pid != process.pid
                    or window.xid != int(xid)):
                raise Refused("env_audio_scope")
            record_scope(window)

        def action(active, health, approve_audio):
            if active is not scope:
                raise Refused("env_audio_scope")
            return observe_owned_original(window, native, prefix, scope, health,
                                          approve_audio=approve_audio)

        result = capture_arm(obs, fixture, run=run, sandbox=run/"original",
                             monitor=run/PRIVATE, receiver=process, scope=scope,
                             read=native._read, prefix=prefix, prepared=enabled,
                             verify_owner=verify_owner, take_action=action)
        if type(result) is not Verdict or result.scope is not scope or result.kind != "enabled":
            return REFUSAL.copy()
        if result.signal not in STAGES:
            return REFUSAL.copy()
        return {"status": "OBSERVED", "stage": STAGES[result.signal], "clock": UNMAPPED}

    try:
        row = ordinary(obs, run, game, process, xid, after_ordinary=continuation)
        return row if observed(row) else REFUSAL.copy()
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
        return REFUSAL.copy()


def observed(row):
    return (type(row) is dict and set(row) == {"status", "stage", "clock"}
            and row["status"] == "OBSERVED" and row["clock"] == UNMAPPED
            and row["stage"] in STAGES.values())


def published(rc, path, read_report):
    if rc == 2:
        try:
            with path.open("rb") as source:
                row = read_report(source)
            if observed(row):
                return row
        except (OSError, ValueError):
            pass
    return REFUSAL.copy()
