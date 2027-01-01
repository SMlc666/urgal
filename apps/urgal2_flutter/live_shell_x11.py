"""Real bundled shell -> native generated window witness on isolated Xvfb.

Samples only the known generated red/green fixture, never commercial imagery.
A requested backend is not an independent adapter identity claim: native2's
separate physical software-backend smoke is the adapter identity proof.
"""
from __future__ import annotations

import ctypes
import json
import os
from pathlib import Path
import re
import signal
import struct
import subprocess
import sys
import tempfile
import threading
import time

SHELL_TITLE = r"^urgal2_shell$"
PLAYER_TITLE = r"^Urgal native generated player$"


def require(value: bool, message: str) -> None:
    if not value:
        raise RuntimeError(message)


def command(*args: str, check: bool = True, timeout: float = 3) -> subprocess.CompletedProcess:
    return subprocess.run(args, check=check, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, timeout=timeout)


def poll(predicate, description: str, seconds: float = 20):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        result = predicate()
        if result:
            return result
        time.sleep(0.05)
    raise RuntimeError(f"missing observed {description}")


def windows(title: str) -> list[str]:
    result = command("xdotool", "search", "--onlyvisible", "--name", title, check=False)
    require(result.returncode in (0, 1), "X11 search failed")
    return result.stdout.decode("ascii").split()


def unique_window(title: str) -> str | None:
    found = windows(title)
    require(len(found) <= 1, f"multiple visible windows matching {title}")
    return found[0] if found else None


def focus(wid: str) -> None:
    command("xdotool", "windowactivate", "--sync", wid)
    require(command("xdotool", "getactivewindow").stdout.strip() == wid.encode(),
            "wrong X11 active window")


def key(wid: str, name: str) -> None:
    focus(wid)
    # One normal input edge only, no repeated retries or target-message injection.
    command("xdotool", "key", "--clearmodifiers", name)


def direct_children(pid: int) -> set[int]:
    result: set[int] = set()
    # Dart may spawn the process from a worker thread. Prefer Linux's direct
    # task-child list; some minimal kernels omit CONFIG_CHECKPOINT_RESTORE.
    # The fallback inspects only process parent IDs, never ambient argv/data.
    lists = list(Path(f"/proc/{pid}/task").glob("*/children"))
    if lists:
        for entry in lists:
            try:
                result.update(map(int, entry.read_text().split()))
            except FileNotFoundError:
                continue
        return result
    for entry in Path("/proc").iterdir():
        if not entry.name.isdecimal():
            continue
        try:
            # stat field 2 is parenthesized and may contain spaces/parentheses.
            fields = (entry / "stat").read_text().rsplit(")", 1)[1].split()
            if int(fields[1]) == pid:  # field 4, PPid
                result.add(int(entry.name))
        except (FileNotFoundError, PermissionError, IndexError, ValueError):
            continue
    return result


# The harness owns only its short-lived generated subprocess sessions. A
# Linux subreaper adopts native grandchildren if their Flutter parent crashes;
# pidfds avoid signalling a numeric PID that has been reused. No ambient
# process scan or unchecked killpg is needed.
def become_subreaper() -> None:
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.prctl(36, 1, 0, 0, 0) != 0:  # PR_SET_CHILD_SUBREAPER
        raise OSError(ctypes.get_errno(), "cannot adopt generated child exits")


def owned_members(session_id: int) -> set[int]:
    members = set()
    for pid in direct_children(os.getpid()):
        try:
            if os.getsid(pid) == session_id and os.getpgid(pid) == session_id:
                members.add(pid)
        except ProcessLookupError:
            pass
    return members


def signal_owned_member(pid: int, session_id: int) -> bool:
    try:
        fd = os.pidfd_open(pid)
    except ProcessLookupError:
        return False
    try:
        # Revalidate ownership after opening the stable kernel process handle.
        if pid not in owned_members(session_id):
            return False
        signal.pidfd_send_signal(fd, signal.SIGKILL)
        return True
    except ProcessLookupError:
        return False
    finally:
        os.close(fd)


class OwnedSession:
    def __init__(self, proc: subprocess.Popen):
        self.proc = proc
        self.session_id = proc.pid
        self.cleaned = False
        # A new session is created by Popen, not by a user-supplied group ID.

    def cleanup(self) -> int:
        if self.cleaned:
            return 0
        deadline = time.monotonic() + 1.5
        signalled: set[int] = set()
        while time.monotonic() < deadline:
            # poll() reaps the recorded leader only, never an unrelated process.
            self.proc.poll()
            members = owned_members(self.session_id)
            if not members:
                require(self.proc.poll() is not None, "owned session leader not retired")
                self.cleaned = True
                return len(signalled)
            for pid in members:
                if signal_owned_member(pid, self.session_id):
                    signalled.add(pid)
                if pid != self.proc.pid:
                    # Our adopted generated descendants, not Popen's leader.
                    try:
                        os.waitpid(pid, os.WNOHANG)
                    except ChildProcessError:
                        pass
            time.sleep(0.02)
        raise RuntimeError("owned generated process session did not retire within cleanup deadline")


class OwnedGroups:
    def __init__(self):
        become_subreaper()
        self.groups: list[OwnedSession] = []
        self.spawning = False
        self.cleaning = False
        self.interrupted = False

    def interrupt(self, signum, _frame) -> None:
        if self.interrupted or self.cleaning:
            return
        self.interrupted = True
        # Do not raise between fork/exec and recording ownership. The bounded
        # known executable spawn returns, then we unwind its registered group.
        if not self.spawning:
            raise InterruptedError(f"generated shell witness interrupted ({signum})")

    def spawn(self, argv: list[str], **kwargs) -> OwnedSession:
        self.spawning = True
        try:
            proc = subprocess.Popen(argv, start_new_session=True, **kwargs)
            group = OwnedSession(proc)
            self.groups.append(group)
            require(proc.pid in owned_members(group.session_id), "new subprocess session not owned")
        finally:
            self.spawning = False
        if self.interrupted:
            raise InterruptedError("generated shell witness interrupted during spawn")
        return group

    def cleanup(self) -> None:
        self.cleaning = True
        failures = []
        for group in reversed(self.groups):
            try:
                group.cleanup()
            except Exception as error:
                failures.append(str(error))
        require(not failures, "; ".join(failures))

def native_child(shell_pid: int, executable: Path, session_id: int) -> int | None:
    matches = []
    for pid in direct_children(shell_pid):
        try:
            path = Path(os.readlink(f"/proc/{pid}/exe"))
            if path != executable:
                continue
            argv = Path(f"/proc/{pid}/cmdline").read_bytes().rstrip(b"\0").split(b"\0")
        except FileNotFoundError:
            continue
        expected = [os.fsencode(executable), b"window-player", b"--session-id",
                    str(session_id).encode(), b"--generated"]
        require(argv == expected, "unexpected bundled native child arguments")
        matches.append(pid)
    require(len(matches) <= 1, "overlapping native player processes")
    return matches[0] if matches else None


def associated_window(wid: str, pid: int) -> None:
    # GTK and winit normally advertise _NET_WM_PID; when the isolated native
    # window lacks it, the unique generated title + exact owned child still
    # identifies the only candidate in this dedicated Xvfb display.
    result = command("xdotool", "getwindowpid", wid, check=False)
    if result.returncode == 0:
        require(int(result.stdout) == pid, "wrong window process identity")


def colors_from_xwd(data: bytes) -> tuple[tuple[int, int, int], tuple[int, int, int]] | None:
    """Admit only bounded standard XWD ZPixmap TrueColor 24/32-bit captures."""
    if len(data) < 100:
        return None
    h = struct.unpack_from(">25I", data)
    header, version, fmt, depth, width, height, xoff, byte_order = h[:8]
    bpp, stride, visual, red, green, blue = h[11:17]
    ncolors = h[19]
    if not (100 <= header <= 65536 and version == 7 and fmt == 2 and depth in (24, 32)
            and 32 <= width <= 2048 and 32 <= height <= 2048 and xoff == 0
            and byte_order in (0, 1) and bpp in (24, 32) and visual == 4
            and ncolors <= 65536 and stride >= width * (bpp // 8)
            and (red, green, blue) == (0xff0000, 0x00ff00, 0x0000ff)):
        return None
    start = header + ncolors * 12
    if len(data) != start + stride * height:
        return None
    order = "little" if byte_order == 0 else "big"
    def sample(x: int, y: int) -> tuple[int, int, int]:
        at = start + y * stride + x * (bpp // 8)
        pixel = int.from_bytes(data[at:at + bpp // 8], order)
        return ((pixel & red) >> 16, (pixel & green) >> 8, pixel & blue)
    def uniform(mid: int):
        values = {sample(mid + dx, height // 2 + dy)
                  for dx in (-2, 0, 2) for dy in (-2, 0, 2)}
        return next(iter(values)) if len(values) == 1 else None
    left, right = uniform(width // 4), uniform(3 * width // 4)
    return (left, right) if left is not None and right is not None else None


RED, GREEN = (255, 0, 0), (0, 255, 0)


def wait_colors(wid: str, expected) -> None:
    def observed():
        result = command("xwd", "-silent", "-id", wid, check=False)
        return result.returncode == 0 and colors_from_xwd(result.stdout) == expected
    poll(observed, f"generated same-window colors {expected}", 8)


class Shell:
    def __init__(self, exe: Path, env: dict[str, str], groups: OwnedGroups):
        self.owned = groups.spawn([str(exe), "--generated-smoke-receipts"],
                                  env=env, stdin=subprocess.DEVNULL,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.proc = self.owned.proc
        self.receipts: list[str] = []
        self.errors: list[str] = []
        self.stderr_tail = b""
        self.lock = threading.Lock()
        self.threads = [threading.Thread(target=self._stdout, daemon=True),
                        threading.Thread(target=self._stderr, daemon=True)]
        for thread in self.threads:
            thread.start()

    def _stdout(self) -> None:
        assert self.proc.stdout is not None
        while raw := self.proc.stdout.readline(4097):
            with self.lock:
                if len(raw) > 4096 or not raw.endswith(b"\n"):
                    self.errors[:] = ["malformed shell stdout"]
                elif raw.startswith(b"SHELL/1 "):
                    if len(raw) > 128 or len(self.receipts) >= 256:
                        self.errors[:] = ["oversized shell receipt"]
                    else:
                        try:
                            self.receipts.append(raw[:-1].decode("ascii"))
                        except UnicodeDecodeError:
                            self.errors[:] = ["non-ASCII shell receipt"]

    def _stderr(self) -> None:
        assert self.proc.stderr is not None
        while raw := self.proc.stderr.read(4096):
            self.stderr_tail = (self.stderr_tail + raw)[-4096:]

    def seen(self, text: str) -> int:
        with self.lock:
            require(not self.errors, str(self.errors))
            require(not any(x.startswith("SHELL/1 FAILED ") for x in self.receipts),
                    "shell reported session failure")
            return self.receipts.count(f"SHELL/1 {text}")

    def wait(self, text: str, minimum: int = 1, seconds: float = 25) -> None:
        def observed():
            require(self.proc.poll() is None, "shell exited before receipt")
            return self.seen(text) >= minimum
        poll(observed, f"shell receipt {text}", seconds)

    def retire(self, wid: str) -> None:
        key(wid, "alt+F4")
        require(self.proc.wait(timeout=10) == 0, "shell unclean exit")
        for thread in self.threads:
            thread.join(timeout=3)
        require(not any(t.is_alive() for t in self.threads), "shell pipes not drained")

    def cleanup(self, *, expect_retired: bool = False) -> None:
        killed = self.owned.cleanup()
        if self.stderr_tail:
            print(self.stderr_tail.decode(errors="replace"), file=sys.stderr)
        if expect_retired:
            require(killed == 0, "shell left an owned subprocess after clean retirement")


def history(path: Path, count: int) -> None:
    if count == 0:
        require(not path.exists(), "history written before clean completion")
        return
    raw = json.loads(path.read_text(encoding="utf-8"))
    require(set(raw) == {"version", "generatedDemo"} and type(raw["version"]) is int
            and raw["version"] == 1, "wrong durable library version")
    entry = raw["generatedDemo"]
    require(set(entry) == {"completedSessions", "lastCompletedUtc"}
            and type(entry["completedSessions"]) is int and entry["completedSessions"] == count
            and isinstance(entry["lastCompletedUtc"], str)
            and re.fullmatch(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3,6}Z",
                             entry["lastCompletedUtc"]) is not None, "wrong durable history")


def run(bundle: Path, backend: str) -> None:
    require(backend in ("vulkan", "gl") and os.environ.get("WGPU_BACKEND") == backend,
            "unexpected backend configuration")
    # Refuse an ordinary user desktop, even if a title happens to match.
    display = re.fullmatch(r":(\d+)(?:\.0)?", os.environ.get("DISPLAY", ""))
    require(os.environ.get("URGAL2_GENERATED_XVFB") == "1" and display is not None,
            "isolated generated Xvfb wrapper required")
    server_pid = int(Path(f"/tmp/.X{display.group(1)}-lock").read_text().strip())
    server = Path(f"/proc/{server_pid}")
    require(server.stat().st_uid == os.getuid() and Path(os.readlink(server / "exe")).name == "Xvfb",
            "display is not this runner's Xvfb")
    require(b"-nolisten\0tcp\0" in (server / "cmdline").read_bytes(), "Xvfb TCP must be disabled")
    authority = Path(os.environ["XAUTHORITY"])
    require(authority.is_file() and authority.stat().st_uid == os.getuid(), "private X authority required")
    executable = (bundle / "libexec/urgal-native-runtime").resolve(strict=True)
    shell_exe = (bundle / "urgal2_shell").resolve(strict=True)
    require(not windows(SHELL_TITLE) and not windows(PLAYER_TITLE), "display not clean")
    with tempfile.TemporaryDirectory(prefix="urgal2-shell-generated-") as temp:
        root = Path(temp)
        runtime = root / "runtime"
        runtime.mkdir(mode=0o700)
        env = dict(os.environ, XDG_DATA_HOME=str(root / "appdata"),
                   XDG_RUNTIME_DIR=str(runtime), GTK_USE_PORTAL="0")
        path = root / "appdata/urgal2/library-v1.json"
        groups = OwnedGroups()
        # Inner deadline leaves time to reap our subprocesses before the
        # external timeout can escalate to SIGKILL. TERM/INT unwind finally.
        old = {sig: signal.signal(sig, groups.interrupt)
               for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGALRM)}
        signal.setitimer(signal.ITIMER_REAL, 150)
        shell: Shell | None = None
        try:
            wm = groups.spawn(["openbox", "--sm-disable"], env=env,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).proc
            # Wait for the actual EWMH window manager before creating the app.
            def wm_ready():
                require(wm.poll() is None, "window manager exited")
                return b"window id #" in command("xprop", "-root", "_NET_SUPPORTING_WM_CHECK",
                                                    check=False).stdout
            poll(wm_ready, "window manager", 10)
            shell = Shell(shell_exe, env, groups)
            shell.wait("LIBRARY 0")
            shell.wait("PLAY_FOCUSED 0")
            wid = poll(lambda: unique_window(SHELL_TITLE), "Flutter window")
            associated_window(wid, shell.proc.pid)
            history(path, 0)
            for session_id in (1, 2):
                key(wid, "Return")
                shell.wait(f"STARTING {session_id}")
                shell.wait(f"READY {session_id}")
                pid = poll(lambda: native_child(shell.proc.pid, executable, session_id),
                           "exact bundled native child")
                player = poll(lambda: unique_window(PLAYER_TITLE), "native generated window")
                associated_window(player, pid)
                history(path, session_id - 1)
                focus(player)
                wait_colors(player, (GREEN, RED))
                key(player, "Return")
                wait_colors(player, (RED, GREEN))
                require(native_child(shell.proc.pid, executable, session_id) == pid
                        and unique_window(PLAYER_TITLE) == player,
                        "input witness did not stay in exact native session")
                if session_id == 1:
                    shell.wait("CLOSE_FOCUSED 1")
                    key(wid, "Return")
                    shell.wait("CLOSE_REQUESTED 1")
                else:
                    key(player, "alt+F4")
                shell.wait(f"COMPLETED {session_id} {session_id}")
                shell.wait(f"IDLE {session_id}")
                poll(lambda: not windows(PLAYER_TITLE) and
                      not native_child(shell.proc.pid, executable, session_id), "native retirement")
                history(path, session_id)
                for receipt in (f"STARTING {session_id}", f"READY {session_id}",
                                f"COMPLETED {session_id} {session_id}", f"IDLE {session_id}"):
                    require(shell.seen(receipt) == 1, f"duplicate or missing lifecycle {receipt}")
                require(shell.seen(f"CLOSE_REQUESTED {session_id}") == (1 if session_id == 1 else 0),
                        "wrong close ownership")
                if session_id == 1:
                    shell.wait("PLAY_FOCUSED 1")
            shell.retire(wid)
            shell.cleanup(expect_retired=True)
            shell = Shell(shell_exe, env, groups)
            shell.wait("LIBRARY 2")
            shell.wait("PLAY_FOCUSED 0")
            wid = poll(lambda: unique_window(SHELL_TITLE), "reopened Flutter window")
            associated_window(wid, shell.proc.pid)
            history(path, 2)
            require(not windows(PLAYER_TITLE), "native process survived shell restart")
            shell.retire(wid)
            shell.cleanup(expect_retired=True)
            history(path, 2)
        finally:
            groups.cleaning = True
            signal.setitimer(signal.ITIMER_REAL, 0)
            try:
                groups.cleanup()
            finally:
                for sig, handler in old.items():
                    signal.signal(sig, handler)
    print(f"urgal2 shell PASS configured_backend={backend} starts=2 input_flips=2 "
          "shell_close=1 native_close=1 reopened_count=2")


if __name__ == "__main__":
    require(len(sys.argv) == 3, "usage: live_shell_x11.py BUNDLE vulkan|gl")
    run(Path(sys.argv[1]).resolve(strict=True), sys.argv[2])
