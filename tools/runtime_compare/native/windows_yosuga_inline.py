"""Fixed read-only semantic observation in the Frida-owned original game child."""
import hashlib
import os
from pathlib import Path
from queue import Empty, Queue
from threading import Lock
import struct

from adapters import entis_yosuga_native as yosuga

FILES = (("yosuga.exe", yosuga.EXE_SHA256), ("system/yosuga.csx", yosuga.CSX_SHA256))
FRIDA_VERSION = "17.25.2"
SCRIPT = Path(__file__).with_name("entis_yosuga_title.js")
TITLE = {"event": "scene.ready", "t_us": 0, "fields": {"scene": "title"}}


class CleanupUnavailable(Exception):
    pass


def _verify(game):
    base = Path(game).resolve(strict=True)
    for relative, expected in FILES:
        path = base / relative
        if path.resolve(strict=True) != path or not path.is_file():
            raise ValueError("unsupported_native_build")
        with path.open("rb") as asset:
            if hashlib.file_digest(asset, "sha256").hexdigest() != expected:
                raise ValueError("unsupported_native_build")
    return base, base / FILES[0][0]


def observe(game, timeout=90):
    """Never attaches by an external process id or name; no hardware fallback."""
    if os.name != "nt" or struct.calcsize("P") != 8:
        return None, "native_host_unavailable"
    try:
        cwd, exe = _verify(game)
    except (OSError, ValueError):
        return None, "unsupported_native_build"
    try:
        import frida
    except ImportError:
        return None, "inline_dependency_unavailable"
    if frida.__version__ != FRIDA_VERSION:
        return None, "inline_dependency_unavailable"
    try:
        return _owned(frida.get_local_device(), cwd, exe, timeout, frida.ProcessNotFoundError)
    except CleanupUnavailable:
        return None, "inline_cleanup_unavailable"
    except Exception:  # Frida/RPC/file errors can contain private paths.
        return None, "inline_host_unavailable"


def _owned(device, cwd, exe, timeout, already_exited):
    results = Queue(maxsize=1)
    lock = Lock()
    settled = False

    def offer(value):
        nonlocal settled
        with lock:
            if not settled:
                settled = True
                results.put_nowait(value)

    def message(event, data):
        if event.get("type") == "send" and data is None:
            marker = event.get("payload")
            if marker == "title":
                offer((TITLE, None))
                return
            if marker == "context_unavailable":
                offer((None, "inline_context_unavailable"))
                return
        offer((None, "inline_message_unavailable"))

    # This local, suspended spawn is the only entry to a process in this module.
    pid = device.spawn([str(exe)], cwd=str(cwd), stdio="pipe")
    session = None
    child_exited = False

    def detached(reason, *_):
        nonlocal child_exited
        child_exited = reason == "process-terminated"
        offer((None, "inline_child_detached"))

    try:
        session = device.attach(pid)
        session.on("detached", detached)
        script = session.create_script(SCRIPT.read_text(encoding="utf-8"))
        script.on("message", message)
        script.load()
        if script.exports_sync.install(str(exe)) is not True:
            return None, "inline_site_unavailable"
        device.resume(pid)
        try:
            return results.get(timeout=timeout)
        except Empty:
            return None, "inline_title_timeout"
    finally:
        # No PID lookup, no fallback. Kill only the child we just created.
        try:
            try:
                if not child_exited:
                    device.kill(pid)
            except already_exited:
                pass
        except Exception as exc:
            raise CleanupUnavailable() from exc
        finally:
            try:
                if session is not None and not session.is_detached:
                    session.detach()
            except Exception as exc:
                if not session.is_detached:
                    raise CleanupUnavailable() from exc
