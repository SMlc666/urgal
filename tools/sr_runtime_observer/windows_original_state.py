"""Private native Windows first-wait witness. No PID/offset CLI or asset access setup."""
from contextlib import contextmanager
import ctypes as ct
from dataclasses import dataclass
import hashlib
import hmac
import ntpath
import os
from pathlib import Path
import re
import struct
import tempfile
import time

import native_opening_calibration as native
from sr_accept import EXE_SHA


ROOT = Path(__file__).resolve().parents[2]
_FILE_CAP = 3_000_000
_DIALOG_UNITS = 96
# Exact disk slices vetted in the pinned image, excluding the C-string NUL.
# Keep originals out of source and output; the driver compares only Unicode digests.
_DIALOG_BODIES = (
    ("early_constructor_generic_failure", 0x17FF6C, 22),
    ("legacy_directx_probe_below_7", 0x1800D7, 24),
    ("directsound_initialization_failed", 0x18016A, 35),
    ("directdraw_initialization_failed", 0x180194, 34),
    ("windowed_fullscreen_offer", 0x18021B, 69),
)
_DIALOG_BRANCHES = frozenset(role for role, _, _ in _DIALOG_BODIES)
_IMAGE_SIZE = native.PE_END - native.PE_BASE
_HEADER_SIZE = 0x600
_SECTION = struct.Struct("<8sIIIIIIHHI")
# Three relocation-free probes in the pinned entry and AVG wait/ready code.
_CODE = ((0x1000, 12), (0x34320, 24), (0x35420, 24))
_REFS = tuple((source - native.PE_BASE, target - native.PE_BASE) for source, target in (
    (native.AVG_SLOT_REF, native.AVG_SLOT), (native.AVG_CLASS_REF, native.AVG_VTABLE),
))
_WAIT = frozenset((native.SNAP - native.PE_BASE + delta, size) for delta, size in (
    (0, 1), (0x95C, 4), (0xDA4, 4), (0xDA8, 4), (0xDAC, 4), (0xDB0, 1), (0xDB1, 1),
))
_READS = {(0, _HEADER_SIZE), *_CODE, *((rva, 4) for rva, _ in _REFS)} | _WAIT
_READER_ACCESS = 0x00100000 | 0x0400 | 0x0010  # SYNCHRONIZE, QUERY_INFORMATION, VM_READ


REASONS = frozenset({
    "native_win_profile_unverified", "native_win_private_fixture_unverified",
    "native_win_image_path_rejected", "native_win_exe_unavailable", "native_win_exe_pin_mismatch",
    "native_win_pe_unverified", "native_win_launch_unverified", "native_win_cleanup_unverified",
    "native_win_process_unverified", "native_win_module_unverified", "native_win_mapped_image_unverified",
    "native_win_global_reference_unverified", "native_win_role_unverified", "native_win_read_scope_rejected",
    "native_win_read_unavailable", "native_win_wait_unstable", "native_win_capture_unavailable",
    "native_win_witness_unverified",
})


class StateError(native.CalibrationError):
    """Fixed private acquisition/read/capture rejection code."""

    def __init__(self, code):
        self.code = code if code in REASONS else "native_win_witness_unverified"
        super().__init__(self.code)


def _role_ok(check, pid):
    try:
        return check(pid) is True
    except Exception:
        return False


@dataclass(frozen=True, repr=False)
class _Identity:
    pid: int
    created: int
    path: str
    guest: int
    host: int


@dataclass(frozen=True, repr=False)
class _Module:
    pid: int
    base: int
    size: int
    path: str


def _pathkey(path):
    path = os.fspath(path)
    if path.startswith("\\\\?\\"):
        path = path[4:]
    drive, tail = ntpath.splitdrive(path)
    if not re.fullmatch("[A-Za-z]:", drive) or not tail.startswith("\\"):
        raise StateError("native_win_image_path_rejected")
    # Require a local DOS path and canonical separator/parts.
    return ntpath.normcase(ntpath.normpath(path))


def _pristine_probes(image):
    """Validate the SHA, PE layout and relocation provenance on the disk copy."""
    error = "native_win_pe_unverified"
    try:
        if (len(image) > _FILE_CAP or
                not hmac.compare_digest(hashlib.sha256(image).hexdigest(), EXE_SHA)):
            raise StateError("native_win_exe_pin_mismatch")
        pe, = struct.unpack_from("<I", image, 0x3C)
        sig, machine, count, _, _, _, optsz, flags = struct.unpack_from("<4sHHIIIHH", image, pe)
        opt = pe + 24
        if (image[:2] != b"MZ" or pe != 0x200 or sig != b"PE\0\0" or machine != 0x14C or
                count != 8 or optsz != 0xE0 or flags & 0x21 or
                struct.unpack_from("<H", image, opt)[0] != 0x10B or
                struct.unpack_from("<I", image, opt + 16)[0] != 0x1000 or
                struct.unpack_from("<I", image, opt + 28)[0] != native.PE_BASE or
                struct.unpack_from("<II", image, opt + 56) != (_IMAGE_SIZE, _HEADER_SIZE) or
                struct.unpack_from("<I", image, opt + 92)[0] != 16):
            raise StateError(error)
        sections = []
        for i in range(count):
            name, vsize, rva, raw_size, raw, _, _, _, _, mask = _SECTION.unpack_from(
                image, opt + optsz + i * _SECTION.size)
            if not (0 < rva < rva + vsize <= _IMAGE_SIZE and 0 < raw <= raw + raw_size <= len(image)):
                raise StateError(error)
            sections.append((name.rstrip(b"\0"), rva, rva + vsize, raw, raw_size, mask))
        if (sections[0][0] != b".text" or sections[1][0] != b".data" or
                sections[-1][0] != b".reloc" or any(a[2] > b[1] for a, b in zip(sections, sections[1:]))):
            raise StateError(error)

        def mapped(rva, size, region, *, raw=False):
            for name, start, end, offset, raw_size, mask in sections:
                if name == region and start <= rva < rva + size <= end and mask & 0x40000000:
                    if not raw or (rva + size - start <= raw_size):
                        return offset + rva - start
            raise StateError(error)

        # The snapshot reads come from the writable image mapping, including
        # zero-filled virtual .data not represented by raw disk bytes.
        for rva, size in _WAIT:
            mapped(rva, size, b".data")

        reloc_rva, reloc_size = struct.unpack_from("<II", image, opt + 96 + 5 * 8)
        loc = mapped(reloc_rva, reloc_size, b".reloc", raw=True)
        end = loc + reloc_size
        fixups = set()
        while loc < end:
            page, block = struct.unpack_from("<II", image, loc)
            if page & 0xFFF or block < 8 or block & 1 or loc + block > end:
                raise StateError(error)
            for word, in struct.iter_unpack("<H", image[loc + 8:loc + block]):
                kind, rva = word >> 12, page + (word & 0xFFF)
                if kind == 0:
                    continue
                if kind != 3 or rva in fixups or rva + 4 > _IMAGE_SIZE:
                    raise StateError(error)
                fixups.add(rva)
            loc += block
        for rva, target in _REFS:
            off = mapped(rva, 4, b".data", raw=True)
            if rva not in fixups or struct.unpack_from("<I", image, off)[0] != native.PE_BASE + target:
                raise StateError(error)
            mapped(target, 4, b".data")

        probes = [(0, image[:_HEADER_SIZE])]
        for rva, size in _CODE:
            if any(v < rva + size and v + 4 > rva for v in fixups):
                raise StateError(error)
            off = mapped(rva, size, b".text", raw=True)
            probes.append((rva, image[off:off + size]))
        return tuple(probes)
    except struct.error:
        raise StateError(error) from None


class _OwnedWait:
    def __init__(self, api, read_handle, identity, module, probes, check_owned_window):
        self._api, self._handle, self._identity = api, read_handle, identity
        self._base = module.base
        self._check_owned_window = check_owned_window
        self._assert_role()
        self._assert_identity()
        if (module.pid != identity.pid or _pathkey(module.path) != _pathkey(identity.path) or
                module.size != _IMAGE_SIZE or module.base < 0x10000 or module.base & 0xFFFF or
                module.base + module.size > 0x80000000):
            raise StateError("native_win_module_unverified")
        for rva, expected in probes:
            if self._image_read(rva, len(expected)) != expected:
                raise StateError("native_win_mapped_image_unverified")
        self._assert_references()
        self._assert_identity()
        self._assert_role()

    @property
    def pid(self):
        """Private role-binding identifier, never a public status field."""
        return self._identity.pid

    def _assert_role(self):
        if not _role_ok(self._check_owned_window, self.pid):
            raise StateError("native_win_role_unverified")

    def _assert_identity(self):
        if (self._handle is None or not self._api.alive(self._handle) or
                self._api.identity(self._handle) != self._identity):
            raise StateError("native_win_process_unverified")

    def _image_read(self, rva, size):
        if (rva, size) not in _READS or not 0 <= rva < rva + size <= _IMAGE_SIZE:
            raise StateError("native_win_read_scope_rejected")
        addr = self._base + rva
        result = self._api.image_read(self._handle, self._base, addr, size)
        if len(result) != size:
            raise StateError("native_win_read_unavailable")
        return result

    def _assert_references(self):
        for rva, expected in _REFS:
            if int.from_bytes(self._image_read(rva, 4), "little") != self._base + expected:
                raise StateError("native_win_global_reference_unverified")

    def __call__(self):
        self._assert_identity()
        self._assert_role()
        self._assert_references()

        def read(preferred, size):
            rva = preferred - native.PE_BASE
            if (rva, size) not in _WAIT:
                raise StateError("native_win_read_scope_rejected")
            return self._image_read(rva, size)

        a, b = native.sample_cursor(read), native.sample_cursor(read)
        self._assert_references()
        self._assert_identity()
        self._assert_role()
        if a != b:
            raise StateError("native_win_wait_unstable")
        return a

    def bracket_exact_frame(self, capture):
        """Only return a private frame bracketed by two exact waits and role checks."""
        if self() is not native.WaitSample.EXACT_WAIT:
            return None
        self._assert_role()
        try:
            frame = capture()
        except Exception:
            raise StateError("native_win_capture_unavailable") from None
        self._assert_role()
        return frame if self() is native.WaitSample.EXACT_WAIT else None

    def _retire(self):
        self._handle = None


def _select_module(api, handle, identity, *, now=time.monotonic, sleep=time.sleep):
    deadline = now() + 2
    for _ in range(40):
        if not api.alive(handle) or api.identity(handle) != identity:
            raise StateError("native_win_process_unverified")
        found = api.main_module(identity.pid)
        if found is not None:
            if not api.alive(handle) or api.identity(handle) != identity:
                raise StateError("native_win_process_unverified")
            return found
        if now() >= deadline:
            break
        sleep(.05)
    raise StateError("native_win_module_unverified")


def _dialog_fingerprints(pinned_image, to_utf16le):
    """Derive a closed lookup from the already verified, held executable bytes."""
    fingerprints = {}
    for name, offset, length in _DIALOG_BODIES:
        body = pinned_image[offset:offset+length+1]
        if len(body) != length+1 or body[-1] != 0 or 0 in body[:-1]:
            return {}
        wide = to_utf16le(body[:-1])
        if not wide or len(wide) % 2 or len(wide) >= 2*(_DIALOG_UNITS-1):
            return {}
        digest = hashlib.sha256(wide).digest()
        if digest in fingerprints:
            return {}  # never guess between merged/ambiguous platform conversions
        fingerprints[digest] = name
    return fingerprints


class _OwnedOriginal:
    def __init__(self, api, reader_handle, identity, probes, dialog_fingerprints=None):
        self._api, self._reader_handle, self._identity = api, reader_handle, identity
        self._probes, self._reader = probes, None
        self.dialog_fingerprints = dialog_fingerprints or {}

    @property
    def pid(self):
        """Identifier solely for the caller to verify its native role window."""
        return self._identity.pid

    def require_live(self):
        """Recheck the retained process identity before using its desktop role."""
        if (self._reader_handle is None or not self._api.alive(self._reader_handle)
                or self._api.identity(self._reader_handle) != self._identity):
            raise StateError("native_win_process_unverified")

    def bind(self, check_owned_window):
        """Bind once, after the verified window exists and the loader is ready.

        check_owned_window(pid) must independently authenticate the exact
        HWND, process owner, foreground/focus, physical geometry and capture
        scope. No memory sample is made until the checker returns True.
        """
        if self._reader_handle is None or self._reader is not None or not _role_ok(check_owned_window, self.pid):
            raise StateError("native_win_role_unverified")
        module = _select_module(self._api, self._reader_handle, self._identity)
        self._reader = _OwnedWait(self._api, self._reader_handle, self._identity, module,
                                  self._probes, check_owned_window)
        return self._reader

    def _retire(self):
        if self._reader is not None:
            self._reader._retire()
        self._reader_handle = None


@contextmanager
def launch_owned_original(game_dir, *, role):
    """Launch this exact game once; no user PID, offset, or launch arguments.

    The original must be staged by the approved native runner in a unique
    private RUNNER_TEMP fixture, outside the repository. Control held here,
    not by the platform-independent capture/VM classifier.
    """
    if role != "original" or os.name != "nt" or ct.sizeof(ct.c_void_p) != 8:
        raise StateError("native_win_profile_unverified")
    try:
        temp = Path(os.environ["RUNNER_TEMP"]).resolve(strict=True)
        root = Path(game_dir).resolve(strict=True)
        leaf = root/"SR.exe"
        if (not root.is_dir() or root == temp or not root.is_relative_to(temp) or root.is_relative_to(ROOT)
                or leaf.is_symlink() or not leaf.is_file() or len(str(leaf)) >= 260):
            raise ValueError
        path = str(leaf)
        _pathkey(path)
    except (KeyError, OSError, ValueError, RuntimeError):
        raise StateError("native_win_private_fixture_unverified") from None
    api = _Windows()
    with api.locked_file(path) as locked:
        if _pathkey(api.final_file(locked)) != _pathkey(path):
            raise StateError("native_win_image_path_rejected")
        image = api.file_bytes(locked)
        probes = _pristine_probes(image)
        dialog_fingerprints = _dialog_fingerprints(image, api.dialog_wide)
        del image
        with tempfile.TemporaryDirectory(prefix="urgal-native-profile-", dir=root.parent) as workspace:
            with api.child(path, str(root), Path(workspace)) as (owner, pid, handle):
                identity = api.identity(owner)
                if (identity.pid != pid or not identity.created or identity.guest != 0x14C or
                        identity.host != 0x8664 or _pathkey(identity.path) != _pathkey(path)):
                    raise StateError("native_win_process_unverified")
                target = _OwnedOriginal(api, handle, identity, probes, dialog_fingerprints)
                try:
                    yield target
                finally:
                    target._retire()


# Explicit Win64 ABI. These structures are inert on other platforms; only the
# real native runner constructs _Windows or opens any kernel32 handles.
_D = ct.c_uint32
_W = ct.c_uint16
_H = ct.c_void_p
_SZ = ct.c_size_t
_B = ct.c_int32
_WSTR = ct.c_wchar_p


class _Time(ct.Structure):
    _fields_ = [("low", _D), ("high", _D)]


class _FileInfo(ct.Structure):
    _fields_ = [("attrs", _D), ("created", _Time), ("access", _Time), ("write", _Time),
                ("volume", _D), ("size_hi", _D), ("size_lo", _D), ("links", _D),
                ("index_hi", _D), ("index_lo", _D)]


class _Process(ct.Structure):
    _fields_ = [("handle", _H), ("thread", _H), ("pid", _D), ("tid", _D)]


class _Start(ct.Structure):
    _fields_ = [("cb", _D), ("reserved", _WSTR), ("desktop", _WSTR), ("title", _WSTR),
                *[(name, _D) for name in ("x", "y", "xs", "ys", "xc", "yc", "fill", "flags")],
                ("show", _W), ("r2len", _W), ("r2", _H), ("stdin", _H), ("stdout", _H), ("stderr", _H)]


class _ModuleEntry(ct.Structure):
    _fields_ = [("size", _D), ("module_id", _D), ("pid", _D), ("global_usage", _D), ("process_usage", _D),
                ("base", _H), ("image_size", _D), ("module", _H),
                ("name", ct.c_wchar * 256), ("path", ct.c_wchar * 260)]


class _Memory(ct.Structure):
    _fields_ = [("start", _H), ("allocation_base", _H), ("initial_protection", _D), ("partition", _W),
                ("length", _SZ), ("state", _D), ("protection", _D), ("kind", _D)]


class _Windows:
    def __init__(self):
        if (ct.sizeof(ct.c_wchar) != 2 or ct.sizeof(_Start) != 104 or ct.sizeof(_Process) != 24 or
                ct.sizeof(_ModuleEntry) != 1080 or ct.sizeof(_Memory) != 48 or ct.sizeof(_FileInfo) != 52):
            raise StateError("native_win_profile_unverified")
        k = ct.WinDLL("kernel32", use_last_error=True)
        p = ct.POINTER

        def bind(name, result, *args):
            member = getattr(k, name)
            member.restype, member.argtypes = result, args
            setattr(self, name, member)

        bind("CreateFileW", _H, _WSTR, _D, _D, _H, _D, _D, _H)
        bind("GetFinalPathNameByHandleW", _D, _H, _WSTR, _D, _D)
        bind("GetFileInformationByHandle", _B, _H, p(_FileInfo))
        bind("ReadFile", _B, _H, _H, _D, p(_D), _H)
        bind("MultiByteToWideChar", ct.c_int32, _D, _D, _H, ct.c_int32, _H, ct.c_int32)
        bind("CloseHandle", _B, _H)
        bind("GetSystemWindowsDirectoryW", _D, _WSTR, _D)
        bind("CreateProcessW", _B, _WSTR, _WSTR, _H, _H, _B, _D, _H, _WSTR, p(_Start), p(_Process))
        bind("GetCurrentProcess", _H)
        bind("DuplicateHandle", _B, _H, _H, _H, p(_H), _D, _B, _D)
        bind("GetProcessId", _D, _H)
        bind("GetProcessTimes", _B, _H, p(_Time), p(_Time), p(_Time), p(_Time))
        bind("QueryFullProcessImageNameW", _B, _H, _D, _WSTR, p(_D))
        bind("IsWow64Process2", _B, _H, p(_W), p(_W))
        bind("WaitForSingleObject", _D, _H, _D)
        bind("TerminateProcess", _B, _H, _D)
        bind("CreateToolhelp32Snapshot", _H, _D, _D)
        bind("Module32FirstW", _B, _H, p(_ModuleEntry))
        bind("VirtualQueryEx", _SZ, _H, _H, p(_Memory), _SZ)
        bind("ReadProcessMemory", _B, _H, _H, _H, _SZ, p(_SZ))

    @staticmethod
    def _ok_handle(handle):
        return handle not in (None, 0, _H(-1).value)

    @contextmanager
    def locked_file(self, path):
        # Share-read only, with the final component opened as-is (no reparse).
        handle = self.CreateFileW(path, 0x80000000, 1, None, 3, 0x00200000, None)
        if not self._ok_handle(handle):
            raise StateError("native_win_exe_unavailable")
        try:
            yield handle
        finally:
            self.CloseHandle(handle)

    def final_file(self, handle):
        path = ct.create_unicode_buffer(512)
        length = self.GetFinalPathNameByHandleW(handle, path, len(path), 0)
        if not 0 < length < len(path):
            raise StateError("native_win_image_path_rejected")
        return path.value

    def file_bytes(self, handle):
        info, received = _FileInfo(), _D()
        if (not self.GetFileInformationByHandle(handle, ct.byref(info)) or info.attrs & 0x410 or
                info.links != 1 or info.size_hi != 0 or not 0 < info.size_lo <= _FILE_CAP):
            raise StateError("native_win_exe_unavailable")
        buffer = ct.create_string_buffer(info.size_lo)
        if (not self.ReadFile(handle, buffer, len(buffer), ct.byref(received), None) or
                received.value != len(buffer)):
            raise StateError("native_win_exe_unavailable")
        return buffer.raw

    def dialog_wide(self, raw):
        source = ct.create_string_buffer(raw)
        wide = (_W * _DIALOG_UNITS)()
        # MessageBoxA takes an ANSI C string. Apply the runner's CP_ACP
        # conversion to the proven body bytes, with no byte/text rewriting.
        count = self.MultiByteToWideChar(0, 0, source, len(raw), wide, len(wide))
        return ct.string_at(wide, count * 2) if 0 < count < len(wide)-1 else None

    @contextmanager
    def child(self, path, cwd, workspace):
        root = ct.create_unicode_buffer(512)
        length = self.GetSystemWindowsDirectoryW(root, len(root))
        if not 0 < length < len(root):
            raise StateError("native_win_launch_unverified")
        _pathkey(root.value)
        home = workspace/"home"
        app = home/"AppData"
        settings = {"SystemRoot": root.value, "WINDIR": root.value,
                    "PATH": root.value + "\\System32;" + root.value, "USERPROFILE": str(home),
                    "APPDATA": str(app/"Roaming"), "LOCALAPPDATA": str(app/"Local"),
                    "TEMP": str(workspace/"tmp"), "TMP": str(workspace/"tmp")}
        for key in ("APPDATA", "LOCALAPPDATA", "TEMP"):
            Path(settings[key]).mkdir(parents=True, exist_ok=False)
        environment = ct.create_unicode_buffer("\0".join(
            key + "=" + settings[key] for key in sorted(settings, key=str.casefold)) + "\0")
        command = ct.create_unicode_buffer('"' + path + '"')
        start, proc, reader = _Start(), _Process(), _H()
        start.cb = ct.sizeof(start)
        if not self.CreateProcessW(path, command, None, None, False, 0x400, environment, cwd,
                                   ct.byref(start), ct.byref(proc)):
            raise StateError("native_win_launch_unverified")
        try:
            current = self.GetCurrentProcess()
            if not self.DuplicateHandle(current, proc.handle, current, ct.byref(reader), _READER_ACCESS, False, 0):
                raise StateError("native_win_read_unavailable")
            yield proc.handle, proc.pid, reader.value
        finally:
            # Control is permitted only on the original CreateProcessW handle,
            # never on a PID lookup or on the VM-read-only duplicate.
            if reader.value:
                self.CloseHandle(reader.value)
            state = self.WaitForSingleObject(proc.handle, 0)
            if state == 0x102:
                self.TerminateProcess(proc.handle, 2)
                state = self.WaitForSingleObject(proc.handle, 2000)
            self.CloseHandle(proc.thread)
            self.CloseHandle(proc.handle)
            if state != 0:
                raise StateError("native_win_cleanup_unverified")

    def alive(self, handle):
        return self.WaitForSingleObject(handle, 0) == 0x102

    def identity(self, handle):
        path = ct.create_unicode_buffer(512)
        pid, length = self.GetProcessId(handle), _D(len(path))
        created, exited, kernel, user = _Time(), _Time(), _Time(), _Time()
        guest, host = _W(), _W()
        if (not pid or not self.GetProcessTimes(handle, ct.byref(created), ct.byref(exited),
                                               ct.byref(kernel), ct.byref(user)) or
                not self.QueryFullProcessImageNameW(handle, 0, path, ct.byref(length)) or
                not 0 < length.value < len(path) or
                not self.IsWow64Process2(handle, ct.byref(guest), ct.byref(host))):
            raise StateError("native_win_process_unverified")
        _pathkey(path.value)
        birth = (created.high << 32) | created.low
        return _Identity(pid, birth, path.value, guest.value, host.value)

    def main_module(self, pid):
        snapshot = self.CreateToolhelp32Snapshot(0x10, pid)  # SNAPMODULE32: explicitly the pinned WOW64 guest
        if not self._ok_handle(snapshot):
            if ct.get_last_error() in (24, 299):  # loader not ready: BAD_LENGTH, PARTIAL_COPY
                return None
            raise StateError("native_win_module_unverified")
        try:
            module = _ModuleEntry()
            module.size = ct.sizeof(module)
            if not self.Module32FirstW(snapshot, ct.byref(module)):
                if ct.get_last_error() in (18, 24, 299):  # NO_MORE_FILES or loader still initialising
                    return None
                raise StateError("native_win_module_unverified")
            if module.module != module.base or module.name.casefold() != "sr.exe":
                raise StateError("native_win_module_unverified")
            return _Module(module.pid, module.base or 0, module.image_size, module.path)
        finally:
            self.CloseHandle(snapshot)

    def image_read(self, handle, base, addr, size):
        if (addr - base, size) not in _READS:
            raise StateError("native_win_read_scope_rejected")
        region, received = _Memory(), _SZ()
        if (self.VirtualQueryEx(handle, addr, ct.byref(region), ct.sizeof(region)) != ct.sizeof(region) or
                region.start is None or region.allocation_base != base or region.state != 0x1000 or
                region.kind != 0x1000000 or region.protection & 0x100 or
                (region.protection & 0xFF) not in (2, 4, 8, 0x20, 0x40, 0x80) or
                not region.start <= addr < addr + size <= region.start + region.length):
            raise StateError("native_win_mapped_image_unverified")
        buffer = ct.create_string_buffer(size)
        if (not self.ReadProcessMemory(handle, addr, buffer, size, ct.byref(received)) or
                received.value != size):
            raise StateError("native_win_read_unavailable")
        return buffer.raw
