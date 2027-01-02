"""Real bundled shell -> native generated window witness on isolated Xvfb.

Samples only the known generated red/green fixture, never commercial imagery.
A requested backend is not an independent adapter identity claim: native2's
separate physical software-backend smoke is the adapter identity proof.
"""
from __future__ import annotations

import ctypes
import functools
import importlib.util
import json
import math
import os
from pathlib import Path
import re
import signal
import resource
import struct
import subprocess
import sys
import tempfile
import threading
import time

SHELL_TITLE = r"^urgal2_shell$"
PLAYER_TITLE = r"^Urgal native generated player$"
DIRECT = {
    "siglus": ("F2", "--generated-siglus", r"^Urgal native generated Siglus player$", 57600, "library-siglus-v1.json"),
    "ethornell": ("F3", "--generated-ethornell", r"^Urgal native generated Ethornell player$", 76800, "library-ethornell-v1.json"),
    "entis": ("F5", "--generated-entis", r"^Urgal native generated Entis player$", None, "library-entis-v1.json"),
}
BLACK = (0, 0, 0)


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

def native_argv(executable: Path, session_id: int, engine: str = "demo") -> list[bytes]:
    require(engine == "demo" or engine in DIRECT, "unsupported generated native choice")
    flag = "--generated" if engine == "demo" else DIRECT[engine][1]
    return [os.fsencode(executable), b"window-player", b"--session-id", str(session_id).encode(), flag.encode()]


def native_child(shell_pid: int, executable: Path, session_id: int, engine: str = "demo") -> int | None:
    matches = []
    for pid in direct_children(shell_pid):
        try:
            path = Path(os.readlink(f"/proc/{pid}/exe"))
            if path != executable:
                continue
            argv = Path(f"/proc/{pid}/cmdline").read_bytes().rstrip(b"\0").split(b"\0")
        except FileNotFoundError:
            continue
        expected = native_argv(executable,session_id,engine)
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


def crash_frames(exe: Path, directory: Path, pid: int) -> str:
    # Only inspect a local core from this private generated launch directory.
    # Never upload the dump or print process memory, arguments or locals.
    try:
        for name in (f"core.{pid}", "core"):
            core = directory / name
            if core.is_symlink() or not core.is_file():
                continue
            result = subprocess.run(
                ["gdb", "-nx", "-nh", "-batch", "-iex", "set auto-load off",
                 "-iex", "set debuginfod enabled off", "-ex", "set print frame-arguments none",
                 "-ex", "bt 24", str(exe), str(core)],
                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=12,
            )
            frames = [line[:300] for line in result.stdout.decode(errors="replace").splitlines()
                      if re.match(r"^#[0-9]+ +", line)]
            if frames:
                return "\n".join(frames[:24])
        return "no local stack available"
    except (OSError, subprocess.SubprocessError) as error:
        return f"stack unavailable ({type(error).__name__})"


class Shell:
    def __init__(self, exe: Path, env: dict[str, str], groups: OwnedGroups):
        self.exe = exe.resolve()
        self.crash_dir = tempfile.TemporaryDirectory(prefix="urgal2-retire-")
        self.started_monotonic = time.monotonic()
        self.owned = groups.spawn([str(self.exe), "--generated-smoke-receipts"],
                                  cwd=self.crash_dir.name,
                                  env=env, stdin=subprocess.DEVNULL,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.proc = self.owned.proc
        self.receipts: list[str] = []
        self.errors: list[str] = []
        self.stderr_tail = b""
        self._stderr_printed = False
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
        while raw := self.proc.stderr.read1(4096):
            with self.lock:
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

    def _retirement_diagnostic(self, phase: str, *, wait_s: float | None = None) -> str:
        code = self.proc.poll()
        signal_name = "-"
        if code is not None and code < 0:
            try:
                signal_name = signal.Signals(-code).name
            except ValueError:
                signal_name = "unknown"
        elapsed_s = max(0.0, time.monotonic() - self.started_monotonic)
        wait_text = "-" if wait_s is None else f"{max(0.0, wait_s):.3f}"
        with self.lock:
            receipts = list(self.receipts[-8:])
            errors = list(self.errors)
            stderr_tail = self.stderr_tail[-4096:]
        stderr_text = stderr_tail.decode("utf-8", errors="replace")
        return (f"phase={phase} pid={self.proc.pid} exit={code} signal={signal_name} "
                f"elapsed_s={elapsed_s:.3f} wait_s={wait_text} "
                f"owned_remaining={sorted(owned_members(self.owned.session_id))} "
                f"pipes_alive={[t.is_alive() for t in self.threads]} "
                f"last_receipts={receipts!r} receipt_errors={errors!r} "
                f"stderr_tail={stderr_text!r}")

    def _wait_retired(self, phase: str) -> None:
        wait_started = time.monotonic()
        try:
            code = self.proc.wait(timeout=10)
        except subprocess.TimeoutExpired as error:
            wait_s = time.monotonic() - wait_started
            raise RuntimeError("shell retirement timeout: " +
                               self._retirement_diagnostic(phase, wait_s=wait_s)) from error
        wait_s = time.monotonic() - wait_started
        # Capture the tail from an exited process before reporting its actual
        # status. A surviving descendant may hold a pipe open: still bounded,
        # still a failure, and cleanup reaps only the recorded owned group.
        for thread in self.threads:
            thread.join(timeout=3)
        detail = self._retirement_diagnostic(phase, wait_s=wait_s)
        if code == -signal.SIGSEGV:
            detail += "\n" + crash_frames(self.exe, Path(self.crash_dir.name), self.proc.pid)
        require(code == 0, "shell unclean exit: " + detail)
        require(not any(t.is_alive() for t in self.threads), "shell pipes not drained: " + detail)
        with self.lock:
            require(not self.errors, "shell malformed final receipts: " + detail)
            require(not any(x.startswith("SHELL/1 FAILED ") for x in self.receipts),
                    "shell reported final session failure: " + detail)

    def retire(self, wid: str, phase: str) -> None:
        associated_window(wid, self.proc.pid)
        if self.proc.poll() is not None:
            stderr_thread = self.threads[1]
            if stderr_thread.is_alive():
                stderr_thread.join(timeout=1)
            raise RuntimeError("shell exited before retirement: " +
                               self._retirement_diagnostic(phase))
        try:
            key(wid, "alt+F4")
        except (RuntimeError, subprocess.SubprocessError) as error:
            if self.proc.poll() is not None:
                self.threads[1].join(timeout=1)
            raise RuntimeError("shell retirement input failed: " +
                               self._retirement_diagnostic(phase)) from error
        self._wait_retired(phase)

    def emit_stderr(self) -> None:
        if self._stderr_printed:
            return
        stderr_thread = self.threads[1]
        if self.proc.poll() is not None and stderr_thread.is_alive():
            stderr_thread.join(timeout=1)
        with self.lock:
            tail = self.stderr_tail[-4096:]
        self.crash_dir.cleanup()
        self._stderr_printed = True
        if tail:
            print(tail.decode("utf-8", errors="replace"), file=sys.stderr)

    def cleanup(self, *, expect_retired: bool = False) -> None:
        killed = self.owned.cleanup()
        self.emit_stderr()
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


def history_paths(root: Path) -> dict[str, Path]:
    paths = {engine: root / spec[4] for engine, spec in DIRECT.items()}
    paths.update(demo=root / "library-v1.json", hy=root / "library-hy-v1.json")
    return paths


def history_snapshot(paths: dict[str, Path], active: str | None) -> dict[str, bytes | None]:
    snapshot = {}
    for engine, path in paths.items():
        if engine == active:
            continue
        require(not path.is_symlink(), "unexpected generated history symlink")
        try:
            with path.open("rb") as source:
                value = source.read(65537)  # Match the typed shell's 64 KiB bound.
            require(len(value) <= 65536, "generated history exceeds byte bound")
        except FileNotFoundError:
            value = None
        snapshot[engine] = value
    return snapshot


def select_engine(shell: Shell, wid: str, engine: str, history_count: int, previous_id: int) -> None:
    selected = f"SELECTED {engine}"
    library = f"LIBRARY {history_count}"
    focused = f"PLAY_FOCUSED {previous_id}"
    prior = [shell.seen(receipt) for receipt in (selected, library, focused)]
    key(wid, "F1" if engine == "demo" else DIRECT[engine][0])
    for receipt, count in zip((selected, library, focused), prior):
        shell.wait(receipt, minimum=count+1)


def direct_window(shell: Shell, executable: Path, session_id: int, engine: str, wid: str, pid: int) -> None:
    require(native_child(shell.proc.pid,executable,session_id,engine)==pid,
            "generated direct process identity changed")
    require(unique_window(DIRECT[engine][2])==wid and command("xdotool","getwindowpid",wid).stdout.strip()==str(pid).encode(),
            "generated direct window is not exact recorded process")


def siglus_motion(shell: Shell, executable: Path, session_id: int, wid: str, pid: int) -> None:
    geometry=dict(line.split("=",1) for line in command("xdotool","getwindowgeometry","--shell",wid).stdout.decode().splitlines() if "=" in line)
    w,h=int(geometry['WIDTH']),int(geometry['HEIGHT'])
    require(w>=32 and h>=32,"direct target too small")
    points=[(3*w//4,3*h//4),(w//4,h//4)]
    pointer=dict(line.split("=",1) for line in command("xdotool","getmouselocation","--shell").stdout.decode().splitlines() if "=" in line)
    if (int(pointer['X']),int(pointer['Y']))==(int(geometry['X'])+points[0][0],int(geometry['Y'])+points[0][1]):
        points[0]=(w//2,h//2)
    for x,y in points:
        lx,ly=math.floor(x*1280/w+.5),math.floor(y*720/h+.5)
        receipt=f"ENGINE {session_id} siglus INPUT {lx} {ly}"
        prior=shell.seen(receipt)
        direct_window(shell,executable,session_id,"siglus",wid,pid)
        command("xdotool","mousemove","--window",wid,str(x),str(y))
        shell.wait(receipt,minimum=prior+1)


@functools.lru_cache(maxsize=1)
def entis_witness():
    # Reuse the native Entis acceptance's independent generated-pixel oracle
    # and full TrueColor parser. Lazy import avoids the native Siglus helper's
    # reciprocal import of this module for its existing sample parser.
    path = Path(__file__).resolve().parents[2] / "native/runtime2/spikes/entis-window-player-x11.py"
    spec = importlib.util.spec_from_file_location("shell_entis_pixels", path)
    require(spec is not None and spec.loader is not None, "missing generated Entis witness")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def wait_entis_pixels(wid: str, stage: int) -> None:
    witness = entis_witness()
    # The fixed generated native player starts at 320x240. Require the full
    # exact RGB image, not a coincidental center pixel or a diagnostic alone.
    expected = witness.expected_pixels(320, 240, stage)
    def observed():
        result = command("xwd", "-silent", "-id", wid, check=False)
        return result.returncode == 0 and witness.hy.exact_rgb_xwd(result.stdout, 320, 240, expected)
    poll(observed, f"generated Entis stage {stage} full window pixels", 8)


def run_direct_choices(shell: Shell,wid: str,executable: Path,history_root: Path,backend: str) -> None:
    paths=history_paths(history_root)
    counts={engine:0 for engine in DIRECT}
    previous_id=2
    expected_backend="Vulkan" if backend=="vulkan" else "Gl"
    for engine in DIRECT:
        select_engine(shell,wid,engine,0,previous_id)
        history(paths[engine],0)
        for iteration in (1,2):
            session_id=previous_id+1
            inactive=history_snapshot(paths,engine)
            key(wid,"Return")
            shell.wait(f"STARTING {session_id}")
            shell.wait(f"READY {session_id}")
            pid=poll(lambda:native_child(shell.proc.pid,executable,session_id,engine),"exact direct native child")
            player=poll(lambda:unique_window(DIRECT[engine][2]),"direct native player window")
            direct_window(shell,executable,session_id,engine,player,pid)
            history(paths[engine],iteration-1)
            frame_marker=(f"ENGINE {session_id} entis TARGET {expected_backend}" if engine=="entis"
                          else f"ENGINE {session_id} {engine} FRAME {DIRECT[engine][3]} {expected_backend}")
            shell.wait(frame_marker)
            if engine=="entis":
                # Attempt to leave the active Entis generation from its
                # shell. The same native child and history owner must remain.
                selected_demo=shell.seen("SELECTED demo")
                key(wid,"F1")
                direct_window(shell,executable,session_id,engine,player,pid)
                history(paths[engine],iteration-1)
                focus(player)
                shell.wait(f"ENGINE {session_id} entis STAGE 0")
                wait_entis_pixels(player,0)
                for stage in (1,2):
                    receipt=f"ENGINE {session_id} entis STAGE {stage}"
                    require(shell.seen(receipt)==0,"Entis stage arrived before input")
                    direct_window(shell,executable,session_id,engine,player,pid)
                    key(player,"Return")
                    shell.wait(receipt)
                    wait_entis_pixels(player,stage)
                require(shell.seen("SELECTED demo")==selected_demo,"active Entis selection changed")
            else:
                focus(player)
                wait_colors(player,(BLACK,BLACK))
                if engine=="siglus":
                    siglus_motion(shell,executable,session_id,player,pid)
                else:
                    receipt=f"ENGINE {session_id} ethornell INPUT_STORED"
                    require(shell.seen(receipt)==0,"generated Ethornell stored before input")
                    direct_window(shell,executable,session_id,engine,player,pid)
                    key(player,"Return")
                    shell.wait(receipt)
            direct_window(shell,executable,session_id,engine,player,pid)
            if iteration==1:
                shell.wait(f"CLOSE_FOCUSED {session_id}")
                key(wid,"Return")
                shell.wait(f"CLOSE_REQUESTED {session_id}")
            else:
                key(player,"alt+F4")
            shell.wait(f"COMPLETED {session_id} {iteration}")
            shell.wait(f"IDLE {session_id}")
            marker="SAVED" if engine=="siglus" else "RETIRED 2" if engine=="entis" else "CLOSED"
            shell.wait(f"ENGINE {session_id} {engine} {marker}")
            poll(lambda:not windows(DIRECT[engine][2]) and not native_child(shell.proc.pid,executable,session_id,engine),"direct native retirement")
            counts[engine]=iteration
            for choice,count in counts.items():
                history(paths[choice],count)
            history(history_root/"library-v1.json",2)
            history(history_root/"library-hy-v1.json",0)
            require(history_snapshot(paths,engine)==inactive,"inactive generated history bytes changed")
            exact=(f"STARTING {session_id}",f"READY {session_id}",f"COMPLETED {session_id} {iteration}",f"IDLE {session_id}",frame_marker,f"ENGINE {session_id} {engine} {marker}")
            if engine=="ethornell":
                exact += (f"ENGINE {session_id} ethornell INPUT_STORED",)
            if engine=="entis":
                exact += tuple(f"ENGINE {session_id} entis STAGE {stage}" for stage in (0,1,2))
            for receipt in exact:
                require(shell.seen(receipt)==1,f"duplicate or missing direct lifecycle {receipt}")
            require(shell.seen(f"CLOSE_REQUESTED {session_id}")== (1 if iteration==1 else 0),"wrong direct close ownership")
            shell.wait(f"PLAY_FOCUSED {session_id}")
            previous_id=session_id


def run(bundle: Path, backend: str) -> None:
    require(backend in ("vulkan", "gl") and os.environ.get("WGPU_BACKEND") == backend,
            "unexpected backend configuration")
    # Refuse an ordinary user desktop, even if a title happens to match.
    # Enable private postmortem collection only for the isolated witness.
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
    require(not windows(SHELL_TITLE) and not windows(PLAYER_TITLE) and not any(windows(spec[2]) for spec in DIRECT.values()), "display not clean")
    with tempfile.TemporaryDirectory(prefix="urgal2-shell-generated-") as temp:
        root = Path(temp)
        _, hard = resource.getrlimit(resource.RLIMIT_CORE)
        resource.setrlimit(resource.RLIMIT_CORE, (hard, hard))
        print("generated core pattern:", Path("/proc/sys/kernel/core_pattern").read_text().strip()[:100],
              "limit:", hard, flush=True)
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
        signal.setitimer(signal.ITIMER_REAL, 210)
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
            paths = history_paths(path.parent)
            for session_id in (1, 2):
                inactive = history_snapshot(paths, "demo")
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
                require(history_snapshot(paths, "demo") == inactive,
                        "inactive generated history bytes changed")
                for receipt in (f"STARTING {session_id}", f"READY {session_id}",
                                f"COMPLETED {session_id} {session_id}", f"IDLE {session_id}"):
                    require(shell.seen(receipt) == 1, f"duplicate or missing lifecycle {receipt}")
                require(shell.seen(f"CLOSE_REQUESTED {session_id}") == (1 if session_id == 1 else 0),
                        "wrong close ownership")
                if session_id == 1:
                    shell.wait("PLAY_FOCUSED 1")
            shell.wait("PLAY_FOCUSED 2")
            run_direct_choices(shell,wid,executable,path.parent,backend)
            finished_history = history_snapshot(paths, None)
            shell.retire(wid, "initial-eight-sessions")
            shell.cleanup(expect_retired=True)
            shell = Shell(shell_exe, env, groups)
            shell.wait("LIBRARY 2")
            shell.wait("PLAY_FOCUSED 0")
            wid = poll(lambda: unique_window(SHELL_TITLE), "reopened Flutter window")
            associated_window(wid, shell.proc.pid)
            history(path, 2)
            require(not windows(PLAYER_TITLE) and not any(windows(spec[2]) for spec in DIRECT.values()), "native process survived shell restart")
            for engine in DIRECT:
                select_engine(shell,wid,engine,2,0)
                history(path.parent/DIRECT[engine][4],2)
            select_engine(shell,wid,"demo",2,0)
            history(path.parent/"library-hy-v1.json",0)
            shell.retire(wid, "reopened-shelf")
            shell.cleanup(expect_retired=True)
            history(path, 2)
            require(history_snapshot(paths, None) == finished_history,
                    "generated history bytes changed on read-only shelf reopen")
        finally:
            groups.cleaning = True
            signal.setitimer(signal.ITIMER_REAL, 0)
            try:
                groups.cleanup()
            finally:
                try:
                    if shell is not None:
                        shell.emit_stderr()
                finally:
                    for sig, handler in old.items():
                        signal.signal(sig, handler)
    print(f"urgal2 shell PASS configured_backend={backend} starts=2 input_flips=2 "
          "shell_close=1 native_close=1 reopened_count=2")
    print(f"urgal2 direct shells PASS configured_backend={backend} siglus=2 ethornell=2 shell_close=2 native_close=2 reopened_counts=2,2,2")
    print(f"urgal2 Entis shell PASS configured_backend={backend} starts=2 full_frames=6 pixels_checked=460800 shell_close=1 native_close=1 reopened_count=2 inactive_history=unchanged selection_refused=2")


if __name__ == "__main__":
    require(len(sys.argv) == 3, "usage: live_shell_x11.py BUNDLE vulkan|gl")
    run(Path(sys.argv[1]).resolve(strict=True), sys.argv[2])
