"""Actual generated native Entis owner -> owned X11 window pixels.

Uses the existing bounded Xvfb/PID/protocol and full TrueColor XWD
helpers. Generated neutral source fixture only; never commercial assets.
"""
import importlib.util
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("native_hy_window_helpers", HERE / "hy-window-player-x11.py")
if spec is None or spec.loader is None:
    raise RuntimeError("missing existing owned X11 helper")
hy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hy)
control = hy.control
TITLE = r"^Urgal native generated Entis player$"
EXPECTED = [
    f"entis PRESENTED revision={stage+1} stage={stage} redraw=true first_ready={'true' if stage==0 else 'false'} executed={executed}"
    for stage, executed in enumerate([39, 59, 79])
]
FIXTURE = HERE.parent / "entis-adapter/tests/fixtures/native_owner_scene.rgba.hex"


def expected_pixels(width, height, stage):
    if stage not in range(3) or not (128 <= width <= 2048 and 96 <= height <= 2048):
        raise ValueError("invalid generated owner scene/extent")
    logical = bytes.fromhex(FIXTURE.read_text().splitlines()[stage])
    if len(logical) != 8 * 6 * 4:
        raise ValueError("source fixture extent")
    vw, vh = (width, width * 3 // 4) if width * 3 <= height * 4 else (height * 4 // 3, height)
    ox, oy = (width - vw) // 2, (height - vh) // 2
    rgb = bytearray(width * height * 3)
    for y in range(vh):
        sy = (2*y+1)*6//(2*vh)
        for x in range(vw):
            sx = (2*x+1)*8//(2*vw)
            a=(sy*8+sx)*4
            b=((oy+y)*width+ox+x)*3
            rgb[b:b+3]=logical[a:a+3]
    return bytes(rgb)


def exact_prefix(path, prefix):
    got=[line.decode("ascii") for line in path.read_bytes().split(b"\n")[:-1] if line.startswith(b"entis PRESENTED ")]
    if got != prefix[:len(got)] or len(got)>len(prefix):
        raise RuntimeError("unexpected actual Entis revision or input receipt")
    return got == prefix


def observe_still(path, prefix, duration):
    stop=time.monotonic()+duration
    while time.monotonic()<stop:
        if not exact_prefix(path,prefix):
            raise RuntimeError("previously observed actual Entis revision disappeared")
        time.sleep(.025)


def pixels(wid,width,height,stage,deadline):
    expected=expected_pixels(width,height,stage)
    control.poll(deadline,lambda:hy.exact_rgb_xwd(control.command("xwd","-silent","-id",wid),width,height,expected),
                 f"missing actual complete Entis stage {stage} pixels at {width}x{height}")


def run(binary, backend):
    control.isolated_display()
    if control.colors.windows(TITLE):
        raise RuntimeError("dedicated Xvfb already contains generated Entis title")
    root=hy.root_window()
    deadline=time.monotonic()+45
    with tempfile.TemporaryDirectory(prefix="native2-entis-x11-") as work:
        log=Path(work)/"engine.txt"
        with log.open("wb") as stderr, subprocess.Popen(
            [str(binary),"window-player","--session-id","66","--generated-entis"],
            stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=stderr
        ) as process:
            try:
                lines=control.protocol.Lines(process.stdout)
                control.protocol.expect(lines,deadline,"URGAL/1 READY 66")
                adapter="Vulkan" if backend=="vulkan" else "Gl"
                target=re.compile(rf'entis TARGET backend={adapter} type=Cpu adapter=.*llvmpipe.*')
                if sum(bool(target.fullmatch(line)) for line in control.logs(log))!=1 or not exact_prefix(log,EXPECTED[:1]):
                    raise RuntimeError("missing actual native generated Entis owner")
                windows=control.colors.windows(TITLE)
                if len(windows)!=1 or not windows[0].isdecimal() or windows[0]==root:
                    raise RuntimeError("expected exact owned Entis window")
                wid=windows[0]
                control.own_window(wid,process,binary)
                hy.focus(wid,deadline)
                control.poll(deadline,lambda:"entis FOCUS focused=true" in control.logs(log),"actual Entis focus missing")
                pixels(wid,320,240,0,deadline)

                # Deliver Return to the isolated root only after actual
                # focus-out; no stale input is allowed to cross resume.
                baseline=len(control.logs(log))
                hy.focus(root,deadline)
                control.poll(deadline,lambda:"entis FOCUS focused=false" in control.logs(log)[baseline:],"actual Entis focus loss missing")
                control.command("xdotool","key","Return")
                control.own_window(wid,process,binary)
                baseline=len(control.logs(log))
                hy.focus(wid,deadline)
                control.poll(deadline,lambda:"entis FOCUS focused=true" in control.logs(log)[baseline:],"actual Entis focus resume missing")
                observe_still(log,EXPECTED[:1],.35)

                # Real owned window resize, not a CPU frame simulation.
                baseline=len(control.logs(log))
                control.own_window(wid,process,binary)
                control.command("xdotool","windowsize","--sync",wid,"400","240")
                resize=re.compile(r'entis RESIZE count=[1-9][0-9]* width=400 height=240 present=[1-9][0-9]* stage=0')
                control.poll(deadline,lambda:any(resize.fullmatch(line) for line in control.logs(log)[baseline:]),"actual Entis resize/present missing")
                pixels(wid,400,240,0,deadline)
                observe_still(log,EXPECTED[:1],.2)
                for stage in (1,2):
                    control.own_window(wid,process,binary)
                    hy.focus(wid,deadline)
                    control.command("xdotool","key","Return")
                    control.poll(deadline,lambda:exact_prefix(log,EXPECTED[:stage+1]),"actual native Entis Advance entry missing")
                    pixels(wid,400,240,stage,deadline)
                    observe_still(log,EXPECTED[:stage+1],.25)
                process.stdin.write(b"URGAL/1 CLOSE 66\n")
                process.stdin.flush()
                process.stdin.close()
                control.protocol.expect(lines,deadline,"URGAL/1 CLOSED 66")
                if lines.read(deadline) is not None or process.wait(timeout=control.protocol.remaining(deadline))!=0:
                    raise RuntimeError("unexpected native Entis close protocol")
                if not exact_prefix(log,EXPECTED) or control.logs(log).count("entis RETIRED stage=2 executed=79")!=1:
                    raise RuntimeError("missing exact retired owner state")
                print(f"native2 generated Entis player PASS backend={backend} full_frames=4 pixels_checked=364800 redraws=3 input=2 focus_resume=1 resize=1 stale_input=0 closed=1",flush=True)
            finally:
                if process.poll() is None:
                    process.terminate()
                    try:
                        process.wait(timeout=2)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait(timeout=2)
                print(log.read_text(errors="replace"),file=sys.stderr,end="")


if __name__=="__main__":
    if len(sys.argv)!=3 or sys.argv[2] not in ("vulkan","gl") or os.environ.get("WGPU_BACKEND")!=sys.argv[2]:
        raise SystemExit("expected actual built native Entis executable and explicit backend")
    binary=Path(sys.argv[1]).resolve(strict=True)
    if not binary.is_file() or not os.access(binary,os.X_OK):
        raise SystemExit("expected actual native executable")
    run(binary,sys.argv[2])
