"""Public synthetic only: pair externally observed, explicitly clocked X11 checkpoints."""
import contextlib
import ctypes
import errno
import fcntl
import re
import secrets
import shutil
import stat
import tempfile
import time
import os
import signal
import subprocess
import sys
from pathlib import Path

PHASES = ("outgoing", "Wait0", "heartbeat", "wipe", "title")
WIN32_GATE_ROLES = ("win32", "win32-omit")
WIN32_ROLE_ORDERS = {
    "normal-first": WIN32_GATE_ROLES,
    "omit-first": WIN32_GATE_ROLES[::-1],
}
WIN32_SERVER_LIFECYCLES = ("reuse", "restart-between")
WIN32_GATE_MASK = 15
WIN32_GATE_MAX_AGE = .4
# The pinned official Godot editor is a debug build. Window::_update_displayed_title
# appends this literal suffix on the native main window (not on GDScript root.title).
GODOT_X11_TITLE = "Urgal Synthetic Godot (DEBUG)"
OUT = (32, 80, 190)
BLACK = (0, 0, 0)
HEART = (250, 35, 210)
TITLE = (180, 104, 54)
# With a three-band mask, at p=16 only the middle band is partially mixed.
# Rounded down per channel from alpha 77/128; neither endpoint suffices.
EXPECTED = ((OUT,) * 4,
            (BLACK, BLACK, BLACK, (240, 240, 240)),
            (BLACK, BLACK, BLACK, HEART),
            (BLACK, (108, 62, 32), TITLE, TITLE),
            (TITLE,) * 4)
OMITTED = EXPECTED[:3] + (EXPECTED[2],) + EXPECTED[4:]


def close(actual, expected, tolerance):
    return len(actual) == len(expected) and all(
        len(a) == len(b) and all(abs(x-y) <= tolerance for x, y in zip(a, b))
        for a, b in zip(actual, expected))


def divergences(actual, expected, tolerance):
    if len(actual) != len(PHASES) or len(expected) != len(PHASES):
        raise ValueError("need exactly five phase observations")
    return [name for a, b, name in zip(actual, expected, PHASES) if not close(a, b, tolerance)]



class StopRequest:
    """Record cancellation without asynchronous exceptions in cleanup code."""
    def __init__(self):
        self._requested = {}

    @property
    def error(self):
        return self._requested.get("first")

    def record(self, message):
        self._requested.setdefault("first", RuntimeError(message))

    def checkpoint(self):
        if self.error is not None:
            raise self.error


STOP = StopRequest()


def command(argv):
    STOP.checkpoint()
    result = subprocess.run(argv, text=True, capture_output=True, timeout=4, check=False)
    STOP.checkpoint()
    return result


def x_title_pattern(exact_title):
    # xdotool's name search is POSIX ERE, not a string comparison.
    special = r".^$*+?{}[]\|()"
    return "^" + "".join(("\\" if ch in special else "") + ch for ch in exact_title) + "$"


def window(process, exact_title):
    title = x_title_pattern(exact_title)
    end = time.monotonic() + 24
    while time.monotonic() < end and leader_running(process):
        found = command(["xdotool", "search", "--onlyvisible", "--name", title])
        ids = found.stdout.split()
        if found.returncode == 0 and len(ids) == 1 and ids[0].isdecimal():
            # The search may be case-insensitive. Confirm the actual exact
            # title before the separate ownership and raw focus gates.
            actual = command(["xdotool", "getwindowname", ids[0]])
            if actual.returncode == 0 and actual.stdout == exact_title + "\n":
                return ids[0]
        if len(ids) > 1:
            raise RuntimeError("ambiguous fixture window")
        time.sleep(.09)
    raise RuntimeError("fixture window unavailable")


def frame(process, probe, xid, expected, tolerance, receipt):
    end = time.monotonic() + 6
    prior = None
    while time.monotonic() < end and leader_running(process):
        found = command([probe, xid])
        if found.returncode == 0:
            actual = tuple(tuple(map(int, line.split())) for line in found.stdout.splitlines())
            if not all(0 <= x <= 255 for color in actual for x in color):
                raise RuntimeError("out-of-range X11 channels")
            if close(actual, expected, tolerance) and actual == prior and receipt():
                return actual
            prior = actual
        time.sleep(.08)
    raise RuntimeError(f"display observation missing: expected={expected}, last={prior}")


def enable_subreaper():
    # In a disposable Linux supervisor, reparent a fixture's orphans to
    # this process rather than relying on the runner's PID 1 to reap them.
    libc = ctypes.CDLL(None, use_errno=True)
    prctl = libc.prctl
    prctl.argtypes = [ctypes.c_int] + [ctypes.c_ulong] * 4
    prctl.restype = ctypes.c_int
    if prctl(36, 1, 0, 0, 0) != 0:  # PR_SET_CHILD_SUBREAPER
        code = ctypes.get_errno()
        raise OSError(code, os.strerror(code))


def leader_running(process):
    if process.returncode is not None:
        raise RuntimeError("fixture group anchor was already reaped")
    # Popen.poll() would reap a dead leader and release its numeric identity
    # before the descendant group has been checked or terminated.
    state = os.waitid(os.P_PID, process.pid, os.WEXITED | os.WNOHANG | os.WNOWAIT)
    return state is None


def owned_anchor(process):
    running = leader_running(process)
    if os.getpgid(process.pid) != process.pid or os.getsid(process.pid) != process.pid:
        raise RuntimeError("refusing to signal a fixture without its own anchored session/group")
    return running


def owned_session_members(anchor):
    members = []
    for path in Path("/proc").iterdir():
        if not path.name.isdecimal():
            continue
        try:
            fields = (path / "stat").read_bytes().rsplit(b") ", 1)[1].split(maxsplit=4)
            state, parent, group, session = fields[:4]
        except (FileNotFoundError, ProcessLookupError):
            continue
        if int(session) == anchor and int(path.name) != anchor:
            members.append((int(path.name), int(parent), int(group), state))
    return members


def signal_owned_group(process, how):
    # The direct child is checked and remains unreaped. The group number
    # cannot be reused in this interval, and outsiders cannot join its SID.
    owned_anchor(process)
    try:
        os.killpg(process.pid, how)
    except ProcessLookupError:
        pass  # A zombie-only group can disappear; still verify below.


def group_drained(process):
    running = owned_anchor(process)
    members = owned_session_members(process.pid)
    if any(group != process.pid for _, _, group, _ in members):
        raise RuntimeError("fixture left its owned process group; not signalling the other group")
    if not members:
        return not running
    for pid, parent, _, state in members:
        if parent == os.getpid() and state == b"Z":
            try:
                os.waitpid(pid, os.WNOHANG)
            except ChildProcessError:
                pass   # Exited in the meantime; recheck the complete group.
    return False


def terminate(process, grace=4.0, hard=3.0):
    signal_owned_group(process, signal.SIGTERM)
    deadline = time.monotonic() + grace
    while not group_drained(process):
        if time.monotonic() >= deadline:
            signal_owned_group(process, signal.SIGKILL)
            break
        time.sleep(.04)
    deadline = time.monotonic() + hard
    while not group_drained(process):
        if time.monotonic() >= deadline:
            raise RuntimeError("owned fixture session/group did not empty before the deadline")
        time.sleep(.04)
    process.wait(timeout=1)
    # Kernel proof in addition to /proc: a raced orphan that reparented to
    # this subreaper could be missed by a proc snapshot. Never send another
    # group signal now that its leader's numeric identity has been released.
    try:
        os.waitid(os.P_PGID, process.pid, os.WEXITED | os.WNOHANG | os.WNOWAIT)
    except ChildProcessError:
        return
    raise RuntimeError("owned fixture group still has a waitable descendant")


class InputTrace:
    """Bounded synthetic fixture-side evidence, never the display oracle."""
    def __init__(self, fd, path):
        self.fd, self.path = fd, path
        self.initial = os.fstat(fd)

    def environment(self):
        return dict(os.environ, URGAL_SYNTH_TRACE=str(self.path),
                    URGAL_SYNTH_TRACE_WIN="Z:" + str(self.path).replace("/", "\\"))

    def assert_owned(self):
        record = self.path.stat(follow_symlinks=False)
        current = os.fstat(self.fd)
        if (not stat.S_ISREG(record.st_mode) or current.st_nlink != 1
                or record.st_uid != os.geteuid() or stat.S_IMODE(record.st_mode) != 0o600
                or (record.st_dev, record.st_ino) != (self.initial.st_dev, self.initial.st_ino)):
            raise RuntimeError("fixture input trace lost its owned inode")

    def rows(self):
        self.assert_owned()
        data = os.pread(self.fd, 257, 0)
        if len(data) > 256 or any(not re.fullmatch(rb"(ready|down|phase|up|reject):[0-4]", row)
                                  for row in data.split(b"\n")[:-1]):
            raise RuntimeError("fixture input trace contains invalid or oversized records")
        # Ignore an incomplete trailing line in failure diagnostics. It cannot
        # satisfy a completed checkpoint, which always needs its newline.
        return tuple(row.decode("ascii") for row in data.split(b"\n")[:-1])

    def received(self, index):
        expected = ("ready:0",) + tuple(
            f"{part}:{number}" for number in range(1, index+1) for part in ("down", "phase", "up"))
        return self.rows() == expected


@contextlib.contextmanager
def input_trace(run, role):
    fd, name = tempfile.mkstemp(prefix=f"ingress-{role}-", dir=run)
    try:
        yield InputTrace(fd, Path(name))
    finally:
        os.close(fd)


WIN32_GATE_DIAG_UI = (
    "unused", "peek", "gate", "wait", "wait_failed", "translate", "dispatch",
    "callback", "default_proc", "paint_begin", "paint_draw", "paint_end", "startup",
)
WIN32_GATE_DIAG_SATURATED = 0xFFFFFF
WIN32_GATE_DIAG_IO = (
    "not_tried", "seek", "seek_failed", "read", "read_failed", "empty", "short",
    "wrong_phase", "malformed", "query_bits", "ack_write", "acked", "blocked",
    "ack_unchanged", "ack_failed",
)


def blocked_main_thread(process, owner):
    # Wine 9's direct PE loader starts the application on its original Unix
    # thread. Only sample the same, unreaped Linux launch leader already
    # witnessed by the owned Win32 window. A wrapper/child is inconclusive.
    if owner is None:
        return "owner_unknown"
    if owner != process.pid:
        return "owner_not_leader"

    def read_wait():
        fd = os.open(f"/proc/{owner}/wchan", os.O_RDONLY | os.O_CLOEXEC |
                     os.O_NONBLOCK | os.O_NOFOLLOW)
        try:
            value = os.read(fd, 65)
            return value.strip() if len(value) < 65 else b""
        finally:
            os.close(fd)

    try:
        if not owned_anchor(process):
            return "anchor_changed"
        first = read_wait()
        second = read_wait()
        if not owned_anchor(process):
            return "anchor_changed"
        if first != second:
            return "wait_changed"
    except (OSError, RuntimeError):
        return "wait_unreadable"

    # These are kernel wait classes, not a user-space stack or peer identity.
    # In particular a pipe read is consistent with Wine's per-thread reply
    # protocol, not proof that wineserver is the party preventing progress.
    return {
        b"pipe_read": "pipe_read",
        b"anon_pipe_read": "pipe_read",
        b"unix_stream_read_generic": "socket_read",
        b"poll_schedule_timeout.constprop.0": "poll",
        b"poll_schedule_timeout": "poll",
        b"do_poll": "poll",
        b"do_sys_poll": "poll",
        b"do_epoll_wait": "poll",
        b"futex_wait_queue": "futex",
        b"futex_wait_queue_me": "futex",
    }.get(first, "wait_unclassified")


class Win32ReadinessError(RuntimeError):
    """Typed synthetic failure; diagnostics below never carry input authority."""

    def __init__(self, reason, detail, diagnostic):
        self.reason = reason
        super().__init__(f"Win32 receiver not ready [{reason}] ({detail}; {diagnostic})")


class Win32Gate:
    """An owned challenge answered on the synthetic fixture's own UI thread."""
    def __init__(self, request, ack, diagnostic):
        self.request, self.ack, self.diagnostic = request, ack, diagnostic
        self.nonces = []

    def environment(self):
        return {f"URGAL_SYNTH_GATE_{key}_WIN": "Z:" + str(file.path).replace("/", chr(92))
                for key, file in (("REQ", self.request), ("ACK", self.ack), ("DIAG", self.diagnostic))}

    def diagnostic_snapshot(self, phase):
        # A single aligned word encodes all fields. Double-read it and
        # report unavailable for unstable, malformed or unowned data.
        try:
            if phase not in range(4):
                return None
            self.diagnostic.assert_owned()
            if os.fstat(self.diagnostic.fd).st_size != 16:
                return None
            offset = phase * 4
            first = os.pread(self.diagnostic.fd, 4, offset)
            if len(first) != 4 or first != os.pread(self.diagnostic.fd, 4, offset):
                return None
            self.diagnostic.assert_owned()
        except (OSError, RuntimeError):
            return None
        word = int.from_bytes(first, "little")
        serial, ui, io = word >> 8, (word >> 4) & 15, word & 15
        if not serial or not 0 < ui < len(WIN32_GATE_DIAG_UI) or io >= len(WIN32_GATE_DIAG_IO):
            return None
        return serial, ui, io

    def failure_diagnostic(self, phase, baseline, stalled_peer=None):
        current = self.diagnostic_snapshot(phase)
        if current is None or (baseline is not None and current[0] < baseline[0]):
            return "diagnostic_unavailable"
        if current[0] == WIN32_GATE_DIAG_SATURATED:
            state = "serial_saturated"
        else:
            state = "first_observed" if baseline is None else ("unchanged" if current == baseline else "changed")
        result = (f"ui={WIN32_GATE_DIAG_UI[current[1]]} gate={WIN32_GATE_DIAG_IO[current[2]]} "
                  f"since_arm={state}")
        if (stalled_peer is not None and state == "unchanged" and
                WIN32_GATE_DIAG_UI[current[1]] == "peek" and
                WIN32_GATE_DIAG_IO[current[2]] == "not_tried"):
            wait = blocked_main_thread(*stalled_peer)
            if self.diagnostic_snapshot(phase) == current:
                result += f" peek_wait={wait}"
        return result

    def responses(self):
        self.ack.assert_owned()
        data = os.pread(self.ack.fd, 4097, 0)
        if len(data) > 4096:
            raise RuntimeError("oversized Win32 receiver witness")
        rows = []
        for generation, line in enumerate(data.split(b"\n")[:-1], 1):
            row = re.fullmatch(rb"([1-9][0-9]?):([0-3]):([0-9a-f]{32}):([0-9]|1[0-5])", line)
            if row is None or int(row[1]) != generation or generation > 64:
                raise RuntimeError("invalid or duplicate Win32 receiver generation")
            stage, nonce, mask = int(row[2]), row[3], int(row[4])
            if stage >= len(self.nonces) or nonce != self.nonces[stage]:
                raise RuntimeError("Win32 receiver witness does not match the owned challenge")
            if rows and (stage < rows[-1][1] or (stage == rows[-1][1] and mask == rows[-1][2])):
                raise RuntimeError("invalid or duplicate Win32 receiver stage")
            rows.append((generation, stage, mask))
        return rows

    def arm(self, stage):
        self.request.assert_owned()
        rows = self.responses()
        if stage != len(self.nonces) or stage not in range(4):
            raise RuntimeError("unexpected or duplicate Win32 receiver challenge stage")
        nonce = secrets.token_hex(16).encode("ascii")
        if nonce in self.nonces:
            raise RuntimeError("duplicate Win32 receiver challenge nonce")
        data = str(stage).encode("ascii") + b":" + nonce + b"\n"
        if os.pwrite(self.request.fd, data, stage * 35) != 35:
            raise RuntimeError("incomplete Win32 receiver challenge write")
        self.nonces.append(nonce)
        return rows[-1][0] if rows else 0

    def ready(self, process, stage, seconds=3, *, owner=None):
        baseline = self.arm(stage)
        deadline = time.monotonic() + seconds
        diag_baseline = self.diagnostic_snapshot(stage)
        observed = None
        stop_reason = "deadline"
        while time.monotonic() < deadline:
            STOP.checkpoint()
            if not leader_running(process):
                stop_reason = "leader_exited"
                break
            rows = self.responses()
            if rows and rows[-1][0] > baseline:
                observed = rows[-1]
                if observed[1] != stage:
                    raise RuntimeError("Win32 receiver replied for the wrong checkpoint")
                if observed[2] == WIN32_GATE_MASK:
                    return observed, time.monotonic()
            time.sleep(.02)
        bits = "no reply" if observed is None else " ".join(
            f"{name}={int(bool(observed[2] & (1 << i)))}"
            for i, name in enumerate(("painted", "focus", "active", "foreground")))
        reason = f"{'no_reply' if observed is None else 'flags_not_ready'}_{stop_reason}"
        stalled_peer = (process, owner) if reason == "no_reply_deadline" and owner is not None else None
        raise Win32ReadinessError(reason, bits, self.failure_diagnostic(stage, diag_baseline, stalled_peer))

    def confirm(self, witness):
        expected, observed_at = witness
        rows = self.responses()
        if not rows or rows[-1] != expected or time.monotonic() - observed_at > WIN32_GATE_MAX_AGE:
            raise RuntimeError("Win32 receiver readiness changed or expired before F8")


@contextlib.contextmanager
def win32_gate(run, role):
    with (input_trace(run, role + "-challenge") as request,
          input_trace(run, role + "-receiver") as ack,
          input_trace(run, role + "-gate-status") as diagnostic):
        os.ftruncate(diagnostic.fd, 16)
        yield Win32Gate(request, ack, diagnostic)


def receiver(process, xid, require_focus=True):
    if not owned_anchor(process):
        raise RuntimeError("fixture leader exited before receiver verification")
    prop = command(["xprop", "-id", xid, "-notype", "_NET_WM_PID"])
    identity = re.fullmatch(r"_NET_WM_PID = ([1-9][0-9]*)\n?", prop.stdout)
    if prop.returncode != 0 or not identity:
        raise RuntimeError("fixture X window does not expose its local PID")
    pid = int(identity[1])
    try:
        owned = (Path(f"/proc/{pid}").stat().st_uid == os.geteuid()
                 and os.getpgid(pid) == os.getsid(pid) == process.pid)
    except (OSError, OverflowError):
        owned = False
    if not owned:
        raise RuntimeError("fixture X window PID is outside its owned session/group")
    if require_focus:
        focus = command(["xdotool", "getwindowfocus", "-f"])
        if focus.returncode or focus.stdout.strip() != xid:
            raise RuntimeError("actual X input focus is not the owned fixture window")
    return pid


def collect(args, title, probe, expected, tolerance, run, depth, role):
    STOP.checkpoint()
    where = f"depth{depth} role={role}"
    checkpoint = "startup"
    gate_context = win32_gate(run, role) if role in WIN32_GATE_ROLES else contextlib.nullcontext()
    with input_trace(run, role) as trace, gate_context as gate:
        env = trace.environment()
        if gate is not None:
            env.update(gate.environment())
        process = subprocess.Popen(args, start_new_session=True, env=env)
        primary = None
        try:
            print(f"{where} checkpoint={checkpoint} start", flush=True)
            xid = window(process, title)
            owner = receiver(process, xid, require_focus=False)
            command(["xdotool", "mousemove", "639", "0"]).check_returncode()
            command(["xdotool", "windowfocus", "--sync", xid]).check_returncode()
            if receiver(process, xid) != owner:
                raise RuntimeError("fixture X receiver changed owner while focusing")
            checkpoint = PHASES[0]
            observed = [frame(process, probe, xid, expected[0], tolerance, lambda: trace.received(0))]
            print(f"{where} checkpoint={checkpoint} pixels=matched ingress=matched", flush=True)
            for index, color in enumerate(expected[1:], 1):
                checkpoint = PHASES[index]
                if receiver(process, xid) != owner:
                    raise RuntimeError("fixture X receiver changed owner before F8")
                if gate is not None:
                    witness = gate.ready(process, index - 1, owner=owner)
                    print(f"{where} checkpoint={checkpoint} win32-ready=1111", flush=True)
                    if receiver(process, xid) != owner:
                        raise RuntimeError("fixture X receiver changed owner after Win32 readiness")
                    gate.confirm(witness)
                # Current-focus xdotool uses XTEST, not XSendEvent to a
                # window. The single command sends one press and release.
                command(["xdotool", "key", "F8"]).check_returncode()
                print(f"{where} checkpoint={checkpoint} send=F8-once", flush=True)
                observed.append(frame(process, probe, xid, color, tolerance, lambda: trace.received(index)))
                print(f"{where} checkpoint={checkpoint} pixels=matched ingress=matched", flush=True)
        except BaseException as exc:
            primary = exc
            try:
                evidence = ",".join(trace.rows()) or "none"
            except (RuntimeError, OSError):
                evidence = "invalid"
            print(f"{where} checkpoint={checkpoint} ingress={evidence}", file=sys.stderr)
            raise
        finally:
            try:
                terminate(process)
            except (RuntimeError, OSError, subprocess.SubprocessError) as exc:
                if primary is None and STOP.error is None:
                    raise
                print(f"{where} additional fixture shutdown failure: {exc}", file=sys.stderr)
        STOP.checkpoint()
        return tuple(observed)


def interrupted(signum, frame):
    STOP.record("synthetic observer stopped by its watchdog")


def display_files(number):
    return Path(f"/tmp/.X{number}-lock"), Path(f"/tmp/.X11-unix/X{number}")


def reserve_number():
    for _ in range(32):
        number = 120 + secrets.randbelow(880)
        if not any(os.path.lexists(p) for p in display_files(number)):
            return number
    raise RuntimeError("no unused synthetic display number")


def wait_xvfb(process):
    # Popen is the exact child this invocation started, not a PID parsed
    # from a global lock file. Never kill a different user's X server.
    if process.poll() is None:
        process.terminate()
    try:
        process.wait(timeout=4)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait(timeout=3)


def wine_cleanup(prefix, *, require_stop=False):
    errors = []
    env = dict(os.environ, WINEPREFIX=str(prefix))
    # A server that already exited can return nonzero from -k. Final cleanup
    # only requires -w; a controlled restart must also witness a successful stop.
    for argv, mandatory in ((["wineserver", "-k"], require_stop), (["wineserver", "-w"], True)):
        try:
            result = subprocess.run(argv, timeout=10, capture_output=True, check=False, env=env)
            if mandatory and result.returncode != 0:
                errors.append(f"private wineserver {argv[1]} returned nonzero")
        except (OSError, subprocess.TimeoutExpired):
            errors.append("private " + " ".join(argv) + " did not finish")
    return errors


def verify_noble_wine():
    result = command(["dpkg-query", "-W", "-f=${Architecture}:${Version}:${db:Status-Abbrev}",
                      "wine32:i386"])
    if (result.returncode or result.stdout != "i386:9.0~repack-4build3:ii "
            or any(name in os.environ for name in ("WINESERVER", "WINELOADER"))):
        raise RuntimeError("controlled Wine restart blocked [unsupported_wine_package]")


def wine_noble_lock(prefix, identity, *, runtime_parent=Path("/run/user")):
    # Noble wine 9.0~repack-4build3 ships Debian's temporary-directory.patch.
    # The Wine server chooses /run/user/<uid>/wine iff that user directory opens;
    # otherwise its prefix marker records a generated basename under TMPDIR.
    runtime = runtime_parent / str(os.getuid())
    try:
        runtime_fd = os.open(runtime, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    except FileNotFoundError:
        expected_tmp = prefix.parent
        if not expected_tmp.is_absolute() or os.environ.get("TMPDIR") != str(expected_tmp):
            raise RuntimeError("controlled Wine restart blocked [tmpdir_unbound]") from None
        try:
            tmp = expected_tmp.stat(follow_symlinks=False)
            if (not stat.S_ISDIR(tmp.st_mode) or tmp.st_uid != os.geteuid()
                    or stat.S_IMODE(tmp.st_mode) != 0o700):
                raise RuntimeError("controlled Wine restart blocked [tmpdir_unowned]")
            fd = os.open(prefix / "wineserver", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            try:
                anchor = os.fstat(fd)
                if (not stat.S_ISREG(anchor.st_mode) or anchor.st_uid != os.geteuid()
                        or stat.S_IMODE(anchor.st_mode) != 0o400 or anchor.st_size != 11):
                    raise RuntimeError("controlled Wine restart blocked [tmpdir_marker_unowned]")
                marker = os.read(fd, 12)
                if not re.fullmatch(rb"wine-[A-Za-z0-9]{6}", marker):
                    raise RuntimeError("controlled Wine restart blocked [tmpdir_marker_invalid]")
            finally:
                os.close(fd)
        except OSError:
            raise RuntimeError("controlled Wine restart blocked [tmpdir_marker_unavailable]") from None
        root, strategy = expected_tmp / marker.decode("ascii"), "noble_prefix_tmpdir"
    except OSError:
        raise RuntimeError("controlled Wine restart blocked [runtime_directory_unavailable]") from None
    else:
        try:
            info = os.fstat(runtime_fd)
            if info.st_uid != os.geteuid():
                raise RuntimeError("controlled Wine restart blocked [runtime_directory_unowned]")
        finally:
            os.close(runtime_fd)
        root, strategy = runtime / "wine", "noble_run_user"
    return root / f"server-{identity.st_dev:x}-{identity.st_ino:x}" / "lock", strategy


def wine_lock_is_held(fd):
    try:
        fcntl.lockf(fd, fcntl.LOCK_EX | fcntl.LOCK_NB, 1, 0, os.SEEK_SET)
    except OSError as exc:
        if exc.errno not in (errno.EACCES, errno.EAGAIN):
            raise
        return True
    fcntl.lockf(fd, fcntl.LOCK_UN, 1, 0, os.SEEK_SET)
    return False


def restart_private_wineserver(prefix, identity, display, authority):
    """Stop only the exact prefix this display initialized, then verify exit."""

    def verify_binding():
        current = prefix.stat(follow_symlinks=False)
        if (os.environ.get("WINEPREFIX") != str(prefix)
                or os.environ.get("DISPLAY") != display
                or os.environ.get("XAUTHORITY") != str(authority)
                or not stat.S_ISDIR(current.st_mode) or current.st_uid != os.geteuid()
                or stat.S_IMODE(current.st_mode) != 0o700 or not os.path.samestat(identity, current)):
            raise RuntimeError("controlled Wine restart lost its owned display or prefix")

    STOP.checkpoint()
    verify_binding()
    path, strategy = wine_noble_lock(prefix, identity)
    print(f"controlled Wine restart lock strategy={strategy}", flush=True)
    try:
        for parent in (path.parent, path.parent.parent):
            info = parent.stat(follow_symlinks=False)
            if (not stat.S_ISDIR(info.st_mode) or info.st_uid != os.geteuid()
                    or stat.S_IMODE(info.st_mode) != 0o700):
                raise RuntimeError("controlled Wine restart blocked [server_lock_directory_unowned]")
        fd = os.open(path, os.O_RDWR | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError:
        raise RuntimeError("controlled Wine restart blocked [server_lock_path_unavailable]") from None
    try:
        held_identity = os.fstat(fd)

        def verify_lock():
            if (not stat.S_ISREG(held_identity.st_mode) or held_identity.st_uid != os.geteuid()
                    or stat.S_IMODE(held_identity.st_mode) != 0o600
                    or not os.path.samestat(held_identity, path.stat(follow_symlinks=False))):
                raise RuntimeError("controlled Wine restart lost the owned server lock")

        try:
            verify_lock()
        except OSError:
            raise RuntimeError("controlled Wine restart blocked [server_lock_lost]") from None
        if not wine_lock_is_held(fd):
            raise RuntimeError("controlled Wine restart found no active server lock")
        errors = wine_cleanup(prefix, require_stop=True)
        verify_binding()
        if wine_noble_lock(prefix, identity) != (path, strategy):
            raise RuntimeError("controlled Wine restart blocked [server_lock_route_changed]")
        try:
            verify_lock()
        except OSError:
            raise RuntimeError("controlled Wine restart blocked [server_lock_lost]") from None
        STOP.checkpoint()
        if errors:
            raise RuntimeError("controlled Wine restart unverified: " + "; ".join(errors))
        if wine_lock_is_held(fd):
            raise RuntimeError("controlled Wine restart did not release the server lock")
    finally:
        os.close(fd)


def finish_display(primary, process, number, auth_dir, wine_prefix):
    errors = []
    # Try all cleanup/verification operations regardless of earlier failures.
    if wine_prefix is not None:
        errors.extend(wine_cleanup(wine_prefix))
    if process is not None:
        try:
            wait_xvfb(process)
        except (OSError, subprocess.TimeoutExpired):
            errors.append("owned Xvfb child did not exit")
        if process.poll() is None:
            errors.append("owned Xvfb child still running")
    if any(os.path.lexists(p) for p in display_files(number)):
        errors.append("Xvfb socket or PID lock remains (left untouched)")
    try:
        shutil.rmtree(auth_dir)
    except OSError:
        errors.append("private Xvfb authority directory could not be removed")
    if os.path.lexists(auth_dir):
        errors.append("private Xvfb authority directory remains")
    if errors:
        detail = "; ".join(errors)
        if primary is None and STOP.error is None:
            raise RuntimeError(detail)
        print("Additional synthetic cleanup failure: " + detail, file=sys.stderr)


def bootstrap_wine():
    # Cancellation during the 45-second install probe cannot eat the
    # cleanup grace. Stop only this direct child; the prefix's independent
    # shutdown subsequently handles any Wine server started before that.
    STOP.checkpoint()
    argv = ["wineboot", "-u"]
    process = subprocess.Popen(argv)
    primary = None
    try:
        deadline = time.monotonic() + 45
        while True:
            STOP.checkpoint()
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise subprocess.TimeoutExpired(argv, 45)
            try:
                rc = process.wait(timeout=min(.2, remaining))
            except subprocess.TimeoutExpired:
                continue
            STOP.checkpoint()
            if rc != 0:
                raise subprocess.CalledProcessError(rc, argv)
            return
    except BaseException as exc:
        primary = exc
        raise
    finally:
        if process.returncode is None:
            try:
                process.kill()
                process.wait(timeout=2)
            except (OSError, subprocess.TimeoutExpired) as exc:
                if primary is None and STOP.error is None:
                    raise
                print(f"Additional synthetic Wine bootstrap cleanup failure: {exc}", file=sys.stderr)


def validate_prefix_identity(found, created):
    if (not stat.S_ISDIR(found.st_mode) or found.st_uid != os.geteuid()
            or stat.S_IMODE(found.st_mode) != 0o700
            or (found.st_dev, found.st_ino) != (created.st_dev, created.st_ino)):
        raise RuntimeError("Wine prefix is not the original owned private directory")


def registry_ready(directory):
    try:
        fd = os.open("system.reg", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
    except FileNotFoundError:
        return False
    except OSError as exc:
        raise RuntimeError("cannot open the private Wine system.reg without following links") from exc
    try:
        info = os.fstat(fd)
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid()
                or info.st_nlink != 1 or stat.S_IMODE(info.st_mode) & 0o022):
            raise RuntimeError("Wine system.reg is not an owned regular file")
        # Wine 9 writes the architecture on line four before the key data.
        # Inspect only that bounded header and never return registry values.
        with os.fdopen(fd, "rb", closefd=False) as source:
            header = [source.readline(1024).rstrip(b"\r\n") for _ in range(4)]
        if header[0] != b"WINE REGISTRY Version 2" or header[3] != b"#arch=win32":
            raise RuntimeError("committed Wine system.reg does not prove a Win32 prefix")
        return True
    finally:
        os.close(fd)


def await_win32_registry(prefix, created, seconds=35):
    # wineboot updates the in-memory registry. Wine 9 wineserver publishes
    # the regular file atomically on idle exit or its periodic flush. Probe
    # the exact private inode instead of sleeping blindly or trusting stdout.
    STOP.checkpoint()
    fd = os.open(prefix, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    waiter = None
    primary = None
    try:
        validate_prefix_identity(os.fstat(fd), created)
        deadline = time.monotonic() + seconds
        while True:
            STOP.checkpoint()
            validate_prefix_identity(prefix.stat(follow_symlinks=False), created)
            if registry_ready(fd):
                STOP.checkpoint()
                return
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise RuntimeError("Wine system.reg was not committed within the private readiness budget")
            if waiter is None:
                # Passive join only; this is not a request to kill wineserver.
                # WINEPREFIX chooses the server by the original directory.
                waiter = subprocess.Popen(["wineserver", "-w"],
                                          env=dict(os.environ, WINEPREFIX=str(prefix)),
                                          stdin=subprocess.DEVNULL)
            elif (rc := waiter.poll()) not in (None, 0):
                raise RuntimeError(f"private wineserver readiness wait failed: exit {rc}")
            time.sleep(min(.1, remaining))
    except BaseException as exc:
        primary = exc
        raise
    finally:
        os.close(fd)
        if waiter is not None and waiter.poll() is None:
            # Only retire the passive wait client, not the daemon selected
            # by it. Existing display cleanup still owns the private daemon.
            try:
                waiter.kill()
                waiter.wait(timeout=2)
            except (OSError, subprocess.TimeoutExpired) as exc:
                if primary is None and STOP.error is None:
                    raise
                print(f"Additional synthetic Wine readiness cleanup failure: {exc}", file=sys.stderr)


@contextlib.contextmanager
def isolated_display(run, depth, *, size=(640, 480)):
    if size != (640, 480) and (size, depth) != ((800, 600), 16):
        raise ValueError("invalid isolated display profile")
    screen_geometry = f"{size[0]}x{size[1]}"
    STOP.checkpoint()
    number = reserve_number()
    display = f":{number}"
    auth_dir = Path(tempfile.mkdtemp(prefix=f"xauthority-{depth}-", dir=run))
    process = None
    wine_prefix = None
    primary = None
    try:
        cookie, empty_cookie = auth_dir / "cookie", auth_dir / "no-cookie"
        cookie.touch(mode=0o600, exist_ok=False)
        empty_cookie.touch(mode=0o600, exist_ok=False)
        # Generated credential is local, short lived, and never an argv/log value.
        subprocess.run(["xauth", "-q", "-f", cookie, "source", "-"],
                       input=f"add {display} MIT-MAGIC-COOKIE-1 {secrets.token_hex(16)}\n",
                       text=True, capture_output=True, timeout=4, check=True)
        STOP.checkpoint()
        with (run / f"xvfb{depth}.log").open("xb") as log:
            process = subprocess.Popen(["Xvfb", display, "-screen", "0", f"{screen_geometry}x{depth}",
                                        "-nolisten", "tcp", "-auth", cookie],
                                       stdin=subprocess.DEVNULL, stdout=log, stderr=log)
        prefix = run / f"wine{depth}"
        prefix.mkdir(mode=0o700, exist_ok=False)
        prefix_identity = prefix.stat(follow_symlinks=False)
        os.environ.update(DISPLAY=display, XAUTHORITY=str(cookie), WINEPREFIX=str(prefix))
        lock, socket = display_files(number)
        end = time.monotonic() + 10
        while time.monotonic() < end and process.poll() is None:
            STOP.checkpoint()
            if lock.is_file() and socket.is_socket():
                if lock.read_text(encoding="ascii").strip() != str(process.pid):
                    raise RuntimeError("X display lock did not authenticate the owned child")
                try:
                    info = subprocess.run(["xdpyinfo"], text=True, capture_output=True, timeout=1)
                except subprocess.TimeoutExpired:
                    continue
                if info.returncode == 0:
                    if (not re.search(rf"dimensions:\s+{screen_geometry} pixels", info.stdout)
                            or not re.search(rf"depth of root window:\s+{depth} planes", info.stdout)):
                        raise RuntimeError("Xvfb resolution or depth mismatch")
                    break
            time.sleep(.08)
        else:
            raise RuntimeError("owned authenticated Xvfb failed to become ready")
        STOP.checkpoint()
        unauth = subprocess.run(["xdpyinfo"], timeout=4, capture_output=True,
                                env=dict(os.environ, XAUTHORITY=str(empty_cookie)))
        STOP.checkpoint()
        if unauth.returncode != 1:
            raise RuntimeError("empty-cookie X client was not demonstrably rejected")
        wine_prefix = prefix  # A failed wineboot can still leave a server.
        bootstrap_wine()
        await_win32_registry(prefix, prefix_identity)
        STOP.checkpoint()
        print(f"depth{depth}: private Win32 system.reg committed", flush=True)
        yield lambda: restart_private_wineserver(prefix, prefix_identity, display, cookie)
        STOP.checkpoint()
    except BaseException as exc:
        primary = exc
        raise
    finally:
        finish_display(primary, process, number, auth_dir, wine_prefix)
    STOP.checkpoint()


def observe_deadline(signum, frame):
    STOP.record("synthetic observation exceeded its checkpoint budget")


def main(out, depth, godot, xprobe, fixture, win32_order="normal-first", server_lifecycle="reuse"):
    if depth not in (16, 24):
        raise ValueError("unsupported synthetic display depth")
    if win32_order not in WIN32_ROLE_ORDERS:
        raise ValueError("unsupported synthetic Win32 role order")
    if server_lifecycle not in WIN32_SERVER_LIFECYCLES:
        raise ValueError("unsupported synthetic Win32 server lifecycle")
    result = Path(out)
    controlled = server_lifecycle == "restart-between"
    if controlled:
        verify_noble_wine()
    with isolated_display(result.parent, depth) as restart:
        if controlled and not callable(restart):
            raise RuntimeError("controlled Wine restart has no owned display")
        signal.signal(signal.SIGALRM, observe_deadline)
        signal.alarm(106 if controlled else 86)
        try:
            output = sample(depth, godot, xprobe, fixture, result.parent, win32_order,
                            restart_between=restart if controlled else None)
            STOP.checkpoint()
        finally:
            signal.alarm(0)
    STOP.checkpoint()
    result.write_text("\n".join(output) + "\n", encoding="utf-8")
    STOP.checkpoint()
    print(f"depth{depth}: synthetic fixtures observed; owned Wine/Xvfb/authority cleanup verified")


def sample(depth, godot, xprobe, fixture, run, win32_order="normal-first", *, restart_between=None):
    roles = WIN32_ROLE_ORDERS.get(win32_order)
    if roles is None:
        raise ValueError("unsupported synthetic Win32 role order")
    enable_subreaper()
    # Both roles share the same authorized display and prefix. A manual
    # crossover changes only launch order, never the role's observations
    # or which fixture must fail the independent wipe comparison.
    print(f"depth{depth}: Win32 role order {' then '.join(roles)}", flush=True)
    win32 = {}
    for index, role in enumerate(roles):
        if index == 1 and restart_between is not None:
            print(f"depth{depth}: controlled restart after {roles[0]} before {role}", flush=True)
            restart_between()
            print(f"depth{depth}: private wineserver lock released; same prefix and display", flush=True)
        omit = role == "win32-omit"
        args = ["wine", fixture, "omit-reveal"] if omit else ["wine", fixture]
        win32[role] = collect(args, "Urgal Synthetic Win32", xprobe,
                              OMITTED if omit else EXPECTED, 8, run, depth, role)
    native, omitted = win32["win32"], win32["win32-omit"]
    if divergences(native, EXPECTED, 8) or divergences(omitted, EXPECTED, 8) != ["wipe"]:
        raise RuntimeError("public oracle did not independently isolate the omitted intermediate frame")
    output = [f"depth={depth}", f"win32={native}", f"win32_omit={omitted}"]
    if depth == 24:
        port = collect([godot, "--display-driver", "x11", "--audio-driver", "Dummy",
                        "--rendering-method", "gl_compatibility", "--position", "0,0",
                        "--resolution", "640x480", "--script",
                        "res://tools/hosted_synthetic/title_driver.gd"],
                       GODOT_X11_TITLE, xprobe, EXPECTED, 2, run, depth, "godot")
        if divergences(native, port, 10) or divergences(omitted, port, 10) != ["wipe"]:
            raise RuntimeError("paired observations did not isolate omitted wipe")
        output.append(f"godot={port}")
    return output


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, interrupted)
    try:
        main(sys.argv[1], int(sys.argv[2]), *sys.argv[3:])
        STOP.checkpoint()
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
        print(f"Synthetic observation BLOCKED: {exc}", file=sys.stderr)
        sys.exit(1)
