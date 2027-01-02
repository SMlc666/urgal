"""Strict generated Hy scene -> native window -> external X11 pixel witness.

Only the deliberately authored solid rectangles and bitmap letters in the
native generated fixture are compared. Never a commercial game or physical
GPU claim. The existing Siglus driver supplies bounded Xvfb/PID/protocol checks.
"""
import importlib.util
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("native_siglus_window_control", HERE / "siglus-window-player-x11.py")
if spec is None or spec.loader is None:
    raise RuntimeError("missing independent native window ownership helper")
control = importlib.util.module_from_spec(spec)
spec.loader.exec_module(control)

TITLE = r"^Urgal native generated Hy player$"
CHOICE_TITLE = r"^Urgal native generated Hy choice player$"
FIRST = "hy PRESENTED stage=110 visible=5 reads=1 input=None first_ready=true"
ADVANCE = "hy PRESENTED stage=120 visible=0 reads=1 input=Some(Click) first_ready=false"
SECOND = "hy PRESENTED stage=120 visible=4 reads=2 input=None first_ready=false"
FINAL = "hy PRESENTED stage=120 visible=4 reads=2 input=Some(Click) first_ready=false"
EXPECTED = [FIRST, ADVANCE, SECOND, FINAL]
# Independent literal expected bitmap of authored neutral letters.
LETTERS = {
    'H': ("#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"),
    'E': ("#####", "#....", "#....", "####.", "#....", "#....", "#####"),
    'L': ("#....", "#....", "#....", "#....", "#....", "#....", "#####"),
    'O': (".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."),
    'N': ("#...#", "##..#", "#.#.#", "#..##", "#...#", "#...#", "#...#"),
    'X': ("#...#", "#...#", ".#.#.", "..#..", ".#.#.", "#...#", "#...#"),
    'T': ("#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."),
}


def expected_pixels(width, height, scene):
    """Independent complete RGB raster oracle for known generated fixture."""
    if scene not in ("HELLO", "NEXT", "ONE", "CHOICE0", "CHOICE2") or not (128 <= width <= 2048 and 96 <= height <= 2048):
        raise ValueError("invalid generated fixture dimensions")
    vw = min(width, height * 4 // 3) if width * 3 > height * 4 else width
    vh = height if width * 3 > height * 4 else width * 3 // 4
    if vw < 128 or vh < 96:
        raise ValueError("generated viewport too small")
    ox, oy = (width - vw) // 2, (height - vh) // 2
    result = bytearray(width * height * 3)

    def fill(x, y, w, h, rgb):
        x0, y0 = ox + x * vw // 320, oy + y * vh // 240
        x1, y1 = ox + (x + w) * vw // 320, oy + (y + h) * vh // 240
        row = rgb * (x1 - x0)
        for yy in range(y0, y1):
            at = (yy * width + x0) * 3
            result[at:at + len(row)] = row

    fill(0, 0, 320, 240, b"\xff\x00\x00" if scene == "NEXT" else b"\x00\x00\xff")
    if scene == "NEXT":
        fill(112, 35, 44, 95, b"\x00\xff\x00")  # authored actor 21, slot 1

    def glyphs(text, y):
        for col, ch in enumerate(text):
            for row, mask in enumerate(LETTERS[ch]):
                for bit, cell in enumerate(mask):
                    if cell == '#':
                        fill(40 + col * 24 + bit * 4, y + row * 4, 4, 4, b"\x00\xff\x00")
    if scene.startswith("CHOICE"):
        glyphs("HELLO", 22)
        glyphs("NEXT", 94)
        fill(20, 30 if scene == "CHOICE0" else 102, 12, 12, b"\x00\xff\x00")
    else:
        glyphs(scene, 178)
    return bytes(result)


def exact_rgb_xwd(data, width, height, expected):
    """Require full exact known TrueColor RGB bytes; no screenshot/cursor inference."""
    if len(data) < 100:
        return False
    h = struct.unpack_from(">25I", data)
    header, version, fmt, depth, w, ht, xoff, order = h[:8]
    bpp, stride, visual, red, green, blue = h[11:17]
    ncolors = h[19]
    if not (100 <= header <= 65536 and version == 7 and fmt == 2 and depth in (24, 32)
            and (w, ht) == (width, height) and xoff == 0 and order in (0, 1)
            and bpp in (24, 32) and visual == 4
            and ncolors <= 65536 and stride >= w * (bpp // 8)
            and (red, green, blue) == (0xff0000, 0x00ff00, 0x0000ff)):
        return False
    start = header + ncolors * 12
    if len(data) != start + stride * ht:
        return False
    if len(expected) != w * ht * 3:
        return False
    rgb = bytearray(w * ht * 3)
    size = bpp // 8
    for y in range(ht):
        row = data[start + y * stride:start + y * stride + w * size]
        # 24-bit native RGB components or 32-bit with the unused high byte;
        # independent comparison admits neither invisible nor wrong RGB.
        lanes = (2, 1, 0) if order == 0 else (size - 3, size - 2, size - 1)
        for lane, source in enumerate(lanes):
            rgb[y*w*3+lane:(y+1)*w*3:3] = row[source::size]
    return rgb == expected


def exact_xwd(data, width, height, scene):
    try:
        expected = expected_pixels(width, height, scene)
    except ValueError:
        return False
    return exact_rgb_xwd(data, width, height, expected)


def receipts(path):
    # A concurrent writer may not yet have written the trailing newline.
    # Ignore that partial tail until the complete receipt becomes observable.
    return [line.decode("ascii") for line in path.read_bytes().split(b"\n")[:-1]
            if line.startswith(b"hy PRESENTED ")]


def exact_prefix(path, prefix):
    current = receipts(path)
    if current != prefix[:len(current)] or len(current) > len(prefix):
        raise RuntimeError("unexpected Hy input/read/present receipt")
    return current == prefix


def focus(wid, deadline):
    control.command("xdotool", "windowfocus", "--sync", wid)
    control.poll(deadline, lambda: control.command("xdotool", "getwindowfocus", "-f").decode().strip() == wid,
                 "X11 focus did not move to exact selected window")


def pixels(wid, width, height, scene, deadline):
    control.poll(deadline, lambda: exact_xwd(control.command("xwd", "-silent", "-id", wid), width, height, scene),
                 f"external intact generated {scene} pixels missing at {width}x{height}")


def root_window():
    result = control.command("xwininfo", "-root").decode("ascii")
    matches = re.findall(r"^xwininfo: Window id: (0x[0-9a-fA-F]+)(?: |$)", result, re.M)
    if len(matches) != 1:
        raise RuntimeError("cannot identify isolated X11 root")
    return str(int(matches[0], 16))


def observe_still(path, prefix, duration):
    stop = time.monotonic() + duration
    while time.monotonic() < stop:
        if not exact_prefix(path, prefix):
            raise RuntimeError("previously observed Hy receipt disappeared")
        time.sleep(.025)


def run(binary, backend):
    control.isolated_display()
    if control.colors.windows(TITLE):
        raise RuntimeError("dedicated Xvfb already has a generated Hy window")
    root = root_window()
    deadline = time.monotonic() + 45
    with tempfile.TemporaryDirectory(prefix="native2-hy-x11-") as work:
        log = Path(work) / "engine.txt"
        with log.open("wb") as stderr, subprocess.Popen(
            [str(binary), "window-player", "--session-id", "63", "--generated-hy"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=stderr,
        ) as process:
            held_ctrl = False
            try:
                lines = control.protocol.Lines(process.stdout)
                control.protocol.expect(lines, deadline, "URGAL/1 READY 63")
                adapter = "Vulkan" if backend == "vulkan" else "Gl"
                target = re.compile(rf'hy TARGET backend={adapter} type=Cpu adapter=.*llvmpipe.*')
                if sum(bool(target.fullmatch(line)) for line in control.logs(log)) != 1:
                    raise RuntimeError("missing actual Hy software GPU owner identity")
                if not exact_prefix(log, EXPECTED[:1]):
                    raise RuntimeError("missing read receipt before READY")
                windows = control.colors.windows(TITLE)
                if len(windows) != 1 or not windows[0].isdecimal() or windows[0] == root:
                    raise RuntimeError("expected exactly the generated Hy player")
                wid = windows[0]
                control.own_window(wid, process, binary)
                focus(wid, deadline)
                control.poll(deadline, lambda: "hy FOCUS focused=true" in control.logs(log),
                             "native Hy did not observe initial window focus")
                pixels(wid, 320, 240, "HELLO", deadline)

                # Actual owned focus-out before sending input to the isolated
                # root. This is not target-message injection. A held Ctrl on
                # the root must not become a stale skip on focus return.
                baseline = len(control.logs(log))
                focus(root, deadline)
                control.poll(deadline, lambda: "hy FOCUS focused=false" in control.logs(log)[baseline:],
                             "native Hy did not observe actual focus loss")
                control.command("xdotool", "key", "Return")
                control.command("xdotool", "keydown", "Control_L")
                held_ctrl = True
                control.own_window(wid, process, binary)
                baseline = len(control.logs(log))
                focus(wid, deadline)
                control.poll(deadline, lambda: "hy FOCUS focused=true" in control.logs(log)[baseline:],
                             "native Hy did not observe focus resume")
                observe_still(log, EXPECTED[:1], .35)
                control.command("xdotool", "keyup", "Control_L")
                held_ctrl = False
                observe_still(log, EXPECTED[:1], .35)

                # Resize to a distinctly non-4:3 surface, require native
                # receipt only after the actual new target has presented.
                baseline = len(control.logs(log))
                control.own_window(wid, process, binary)
                control.command("xdotool", "windowsize", "--sync", wid, "400", "240")
                resized = re.compile(r"hy RESIZE count=[1-9][0-9]* width=400 height=240 present=[1-9][0-9]*")
                control.poll(deadline, lambda: any(resized.fullmatch(line) for line in control.logs(log)[baseline:]),
                             "missing actual resized surface receipt")
                pixels(wid, 400, 240, "HELLO", deadline)
                observe_still(log, EXPECTED[:1], .2)

                control.own_window(wid, process, binary)
                focus(wid, deadline)
                control.command("xdotool", "key", "Return")
                control.poll(deadline, lambda: exact_prefix(log, EXPECTED[:3]),
                             "ordinary Enter did not present actual next scene and commit read")
                pixels(wid, 400, 240, "NEXT", deadline)
                observe_still(log, EXPECTED[:3], .25)
                control.own_window(wid, process, binary)
                control.command("xdotool", "key", "Return")
                control.poll(deadline, lambda: exact_prefix(log, EXPECTED),
                             "second ordinary Enter did not reach final click")
                process.stdin.write(b"URGAL/1 CLOSE 63\n")
                process.stdin.flush()
                process.stdin.close()
                control.protocol.expect(lines, deadline, "URGAL/1 CLOSED 63")
                if lines.read(deadline) is not None or process.wait(timeout=control.protocol.remaining(deadline)) != 0:
                    raise RuntimeError("extra protocol or failed native Hy owner close")
                if not exact_prefix(log, EXPECTED):
                    raise RuntimeError("missing final exact read/input receipts")
                print(f"native2 generated Hy player PASS backend={backend} full_frames=3 pixels_checked=268800 reads=2 clicks=2 focus_resume=1 resize=1 stale_input=0 closed=1", flush=True)
            finally:
                try:
                    if held_ctrl:
                        control.command("xdotool", "keyup", "Control_L")
                finally:
                    if process.poll() is None:
                        process.terminate()
                        try:
                            process.wait(timeout=2)
                        except subprocess.TimeoutExpired:
                            process.kill()
                            process.wait(timeout=2)
                    print(log.read_text(errors="replace"), file=sys.stderr, end="")


def choice_line(stage, visible, reads, input):
    return f"hy PRESENTED stage={stage} visible={visible} reads={reads} input={input} first_ready=false"


def run_choice_branch(binary, backend, selected):
    """Actual two distinct authored branch paths on separately owned windows."""
    control.isolated_display()
    if control.colors.windows(CHOICE_TITLE):
        raise RuntimeError("dedicated Xvfb already has a generated Hy choice window")
    root = root_window()
    deadline = time.monotonic() + 45
    session_id = 64 + selected
    expected = [FIRST, choice_line(110, 0, 1, "Some(Click)"),
                choice_line(110, 0, 1, "Some(ChoiceMove(2))")]
    with tempfile.TemporaryDirectory(prefix="native2-hy-choice-x11-") as work:
        log = Path(work) / "engine.txt"
        with log.open("wb") as stderr, subprocess.Popen(
            [str(binary), "window-player", "--session-id", str(session_id), "--generated-hy-choice"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=stderr,
        ) as process:
            held_ctrl = False
            try:
                lines = control.protocol.Lines(process.stdout)
                control.protocol.expect(lines, deadline, f"URGAL/1 READY {session_id}")
                adapter = "Vulkan" if backend == "vulkan" else "Gl"
                target = re.compile(rf'hy TARGET backend={adapter} type=Cpu adapter=.*llvmpipe.*')
                if sum(bool(target.fullmatch(line)) for line in control.logs(log)) != 1:
                    raise RuntimeError("missing generated choice GPU owner identity")
                if not exact_prefix(log, expected[:1]):
                    raise RuntimeError("missing initial choice scenario read")
                windows = control.colors.windows(CHOICE_TITLE)
                if len(windows) != 1 or not windows[0].isdecimal() or windows[0] == root:
                    raise RuntimeError("expected exactly the owned generated choice player")
                wid = windows[0]
                control.own_window(wid, process, binary)
                focus(wid, deadline)
                control.poll(deadline, lambda: "hy FOCUS focused=true" in control.logs(log),
                             "choice window has no native focus receipt")
                pixels(wid, 320, 240, "HELLO", deadline)

                def key(name):
                    control.own_window(wid, process, binary)
                    if control.command("xdotool", "getwindowfocus", "-f").decode().strip() != wid:
                        raise RuntimeError("choice physical input lost owned focus")
                    control.command("xdotool", "key", name)

                key("Return")
                control.poll(deadline, lambda: exact_prefix(log, expected[:2]), "authored choice not reached")
                pixels(wid, 320, 240, "CHOICE0", deadline)
                key("Up")
                observe_still(log, expected[:2], .2)
                key("Down")
                control.poll(deadline, lambda: exact_prefix(log, expected[:3]), "enabled slot 2 not physically selected")
                pixels(wid, 320, 240, "CHOICE2", deadline)
                key("Down") # no wrap at last enabled row
                observe_still(log, expected[:3], .2)
                width = 320
                if selected == 0:
                    key("Up")
                    expected.append(choice_line(110, 0, 1, "Some(ChoiceMove(0))"))
                    control.poll(deadline, lambda: exact_prefix(log, expected), "reverse navigation did not return to slot 0")
                    pixels(wid, 320, 240, "CHOICE0", deadline)
                    asset, text = 110, "ONE"
                else:
                    baseline = len(control.logs(log))
                    focus(root, deadline)
                    control.poll(deadline, lambda: "hy FOCUS focused=false" in control.logs(log)[baseline:],
                                 "choice window did not observe actual focus loss")
                    control.command("xdotool", "key", "Up", "Return")
                    control.command("xdotool", "keydown", "Control_L")
                    held_ctrl = True
                    control.own_window(wid, process, binary)
                    baseline = len(control.logs(log))
                    focus(wid, deadline)
                    control.poll(deadline, lambda: "hy FOCUS focused=true" in control.logs(log)[baseline:],
                                 "choice window did not observe focus resume")
                    observe_still(log, expected, .3)
                    control.command("xdotool", "keyup", "Control_L")
                    held_ctrl = False
                    observe_still(log, expected, .3)
                    pixels(wid, 320, 240, "CHOICE2", deadline)
                    baseline = len(control.logs(log))
                    control.own_window(wid, process, binary)
                    control.command("xdotool", "windowsize", "--sync", wid, "400", "240")
                    resized = re.compile(r"hy RESIZE count=[1-9][0-9]* width=400 height=240 present=[1-9][0-9]*")
                    control.poll(deadline, lambda: any(resized.fullmatch(line) for line in control.logs(log)[baseline:]),
                                 "choice resize did not actually present")
                    pixels(wid, 400, 240, "CHOICE2", deadline)
                    observe_still(log, expected, .3)
                    width = 400
                    asset, text = 120, "NEXT"

                key("Return")
                expected.extend([choice_line(asset, 0, 1, f"Some(ChoiceSubmit({selected}))"),
                                 choice_line(asset, len(text), 2, "None")])
                control.poll(deadline, lambda: exact_prefix(log, expected), "source choice branch or actual read not observed")
                pixels(wid, width, 240, text, deadline)
                key("Return")
                expected.append(choice_line(asset, len(text), 2, "Some(Click)"))
                control.poll(deadline, lambda: exact_prefix(log, expected), "source branch final click did not present")
                process.stdin.write(f"URGAL/1 CLOSE {session_id}\n".encode("ascii"))
                process.stdin.flush()
                process.stdin.close()
                control.protocol.expect(lines, deadline, f"URGAL/1 CLOSED {session_id}")
                if lines.read(deadline) is not None or process.wait(timeout=control.protocol.remaining(deadline)) != 0:
                    raise RuntimeError("extra protocol or failed choice owner close")
                if not exact_prefix(log, expected):
                    raise RuntimeError("extra or missing final choice receipt")
            finally:
                try:
                    if held_ctrl:
                        control.command("xdotool", "keyup", "Control_L")
                finally:
                    if process.poll() is None:
                        process.terminate()
                        try:
                            process.wait(timeout=2)
                        except subprocess.TimeoutExpired:
                            process.kill()
                            process.wait(timeout=2)
                    print(log.read_text(errors="replace"), file=sys.stderr, end="")


def run_choice(binary, backend):
    run_choice_branch(binary, backend, 0)
    run_choice_branch(binary, backend, 2)
    print(f"native2 generated Hy choice PASS backend={backend} branches=2 full_frames=11 pixels_checked=883200 reads=4 choices=2 stale_input=0 closed=2", flush=True)


if __name__ == "__main__":
    if len(sys.argv) not in (3, 4) or (len(sys.argv) == 4 and sys.argv[3] != "choice") or sys.argv[2] not in ("vulkan", "gl") or os.environ.get("WGPU_BACKEND") != sys.argv[2]:
        raise SystemExit("expected actual built generated Hy executable and explicit software backend")
    binary = Path(sys.argv[1]).resolve(strict=True)
    if not binary.is_file() or not os.access(binary, os.X_OK):
        raise SystemExit("expected actual executable")
    if len(sys.argv) == 4:
        run_choice(binary, sys.argv[2])
    else:
        run(binary, sys.argv[2])
