"""Same Wine reader as the original diagnostic, with an independent generated Win32 receiver."""
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

import observe


def collect(run, fixture, depth, witness_cls, root_probe, trace_ok, trace_statuses,
            button_cls, button_ok, button_statuses, *, virtual=False):
    from wine_virtual_desktop import configure, verify_parent, UnverifiedDesktop, NO_CHILD, UNAVAILABLE
    title = "Urgal Synthetic Wine Click"
    point = (80, 48)
    label = "SYNTH_WINE_VIRTUAL" if virtual else "SYNTH_WINE"
    with observe.isolated_display(run, depth), observe.input_trace(run, "synthetic-click") as receipt:
        if virtual:
            try:
                configure(run, observe)
            except (OSError, ValueError, subprocess.SubprocessError):
                raise UnverifiedDesktop(UNAVAILABLE) from None
        root = root_probe(os.environ)
        if root is None:
            raise ValueError("fixture X root identification failed")
        witness = witness_cls()
        env = receipt.environment()
        env["WINEDEBUG"] = "-all,+x11drv,+cursor,+message"
        process = subprocess.Popen(["/usr/bin/wine" if virtual else "wine", fixture], env=env, start_new_session=True,
                                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                   stderr=subprocess.PIPE)
        with witness.reading(process.stderr):
            try:
                try:
                    xid = observe.window(process, title)
                    owner = observe.receiver(process, xid, require_focus=False)
                except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
                    if virtual:
                        raise UnverifiedDesktop(NO_CHILD) from None
                    raise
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
                parent = verify_parent(int(xid), root, os.environ) if virtual else None
                with button_cls(os.environ, root, int(xid), point,
                                **({"parent": parent} if virtual else {})) as buttons:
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
                if virtual and verify_parent(int(xid), root, os.environ) != parent:
                    raise UnverifiedDesktop(NO_CHILD)
                actual = witness.result()
                if not receipt.received(1):
                    print(f"{label}_CLICK=NATIVE_RECEIPT_MISSING", flush=True)
                    return False
                if actual != trace_ok:
                    print(f"{label}_CLICK=NATIVE_RECEIPT_OK TRACE=" +
                          (actual if actual in trace_statuses else "unavailable"), flush=True)
                    return False
                print(f"{label}_CLICK=NATIVE_RECEIPT_AND_TRACE_OK", flush=True)
                print(f"{label}_XBUTTON=" + server, flush=True)
                return server == button_ok
            finally:
                observe.terminate(process)


if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "sr_runtime_observer"))
    from native_input_trace import DISPATCHED, LiveInputWitness, TERMINALS, owned_root_xid
    from xserver_button import OFF_DOWN_OFF, STATES, XButtonWitness
    from wine_virtual_desktop import TERMINALS as VIRTUAL_TERMINALS, UnverifiedDesktop

    signal.signal(signal.SIGTERM, observe.interrupted)
    try:
        run = Path(sys.argv[1]).resolve(strict=True)
        fixture = (run / "wine-click.exe").resolve(strict=True)
        if fixture.parent != run:
            raise ValueError("fixture must be an owned compiled file")
        observe.enable_subreaper()
        direct, desktop = run/"direct", run/"virtual"
        direct.mkdir(mode=0o700)
        desktop.mkdir(mode=0o700)
        direct_ok = collect(direct, str(fixture), 16, LiveInputWitness, owned_root_xid,
                            DISPATCHED, TERMINALS, XButtonWitness, OFF_DOWN_OFF, STATES)
        try:
            desktop_ok = collect(desktop, str(fixture), 16, LiveInputWitness, owned_root_xid,
                                 DISPATCHED, TERMINALS, XButtonWitness, OFF_DOWN_OFF, STATES,
                                 virtual=True)
        except UnverifiedDesktop as err:
            print("SYNTH_WINE_VIRTUAL_CLICK=" +
                  (str(err) if str(err) in VIRTUAL_TERMINALS else "unavailable"), flush=True)
            desktop_ok = False
        sys.exit(0 if direct_ok and desktop_ok else 1)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
        print("SYNTH_WINE_CLICK=BLOCKED", file=sys.stderr)
        sys.exit(1)
