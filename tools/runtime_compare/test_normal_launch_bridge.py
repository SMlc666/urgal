"""Generated ordinary executable launch, exact metadata/install pins and owned cleanup."""
import hashlib
import ctypes as C
import json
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
from unittest.mock import Mock, patch
import zipfile

from native import normal_launch_bridge as bridge
from native.siglus_normal_launch import NormalLaunchObserver, WindowsMetadata, CLIENT, CHILD_ONLY, OUTER_ONLY
from native.windows_game_input import observe_owned_window
from test_siglus_normal_launch import _LinuxGeneratedMetadata, _GeneratedWindow, _proc

# Only the existing metadata scanner (no Release transport/decoder invocation).
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
try:
    from private_release_assets import _siglus_normal_candidate
finally:
    sys.path.pop(0)

SIZE = (320, 200)
LINUX_ENTRY = r"""
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <sys/types.h>
int main(int argc, char **argv) {
    if (argc != 1 || getenv("URGAL_GENERATED_SECRET")) return 7;
    FILE *f = fopen("entry.pid", "w"); if (!f) return 8;
    fprintf(f, "%d", getpid()); fclose(f);
    usleep(120000);
    if (access("outer-only.flag", F_OK) != 0) {
        pid_t child = fork();
        if (child == 0) {
            if (chdir("data") != 0) return 9;
            execl("./SiglusEngine.exe", "SiglusEngine.exe", (char*)0);
            return 10;
        }
        if (child < 0) return 11;
    }
    for (;;) sleep(1);
}
"""
LINUX_RUNTIME = r"""
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
int main(int argc, char **argv) {
    if (argc != 1 || getenv("URGAL_GENERATED_SECRET")) return 7;
    FILE *f = fopen("inner.pid", "w"); if (!f) return 8;
    fprintf(f, "%d", getpid()); fclose(f);
    for (;;) sleep(1);
}
"""
WIN_ENTRY = r"""
using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
class Entry {
  static int Main(string[] args) {
    if (args.Length != 0 || Environment.GetEnvironmentVariable("URGAL_GENERATED_SECRET") != null) return 7;
    File.WriteAllText("entry.pid", Process.GetCurrentProcess().Id.ToString());
    Thread.Sleep(200);
    if (!File.Exists("outer-only.flag")) {
      string data = Path.GetFullPath("data");
      using (Process child = Process.Start(new ProcessStartInfo(Path.Combine(data, "SiglusEngine.exe")) {
        WorkingDirectory = data, UseShellExecute = false
      })) { Thread.Sleep(Timeout.Infinite); }
    }
    Thread.Sleep(Timeout.Infinite); return 0;
  }
}
"""
WIN_RUNTIME = r"""
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
class Runtime {
  [StructLayout(LayoutKind.Sequential)]
  struct MSG { public IntPtr hwnd; public uint message; public IntPtr w, l; public uint time; public int x, y; public uint privateInfo; }
  [DllImport("user32.dll", CharSet=CharSet.Unicode)]
  static extern IntPtr CreateWindowEx(uint ex, string cls, string title, uint style, int x, int y, int w, int h,
                                      IntPtr parent, IntPtr menu, IntPtr instance, IntPtr param);
  [DllImport("user32.dll")]
  static extern bool PeekMessage(out MSG msg, IntPtr hwnd, uint a, uint b, uint remove);
  [DllImport("user32.dll")]
  static extern bool TranslateMessage(ref MSG msg);
  [DllImport("user32.dll")]
  static extern IntPtr DispatchMessage(ref MSG msg);
  static int Main(string[] args) {
    if (args.Length != 0 || Environment.GetEnvironmentVariable("URGAL_GENERATED_SECRET") != null) return 7;
    bool visible = !File.Exists("no-client.flag");
    if (visible && CreateWindowEx(0, "STATIC", "", 0x90000000, 0, 0, 320, 200,
                                  IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero) == IntPtr.Zero) return 9;
    File.WriteAllText("inner.pid", Process.GetCurrentProcess().Id.ToString());
    for (;;) {
      MSG m;
      while (visible && PeekMessage(out m, IntPtr.Zero, 0, 0, 1)) {
        TranslateMessage(ref m); DispatchMessage(ref m);
      }
      Thread.Sleep(10);
    }
  }
}
"""


def _compile(directory, name, linux, windows):
    source = directory / (name + (".cs" if os.name == "nt" else ".c"))
    target = directory / (name + ".exe")
    source.write_text(windows if os.name == "nt" else linux, encoding="utf-8")
    if os.name == "nt":
        csc = Path(os.environ["WINDIR"]) / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
        if not csc.is_file():
            raise AssertionError("Windows generated fixture compiler unavailable")
        argv = [str(csc), "/nologo", "/target:exe", "/out:" + str(target), str(source)]
    else:
        argv = [shutil.which("cc"), "-O2", str(source), "-o", str(target)]
    subprocess.run(argv, check=True, timeout=40, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return target


def _pin(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


class NormalStartBridge(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.binaries = TemporaryDirectory(prefix="urgal-generated-normal-binaries-")
        cls.addClassCleanup(cls.binaries.cleanup)
        work = Path(cls.binaries.name).resolve()
        cls.entry = _compile(work, "Start", LINUX_ENTRY, WIN_ENTRY)
        cls.runtime = _compile(work, "SiglusEngine", LINUX_RUNTIME, WIN_RUNTIME)

    def setUp(self):
        self.temp = TemporaryDirectory(prefix="urgal-generated-normal-install-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        data = self.root / "data"
        data.mkdir()
        self.inst_entry = self.root / "Start.exe"
        self.inst_runtime = data / "SiglusEngine.exe"
        shutil.copy2(self.entry, self.inst_entry)
        shutil.copy2(self.runtime, self.inst_runtime)
        (data / "Scene.pck").write_text("generated marker", encoding="ascii")
        (data / "Gameexe.dat").write_text("generated marker", encoding="ascii")
        bundle = io.BytesIO()
        with zipfile.ZipFile(bundle, "w") as archive:
            for path in (self.inst_entry, self.inst_runtime, data / "Scene.pck", data / "Gameexe.dat"):
                archive.write(path, path.relative_to(self.root).as_posix())
        with patch.object(zipfile.ZipFile, "open", side_effect=AssertionError("no member access")):
            self.pair = _siglus_normal_candidate(bundle)
        self.pins = (_pin(self.inst_entry), _pin(self.inst_runtime))
        self.parent_pid = self.root / "entry.pid"
        self.inner_pid = data / "inner.pid"

    def _refuse(self, expected, root=None, pair=None, pins=None, size=SIZE):
        with patch.object(bridge.subprocess, "Popen", side_effect=AssertionError("must not launch")):
            result = bridge._observe(self.root if root is None else root, self.pair if pair is None else pair,
                                     self.pins if pins is None else pins, size, .12)
        self.assertEqual(result, expected)
        self.assertFalse(self.parent_pid.exists())

    def test_missing_installation_or_independent_image_or_geometry_evidence_refuses(self):
        self._refuse("installed_root_unverified", root=self.root / "absent")
        self._refuse("metadata_pair_unverified", pair=(("..", "Start.exe"), self.pair[1]))
        self._refuse("metadata_pair_unverified", pair=(self.pair[0], self.pair[0]))
        self._refuse("installed_image_unverified", pins=())
        self._refuse("installed_image_unverified", pins=("0" * 64, self.pins[1]))
        self._refuse("installed_image_unverified", pins=(self.pins[0], "0" * 64))
        self._refuse("client_geometry_unverified", size=None)
        self.inst_runtime.unlink()
        self._refuse("installed_image_unverified")

    def test_hardlinked_image_refused_even_with_matching_pin(self):
        os.link(self.inst_runtime, self.root / "copy.exe")
        self._refuse("installed_image_unverified")

    def test_unowned_current_process_refuses_before_install_or_launch(self):
        with patch.object(bridge, "_observe", side_effect=AssertionError("must not launch")):
            self.assertEqual(bridge.observe_in_owned_job(None, None, None, None, 0),
                             "owned_job_unverified")

    def test_job_membership_and_breakaway_flags_are_checked(self):
        api = Mock()
        def member(_process, _job, out):
            out._obj.value = 1
            return True
        api.IsProcessInJob.side_effect = member
        for flags in (0, 0x800, 0x1000, 0x1800):
            def query(_job, _class, limits, _length, _written):
                self.assertEqual(_class, 9)  # extended limits own breakaway flags
                self.assertEqual(_length, C.sizeof(bridge._JobExtendedLimits))
                limits._obj.basic.flags = flags
                _written._obj.value = _length
                return True
            api.QueryInformationJobObject.side_effect = query
            with patch.object(bridge.os, "name", "nt"), patch.object(bridge.C, "WinDLL", return_value=api, create=True):
                self.assertEqual(bridge._already_owned_job(123), flags == 0)
        def partial(_job, _class, limits, length, written):
            limits._obj.basic.flags = 0
            written._obj.value = length - 1
            return True
        api.QueryInformationJobObject.side_effect = partial
        with patch.object(bridge.os, "name", "nt"), patch.object(bridge.C, "WinDLL", return_value=api, create=True):
            self.assertFalse(bridge._already_owned_job(123))
        if os.name == "nt":
            from run_hy_paired_natural import _Job
            job = _Job()
            try:
                # A real but unrelated job handle must not authorize this
                # worker. No launch is attempted.
                self.assertFalse(bridge._already_owned_job(job.handle))
            finally:
                job.close()

    def test_lost_job_boundary_refuses_immediately_before_normal_start(self):
        with patch.object(bridge, "_already_owned_job", side_effect=(True, False)), patch.object(
                bridge.subprocess, "Popen", side_effect=AssertionError("must not launch")):
            self.assertEqual(bridge.observe_in_owned_job(self.root, self.pair, self.pins, SIZE, 123),
                             "owned_job_unverified")
        self.assertFalse(self.parent_pid.exists())

    def test_plain_image_race_detected_or_denied_by_windows_lease(self):
        with bridge._installed_images(self.root, self.pair, self.pins, SIZE):
            if os.name == "nt":
                with self.assertRaises(OSError):
                    self.inst_entry.rename(self.root / "replacement.exe")
        if os.name != "nt":
            with self.assertRaisesRegex(bridge.Refused, "^installed_image_unverified$"):
                with bridge._installed_images(self.root, self.pair, self.pins, SIZE):
                    with self.inst_entry.open("ab") as stream:
                        stream.write(b"changed")

    def test_launch_refusal_does_not_invent_outer_or_client(self):
        with patch.object(bridge.subprocess, "Popen", side_effect=OSError("generated failure")):
            self.assertEqual(bridge._observe(self.root, self.pair, self.pins, SIZE, .12),
                             "normal_entry_unavailable")
        self.assertFalse(self.parent_pid.exists())

    def _windows(self):
        from run_hy_paired_natural import _Job
        job = _Job()  # same existing caller-owned worker gate as the pair probe
        worker = None
        try:
            argv = [sys.executable, "-B", str(Path(__file__).resolve()), "--generated-worker",
                    str(self.root), *self.pins, str(job.handle)]
            env = {**os.environ, "URGAL_GENERATED_SECRET": "this fixture must not inherit"}
            worker = subprocess.Popen(argv, cwd=self.root, env=env, stdin=subprocess.PIPE,
                                      stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, **job.options())
            self.assertTrue(job.add(worker.pid))
            output, _ = worker.communicate(b"go\n" + json.dumps(self.pair).encode("ascii") + b"\n", timeout=16)
            self.assertEqual(worker.returncode, 0)
            status = output.decode("ascii").strip()
        finally:
            try:
                job.close()  # retire descendants before accepting the worker receipt
            finally:
                if worker is not None:
                    if worker.poll() is None:
                        worker.kill()  # also retire a pre-gate worker if assignment refused
                    worker.wait(timeout=5)
        return status

    def _linux(self, mode):
        # Actual generated executable and child in a test-owned process group.
        # No Linux production/stock launch entry is enabled.
        owners = []
        def observer(proc, root, entry, runtime, size):
            owners.append(proc.pid)
            source = _LinuxGeneratedMetadata(proc.pid, self.inner_pid)
            return NormalLaunchObserver(proc, root, entry, runtime, size, source=source,
                       window=lambda pid, size: observe_owned_window(
                           pid, size=size, api=_GeneratedWindow(pid, mode == "client")))
        try:
            with patch.dict(os.environ, {"URGAL_GENERATED_SECRET": "must not inherit"}):
                return bridge._observe(self.root, self.pair, self.pins, SIZE, 2,
                                       observer_factory=observer, process_options={"start_new_session": True})
        finally:
            for pid in owners:
                try:
                    os.killpg(pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass

    def _actual(self, mode, expected):
        if mode == "outer":
            (self.root / "outer-only.flag").touch()
        if mode == "no-client":
            (self.root / "data/no-client.flag").touch()
        result = self._windows() if os.name == "nt" else self._linux(mode)
        self.assertEqual(result, expected)
        self.assertTrue(self.parent_pid.is_file())
        self.assertEqual(self.inner_pid.is_file(), mode != "outer")
        # The trusted owner retired its actual process group/Job, including
        # the native runtime even if the direct launcher was already killed.
        pids = [int(p.read_text()) for p in (self.parent_pid, self.inner_pid) if p.is_file()]
        source = WindowsMetadata() if os.name == "nt" else None
        def live(pid):
            if source is not None:
                return source.identity(pid) is not None
            state = _proc(pid)
            return state is not None and state[2] != "Z"
        until = time.monotonic() + 3
        while time.monotonic() < until and any(live(pid) for pid in pids):
            time.sleep(.02)
        self.assertFalse(any(live(pid) for pid in pids))

    def test_actual_normal_entry_inner_client_and_cleanup(self):
        self._actual("client", CLIENT)

    def test_actual_normal_entry_inner_no_client_and_cleanup(self):
        self._actual("no-client", CHILD_ONLY)

    def test_actual_outer_only_no_inner_claim_and_cleanup(self):
        self._actual("outer", OUTER_ONLY)


if __name__ == "__main__":
    if len(sys.argv) == 6 and sys.argv[1] == "--generated-worker":
        # This generated test worker waits for the existing parent's Job
        # assignment before invoking the real public bridge entry point.
        if sys.stdin.buffer.readline() != b"go\n":
            raise SystemExit(2)
        root, first, second, handle = sys.argv[2:]
        pair = tuple(tuple(parts) for parts in json.loads(sys.stdin.buffer.readline()))
        print(bridge.observe_in_owned_job(Path(root), pair, (first, second), SIZE, int(handle),
                                          seconds=4), flush=True)
    else:
        unittest.main()
