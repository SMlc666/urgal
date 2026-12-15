#!/usr/bin/env python3
"""Asset-free isolated Xvfb test. Both clients are synthetic; no game is launched."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import tkinter as tk

import option_pair as pair


def fixture(jump):
    # A normal undecorated window that advances only on real left releases.
    app = tk.Tk()
    app.overrideredirect(True)
    app.geometry("640x480+0+0")
    colors = ("#223344", "#eeeedd")
    canvas = tk.Canvas(app, width=640, height=480, highlightthickness=0, bd=0, bg=colors[0])
    canvas.pack()
    phase = 0

    def advance(event):
        nonlocal phase
        if phase >= len(pair.ROUTE) or (event.x, event.y) != pair.ROUTE[phase][1]:
            return
        color = colors[1 - phase]
        phase += 1
        for k in range(1, 5):
            if jump and k < 4:
                continue
            app.after(k * 110, lambda w=k * 160: canvas.create_rectangle(
                0, 0, w, 480, fill=color, outline=""))

    canvas.bind("<ButtonRelease-1>", advance)
    app.update()
    # An override-redirect Tk window on bare Xvfb has no window manager.
    # Tk focus_force() can leave XGetInputFocus at PointerRoot (1). Only
    # focus our own mapped fixture, never a window discovered by a search.
    if not app.winfo_viewable() or not canvas.winfo_viewable():
        raise RuntimeError("fixture_not_mapped")
    xid = app.winfo_id()
    subprocess.run(["xdotool", "windowfocus", "--sync", str(xid)],
                   check=True, timeout=3)
    app.update()
    focused = int(subprocess.check_output(["xdotool", "getwindowfocus", "-f"], timeout=3))
    if focused != xid or xid <= 1:
        raise RuntimeError("fixture_not_focused")
    print(xid, flush=True)
    app.after(15000, app.destroy)
    app.mainloop()


def run():
    display = os.environ["DISPLAY"]
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        pages = []
        for i, color in enumerate(("#223344", "#eeeedd")):
            pages.append(root / f"ref{i}.png")
            pair.Image.new("RGB", pair.SIZE, color).save(pages[-1])
        refs = pair.References(*pages)
        for name in ("reference", "candidate", "jump"):
            role = "original" if name == "reference" else "port"
            with subprocess.Popen([sys.executable, "-B", __file__, name],
                                  stdout=subprocess.PIPE, text=True) as child:
                try:
                    xid = int(child.stdout.readline())
                    host = pair.Window(display, xid, 24, role)
                    pair.take(host, refs, role, root / name)
                finally:
                    child.terminate()
        positive = pair.compare(root / "reference", root / "candidate", refs)
        negative = pair.compare(root / "reference", root / "jump", refs)
        if positive["status"] != "PHASES_MATCH" or negative != dict(
                status="FAIL", side="port", first="open.missing_wipe"):
            raise RuntimeError((positive, negative))
    print("[PASS] Synthetic X11 Option press/release + observed phases; direct jump rejected")


if __name__ == "__main__":
    if len(sys.argv) == 1:
        run()
    else:
        fixture(sys.argv[1] == "jump")
