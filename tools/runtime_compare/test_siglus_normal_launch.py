"""Generated subprocess contract only; no game files or original launch."""
from contextlib import contextmanager, redirect_stdout, redirect_stderr
from dataclasses import replace
import io
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory
import time
import unittest

from native import siglus_normal_launch as launch
from native.windows_game_input import observe_owned_window

SIZE = (320, 200)
CHILD = r"""
import ctypes as C
from ctypes import wintypes as W
import os
from pathlib import Path
import sys
import time
mode, ready, stop = sys.argv[1:]
hwnd = None
if mode == "client" and os.name == "nt":
    u = C.WinDLL("user32", use_last_error=True)
    u.CreateWindowExW.restype = W.HWND
    u.CreateWindowExW.argtypes = [
        W.DWORD, W.LPCWSTR, W.LPCWSTR, W.DWORD,
        C.c_int, C.c_int, C.c_int, C.c_int,
        W.HWND, W.HMENU, W.HINSTANCE, C.c_void_p,
    ]
    u.PeekMessageW.argtypes = [C.POINTER(W.MSG), W.HWND, W.UINT, W.UINT, W.UINT]
    u.PeekMessageW.restype = W.BOOL
    u.TranslateMessage.argtypes = [C.POINTER(W.MSG)]
    u.DispatchMessageW.argtypes = [C.POINTER(W.MSG)]
    u.DestroyWindow.argtypes = [W.HWND]
    hwnd = u.CreateWindowExW(0, "STATIC", "", 0x90000000, 0, 0, 320, 200,
                             None, None, None, None)  # visible popup, no caption
    if not hwnd:
        raise SystemExit(2)
Path(ready).write_text(str(os.getpid()), encoding="ascii")
while not Path(stop).exists():
    if hwnd:
        msg = W.MSG()
        while u.PeekMessageW(C.byref(msg), None, 0, 0, 1):
            u.TranslateMessage(C.byref(msg))
            u.DispatchMessageW(C.byref(msg))
    time.sleep(0.01)
if hwnd:
    u.DestroyWindow(hwnd)
"""


def _proc(pid):
    # Test-only native process metadata; never read command lines or memory.
    try:
        row = Path(f"/proc/{pid}/stat").read_text().rsplit(") ", 1)[1].split()
        return int(row[1]), int(row[19]), row[0]
    except (OSError, IndexError, ValueError):
        return None


class _LinuxGeneratedMetadata:
    def __init__(self, root, ready):
        self.root, self.ready = root, ready
        self.extra = set()

    def parents(self):
        pending = {self.root, *self.extra}
        if self.ready.is_file():
            pending.add(int(self.ready.read_text(encoding="ascii")))
        result = {}
        while pending:
            pid = pending.pop()
            row = _proc(pid)
            if row is None or pid in result or pid in (0, 1, os.getpid()):
                continue
            parent, _, state = row
            if state != "Z":
                result[pid] = parent
                pending.add(parent)
        return result

    def identity(self, pid):
        before = _proc(pid)
        if before is None or before[2] == "Z":
            return None
        try:
            image = launch._image(os.readlink(f"/proc/{pid}/exe"))
            after = _proc(pid)
            return (launch.Identity(pid, before[1], image)
                    if after is not None and after[:2] == before[:2] and after[2] != "Z" else None)
        except (OSError, ValueError):
            return None


class _GeneratedWindow:
    """Linux test combines actual process identity with the existing Win32
    passive classifier and a generated API fixture, not a real GUI window."""
    def __init__(self, pid, visible):
        self.pid, self.visible = pid, visible

    def EnumWindows(self, visit, data):
        if self.visible:
            visit(8, data)
        return True

    def GetForegroundWindow(self):
        return 8

    def GetWindowThreadProcessId(self, _window, result):
        result._obj.value = self.pid
        return 1

    def IsWindowVisible(self, _window):
        return True

    def GetClassNameW(self, _window, name, _size):
        name.value = "Generated"
        return len(name.value)

    def GetClientRect(self, _window, rect):
        rect._obj.right, rect._obj.bottom = SIZE
        return True


class _Fixture:
    def __init__(self, work, mode, detach=False):
        self.work = work
        self.members = []
        self.ready, self.stop = work / "ready", work / "stop"
        path = work / "child.py"
        path.write_text(CHILD, encoding="utf-8")
        self.runtime = Path(sys.executable).resolve(strict=True)
        self.job = None
        if os.name == "nt":
            # An already-existing, ordinary command interpreter serves as the
            # generated launcher; its actual Python child is the test runtime.
            self.entry = Path(os.environ["COMSPEC"]).resolve(strict=True)
            batch = work / "launch.cmd"
            batch.write_text(
                '@echo off\nset /p gate=\n'
                f'"{self.runtime}" "{path}" "{mode}" "{self.ready}" "{self.stop}"\n',
                encoding="utf-8",
            )
            from run_hy_paired_natural import _Job
            self.job = _Job()
            command = [str(self.entry), "/d", "/q", "/c", str(batch)]
            options = self.job.options()
        else:
            self.entry = Path(shutil.which("sh")).resolve(strict=True)
            # Two actual parent links, plus an ordinary child that outlives
            # the shell's initial readiness. Spacing makes birth ticks distinct.
            inner = 'sleep .06; "$1" "$2" "$3" "$4" "$5" & wait "$!"'
            outer = 'IFS= read -r gate || exit; "$1" -c "$2" inner "$3" "$4" "$5" "$6" "$7" & '
            outer += 'IFS= read -r detach' if detach else 'wait "$!"'
            command = [str(self.entry), "-c", outer, "fixture", str(self.entry), inner,
                       str(self.runtime), str(path), mode, str(self.ready), str(self.stop)]
            options = {"start_new_session": True}
        try:
            self.root = subprocess.Popen(command, cwd=work, stdin=subprocess.PIPE,
                                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, **options)
        except BaseException:
            if self.job is not None:
                self.job.close()
            raise
        try:
            if self.job is not None and not self.job.add(self.root.pid):
                raise RuntimeError("generated process cleanup unavailable")
            self.source = (launch.WindowsMetadata() if os.name == "nt" else
                           _LinuxGeneratedMetadata(self.root.pid, self.ready))
            self.install = Path(os.path.commonpath((self.entry.parent, self.runtime.parent)))
        except BaseException:
            self.close()
            raise

    def start(self):
        time.sleep(.06)
        self.root.stdin.write(b"go\n")
        self.root.stdin.flush()
        until = time.monotonic() + 5
        while time.monotonic() < until:
            if self.ready.is_file():
                try:
                    pid = int(self.ready.read_text(encoding="ascii"))
                    parents = self.source.parents()
                    chain = []
                    while pid != self.root.pid and pid not in chain and pid in parents:
                        chain.append(pid)
                        pid = parents[pid]
                    if pid != self.root.pid or not chain:
                        raise AssertionError("generated child has no actual owned parent chain")
                    if os.name != "nt" and len(chain) != 2:
                        raise AssertionError("generated intermediate process is missing")
                    identities = [self.source.identity(pid) for pid in chain + [self.root.pid]]
                    if any(i is None for i in identities) or any(
                            a.created <= b.created for a, b in zip(identities, identities[1:])):
                        raise AssertionError("generated process creation identities are not distinct")
                    self.members = identities[:-1]
                    return chain[0]
                except ValueError:
                    pass
            if self.root.poll() is not None:
                break
            time.sleep(.02)
        raise AssertionError("generated normal child did not start")

    def observer(self, **kwargs):
        return launch.NormalLaunchObserver(self.root, self.install, self.entry,
                                           self.runtime, SIZE, **{"source": self.source, **kwargs})

    def close(self):
        self.stop.touch()
        try:
            if self.root.stdin:
                try:
                    self.root.stdin.close()
                except BrokenPipeError:
                    pass
            self.root.wait(timeout=5)
        except subprocess.TimeoutExpired:
            if self.job is None and self.root.poll() is None:
                os.killpg(self.root.pid, signal.SIGKILL)
            if self.job is not None:
                self.job.close()
                self.job = None
            self.root.wait(timeout=5)
        finally:
            if self.job is not None:
                self.job.close()
                self.job = None
        if self.members:
            until = time.monotonic() + 3
            while time.monotonic() < until:
                live = [member for member in self.members if self.source.identity(member.pid) == member]
                if not live:
                    return
                time.sleep(.02)
            if self.job is None and os.name != "nt" and any(
                    os.getpgid(member.pid) == self.root.pid for member in live):
                os.killpg(self.root.pid, signal.SIGKILL)
            raise AssertionError("generated descendant was not cleaned up")


@contextmanager
def _fixture(mode, *, detach=False):
    with TemporaryDirectory(prefix="urgal-siglus-generated-launch-") as tmp:
        f = _Fixture(Path(tmp), mode, detach=detach)
        try:
            yield f
        finally:
            f.close()


@unittest.skipUnless(os.name == "nt" or Path("/proc/self/stat").is_file(),
                     "requires native generated process metadata")
class NormalLaunch(unittest.TestCase):
    def test_live_outer_child_and_qualified_client(self):
        for mode, expected in (("child", launch.CHILD_ONLY), ("client", launch.CLIENT)):
            with self.subTest(mode=mode), _fixture(mode) as f:
                seen = []
                def window(pid, *, size):
                    seen.append(pid)
                    if os.name == "nt":
                        return observe_owned_window(pid, size=size)
                    return observe_owned_window(pid, size=size,
                                                api=_GeneratedWindow(pid, mode == "client"))
                capture = io.StringIO()
                with redirect_stdout(capture), redirect_stderr(capture):
                    observer = f.observer(window=window)
                    self.assertEqual(observer.sample(), launch.OUTER_ONLY)
                    self.assertEqual(seen, [])
                    child = f.start()
                    expected_id = f.source.identity(child)
                    self.assertIsNotNone(expected_id)
                    self.assertEqual(observer.sample(), expected)
                    self.assertEqual(seen, [child])
                self.assertEqual(capture.getvalue(), "")
                self.assertNotIn(str(child), expected)
                self.assertNotIn(str(f.runtime), expected)

    @unittest.skipIf(os.name == "nt", "Linux generated parent-exit process witness")
    def test_previously_verified_child_survives_parent_exit(self):
        with _fixture("child", detach=True) as f:
            observer = f.observer(window=lambda pid, size: "absent")
            child = f.start()
            self.assertEqual(observer.sample(), launch.CHILD_ONLY)
            f.root.stdin.write(b"detach\n")
            f.root.stdin.flush()
            self.assertEqual(f.root.wait(timeout=5), 0)
            self.assertIsNotNone(f.source.identity(child))
            self.assertEqual(observer.sample(), launch.CHILD_ONLY)

    def test_unadmitted_path_and_unknown_window_refuse(self):
        with _fixture("child") as f:
            seen = []
            bad = launch.NormalLaunchObserver(f.root, f.work, f.entry, f.runtime, SIZE,
                                               source=f.source, window=lambda *_a, **_k: seen.append(1))
            self.assertEqual(bad.sample(), launch.UNKNOWN)
            self.assertEqual(seen, [])
            observer = f.observer(window=lambda *_a, **_k: "unknown")
            f.start()
            self.assertEqual(observer.sample(), launch.UNKNOWN)

    def test_same_executable_outside_owned_launch_is_not_child(self):
        with _fixture("child") as unrelated, _fixture("child") as owned:
            other = unrelated.start()
            if isinstance(owned.source, _LinuxGeneratedMetadata):
                owned.source.extra.update((unrelated.root.pid, other))
            seen = []
            observer = owned.observer(window=lambda *args, **kwargs: seen.append(1))
            self.assertEqual(observer.sample(), launch.OUTER_ONLY)
            self.assertEqual(seen, [])

    def test_recycled_child_and_parent_identities_are_not_window_evidence(self):
        for target in ("child", "parent"):
            with self.subTest(target=target), _fixture("child") as f:
                self._check_recycle(f, target)

    def _check_recycle(self, f, target):
        class Changed:
            pid = None
            calls = 0

            def parents(self):
                return f.source.parents()

            def identity(self, pid):
                current = f.source.identity(pid)
                if pid == self.pid and current is not None:
                    self.calls += 1
                    if self.calls > 1:
                        return replace(current, created=current.created + 1)
                return current

        source = Changed()
        seen = []
        observer = f.observer(source=source, window=lambda *args, **kwargs: seen.append(1))
        child = f.start()
        source.pid = child if target == "child" else f.root.pid
        self.assertEqual(observer.sample(), launch.UNKNOWN)
        self.assertGreaterEqual(source.calls, 2)
        self.assertEqual(seen, [])

if __name__ == "__main__":
    unittest.main()
