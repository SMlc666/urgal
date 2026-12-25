"""One normal executable in an already-contained, independently admitted install.

No archive extraction, installation, authorization handling, input, or profile
admission occurs here. A trusted owner supplies the exact metadata pair and
independently established installed image pins and client geometry. The caller
owns the worker Job and must retire it before publishing the fixed observation.
"""
from contextlib import ExitStack, contextmanager
import ctypes as C
from ctypes import wintypes as W
from dataclasses import dataclass
import hashlib
import os
from pathlib import Path
import re
import stat
import subprocess
from time import monotonic, sleep

from native.siglus_normal_launch import (
    NormalLaunchObserver, UNKNOWN, OUTER_ONLY, CHILD_ONLY, CLIENT,
)

_ENV = frozenset({"PATH", "PATHEXT", "SYSTEMROOT", "SYSTEMDRIVE", "WINDIR", "COMSPEC",
                  "USERPROFILE", "HOME", "HOMEDRIVE", "HOMEPATH", "APPDATA",
                  "LOCALAPPDATA", "PROGRAMDATA", "PROGRAMFILES", "PROGRAMFILES(X86)",
                  "COMMONPROGRAMFILES", "COMMONPROGRAMFILES(X86)", "TEMP", "TMP",
                  "USERNAME", "USERDOMAIN", "PROCESSOR_ARCHITECTURE", "OS", "LANG", "LC_ALL"})
_MAX_IMAGE = 512 << 20


class Refused(ValueError):
    """Only fixed refusal codes are emitted."""


class _JobBasicLimits(C.Structure):
    _fields_ = [
        ("process_time", C.c_longlong), ("job_time", C.c_longlong),
        ("flags", W.DWORD), ("min_working_set", C.c_size_t),
        ("max_working_set", C.c_size_t), ("active_process_limit", W.DWORD),
        ("affinity", C.c_size_t), ("priority", W.DWORD), ("schedule", W.DWORD),
    ]


class _JobExtendedLimits(C.Structure):
    # JOBOBJECT_EXTENDED_LIMIT_INFORMATION including IO_COUNTERS.
    _fields_ = [("basic", _JobBasicLimits), ("io", C.c_ulonglong * 6),
                ("process_memory_limit", C.c_size_t), ("job_memory_limit", C.c_size_t),
                ("peak_process_memory", C.c_size_t), ("peak_job_memory", C.c_size_t)]


def _already_owned_job(job):
    if os.name != "nt" or type(job) is not int or job <= 0:
        return False
    try:
        k = C.WinDLL("kernel32", use_last_error=True)
        k.IsProcessInJob.argtypes = [W.HANDLE, W.HANDLE, C.POINTER(W.BOOL)]
        k.IsProcessInJob.restype = W.BOOL
        k.QueryInformationJobObject.argtypes = [W.HANDLE, C.c_int, C.c_void_p, W.DWORD, C.POINTER(W.DWORD)]
        k.QueryInformationJobObject.restype = W.BOOL
        assigned = W.BOOL()
        limits = _JobExtendedLimits()
        written = W.DWORD()
        return bool(k.IsProcessInJob(W.HANDLE(-1), W.HANDLE(job), C.byref(assigned))
                    and assigned.value and k.QueryInformationJobObject(
                        W.HANDLE(job), 9, C.byref(limits), C.sizeof(limits), C.byref(written))
                    and written.value == C.sizeof(limits)
                    and not limits.basic.flags & (0x800 | 0x1000))  # no breakaway or silent breakaway
    except (OSError, ValueError, OverflowError):
        return False


def _physical(path, directory=False):
    path = Path(path)
    if not path.is_absolute() or path.resolve(strict=True) != path:
        raise OSError("unqualified path")
    for item in (*reversed(path.parents), path):
        info = item.lstat()
        kind = stat.S_ISDIR if directory or item != path else stat.S_ISREG
        if (not kind(info.st_mode) or stat.S_ISLNK(info.st_mode)
                or getattr(info, "st_file_attributes", 0) & 0x400):
            raise OSError("unqualified path")
    return path


def _relative(path):
    return (type(path) is tuple and 0 < len(path) <= 32
            and all(type(p) is str and p not in ("", ".", "..")
                    and not p.endswith((".", " ")) and not any(c in p for c in "\\/\\\\:")
                    for p in path))


def _read_only_image(path):
    if os.name != "nt":
        # Generated native test only; the public bridge requires a Windows job.
        return path.open("rb")
    import msvcrt
    k = C.WinDLL("kernel32", use_last_error=True)
    k.CreateFileW.argtypes = [W.LPCWSTR, W.DWORD, W.DWORD, C.c_void_p, W.DWORD, W.DWORD, W.HANDLE]
    k.CreateFileW.restype = W.HANDLE
    k.CloseHandle.argtypes = [W.HANDLE]
    k.CloseHandle.restype = W.BOOL
    # FILE_SHARE_READ: hold off writes/deletes while normal startup is sampled.
    h = k.CreateFileW(str(path), 0x80000000, 1, None, 3, 0x00200000, None)
    if h in (None, 0, C.c_void_p(-1).value):
        raise OSError("image unavailable")
    try:
        fd = msvcrt.open_osfhandle(h, os.O_RDONLY | os.O_BINARY)
    except BaseException:
        k.CloseHandle(h)
        raise
    try:
        return os.fdopen(fd, "rb")
    except BaseException:
        os.close(fd)
        raise


class _FileBasicInfo(C.Structure):
    _fields_ = [("created", C.c_int64), ("accessed", C.c_int64),
                ("written", C.c_int64), ("changed", C.c_int64),
                ("attributes", C.c_uint32)]


class _FileStandardInfo(C.Structure):
    _fields_ = [("allocated", C.c_int64), ("size", C.c_int64),
                ("links", C.c_uint32), ("delete_pending", C.c_ubyte),
                ("directory", C.c_ubyte)]


class _FileIdInfo(C.Structure):
    _fields_ = [("volume", C.c_uint64), ("file_id", C.c_ubyte * 16)]


def _windows_handle_stamp(handle, *, api=None):
    # Use one native metadata domain for both independently opened handles.
    # CPython 3.12 path stat rewrites ctime to birthtime, but fstat
    # can report the actual ChangeTime of exactly the same file.
    try:
        k = C.WinDLL("kernel32", use_last_error=True) if api is None else api
        k.GetFileType.argtypes, k.GetFileType.restype = [W.HANDLE], W.DWORD
        query = k.GetFileInformationByHandleEx
        query.argtypes, query.restype = [W.HANDLE, C.c_int, C.c_void_p, W.DWORD], W.BOOL
        basic, standard, identity = _FileBasicInfo(), _FileStandardInfo(), _FileIdInfo()
        if k.GetFileType(W.HANDLE(handle)) != 1:  # FILE_TYPE_DISK
            raise Refused("installed_image_unverified")
        # FileBasicInfo, FileStandardInfo, FileIdInfo (128-bit ID on ReFS too).
        for kind, info in ((0, basic), (1, standard), (18, identity)):
            if not query(W.HANDLE(handle), kind, C.byref(info), C.sizeof(info)):
                raise Refused("installed_image_unverified")
        file_id = bytes(identity.file_id)
        if (not identity.volume or not any(file_id) or standard.links != 1
                or standard.directory or standard.delete_pending
                or basic.attributes & (0x10 | 0x40 | 0x400)
                or not 0 < standard.size <= _MAX_IMAGE):
            raise Refused("installed_image_unverified")
        # LastAccessTime is deliberately excluded; reads are permitted under
        # the lease. LastWriteTime and native ChangeTime are still compared.
        return (identity.volume, file_id, standard.size, basic.created,
                basic.written, basic.changed, basic.attributes)
    except Refused:
        raise
    except (OSError, AttributeError, TypeError, ValueError, OverflowError):
        raise Refused("installed_image_unverified") from None


def _windows_stream_stamp(stream):
    import msvcrt
    return _windows_handle_stamp(msvcrt.get_osfhandle(stream.fileno()))


def _fingerprint(info):
    return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns


def _image_identity(path, stream):
    _physical(path)
    if os.name == "nt":
        # Keep the original deny-write/delete lease and reopen the exact
        # physical path with the same no-reparse, read-only sharing mode.
        with _read_only_image(path) as named:
            before = _windows_stream_stamp(stream)
            if _windows_stream_stamp(named) != before:
                raise Refused("installed_image_unverified")
            return before
    opened, current = os.fstat(stream.fileno()), path.lstat()
    if (not stat.S_ISREG(opened.st_mode) or not stat.S_ISREG(current.st_mode)
            or getattr(current, "st_file_attributes", 0) & 0x400
            or opened.st_nlink != 1 or _fingerprint(opened) != _fingerprint(current)
            or not 0 < opened.st_size <= _MAX_IMAGE):
        raise Refused("installed_image_unverified")
    return _fingerprint(opened)


@dataclass(frozen=True, repr=False)
class _Installation:
    root: Path
    entry: Path
    runtime: Path
    size: tuple


@contextmanager
def _installed_images(root, pair, pins, size):
    # The pair is the preflight's private in-memory result, not a public
    # basename search or a receipt inferred from the scalar run summary.
    if (type(pair) is not tuple or len(pair) != 2 or pair[0] == pair[1]
            or not all(_relative(p) and p[-1].casefold().endswith(".exe") for p in pair)):
        raise Refused("metadata_pair_unverified")
    if (type(pins) is not tuple or len(pins) != 2
            or not all(type(v) is str and re.fullmatch(r"[0-9a-f]{64}", v) for v in pins)):
        raise Refused("installed_image_unverified")
    if type(size) is not tuple or len(size) != 2 or any(type(v) is not int or not 0 < v <= 16384 for v in size):
        raise Refused("client_geometry_unverified")
    try:
        root = _physical(root, directory=True)
    except (OSError, TypeError, ValueError, RuntimeError):
        raise Refused("installed_root_unverified") from None
    try:
        images = tuple(_physical(root.joinpath(*p)) for p in pair)
        if images[0] == images[1] or not all(p.is_relative_to(root) for p in images):
            raise Refused("metadata_pair_unverified")
        with ExitStack() as leases:
            checks = []
            for path, pin in zip(images, pins):
                stream = leases.enter_context(_read_only_image(path))
                before = _image_identity(path, stream)
                if hashlib.file_digest(stream, "sha256").hexdigest() != pin or _image_identity(path, stream) != before:
                    raise Refused("installed_image_unverified")
                checks.append((path, stream, before))
            yield _Installation(root, *images, size)
            if any(_image_identity(path, stream) != before for path, stream, before in checks):
                raise Refused("installed_image_unverified")
    except Refused:
        raise
    except (OSError, TypeError, ValueError, RuntimeError):
        raise Refused("installed_image_unverified") from None


def _observe(root, pair, pins, size, seconds, *, observer_factory=NormalLaunchObserver,
             process_options=None, owned_guard=None):
    # Shared sampling logic. Only the generated Linux test injects its native
    # process-table fixture and process-group ownership; public calls are Windows.
    if type(seconds) not in (int, float) or not 0 < seconds <= 75:
        return "observation_bound_unverified"
    outcome = UNKNOWN
    try:
        with _installed_images(root, pair, pins, size) as install:
            if owned_guard is not None and not owned_guard():
                return "owned_job_unverified"
            env = {k: v for k, v in os.environ.items() if k.upper() in _ENV}
            try:
                process = subprocess.Popen([str(install.entry)], cwd=install.entry.parent, env=env,
                                           stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                           stderr=subprocess.DEVNULL, close_fds=True, **(process_options or {}))
            except (OSError, ValueError, subprocess.SubprocessError):
                return "normal_entry_unavailable"
            try:
                witness = observer_factory(process, install.root, install.entry, install.runtime, install.size)
                deadline = monotonic() + seconds
                ranks = (UNKNOWN, OUTER_ONLY, CHILD_ONLY, CLIENT)
                while monotonic() < deadline:
                    status = witness.sample()
                    if status in ranks and ranks.index(status) > ranks.index(outcome):
                        outcome = status
                    if outcome == CLIENT:
                        break
                    sleep(min(.025, max(0, deadline - monotonic())))
            except Exception:
                outcome = UNKNOWN
            finally:
                # Only our direct Popen is reaped here. Caller must still
                # terminate/retire the whole already-owned job (descendants).
                try:
                    if process.poll() is None:
                        process.kill()
                    process.wait(timeout=3)
                except (OSError, subprocess.SubprocessError):
                    outcome = "direct_cleanup_unverified"
    except Refused as error:
        return str(error)
    return outcome if owned_guard is None or owned_guard() else "owned_job_unverified"


def observe_in_owned_job(root, pair, pins, size, job, *, seconds=75):
    """Return one fixed status inside an already-contained Windows worker.

    Call only for a separately owner-admitted legitimate normal installation.
    Image pins do not authenticate the rest of the install or its license state.
    The parent has to verify its entire owned Job is retired before accepting
    the returned historical observation. No process starts if Job ownership or
    the installed source identity/geometry is unverified.
    """
    if not _already_owned_job(job):
        return "owned_job_unverified"
    return _observe(root, pair, pins, size, seconds, owned_guard=lambda: _already_owned_job(job))
