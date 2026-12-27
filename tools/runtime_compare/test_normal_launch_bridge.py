"""Generated ordinary executable launch, exact metadata/install pins and owned cleanup."""
from contextlib import ExitStack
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
import stat
from types import SimpleNamespace
import unittest
from unittest.mock import MagicMock, Mock, patch, call
import zipfile

from native import normal_launch_bridge as bridge
from native.siglus_normal_launch import NormalLaunchObserver, WindowsMetadata, Identity, _image, CLIENT, CHILD_ONLY, OUTER_ONLY
from native.windows_game_input import observe_owned_window
from test_siglus_normal_launch import _LinuxGeneratedMetadata, _GeneratedWindow, _proc

# Only the existing metadata scanner (no Release transport/decoder invocation).
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
try:
    from private_release_assets import _siglus_normal_candidate
finally:
    sys.path.pop(0)

SIZE = (320, 200)


def _generated_pid_live(pid):
    state = _proc(pid)
    # A killed Linux task can pass from zombie to dead before procfs removes
    # its row. Neither Z nor X/x owns a running executable. Other states,
    # including a stopped or uninterruptible task, still require cleanup.
    return state is not None and state[2] not in ("Z", "X", "x")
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
  [DllImport("user32.dll", CharSet=CharSet.Unicode)]
  static extern int MessageBox(IntPtr hwnd, string text, string title, uint type);
  [DllImport("user32.dll")]
  static extern bool PeekMessage(out MSG msg, IntPtr hwnd, uint a, uint b, uint remove);
  [DllImport("user32.dll")]
  static extern bool TranslateMessage(ref MSG msg);
  [DllImport("user32.dll")]
  static extern IntPtr DispatchMessage(ref MSG msg);

  [StructLayout(LayoutKind.Sequential)]
  struct RECT {
    public int left, top, right, bottom;
    public RECT(int l, int t, int r, int b) { left=l; top=t; right=r; bottom=b; }
  }
  [DllImport("user32.dll")]
  static extern IntPtr GetDC(IntPtr hwnd);
  [DllImport("user32.dll")]
  static extern int ReleaseDC(IntPtr hwnd, IntPtr dc);
  [DllImport("user32.dll")]
  static extern int FillRect(IntPtr dc, ref RECT rect, IntPtr brush);
  [DllImport("gdi32.dll")]
  static extern IntPtr GetStockObject(int id);

  static void DrawOwnedClient(IntPtr window, bool contrast) {
    IntPtr dc = GetDC(window);
    if (dc == IntPtr.Zero) return;
    RECT left = new RECT(0, 0, 160, 200), right = new RECT(160, 0, 320, 200);
    FillRect(dc, ref left, GetStockObject(4)); // black
    FillRect(dc, ref right, GetStockObject(contrast ? 0 : 4));
    ReleaseDC(window, dc);
  }
  static int Main(string[] args) {
    if (args.Length != 0 || Environment.GetEnvironmentVariable("URGAL_GENERATED_SECRET") != null) return 7;
    if (File.Exists("dialog.flag")) {
      File.WriteAllText("inner.pid", Process.GetCurrentProcess().Id.ToString());
      MessageBox(IntPtr.Zero, File.ReadAllText("dialog.flag"), "Generated prompt", 0);
      return 0;
    }
    bool visible = !File.Exists("no-client.flag");
    bool optics = File.Exists("optics.flag"), contrast = !File.Exists("flat.flag");
    IntPtr window = visible ? CreateWindowEx(optics ? 8u : 0u, "STATIC", "", 0x90000000,
                             44, 44, 320, 200, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero) : IntPtr.Zero;
    if (visible && window == IntPtr.Zero) return 9;
    if (optics && File.Exists("occluded.flag") &&
        CreateWindowEx(8, "BUTTON", "", 0x90000000, 186, 127, 40, 40,
                       IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero) == IntPtr.Zero) return 10;
    File.WriteAllText("inner.pid", Process.GetCurrentProcess().Id.ToString());
    for (;;) {
      MSG m;
      while (visible && PeekMessage(out m, IntPtr.Zero, 0, 0, 1)) {
        TranslateMessage(ref m); DispatchMessage(ref m);
      }
      if (optics && window != IntPtr.Zero) DrawOwnedClient(window, contrast);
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

    def test_windows_path_and_fd_ctime_domains_do_not_define_image_identity(self):
        path, held, named = Mock(), Mock(), Mock()
        # CPython path stat rewrites ChangeTime to birth time; fd stat does
        # not. The selected native handle identity is the same on both.
        stat_fields = {"st_mode": stat.S_IFREG, "st_dev": 1, "st_ino": 2,
                       "st_size": 100, "st_mtime_ns": 50, "st_nlink": 1}
        path.lstat.return_value = SimpleNamespace(**stat_fields, st_ctime_ns=10)
        fd_stat = SimpleNamespace(**stat_fields, st_ctime_ns=20)
        identity = (123, b"n" * 16, 100, 10, 50, 20, 0x80)
        lease = MagicMock()
        lease.__enter__.return_value = named
        with patch.object(bridge.os, "name", "nt"), patch.object(bridge, "_physical"), patch.object(
                bridge.os, "fstat", return_value=fd_stat), patch.object(
                bridge, "_read_only_image", return_value=lease) as reopen, patch.object(
                bridge, "_windows_stream_stamp", return_value=identity, create=True) as stamp:
            self.assertEqual(bridge._image_identity(path, held), identity)
            reopen.assert_called_once_with(path)
            self.assertEqual(stamp.call_args_list, [call(held), call(named)])
            lease.__exit__.assert_called_once()

    def test_native_handle_stamp_requires_identity_and_unchanged_regular_file_metadata(self):
        api = Mock()
        api.GetFileType.return_value = 1
        state = {"volume": 123, "file_id": b"n" * 16, "size": 100, "created": 10,
                 "written": 50, "changed": 20, "accessed": 90, "attributes": 0x80,
                 "links": 1, "directory": 0, "delete_pending": 0, "query_failure": -1}
        def query(_handle, kind, out, size):
            row = out._obj
            self.assertEqual(size, {0: 40, 1: 24, 18: 24}[kind])
            if kind == state["query_failure"]:
                return False
            if kind == 0:
                for key in ("created", "written", "changed", "accessed", "attributes"):
                    setattr(row, key, state[key])
            elif kind == 1:
                for key in ("size", "links", "directory", "delete_pending"):
                    setattr(row, key, state[key])
            elif kind == 18:
                row.volume = state["volume"]
                row.file_id[:] = state["file_id"]
            return True
        api.GetFileInformationByHandleEx.side_effect = query
        expected = (123, b"n" * 16, 100, 10, 50, 20, 0x80)
        self.assertEqual(bridge._windows_handle_stamp(44, api=api), expected)
        state["accessed"] += 1
        self.assertEqual(bridge._windows_handle_stamp(44, api=api), expected)
        for key, val in (("volume", 124), ("file_id", b"x" * 16), ("size", 101),
                         ("created", 11), ("written", 51), ("changed", 21), ("attributes", 0x81)):
            old, state[key] = state[key], val
            self.assertNotEqual(bridge._windows_handle_stamp(44, api=api), expected)
            state[key] = old
        for key, val in (("volume", 0), ("file_id", bytes(16)), ("size", 0),
                         ("size", bridge._MAX_IMAGE + 1), ("links", 2), ("delete_pending", 1),
                         ("directory", 1), ("attributes", 0x400), ("attributes", 0x10),
                         ("query_failure", 18), ("query_failure", 1), ("query_failure", 0)):
            old, state[key] = state[key], val
            with self.assertRaisesRegex(bridge.Refused, "^installed_image_unverified$"):
                bridge._windows_handle_stamp(44, api=api)
            state[key] = old
        api.GetFileType.return_value = 2
        with self.assertRaisesRegex(bridge.Refused, "^installed_image_unverified$"):
            bridge._windows_handle_stamp(44, api=api)

    def test_native_reopened_path_identity_mismatch_refuses_even_when_stats_look_equal(self):
        path, held, named = Mock(), Mock(), Mock()
        a = (123, b"a" * 16, 100, 10, 50, 20, 0x80)
        b = (123, b"b" * 16, 100, 10, 50, 20, 0x80)
        lease = MagicMock()
        lease.__enter__.return_value = named
        with patch.object(bridge.os, "name", "nt"), patch.object(bridge, "_physical"), patch.object(
                bridge, "_read_only_image", return_value=lease), patch.object(
                bridge, "_windows_stream_stamp", side_effect=(a, b)) as stamp:
            with self.assertRaisesRegex(bridge.Refused, "^installed_image_unverified$"):
                bridge._image_identity(path, held)
            self.assertEqual(stamp.call_args_list, [call(held), call(named)])
            lease.__exit__.assert_called_once()

    def test_actual_same_file_and_byte_identical_different_file_are_not_interchangeable(self):
        clone = self.root / "SameBytes.exe"
        shutil.copy2(self.inst_entry, clone)
        self.assertEqual(_pin(clone), self.pins[0])
        with bridge._read_only_image(self.inst_entry) as held:
            same = bridge._image_identity(self.inst_entry, held)
            with self.assertRaisesRegex(bridge.Refused, "^installed_image_unverified$"):
                bridge._image_identity(clone, held)
            self.assertEqual(bridge._image_identity(self.inst_entry, held), same)

    def test_actual_same_size_changed_image_cannot_use_old_sha_even_with_restored_mtime(self):
        before = self.inst_entry.stat()
        with self.inst_entry.open("r+b") as stream:
            original = stream.read(1)
            stream.seek(0)
            stream.write(bytes([original[0] ^ 1]))
        os.utime(self.inst_entry, ns=(before.st_atime_ns, before.st_mtime_ns))
        self.assertEqual(self.inst_entry.stat().st_size, before.st_size)
        self._refuse("installed_image_unverified")

    def test_plain_image_race_detected_or_denied_by_windows_lease(self):
        with bridge._installed_images(self.root, self.pair, self.pins, SIZE):
            if os.name == "nt":
                with self.assertRaises(OSError):
                    self.inst_entry.rename(self.root / "replacement.exe")
                with self.assertRaises(OSError):
                    with self.inst_entry.open("r+b"):
                        pass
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

    def _fake_retained_member(self, *, member=True, born=31, image=None, wait=0, closed=True):
        source = object.__new__(WindowsMetadata)
        api = source.api = Mock()
        api.OpenProcess.return_value = 97
        api.CloseHandle.return_value = closed
        api.WaitForSingleObject.side_effect = [258, 258, wait]
        def times(_handle, creation, _exit, _kernel, _user):
            creation._obj.dwLowDateTime = born
            return True
        def path(_handle, _flags, out, length):
            path = str(self.inst_runtime if image is None else image)
            out.value = path
            length._obj.value = len(path)
            return True
        def is_member(_handle, _job, result):
            result._obj.value = member
            return True
        api.GetProcessTimes.side_effect = times
        api.QueryFullProcessImageNameW.side_effect = path
        api.IsProcessInJob.side_effect = is_member
        identity = Identity(42, 31, _image(self.inst_runtime))
        return source, identity, api

    def test_retained_member_wait_is_exact_and_handle_is_closed(self):
        source, identity, api = self._fake_retained_member()
        with source.retain_job_member(identity, 73) as exit_witness:
            exit_witness.wait_exit(1500)
            api.CloseHandle.assert_not_called()
        api.OpenProcess.assert_called_once_with(0x101000, False, identity.pid)
        self.assertEqual(api.IsProcessInJob.call_args.args[:2], (97, 73))
        self.assertEqual(api.WaitForSingleObject.call_args_list, [call(97, 0), call(97, 0), call(97, 1500)])
        api.CloseHandle.assert_called_once_with(97)
        with self.assertRaisesRegex(OSError, "owned_process_exit_unverified"):
            exit_witness.wait_exit(0)

    def test_retained_member_refuses_foreign_job_and_reused_identity(self):
        for options in ({"member": False}, {"born": 32}, {"image": self.inst_entry}):
            with self.subTest(options=options):
                source, identity, api = self._fake_retained_member(**options)
                with self.assertRaisesRegex(OSError, "owned_process_identity_unverified"):
                    with source.retain_job_member(identity, 73):
                        self.fail("unverified process was retained")
                api.CloseHandle.assert_called_once_with(97)

    def test_retained_member_refuses_unsignaled_or_failed_wait_and_closes(self):
        for wait in (258, 0xffffffff):
            with self.subTest(wait=wait):
                source, identity, api = self._fake_retained_member(wait=wait)
                with self.assertRaisesRegex(OSError, "owned_process_exit_unverified"):
                    with source.retain_job_member(identity, 73) as exit_witness:
                        exit_witness.wait_exit(10)
                api.CloseHandle.assert_called_once_with(97)
        source, identity, api = self._fake_retained_member(closed=False)
        with self.assertRaisesRegex(OSError, "owned_process_handle_close_unverified"):
            with source.retain_job_member(identity, 73) as exit_witness:
                exit_witness.wait_exit(10)
        api.CloseHandle.assert_called_once_with(97)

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
            # The worker reaps the nothing-injected direct Start executable.
            # The generated inner process remains in the caller's Job, and
            # must have a retained, identity-qualified handle before the job
            # termination request. Query failure after termination is not
            # evidence that the executable's image section has been released.
            with ExitStack() as held:
                inner = None
                try:
                    if self.inner_pid.is_file():
                        source = WindowsMetadata()
                        identity = source.identity(int(self.inner_pid.read_text()))
                        self.assertIsNotNone(identity)
                        self.assertEqual(identity.image, _image(self.inst_runtime))
                        inner = held.enter_context(source.retain_job_member(identity, job.handle))
                        with self.assertRaisesRegex(OSError, "owned_process_exit_unverified"):
                            inner.wait_exit(0)  # actual generated runtime is still alive
                finally:
                    deadline = time.monotonic() + 5
                    try:
                        job.close()  # initiates termination, not completion
                        if inner is not None:
                            inner.wait_exit(max(0, int((deadline - time.monotonic()) * 1000)))
                    finally:
                        if worker is not None:
                            if worker.poll() is None:
                                worker.kill()  # also retire a pre-gate worker if assignment refused
                            worker.wait(timeout=max(0, deadline - time.monotonic()))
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
        if os.name == "nt":
            # _windows waited on the exact generated inner process handle
            # (if present), the worker, and the direct launcher was reaped
            # by the worker. Do not conflate a missing PID query with exit,
            # or claim complete enumeration of every possible descendant.
            # An actual image still locked after those waits is a failure,
            # not a deletion to retry or silently skip.
            self.inst_runtime.unlink()
            self.inst_entry.unlink()
        else:
            pids = [int(p.read_text()) for p in (self.parent_pid, self.inner_pid) if p.is_file()]
            until = time.monotonic() + 3
            while time.monotonic() < until and any(_generated_pid_live(pid) for pid in pids):
                time.sleep(.02)
            self.assertFalse(any(_generated_pid_live(pid) for pid in pids))

    def test_generated_linux_zombie_to_dead_is_terminal_but_running_is_not(self):
        # The real generated PID can be briefly X after the poll saw Z.
        # Its identity/start time stays the same across those two samples.
        with patch(__name__ + "._proc", side_effect=[(1, 123, "Z"), (1, 123, "X"),
                                                    (1, 123, "x"), None]):
            for _ in range(4):
                self.assertFalse(_generated_pid_live(47))
        for state in ("R", "S", "D", "T", "t", "I"):
            with self.subTest(state=state), patch(__name__ + "._proc", return_value=(1, 123, state)):
                self.assertTrue(_generated_pid_live(47))

    @unittest.skipUnless(os.name == "nt", "Windows direct inner process")
    def test_actual_direct_inner_job_without_outer_start(self):
        from run_siglus_inner_direct import run_direct
        result = run_direct(self.inst_runtime, self.pins[1], seconds=3)
        self.assertEqual(result, "process_created identity=verified window=visible state=running_at_cutoff exit_code=none dialog_reason=not_observed frame=not_observed")
        self.assertFalse(self.parent_pid.exists())
        self.assertTrue(self.inner_pid.exists())
        self.inst_runtime.unlink()

    @unittest.skipUnless(os.name == "nt", "Windows generated owned dialog")
    def test_actual_direct_inner_dialog_reads_labels_not_raw_text(self):
        from run_siglus_inner_direct import run_direct
        for message, reason in (
            ("Gameexe.dat が見つかりません。GeneratedPrivateCanary", "data_file_missing"),
            ("需要授权。GeneratedPrivateCanary", "authorization"),
            ("GeneratedPrivateCanary", "unclassified"),
        ):
            with self.subTest(reason=reason):
                (self.inst_runtime.parent / "dialog.flag").write_text(message, encoding="utf-8")
                result = run_direct(self.inst_runtime, self.pins[1], seconds=3)
                self.assertEqual(result, "process_created identity=verified window=dialog "
                                "state=running_at_cutoff exit_code=none dialog_reason=" + reason + " frame=not_observed")
                self.assertNotIn("GeneratedPrivateCanary", result)
                self.assertFalse(self.parent_pid.exists())
                self.assertTrue(self.inner_pid.exists())
        self.inst_runtime.unlink()

    @unittest.skipUnless(os.name == "nt", "Windows desktop client optical sample")
    def test_actual_direct_inner_read_owned_optics_and_refuse_blank_or_occluded(self):
        from run_siglus_inner_direct import run_direct
        data = self.inst_runtime.parent
        (data / "optics.flag").touch()
        for flag, frame in ((None, "visible_client_pixels"), ("flat.flag", "not_observed"),
                            ("occluded.flag", "not_observed")):
            with self.subTest(flag=flag):
                if flag is not None:
                    (data / flag).touch()
                try:
                    result = run_direct(self.inst_runtime, self.pins[1], seconds=3)
                    self.assertEqual(result, "process_created identity=verified window=visible "
                                     "state=running_at_cutoff exit_code=none dialog_reason=not_observed frame=" + frame)
                    self.assertFalse(self.parent_pid.exists())
                    self.assertTrue(self.inner_pid.exists())
                finally:
                    if flag is not None:
                        (data / flag).unlink()
        self.inst_runtime.unlink()

    def test_direct_inner_receipt_refuses_unverified_window_and_non_scalar(self):
        from run_siglus_inner_direct import _valid_result
        prefix = "process_created identity=verified window="
        self.assertTrue(_valid_result(prefix + "dialog state=exited exit_code=1 "
                                      "dialog_reason=authorization frame=not_observed"))
        self.assertTrue(_valid_result(prefix + "visible state=running_at_cutoff exit_code=none "
                                      "dialog_reason=not_observed frame=visible_client_pixels"))
        for bad in ("process_created identity=unobserved window=visible state=exited exit_code=0 "
                    "dialog_reason=not_observed frame=visible_client_pixels",
                    prefix + "visible state=running_at_cutoff exit_code=0 dialog_reason=not_observed frame=not_observed",
                    prefix + "visible state=exited exit_code=none dialog_reason=not_observed frame=not_observed",
                    prefix + "hidden state=exited exit_code=1 dialog_reason=authorization frame=not_observed",
                    prefix + "dialog state=exited exit_code=1 dialog_reason=private_token frame=not_observed",
                    prefix + "dialog state=exited exit_code=1 dialog_reason=authorization frame=visible_client_pixels",
                    prefix + "visible state=exited exit_code=0 dialog_reason=not_observed frame=untyped",
                    prefix + "dialog state=exited exit_code=1",
                    "C:/private/path"):
            self.assertFalse(_valid_result(bad))

    def test_actual_normal_entry_inner_client_and_cleanup(self):
        self._actual("client", CLIENT)

    def test_actual_normal_entry_inner_no_client_and_cleanup(self):
        self._actual("no-client", CHILD_ONLY)

    def test_actual_outer_only_no_inner_claim_and_cleanup(self):
        self._actual("outer", OUTER_ONLY)


class PortReceiptTests(unittest.TestCase):
    def test_private_ordinary_port_prepares_normal_product_not_strict_contract(self):
        root = Path(__file__).resolve().parents[2]
        workflow = (root / ".github/workflows/verify-private-asset-release.yml").read_text(encoding="utf-8")
        inner = workflow.split("  siglus_inner:", 1)[1]
        for gate in ("github.ref == 'refs/heads/main'", "github.actor == github.repository_owner",
                     "github.triggering_actor == github.repository_owner", "inputs.confirm",
                     "(inputs.siglus_inner_run && !inputs.siglus_port_run && !inputs.siglus_paired_run)",
                     "(!inputs.siglus_inner_run && inputs.siglus_port_run && !inputs.siglus_paired_run)",
                     "(!inputs.siglus_inner_run && !inputs.siglus_port_run && inputs.siglus_paired_run)"):
            self.assertIn(gate, inner)
        prepare = inner.split("- name: Prepare the normal Godot launcher", 1)[1].split(
            "- name: Run the selected normal Windows executable or owned pair", 1)[0]
        self.assertIn("if: ${{ inputs.siglus_port_run || inputs.siglus_paired_run }}", prepare)
        self.assertIn("-PrepareNormalSiglus", prepare)
        self.assertNotIn("-PrepareStrictSiglus", prepare)
        self.assertNotIn("secrets.", prepare)
        self.assertNotIn("upload-artifact@", inner)
        self.assertIn("Remove-Item -Recurse -Force", inner)
        helper = (root / "tools/runtime_compare/windows_save_contract.ps1").read_text(encoding="utf-8")
        self.assertIn("cargo build --locked --release --no-default-features --lib", helper)
        self.assertIn("Build-SiglusCore -Strict:$PrepareStrictSiglus", helper)
        self.assertIn("Build-SiglusCore -Strict\n", helper)
        self.assertIn("WINDOWS_SIGLUS_PRODUCT_PORT=PASS", helper)
        self.assertIn("WINDOWS_SIGLUS_CONFIGURED_PORT=PASS", helper)
        self.assertIn("Build-SiglusCore -Strict:$PrepareStrictSiglus\n        Clear-PreparationBuilds", helper)
        self.assertIn("WINDOWS_SIGLUS_BUILD_INTERMEDIATES=REMOVED CORE_EXPORT=VERIFIED", helper)
        self.assertIn("windows_inline_requirements.txt", prepare)
        self.assertIn("URGAL_PRIVATE_ASSETS_SIGLUS_PAIRED_RUN: ${{ inputs.siglus_paired_run }}", inner)

    def test_only_owned_normal_startup_markers_and_finite_refusals_leave_log(self):
        from run_siglus_inner_direct import _port_status, _valid_result
        with TemporaryDirectory() as work:
            log = Path(work).resolve(strict=True) / "log"
            self.assertEqual(_port_status(log), "not_observed")
            prefix = b"ERROR: Could not start siglus: create_instance: core create failed with status -2: urgal_siglus_core: Siglus open failed: "
            running = b"[Urgal] Running [siglus] generated_canary"
            for raw, status in (
                (b"prefix " + running, "not_observed"),
                (b"generated-resource-config-canary\n" + running, "running"),
                (running, "running"),
                (prefix + b"Gameexe.dat requires explicit resource configuration", "configuration_required"),
                (prefix + b"Scene.pck requires valid explicit resource configuration", "configuration_required"),
                (prefix + b"invalid or unreadable explicit resource configuration", "configuration_invalid"),
                (prefix + b"gameexe header decode failed", "resource_decode_failed"),
                (prefix + b"unclassified generated canary", "startup_refused"),
                (running + b"\n" + prefix + b"private canary", "conflicting"),
            ):
                with self.subTest(status=status):
                    log.write_bytes(raw + b"\n")
                    self.assertEqual(_port_status(log), status)
            # A valid marker cannot turn an aliased/redirected path into an
            # admitted log. The real worker always creates a physical root.
            log.write_bytes(running + b"\n")
            self.assertEqual(_port_status(log), "running")
            sub = log.parent / "sub"
            sub.mkdir()
            self.assertEqual(_port_status(sub / ".." / "log"), "not_observed")
            if os.name != "nt":
                alias = log.parent / "alias"
                alias.symlink_to(log)
                self.assertEqual(_port_status(alias), "not_observed")
        base = "process_created identity=verified window=visible state=running_at_cutoff exit_code=none dialog_reason=not_observed frame="
        self.assertTrue(_valid_result(base + "visible_client_pixels launch=running", True))
        self.assertTrue(_valid_result(base + "not_observed launch=configuration_required", True))
        self.assertFalse(_valid_result(base + "visible_client_pixels launch=startup_refused", True))
        self.assertFalse(_valid_result(base + "not_observed launch=private_canary", True))
        self.assertFalse(_valid_result(base + "not_observed launch=running"))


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
