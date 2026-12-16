"""Independent disposable original-only ENV12 monitor arms."""
from dataclasses import replace
import os
from pathlib import Path
import stat
import subprocess
import time

from hosted_title_mix import Refused
from opening_a01_env12 import Stamp, _sample_owned, observe_owned_original
from opening_a01_room_ordinary import interlude_pixels, room_art
from opening_env12_audio_audit import QUIET, SIGNAL, UNMAPPED, Verdict
from opening_env12_audio_capture import _monitor, capture_arm
from opening_env12_audio_profile import (Prepared, _directory, _file_stamp, check_private_copy, prepare)
from opening_escape_stable import Unobserved
from opening_escape_x11 import Recorder, record_scope, recorder
from opening_letter_x11 import BUTTON_RELEASE
from xrecord_escape import KEY_PRESS

INSTALLED = "urgal-opening-audio-monitor"
PRIVATE = ".env12-owned-monitor"
REFUSAL = {"status": "NOT_RUN", "stage": "env12_monitor_unverified"}
STAGES = {SIGNAL: "OWNED_MONITOR_SIGNAL", QUIET: "OWNED_MONITOR_NEAR_QUIET"}
ARM_KINDS = {"enabled":"enabled", "no-click":"idle", "game-muted":"muted"}


def refusal(arm):
    row = REFUSAL.copy()
    if arm in ARM_KINDS and arm != "enabled":
        row["arm"] = arm
    return row


class PassiveInput(Recorder):
    """Any delivered key or button invalidates this owned idle arm."""
    delivered_types = KEY_PRESS, BUTTON_RELEASE

    def decode(self, _):
        return None, "env_audio_idle_input"

    def send(self, _):
        raise Unobserved("env_audio_idle_input")

    _send_unchecked = send


def idle_sample(window, native, scope, listener, *, clock=time.monotonic_ns):
    listener.check_clear(focus=True)
    frame = _sample_owned(window, native, scope, clock=clock, verify=lambda w:w.check())
    # The typed bracket and ordinary geometry are mandatory at every poll.
    # The book can blink: do not treat disappearance of this decoration,
    # by itself, as loss of the repeatedly attested PC956 wait.
    if (frame.before is not Stamp.PRE_READY or frame.after is not Stamp.PRE_READY
            or not room_art(frame.image) or not interlude_pixels(frame.image)):
        raise Refused("env_audio_idle_unverified")
    # The round trip after the visual read precedes draining the receiver
    # queue, so fast key/button pairs do not evade the key-state sample.
    listener.check_clear(focus=True)
    listener.pump(clock())
    return frame.interval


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


def prepare_arm(run, arm, *, role="original"):
    """Called once, after the worker re-extracts the pinned pristine ZIP."""
    if (arm not in ARM_KINDS or role not in ("original","port") or (role == "port" and arm != "enabled")
            or not run.is_absolute() or not run.name.startswith("urgal-opening-")):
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
                prepared = prepare(f.read(4097))[ARM_KINDS[arm]]
                current = os.stat(ini, dir_fd=game, follow_symlinks=False)
                if _file_stamp(stamp) != _file_stamp(current):
                    raise Refused("env_audio_profile_unverified")
            staged = ".env12-arm-ini"
            fd = os.open(staged, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                         0o600, dir_fd=game)
            try:
                with os.fdopen(fd, "wb") as f:
                    f.write(prepared.ini)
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
    check_private_copy(run, prepared)
    return prepared if role == "original" else replace(prepared, profile=replace(prepared.profile, role="port"))


def prepare_enabled(run):
    return prepare_arm(run, "enabled")


def capture(obs, fixture, run, game, process, xid, prepared, *, arm="enabled"):
    """Attach only to the live in-memory PC956 success, never a stored row."""
    from opening_a01_room_ordinary import capture as ordinary

    if arm not in ARM_KINDS or type(prepared) is not Prepared or ARM_KINDS[arm] != prepared.kind:
        return refusal(arm)
    kind = ARM_KINDS[arm]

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

        def capture_for(**controls):
            return capture_arm(obs, fixture, run=run, sandbox=run/"original",
                               monitor=run/PRIVATE, receiver=process, scope=scope,
                               read=native._read, prefix=prefix, prepared=prepared,
                               verify_owner=verify_owner, **controls)

        if kind == "idle":
            # No action callback exists in this arm. The listener is active
            # even before producer preflight and stays through recorder stop.
            verify_owner()
            with recorder(window, factory=PassiveInput) as listener:
                check_idle = lambda:idle_sample(window, native, scope, listener)
                check_idle()
                result = capture_for(verify_idle=check_idle)
                check_idle()
            verify_owner()
        else:
            result = capture_for(take_action=action)
        if (type(result) is not Verdict or result.scope is not scope or result.kind != kind
                or result.profile is not prepared.profile or result.signal not in STAGES):
            return refusal(arm)
        row = {"status": "OBSERVED", "stage": STAGES[result.signal], "clock": UNMAPPED}
        if arm != "enabled":
            row["arm"] = arm
        return row

    try:
        row = ordinary(obs, run, game, process, xid, after_ordinary=continuation)
        return row if observed(row, arm=arm) else refusal(arm)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
        return refusal(arm)


def observed(row, *, arm="enabled"):
    if arm not in ARM_KINDS:
        return False
    keys = {"status", "stage", "clock"} if arm == "enabled" else {"status", "stage", "clock", "arm"}
    return (type(row) is dict and set(row) == keys
            and row["status"] == "OBSERVED" and row["clock"] == UNMAPPED
            and row["stage"] in STAGES.values() and row.get("arm", "enabled") == arm)


def published(rc, path, read_report, *, arm="enabled"):
    if rc == 2:
        try:
            with path.open("rb") as source:
                row = read_report(source)
            if observed(row, arm=arm):
                return row
        except (OSError, ValueError):
            pass
    return refusal(arm)
