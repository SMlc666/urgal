"""Play one verified Hy route in its launch-owned Windows child."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
from queue import Empty, Full, Queue
import struct
import sys
from threading import Event
from time import monotonic, monotonic_ns

from bind_hy_letter_profile import bind_port_tree
from compare import load_profile, normalize_state
from native import hy_sr_dispatch as vm, hy_sr_ui_pump as ui
from native.windows_game_input import observe_owned_window, tap_owned_client

VERSION = "17.25.2"
STAGED_CONFIG = "cf0c30e5bd81828a4197b6ce6371b03b733e3ac8bb71888b9509c64c5c9645d9"


def verified_game(game):
    game = Path(game).resolve(strict=True)
    for name, expected in (("SR.exe", vm.EXE_SHA256), ("SR.ini", STAGED_CONFIG)):
        path = game / name
        if path.resolve(strict=True) != path or not path.is_file():
            raise ValueError("unsupported_native_build")
        with path.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != expected:
                raise ValueError("unsupported_native_build")
    return game, game / "SR.exe"


def observe(device, cwd, exe, profile, already_exited, *, timeout=100, progress=lambda _phase: None):
    start = monotonic_ns()
    deadline = monotonic() + timeout
    inbox, overflow, detached, exited = Queue(maxsize=256), Event(), Event(), Event()
    progress("spawn")
    child = device.spawn([str(exe)], cwd=str(cwd), stdio="pipe")
    session = None

    def received(channel, message, data):
        try:
            inbox.put_nowait((channel, message, data, (monotonic_ns() - start) // 1000))
        except Full:
            overflow.set()

    def disconnected(reason, *_):
        if reason == "process-terminated":
            exited.set()
        detached.set()

    try:
        progress("attach")
        session = device.attach(child)
        session.on("detached", disconnected)
        scripts = []
        for provider, name in ((ui, "ui"), (vm, "vm")):
            progress("load_" + name)
            script = session.create_script(provider.SCRIPT.read_text(encoding="utf-8"))
            script.on("message", lambda m, d, p=provider: received(p, m, d))
            script.load()
            progress("install_" + name)
            if script.exports_sync.install(str(exe)) is not True:
                return None, "inline_site_unavailable"
            scripts.append(script)
        progress("resume")
        device.resume(child)
        progress("wait_title")
        pressed = False
        press_at = None
        next_window_check = monotonic() + 1
        last_window = None
        window_reports = 0
        while monotonic() < deadline:
            if overflow.is_set() or detached.is_set():
                return None, "inline_stream_unavailable"
            try:
                channel, msg, data, t_us = inbox.get(timeout=max(0, min(.1, deadline-monotonic())))
            except Empty:
                if not pressed and monotonic() >= next_window_check and window_reports < 8:
                    window = observe_owned_window(child, size=(640, 480))
                    next_window_check = monotonic() + 2
                    if window != last_window:
                        progress("window_" + window)
                        last_window = window
                        window_reports += 1
                    if window == "dialog_directsound":
                        return None, "inline_original_directsound"
                continue
            row = channel.decode_message(msg, data, t_us)
            if channel is ui:
                if row["event"] != ui.RAW_EVENT or row["fields"] != {"surface": "title", "start_ready": True} or pressed:
                    return None, "inline_input_anchor_unavailable"
                def arm():
                    nonlocal press_at
                    if overflow.is_set() or detached.is_set() or not inbox.empty():
                        return False
                    press_at = (monotonic_ns() - start) // 1000
                    return True

                progress("title_ready")
                error = tap_owned_client(child, size=(640, 480), point=(103, 48), before_press=arm)
                if error:
                    return None, error
                pressed = True
                progress("wait_script")
            else:
                selected = normalize_state(profile, "left", row)
                if selected is not None:
                    if not pressed or press_at is None or t_us < press_at:
                        return None, "inline_unexpected_prior_event"
                    selected["t_us"] = 0
                    progress("wait_observed")
                    return selected, None
        if not pressed:
            progress("query_ui")
            try:
                furthest = scripts[0].exports_sync.progress()
                if type(furthest) is not str or furthest not in ui.PROGRESS:
                    furthest = "unknown"
            except Exception:
                furthest = "unknown"
            progress("ui_" + furthest)
        return None, "inline_wait_timeout" if pressed else "inline_title_timeout"
    finally:
        progress("stop_child")
        try:
            if not exited.is_set():
                device.kill(child)
        except already_exited:
            pass
        finally:
            if session is not None and not session.is_detached:
                progress("detach")
                session.detach()
        progress("closed")


def capture(game, profile, *, progress=lambda _phase: None):
    if os.name != "nt" or struct.calcsize("P") != 8:
        return None, "native_host_unavailable"
    progress("verify")
    try:
        cwd, exe = verified_game(game)
    except (OSError, ValueError):
        return None, "unsupported_native_build"
    try:
        import frida
    except ImportError:
        return None, "inline_dependency_unavailable"
    if frida.__version__ != VERSION:
        return None, "inline_dependency_unavailable"
    try:
        progress("provider")
        return observe(frida.get_local_device(), cwd, exe, profile, frida.ProcessNotFoundError,
                       progress=progress)
    except vm.DispatchUnavailable as err:
        reason = str(err)
        if reason in ("inline_message_unavailable", "inline_state_unavailable", "inline_context_unavailable"):
            return None, reason
        return None, "inline_state_unavailable"
    except Exception:
        return None, "inline_host_unavailable"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path)
    parser.add_argument("verified_port_tree")
    parser.add_argument("--result", type=Path)
    args = parser.parse_args()
    p = load_profile(io.BytesIO(json.dumps(bind_port_tree(args.verified_port_tree)).encode()))
    closed = False

    def report(phase):
        nonlocal closed
        closed = phase == "closed"
        print("HY_NATIVE_PHASE=" + phase, file=sys.stderr, flush=True)

    row, reason = capture(args.game, p, progress=report)
    records = [{"schema":1, "adapter":vm.ADAPTER, "fingerprint":vm.FINGERPRINT,
                "status":"ready" if row is not None else "unavailable"}]
    rc = 2 if row is None else 0
    if row is None:
        print(reason, file=sys.stderr, flush=True)
    else:
        records.extend((row, {"end":True}))
    result = "".join(json.dumps(item, separators=(",", ":")) + "\n" for item in records)
    if args.result is None:
        print(result, end="", flush=True)
    else:
        # A descendant must not retain a captured stdout pipe on Windows.
        with args.result.open("x", encoding="ascii", newline="\n") as stream:
            stream.write(result)
            stream.flush()
            os.fsync(stream.fileno())
        print("HY_NATIVE_PHASE=result_written", file=sys.stderr, flush=True)
    # The capture child is a dedicated CLI. Only after our game process
    # has been stopped and its session detached, avoid Frida's Windows
    # interpreter-shutdown threads delaying delivery of the completed result.
    if closed and os.name == "nt":
        os._exit(rc)
    return rc


if __name__ == "__main__":
    sys.exit(main())
