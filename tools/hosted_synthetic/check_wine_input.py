"""Same Wine reader as the original diagnostic, with an independent generated Win32 receiver."""
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

import observe


def collect(run, fixture, depth, witness_cls, root_probe, trace_ok, trace_statuses,
            button_cls, button_ok, button_statuses):
    title = "Urgal Synthetic Wine Click"
    point = (80, 48)
    with observe.isolated_display(run, depth), observe.input_trace(run, "synthetic-click") as receipt:
        root = root_probe(os.environ)
        if root is None:
            raise ValueError("fixture X root identification failed")
        witness = witness_cls()
        env = receipt.environment()
        env["WINEDEBUG"] = "-all,+x11drv,+cursor,+message"
        process = subprocess.Popen(["wine", fixture], env=env, start_new_session=True,
                                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                   stderr=subprocess.PIPE)
        with witness.reading(process.stderr):
            try:
                xid = observe.window(process, title)
                owner = observe.receiver(process, xid, require_focus=False)
                observe.command(["xdotool", "windowfocus", "--sync", xid]).check_returncode()
                if observe.receiver(process, xid) != owner:
                    raise RuntimeError("fixture owner changed before click")
                geometry = dict(line.split("=", 1) for line in observe.command(
                    ["xdotool", "getwindowgeometry", "--shell", xid]).stdout.splitlines())
                if tuple(geometry.get(k) for k in ("X", "Y", "WIDTH", "HEIGHT")) != ("0", "0", "640", "480"):
                    raise RuntimeError("fixture client origin or dimensions are not exact")
                deadline = time.monotonic() + 4
                while not receipt.received(0) and time.monotonic() < deadline and observe.leader_running(process):
                    observe.STOP.checkpoint()
                    time.sleep(.02)
                if not receipt.received(0):
                    raise RuntimeError("fixture did not independently acknowledge paint")
                observe.command(["xdotool", "mousemove", *map(str, point)]).check_returncode()
                with button_cls(os.environ, root, int(xid), point) as buttons:
                    buttons.before()
                    if observe.receiver(process, xid) != owner:
                        raise RuntimeError("fixture owner changed before down")
                    witness.arm(int(xid), point, root_xid=root)
                    try:
                        observe.command(["xdotool", "mousedown", "1"]).check_returncode()
                        buttons.hold(.35)
                    finally:
                        try:
                            witness.releasing()
                        finally:
                            # Don't skip the actual release if the cancellation flag tripped.
                            subprocess.run(["xdotool", "mouseup", "1"], stdin=subprocess.DEVNULL,
                                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                           timeout=2, check=True)
                    buttons.after()
                server = buttons.result()
                if server not in button_statuses:
                    raise RuntimeError("unknown X button status")
                deadline = time.monotonic() + 2
                while time.monotonic() < deadline and observe.leader_running(process):
                    observe.STOP.checkpoint()
                    if receipt.received(1) and witness.result() == trace_ok:
                        break
                    time.sleep(.05)
                if observe.receiver(process, xid) != owner:
                    raise RuntimeError("fixture owner changed after release")
                actual = witness.result()
                if not receipt.received(1):
                    print("SYNTH_WINE_CLICK=NATIVE_RECEIPT_MISSING", flush=True)
                    return False
                if actual != trace_ok:
                    print("SYNTH_WINE_CLICK=NATIVE_RECEIPT_OK TRACE=" +
                          (actual if actual in trace_statuses else "unavailable"), flush=True)
                    return False
                print("SYNTH_WINE_CLICK=NATIVE_RECEIPT_AND_TRACE_OK", flush=True)
                print("SYNTH_WINE_XBUTTON=" + server, flush=True)
                return server == button_ok
            finally:
                observe.terminate(process)


if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "sr_runtime_observer"))
    from native_input_trace import DISPATCHED, LiveInputWitness, TERMINALS, owned_root_xid
    from xserver_button import OFF_DOWN_OFF, STATES, XButtonWitness

    signal.signal(signal.SIGTERM, observe.interrupted)
    try:
        run = Path(sys.argv[1]).resolve(strict=True)
        fixture = (run / "wine-click.exe").resolve(strict=True)
        if fixture.parent != run:
            raise ValueError("fixture must be an owned compiled file")
        observe.enable_subreaper()
        sys.exit(0 if collect(run, str(fixture), 16, LiveInputWitness, owned_root_xid,
                              DISPATCHED, TERMINALS, XButtonWitness, OFF_DOWN_OFF, STATES) else 1)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
        print("SYNTH_WINE_CLICK=BLOCKED", file=sys.stderr)
        sys.exit(1)
