"""Opt-in passive startup observation of one already-owned normal launch.

The caller must admit the ordinary installed entry and expected game executable
before starting its process. This module neither starts nor modifies, reads
memory from, sends input to, or kills another process. Only the status leaves
the observer; a client observation is not a game frame or semantic readiness.
"""
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
import ctypes as C
from ctypes import wintypes as W
import os
import subprocess

from native.windows_game_input import observe_owned_window

UNKNOWN = "unknown"
OUTER_ONLY = "outer_only_observed"
CHILD_ONLY = "child_seen_no_client"
CLIENT = "normal_client_seen"


def _image(path):
    p = Path(path)
    if not p.is_absolute() or not p.is_file():
        raise ValueError("image unavailable")
    return os.path.normcase(str(p.resolve(strict=True)))


@dataclass(frozen=True, repr=False)
class Identity:
    pid: int
    created: int
    image: str


class _ProcessEntry(C.Structure):
    _fields_ = [
        ("size", W.DWORD), ("usage", W.DWORD), ("pid", W.DWORD),
        ("heap", C.c_size_t), ("module", W.DWORD), ("threads", W.DWORD),
        ("parent", W.DWORD), ("priority", W.LONG), ("flags", W.DWORD),
        ("name", W.WCHAR * 260),
    ]


class _RetainedExit:
    """Wait for one exact, retained process object; never terminate it."""
    def __init__(self, api, handle):
        self._api, self._handle = api, handle

    def wait_exit(self, milliseconds):
        if (self._handle is None or type(milliseconds) is not int or not 0 <= milliseconds <= 5000
                or self._api.WaitForSingleObject(self._handle, milliseconds) != 0):
            raise OSError("owned_process_exit_unverified")

    def close(self):
        handle, self._handle = self._handle, None
        if handle is not None and not self._api.CloseHandle(handle):
            raise OSError("owned_process_handle_close_unverified")


class WindowsMetadata:
    """Passive OS identity and explicitly retained owned-process exit waits."""
    def __init__(self):
        if os.name != "nt":
            raise OSError("Windows process source unavailable")
        self.api = C.WinDLL("kernel32", use_last_error=True)
        for name, result, args in (
            ("CreateToolhelp32Snapshot", W.HANDLE, [W.DWORD, W.DWORD]),
            ("Process32FirstW", W.BOOL, [W.HANDLE, C.POINTER(_ProcessEntry)]),
            ("Process32NextW", W.BOOL, [W.HANDLE, C.POINTER(_ProcessEntry)]),
            ("OpenProcess", W.HANDLE, [W.DWORD, W.BOOL, W.DWORD]),
            ("GetProcessTimes", W.BOOL, [W.HANDLE, *[C.POINTER(W.FILETIME)] * 4]),
            ("IsProcessInJob", W.BOOL, [W.HANDLE, W.HANDLE, C.POINTER(W.BOOL)]),
            ("QueryFullProcessImageNameW", W.BOOL, [W.HANDLE, W.DWORD, W.LPWSTR, C.POINTER(W.DWORD)]),
            ("WaitForSingleObject", W.DWORD, [W.HANDLE, W.DWORD]),
            ("CloseHandle", W.BOOL, [W.HANDLE]),
        ):
            fn = getattr(self.api, name)
            fn.restype, fn.argtypes = result, args

    def parents(self):
        k = self.api
        snap = k.CreateToolhelp32Snapshot(2, 0)  # TH32CS_SNAPPROCESS
        if snap in (None, 0, C.c_void_p(-1).value):
            raise OSError("process table unavailable")
        try:
            entry = _ProcessEntry()
            entry.size = C.sizeof(entry)
            if not k.Process32FirstW(snap, C.byref(entry)):
                raise OSError("process table unavailable")
            result = {}
            while True:
                if entry.pid:
                    result[int(entry.pid)] = int(entry.parent)
                entry.size = C.sizeof(entry)
                if not k.Process32NextW(snap, C.byref(entry)):
                    if C.get_last_error() != 18:  # ERROR_NO_MORE_FILES
                        raise OSError("process table incomplete")
                    return result
        finally:
            k.CloseHandle(snap)

    def _handle_identity(self, pid, handle):
        k = self.api
        try:
            times = [W.FILETIME() for _ in range(4)]
            path = C.create_unicode_buffer(32768)
            length = W.DWORD(len(path))
            if (k.WaitForSingleObject(handle, 0) != 258 or
                    not k.GetProcessTimes(handle, *(C.byref(t) for t in times)) or
                    not k.QueryFullProcessImageNameW(handle, 0, path, C.byref(length)) or
                    not 0 < length.value < len(path) or
                    k.WaitForSingleObject(handle, 0) != 258):
                return None
            born = (times[0].dwHighDateTime << 32) | times[0].dwLowDateTime
            return Identity(pid, born, _image(path.value)) if born else None
        except (OSError, ValueError):
            return None

    def identity(self, pid):
        # QUERY_LIMITED_INFORMATION | SYNCHRONIZE, not VM read or control.
        k = self.api
        handle = k.OpenProcess(0x101000, False, pid)
        if not handle:
            return None
        try:
            return self._handle_identity(pid, handle)
        finally:
            k.CloseHandle(handle)

    @contextmanager
    def retain_job_member(self, identity, job):
        """Require the same live creation/image identity and the caller's Job.

        The caller still initiates owned termination. Metadata becoming
        unavailable is not an exit witness; wait on this exact retained
        process object, even when it subsequently leaves the process table.
        """
        if (not isinstance(identity, Identity) or type(identity.pid) is not int
                or not 0 < identity.pid <= 0xffffffff or type(job) is not int or job <= 0):
            raise OSError("owned_process_identity_unverified")
        k = self.api
        handle = k.OpenProcess(0x101000, False, identity.pid)
        if not handle:
            raise OSError("owned_process_identity_unverified")
        witness = _RetainedExit(k, handle)
        try:
            assigned = W.BOOL()
            if (self._handle_identity(identity.pid, handle) != identity
                    or not k.IsProcessInJob(handle, job, C.byref(assigned)) or not assigned.value):
                raise OSError("owned_process_identity_unverified")
            yield witness
        finally:
            witness.close()


class NormalLaunchObserver:
    """Retain verified, live descendants of a launch owned by the caller.

    The entry/runtime paths must be distinct exact images within the caller's
    admitted installation, not filenames found by scanning unrelated processes.
    Once a parent and child's creation identities are witnessed, the child can
    be observed after the parent exits. A missed or ambiguous chain is not
    invented from process names. Polling cannot prove no child ever existed.
    """
    def __init__(self, owned, install, entry, runtime, size, *, source=None,
                 window=observe_owned_window):
        self._known = {}
        self._owned = owned
        self._source = source
        self._window = window
        try:
            if not isinstance(owned, subprocess.Popen):
                return
            directory = Path(install)
            if not directory.is_absolute() or not directory.is_dir():
                return
            directory = directory.resolve(strict=True)
            entry, runtime = _image(entry), _image(runtime)
            if entry == runtime or any(not Path(p).is_relative_to(directory)
                                       for p in (entry, runtime)):
                return
            if (not isinstance(size, tuple) or len(size) != 2 or
                    any(type(v) is not int or not 0 < v <= 16384 for v in size)):
                return
            if self._source is None:
                self._source = WindowsMetadata()
            if owned.poll() is not None:
                return
            root = self._source.identity(owned.pid)
            if (root is None or root.pid != owned.pid or not root.created or
                    root.image != entry or self._source.parents().get(root.pid) != os.getpid() or
                    self._source.identity(root.pid) != root or owned.poll() is not None):
                return
            self._known[root.pid] = root
            self._target, self._size = runtime, size
        except (OSError, ValueError, TypeError, AttributeError):
            self._known.clear()

    def sample(self):
        if not self._known:
            return UNKNOWN
        try:
            return self._sample()
        except (OSError, ValueError, TypeError, AttributeError):
            return UNKNOWN

    def _sample(self):
        source = self._source
        parents = source.parents()
        live = {}
        for pid, old in self._known.items():
            if pid not in parents:
                continue
            current = source.identity(pid)
            if current is None:
                return UNKNOWN
            if current == old:
                live[pid] = current
        if not live:
            return UNKNOWN

        # Only a parent live with its qualified creation identity can admit a
        # new child. Keep a small bounded process tree, not a global census.
        while True:
            added = {}
            for pid, ppid in parents.items():
                if ppid not in live or pid in live:
                    continue
                child = source.identity(pid)
                if (child is None or child.pid != pid or child.created <= live[ppid].created or
                        pid in self._known and self._known[pid] != child):
                    return UNKNOWN
                added[pid] = child
            if not added:
                break
            if len(self._known.keys() | live.keys() | added.keys()) > 64:
                return UNKNOWN
            live.update(added)
        # Revalidate the parent rows and creation identities before retaining
        # any new child. Inaccessible, exited or recycled PIDs are unverified.
        after = source.parents()
        if any(pid not in after or parents[pid] != after[pid] or
               source.identity(pid) != identity for pid, identity in live.items()):
            return UNKNOWN
        self._known.update(live)
        targets = [i for i in live.values() if i.image == self._target]
        if not targets:
            return OUTER_ONLY
        if len(targets) != 1:
            return UNKNOWN
        child = targets[0]
        window = self._window(child.pid, size=self._size)
        if source.identity(child.pid) != child:
            return UNKNOWN
        if window in ("foreground_expected", "background_expected"):
            return CLIENT
        if window in ("dialog", "foreground_other", "background_other", "hidden", "absent"):
            return CHILD_ONLY
        return UNKNOWN
