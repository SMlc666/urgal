"""Generated-only direct Siglus -> actual native X11 window player witness."""
import importlib.util
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time


def source_module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError("missing existing generated player control helper")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


HERE = Path(__file__).resolve().parent
protocol = source_module("native_player_control", HERE / "window-player-x11.py")
colors = source_module("native_xwd_control", HERE.parents[2] / "apps/urgal2_flutter/live_shell_x11.py")


def command(*args):
    return subprocess.run(args, check=True, timeout=3, stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout


def poll(deadline, predicate, description):
    while time.monotonic() < deadline:
        value = predicate()
        if value:
            return value
        time.sleep(.1)
    raise RuntimeError(description)


def logs(path):
    return path.read_text(errors="replace").splitlines()


def isolated_display():
    display = re.fullmatch(r":(\d+)(?:\.0)?", os.environ.get("DISPLAY", ""))
    if os.environ.get("URGAL2_GENERATED_XVFB") != "1" or display is None:
        raise RuntimeError("isolated generated Xvfb wrapper required")
    server_pid=int(Path(f"/tmp/.X{display.group(1)}-lock").read_text().strip())
    server=Path(f"/proc/{server_pid}")
    if server.stat().st_uid != os.getuid() or Path(os.readlink(server/"exe")).name != "Xvfb":
        raise RuntimeError("display is not this runner's Xvfb")
    if b"-nolisten\0tcp\0" not in (server/"cmdline").read_bytes():
        raise RuntimeError("Xvfb TCP must be disabled")
    authority=Path(os.environ["XAUTHORITY"])
    if not authority.is_file() or authority.stat().st_uid != os.getuid():
        raise RuntimeError("private X authority required")


def own_window(wid, process, binary):
    # Exact pinned winit X11 creates _NET_WM_PID; do not allow a missing PID
    # or an unrelated window that merely shares the title.
    if process.poll() is not None or Path(os.readlink(f"/proc/{process.pid}/exe")) != binary:
        raise RuntimeError("native player process is not the exact owned executable")
    if command("xdotool", "getwindowpid", wid).decode().strip() != str(process.pid):
        raise RuntimeError("wrong X11 window process identity")


def run(binary):
    isolated_display()
    if colors.windows("^Urgal native generated Siglus player$"):
        raise RuntimeError("dedicated Xvfb already has a direct player window")
    deadline = time.monotonic() + 40
    with tempfile.TemporaryDirectory(prefix="native2-siglus-x11-") as work:
        stderr_path = Path(work) / "engine.txt"
        with stderr_path.open("wb") as stderr, subprocess.Popen(
            [str(binary), "window-player", "--session-id", "61", "--generated-siglus"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=stderr,
        ) as process:
            try:
                lines = protocol.Lines(process.stdout)
                protocol.expect(lines, deadline, "URGAL/1 READY 61")
                frame = re.compile(r'SIGLUS_GENERATED_FRAME pixels=57600 backend=Vulkan type=Cpu adapter=.*llvmpipe.*')
                if sum(bool(frame.fullmatch(line)) for line in logs(stderr_path)) != 1:
                    raise RuntimeError("missing actual upstream Vulkan target evidence")
                windows = command("xdotool", "search", "--onlyvisible", "--name", "^Urgal native generated Siglus player$").decode().splitlines()
                if len(windows) != 1 or not windows[0].isdecimal():
                    raise RuntimeError("expected exactly the direct native player window")
                wid = windows[0]
                own_window(wid,process,binary)
                command("xdotool", "windowfocus", "--sync", wid)
                poll(deadline, lambda: command("xdotool", "getwindowfocus").decode().strip() == wid, "direct native player not focused")
                poll(deadline, lambda: colors.colors_from_xwd(command("xwd", "-silent", "-id", wid)) == ((0,0,0),(0,0,0)), "generated upstream target not visible in native window")
                geometry = dict(line.split("=",1) for line in command("xdotool", "getwindowgeometry", "--shell", wid).decode().splitlines() if "=" in line)
                w,h=int(geometry['WIDTH']),int(geometry['HEIGHT'])
                if w < 32 or h < 32:
                    raise RuntimeError("native target too small")
                x,y=w//4,h//4
                logical_x,logical_y=math.floor(x*1280/w+.5),math.floor(y*720/h+.5)
                # Two fresh native events; wait for the first actual delivery
                # and present before issuing the second, avoiding stale logs
                # or collapsing both positions during a single redraw.
                x0,y0=3*w//4,3*h//4
                pointer = dict(line.split("=",1) for line in command("xdotool", "getmouselocation", "--shell").decode().splitlines() if "=" in line)
                # Xvfb has no reparenting window manager. Avoid the current
                # absolute pointer position, which may produce no MotionNotify.
                if (int(pointer['X']),int(pointer['Y'])) == (int(geometry['X'])+x0,int(geometry['Y'])+y0):
                    x0,y0=w//2,h//2
                expected0=f"SIGLUS_GENERATED_INPUT x={math.floor(x0*1280/w+.5)} y={math.floor(y0*720/h+.5)}"
                baseline=len(logs(stderr_path))
                own_window(wid,process,binary)
                command("xdotool", "mousemove", "--window", wid, str(x0), str(y0))
                poll(deadline, lambda: expected0 in logs(stderr_path)[baseline:], "first fresh X11 pointer did not present")
                baseline=len(logs(stderr_path))
                own_window(wid,process,binary)
                command("xdotool", "mousemove", "--window", wid, str(x), str(y))
                poll(deadline, lambda: f"SIGLUS_GENERATED_INPUT x={logical_x} y={logical_y}" in logs(stderr_path)[baseline:], "second fresh X11 pointer did not reach upstream and then present")
                process.stdin.write(b"URGAL/1 CLOSE 61\n")
                process.stdin.flush()
                process.stdin.close()
                protocol.expect(lines, deadline, "URGAL/1 CLOSED 61")
                if lines.read(deadline) is not None or process.wait(timeout=protocol.remaining(deadline)) != 0:
                    raise RuntimeError("extra protocol or failed owner close")
                if logs(stderr_path).count("SIGLUS_GENERATED_SAVED") != 1:
                    raise RuntimeError("missing actual upstream save-before-close witness")
                print("native2 direct Siglus player PASS backend=vulkan target_pixels=57600 presented_window=1 input=2 saved=1 closed=1", flush=True)
            finally:
                if process.poll() is None:
                    process.terminate()
                    try:
                        process.wait(timeout=2)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait(timeout=2)
                print(stderr_path.read_text(errors="replace"), file=sys.stderr, end="")


if __name__ == "__main__":
    if len(sys.argv) != 2 or not os.environ.get("DISPLAY") or os.environ.get("WGPU_BACKEND") != "vulkan":
        raise SystemExit("expected built generated direct Siglus executable and explicit Xvfb Vulkan backend")
    binary = Path(sys.argv[1]).resolve(strict=True)
    if not binary.is_file() or not os.access(binary, os.X_OK):
        raise SystemExit("expected actual built native executable")
    run(binary)
