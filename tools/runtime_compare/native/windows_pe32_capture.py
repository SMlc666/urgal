"""One read-only semantic probe in an owned WOW64 child (Windows x64 only).

Only a trusted, fingerprint-pinning adapter supplies the site and reducer.
Profiles cannot attach to a process, choose an address, or run a program.
"""
import ctypes as C
from dataclasses import dataclass
import hashlib
import os
from pathlib import Path
import struct
import subprocess
import time

D, P = C.c_uint32, C.c_void_p
class _Exception(C.Structure):
    _fields_ = [("code", D), ("flags", D), ("chained", P), ("address", P),
                ("count", D), ("args", P * 15), ("first", D)]
class _Create(C.Structure):
    _fields_ = [("file", P), ("process", P), ("thread", P), ("base", P)]
class _Payload(C.Union):
    _fields_ = [("exception", _Exception), ("create", _Create), ("file", P)]
class _Event(C.Structure):
    _fields_ = [("code", D), ("pid", D), ("tid", D), ("data", _Payload)]
class _Context(C.Structure):
    _fields_ = [(k, D) for k in ("flags", "dr0", "dr1", "dr2", "dr3", "dr6", "dr7")] + [
        ("fp", C.c_ubyte * 112)] + [(k, D) for k in (
        "gs", "fs", "es", "ds", "edi", "esi", "ebx", "edx", "ecx", "eax",
        "ebp", "eip", "cs", "eflags", "esp", "ss")] + [("extended", C.c_ubyte * 512)]

_CONTEXT = 0x10013  # WOW64 control, integer, debug registers.
_CONTINUE, _PASS_EXCEPTION = 0x10002, 0x80010001
_STARTUP = (0x80000003, 0x4000001F)
_SINGLE_STEP = (0x80000004, 0x4000001E)


@dataclass(frozen=True)
class Follow:
    site_rva: int | None
    observe: object
    drive: object


def _kernel():
    k = C.WinDLL("kernel32", use_last_error=True)
    sig = {
        "CloseHandle": [P],
        "WaitForDebugEvent": [C.POINTER(_Event), D],
        "ContinueDebugEvent": [D, D, D],
        "Wow64GetThreadContext": [P, C.POINTER(_Context)],
        "Wow64SetThreadContext": [P, C.POINTER(_Context)],
        "ReadProcessMemory": [P, P, P, C.c_size_t, C.POINTER(C.c_size_t)],
        "DebugActiveProcessStop": [D],
    }
    for name, args in sig.items():
        f = getattr(k, name)
        f.argtypes, f.restype = args, C.c_int
    return k


def _hash(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def _verify(game, files):
    game = Path(game).resolve(strict=True)
    actual = []
    for relative, expected in files:
        path = game.joinpath(*relative.split("/"))
        if (path.resolve(strict=True) != path or not path.is_file()
                or not path.is_relative_to(game) or _hash(path) != expected):
            raise ValueError("unsupported_native_build")
        actual.append(path)
    if not actual or actual[0].suffix.lower() != ".exe":
        raise ValueError("unsupported_native_build")
    return game, actual[0]


def observe(game, *, files, site_rva, observe_site, timeout=90, follow=None):
    """Observe a single resolved native adapter; return (row-or-None, reason).

    files and site_rva are trusted source constants, never loaded directly
    from an end-user profile. observe_site receives only the owned child's
    stopped context and a bounded read callable valid during that event.
    """
    if os.name != "nt" or C.sizeof(P) != 8:
        return None, "native_host_unavailable"
    try:
        cwd, exe = _verify(game, files)
    except (OSError, ValueError):
        return None, "unsupported_native_build"
    try:
        with exe.open("rb") as f:
            probe = f.read(4096)
        if probe[:2] != b"MZ":
            return None, "unsupported_native_build"
        pe = struct.unpack_from("<I", probe, 0x3C)[0]
        if not 0x40 <= pe <= len(probe) - 0x58 or struct.unpack_from("<4sH", probe, pe) != (b"PE\0\0", 0x14C):
            return None, "unsupported_native_build"
        # Both the small Cotopha PE and Delphi's later NT header fit here.
        header = probe[:max(0x200, pe + 0x58)]
        k = _kernel()
        app = subprocess.Popen([str(exe)], cwd=cwd, stdin=subprocess.DEVNULL,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                               creationflags=2)  # DEBUG_ONLY_THIS_PROCESS
    except (OSError, ValueError, struct.error, AttributeError):
        return None, "native_start_unavailable"
    try:
        return _pump(k, app, header, site_rva, observe_site, timeout, follow=follow)
    finally:
        # Popen owns this child only; the debug-loop duplicates no process or
        # thread handles. Windows closes debug-event handles on child exit.
        if app.poll() is None:
            k.DebugActiveProcessStop(app.pid)
            try:
                app.terminate()
            except ProcessLookupError:
                pass
        try:
            app.wait(timeout=6)
        except subprocess.TimeoutExpired:
            pass


def _arm(k, thread, address):
    ctx = _Context(flags=_CONTEXT)
    if not k.Wow64GetThreadContext(thread, C.byref(ctx)):
        return False
    if ctx.dr7 & 0xFF:
        return ctx.dr7 & 0xFF == 1 and ctx.dr0 == address
    ctx.dr0, ctx.dr6 = address, 0
    ctx.dr7 = (ctx.dr7 & ~(0xF << 16)) | 1
    return bool(k.Wow64SetThreadContext(thread, C.byref(ctx)))


def _pump(k, app, header, site_rva, observer, timeout, *, follow=None):
    e = _Event()
    process = main = base = None
    threads, startup, hits = {}, set(), 0
    first = None
    entry_time = time.monotonic_ns()
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if not k.WaitForDebugEvent(C.byref(e), 100):
            if C.get_last_error() in (121, 258):
                if first is not None and follow.site_rva is None:
                    reads = 0
                    def read_idle(addr, size):
                        nonlocal reads
                        reads += 1
                        if reads > 48:
                            raise OSError("native_observation_budget")
                        return _read(k, process, addr, size, 256)
                    try:
                        row = follow.observe(read_idle, base=base)
                    except (OSError, ValueError, struct.error):
                        return None, "native_follow_observation_unavailable"
                    if row is not None:
                        return [first, row], "observed"
                continue
            return None, "native_debug_unavailable"
        if e.pid != app.pid:
            return None, "native_unexpected_process"
        status, outcome, drive = _CONTINUE, None, False
        try:
            if e.code == 3:  # CREATE_PROCESS_DEBUG_EVENT
                c = e.data.create
                if c.file:
                    k.CloseHandle(c.file)
                process, main, base = c.process, e.tid, c.base
                if not (process and c.thread and base and base + site_rva <= 0xFFFFFFFF):
                    return None, "native_module_unverified"
                if _read(k, process, base, len(header), 4096) != header:
                    return None, "native_module_unverified"
                threads[main] = (c.thread, base + site_rva if _arm(k, c.thread, base + site_rva) else 0)
            elif e.code == 2 and e.data.file and base:  # CREATE_THREAD_DEBUG_EVENT
                if len(threads) >= 32:
                    return None, "native_thread_budget"
                rva = follow.site_rva if first is not None else site_rva
                threads[e.tid] = (e.data.file, base + rva if rva is not None and _arm(k, e.data.file, base + rva) else 0)
            elif e.code == 4:  # EXIT_THREAD_DEBUG_EVENT
                threads.pop(e.tid, None)
            elif e.code == 6 and e.data.file:  # LOAD_DLL_DEBUG_EVENT
                k.CloseHandle(e.data.file)
            elif e.code == 5:  # EXIT_PROCESS_DEBUG_EVENT
                return None, "native_exit_before_checkpoint"
            elif e.code == 1:
                status = _PASS_EXCEPTION
                ex = e.data.exception
                if e.tid not in threads or not ex.first:
                    continue
                thread, armed_at = threads[e.tid]
                if e.tid == main and ex.code in _STARTUP and ex.code not in startup and not hits:
                    startup.add(ex.code)
                    status = _CONTINUE
                    threads[main] = (thread, base + site_rva if _arm(k, thread, base + site_rva) else 0)
                elif armed_at and ex.code in _SINGLE_STEP and ex.address == armed_at:
                    ctx = _Context(flags=_CONTEXT)
                    if (not k.Wow64GetThreadContext(thread, C.byref(ctx))
                            or ctx.eip != ex.address or not ctx.dr6 & 1):
                        return None, "native_debug_context_unverified"
                    hits += 1
                    status = _CONTINUE
                    active, reads = True, 0
                    def read(addr, size):
                        nonlocal reads
                        reads += 1
                        if not active or reads > 24:
                            raise OSError("native_observation_budget")
                        return _read(k, process, addr, size, 256)
                    try:
                        if first is None:
                            row = observer(read, base=base, eip=ctx.eip, esp=ctx.esp, edi=ctx.edi)
                        elif follow.site_rva is not None and armed_at == base + follow.site_rva:
                            row = follow.observe(read, base=base, eip=ctx.eip, eax=ctx.eax,
                                                 ebp=ctx.ebp, t_us=(time.monotonic_ns() - entry_time) // 1000)
                        else:
                            row = None  # Other owned threads still had the first site.
                            ctx.dr0 = 0
                            ctx.dr7 &= ~1
                            threads[e.tid] = (thread, 0)
                    finally:
                        active = False
                    ctx.dr6 = 0
                    ctx.eflags |= 1 << 16  # Resume once past the watched instruction.
                    if row is not None:
                        if follow is not None and first is None:
                            next_address = 0 if follow.site_rva is None else base + follow.site_rva
                            if next_address and (not 0x10000 <= next_address <= 0xFFFFFFFF or next_address == armed_at):
                                return None, "native_follow_site_refused"
                            first, entry_time = row, time.monotonic_ns()
                            ctx.dr0 = next_address
                            if not next_address:
                                ctx.dr7 &= ~1
                            threads[e.tid] = (thread, next_address)
                            drive = True
                        else:
                            ctx.dr0 = 0
                            ctx.dr7 &= ~1
                            outcome = (row if first is None else [first, row]), "observed"
                    if not k.Wow64SetThreadContext(thread, C.byref(ctx)):
                        return None, "native_resume_unverified"
                    if hits >= 4096 and outcome is None:
                        return None, "native_poll_budget"
        except (OSError, ValueError, struct.error):
            return None, "native_observation_unavailable"
        finally:
            # Every notification must be continued before closing the owned
            # session, including early refusal and process-exit notifications.
            if not k.ContinueDebugEvent(e.pid, e.tid, status):
                return None, "native_continue_unverified"
        if drive:
            try:
                refusal = follow.drive(app.pid)
            except (OSError, ValueError):
                refusal = "native_input_unavailable"
            if refusal:
                return None, refusal
        if outcome is not None:
            return outcome
    if first is not None:
        return None, "native_follow_checkpoint_not_observed"
    return None, "native_checkpoint_not_observed" if any(a for _,a in threads.values()) else "native_debug_unavailable"


def _read(k, proc, addr, size, limit):
    if type(addr) is not int or type(size) is not int or not (
            0x10000 <= addr <= 0xFFFFFFFF and 0 < size <= limit and addr + size <= 0x100000000):
        raise ValueError("native_read_bounds")
    buf, count = C.create_string_buffer(size), C.c_size_t()
    if not k.ReadProcessMemory(proc, addr, buf, size, C.byref(count)) or count.value != size:
        raise OSError("native_read_unavailable")
    return buf.raw
