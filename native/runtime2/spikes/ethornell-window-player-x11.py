"""Generated-only real direct Ethornell -> native X11 surface and Enter save witness."""
import importlib.util
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("native_siglus_window_control",HERE/"siglus-window-player-x11.py")
if spec is None or spec.loader is None:
    raise RuntimeError("missing independent native window ownership helper")
control=importlib.util.module_from_spec(spec)
spec.loader.exec_module(control)
TITLE="^Urgal native generated Ethornell player$"


def run(binary):
    control.isolated_display()
    if control.colors.windows(TITLE):
        raise RuntimeError("dedicated Xvfb already has an Ethornell window")
    deadline=time.monotonic()+40
    with tempfile.TemporaryDirectory(prefix="native2-ethornell-x11-") as work:
        log=Path(work)/"engine.txt"
        with log.open("wb") as stderr, subprocess.Popen(
            [str(binary),"window-player","--session-id","62","--generated-ethornell"],
            stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=stderr,
        ) as process:
            try:
                lines=control.protocol.Lines(process.stdout)
                control.protocol.expect(lines,deadline,"URGAL/1 READY 62")
                frame=re.compile(r'ETHORNELL_GENERATED_PRESENT width=320 height=240 backend=Vulkan type=Cpu adapter=.*llvmpipe.*')
                if sum(bool(frame.fullmatch(line)) for line in control.logs(log))!=1:
                    raise RuntimeError("missing actual native upstream surface present")
                windows=control.colors.windows(TITLE)
                if len(windows)!=1 or not windows[0].isdecimal():
                    raise RuntimeError("expected exactly the generated Ethornell player")
                wid=windows[0]
                control.own_window(wid,process,binary)
                control.command("xdotool","windowfocus","--sync",wid)
                control.poll(deadline,lambda:control.command("xdotool","getwindowfocus").decode().strip()==wid,"generated Ethornell not focused")
                control.poll(deadline,lambda:control.colors.colors_from_xwd(control.command("xwd","-silent","-id",wid))==((0,0,0),(0,0,0)),"direct generated Ethornell pixels not visible")
                if "ETHORNELL_GENERATED_INPUT_STORED" in control.logs(log):
                    raise RuntimeError("generated scene stored before ordinary input")
                control.own_window(wid,process,binary)
                # Actual ordinary physical Enter down/up on the exact focused
                # window; upstream's own BP script must observe and persist.
                control.command("xdotool","key","Return")
                control.poll(deadline,lambda:"ETHORNELL_GENERATED_INPUT_STORED" in control.logs(log),"actual Enter did not cause upstream storage and present")
                process.stdin.write(b"URGAL/1 CLOSE 62\n")
                process.stdin.flush()
                process.stdin.close()
                control.protocol.expect(lines,deadline,"URGAL/1 CLOSED 62")
                if lines.read(deadline) is not None or process.wait(timeout=control.protocol.remaining(deadline))!=0:
                    raise RuntimeError("extra protocol or failed owner close")
                if control.logs(log).count("ETHORNELL_GENERATED_INPUT_STORED")!=1 or control.logs(log).count("ETHORNELL_GENERATED_CLOSED")!=1:
                    raise RuntimeError("missing exact generated upstream storage/close receipts")
                print("native2 direct Ethornell player PASS backend=vulkan presented_window=1 input_to_store=1 closed=1",flush=True)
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
    if len(sys.argv)!=2 or os.environ.get("WGPU_BACKEND")!="vulkan":
        raise SystemExit("expected actual built native Ethornell executable and Vulkan backend")
    binary=Path(sys.argv[1]).resolve(strict=True)
    if not binary.is_file() or not os.access(binary,os.X_OK):
        raise SystemExit("expected actual executable")
    run(binary)
