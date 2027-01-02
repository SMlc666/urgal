"""Interrupt the generated Hy desktop owner on both sides of SRSys.sav publication.

Run on a dedicated Linux Xvfb with strace. Seed the complete read ledger so
the system save is the only rename. Check first publication and fresh admission.
"""
import signal
import sys
import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("hy", root / "hy-window-player-x11.py")
hy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hy)
binary = Path(sys.argv[1]).resolve(strict=True)
player = [str(binary), "window-player", "--session-id", "63", "--generated-hy"]


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def launch(profile, prefix=(), expected=None):
    killed = bool(prefix)
    env = dict(os.environ, URGAL2_GENERATED_HY_READ_DIR=str(profile))
    with tempfile.TemporaryFile() as errors, subprocess.Popen(
        [*prefix, *player], env=env, stdout=subprocess.PIPE, stdin=subprocess.PIPE, stderr=errors, start_new_session=True,
    ) as process:
        try:
            lines = hy.control.protocol.Lines(process.stdout)
            deadline = time.monotonic() + 20
            hy.control.protocol.expect(lines, deadline, "URGAL/1 READY 63")
            windows = hy.control.colors.windows(hy.TITLE)
            require(len(windows) == 1, f"unexpected player windows {windows}")
            wid = windows[0]
            pid = int(hy.control.command("xdotool", "getwindowpid", wid))
            require(Path(f"/proc/{pid}/exe").resolve(strict=True) == binary, "wrong player image")
            if killed:
                parent = subprocess.check_output(["ps", "-o", "ppid=", "-p", str(pid)])
                require(int(parent) == process.pid, "wrong traced player parent")
            else:
                require(pid == process.pid, "wrong player PID")
            hy.focus(wid, deadline)

            def observed(receipt):
                return receipt in os.pread(errors.fileno(), 100000, 0).splitlines()

            hy.control.poll(deadline, lambda: observed(b"hy FOCUS focused=true"), "missing focus")
            hy.control.command("xdotool", "key", "Return")
            # Read history can change reveal timing. Verify the stage transition
            # and click independently of the visible glyph and read counts.
            def accepted_click():
                return any(
                    line.startswith(b"hy PRESENTED stage=120 ")
                    and b" input=Some(Click) " in line
                    for line in os.pread(errors.fileno(), 100000, 0).splitlines()
                )

            try:
                hy.control.poll(deadline, accepted_click, "missing Hy click")
            except RuntimeError as error:
                raise RuntimeError(os.pread(errors.fileno(), 100000, 0)[-1200:]) from error
            process.stdin.write(b"URGAL/1 CLOSE 63\n")
            process.stdin.close()
            if expected is not None:
                # strace holds the syscall exit after the kernel has published the file.
                target = profile / "SRSys.sav"
                hy.control.poll(deadline, target.exists, "system save never appeared")
                require(target.read_bytes() == expected, "wrong bytes before killing owner")
                os.kill(pid, signal.SIGKILL)
            if not killed:
                hy.control.protocol.expect(lines, deadline, "URGAL/1 CLOSED 63")
            require(lines.read(deadline) is None, "unexpected terminal receipt")
            actual = process.wait(timeout=5)
            require(actual in (-9, 137) if killed else actual == 0, f"unexpected exit {actual}")
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait(timeout=5)


hy.control.isolated_display()
with tempfile.TemporaryDirectory(prefix="urgal-p14-sys-") as tmp:
    base = Path(tmp)
    control = base / "normal"
    control.mkdir()
    launch(control)
    name = "SRSys.sav"
    ledger = "SRAuthoredRead-v1.dat"
    new = (control / name).read_bytes()
    require(new.startswith(b"SR10") and len(new) > 8, "invalid control save")
    for stage, fault in [("before", "error=EINTR:signal=SIGKILL"), ("after", "delay_exit=5s")]:
        profile = base / stage
        profile.mkdir()
        (profile / ledger).write_bytes((control / ledger).read_bytes())
        trace = base / (stage + ".trace")
        launch(profile, ["strace", "-f", "-qq", "-o", str(trace), "-e", "trace=rename,renameat,renameat2",
                         "-e", "inject=rename,renameat,renameat2:" + fault], expected=new if stage == "after" else None)
        renames = [line for line in trace.read_text().splitlines() if any(call in line for call in ("rename(", "renameat(", "renameat2("))]
        require(len(renames) == 1 and ".SRSys.sav.pending" in renames[0], "wrong rename")
        require((profile / ledger).read_bytes() == (control / ledger).read_bytes(), "ledger changed")
        save = profile / name
        candidate = profile / ".SRSys.sav.pending"
        if stage == "before":
            require(not save.exists(), "early publication")
            require(candidate.read_bytes() == new, "incomplete candidate")
        else:
            require(save.read_bytes() == new, "wrong committed bytes")
            require(not candidate.exists(), "pending file left behind")
        launch(profile)
        require(save.read_bytes() == new, "wrong committed bytes")
        require(not candidate.exists(), "pending file left behind")
        print(f"native Hy SRSys {stage} replacement: exact bytes and fresh player verified")
