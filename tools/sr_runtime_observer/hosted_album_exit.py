"""Cache-only Album Exit sidecar: never serialize frames, hashes or raw errors."""
import json
import os
from pathlib import Path
import subprocess
import time

from PIL import Image

from native_opening_calibration import observe_title
from opening_album_exit import (
    Anchors, LIMIT_MS, RESULT_STAGES, Shot, check_release_bracket, measure, safe_receipt,
)
from opening_escape_stable import Interval, NS_MS, Unobserved
from opening_escape_x11 import record_scope
from opening_first_route import OwnedOpeningWindow, VirtualOpeningWindow
from opening_letter_x11 import ALBUM_ENTRY, ALBUM_EXIT, actuate
from option_pair import Window, read_image


ROLES=("original","port")
SCRIPT=Path(__file__).with_name("extract_album_exit_anchors.gd")


def _failure(code):
    return {"status":"NOT_RUN","stage":code if code in RESULT_STAGES else "route"}


def editor_failed(report):
    report.write(json.dumps({role:_failure("anchor_editor_import") for role in ROLES}).encode("ascii"))


def _page_ready(win, ref, state, checkpoint, *, dwell=250, timeout=7, button=None):
    deadline=time.monotonic()+timeout
    first=0
    while time.monotonic()<deadline:
        checkpoint()
        record_scope(win)
        im=win.grab().convert("RGB")
        now=time.monotonic_ns()
        if ref.page_is(im,state) and (button is None or ref.button_is(im,button)):
            if first and now-first>=dwell*NS_MS:
                return
            first=first or now
        else:
            first=0
        time.sleep(.032)
    raise Unobserved("album_enter" if state=="album" else "title_album_hover" if button else "title_neutral")


def _click_approval(win,ref,state,button=None):
    record_scope(win)
    a=time.monotonic_ns()
    im=win.grab().convert("RGB")
    shot=Shot(Interval(a,time.monotonic_ns()),im)
    if not ref.page_is(im,state) or (button is not None and not ref.button_is(im,button)):
        raise Unobserved("album_enter" if state=="album" else "title_album_hover")
    return shot


def route(win,ref,role,checkpoint):
    record_scope(win)
    Window.command(win,"mousemove","639","479")
    if role=="original":
        observe_title(win,checkpoint)
    _page_ready(win,ref,"title",checkpoint)
    Window.command(win,"mousemove",*map(str,ALBUM_ENTRY))
    _page_ready(win,ref,"title",checkpoint,dwell=65,button="entry")
    actuate(win,lambda:_click_approval(win,ref,"title","entry"),checkpoint,target=ALBUM_ENTRY)
    _page_ready(win,ref,"album",checkpoint)
    Window.command(win,"mousemove",*map(str,ALBUM_EXIT))
    record_scope(win)

    def shot():
        start=time.monotonic_ns()
        win.check()
        im=win.grab().convert("RGB")
        win.check()
        return Shot(Interval(start,time.monotonic_ns()),im)

    held=[]
    def verify_held():
        held.append(shot())

    # Capture the post-up sample in the input owner's verified scope.
    # The additional early sample while held is never credited as transition.
    before,(down,up),raw=actuate(win,lambda:_click_approval(win,ref,"album"),checkpoint,
                            sample=shot,target=ALBUM_EXIT,verify_held=verify_held)
    if len(held)!=1 or not raw:
        raise Unobserved("invalid_release_bracket")
    # Interpret the pictures only after both owned X11 receipts survived.
    # An unrecorded press or cleanup release must not make a hover diagnosis.
    check_release_bracket(held[0],down,up)
    ref.check_held(held[0],before,down)
    samples=[raw[-1]]
    start_title=None
    while len(samples)<192 and time.monotonic_ns()<up.begin+(LIMIT_MS-50)*NS_MS:
        checkpoint()
        current=samples[-1]
        if ref.page_is(current.image,"title"):
            start_title=start_title or current.interval.begin
            if current.interval.end-start_title>180*NS_MS:
                break
        else:
            start_title=None
        time.sleep(.018)
        samples.append(shot())
    # Focus, hierarchy and receiver lifetime are required, not mere image shape.
    record_scope(win)
    return measure(ref,held[0],down,up,samples)


def diagnose(owned_role, restore_game, private_child, obs, run, godot, game, common, report, digest):
    anchors=run/"album-anchors"
    rows={}
    try:
        anchors.mkdir(mode=0o700)
        env=dict(common,SR_ALBUM_GAME=str(game),SR_ALBUM_ANCHORS=str(anchors),SR_ALBUM_APPROVED="1")
        code=private_child(obs,[godot,"--path",str(SCRIPT.parents[2]),"--headless","--audio-driver","Dummy",
                                "--script",str(SCRIPT)],env,40)
        if code!=0:
            raise Unobserved("anchor_extract")
        atlas=anchors/"wait.png"
        if atlas.is_symlink() or not atlas.is_file() or not 0<atlas.stat().st_size<1000000:
            raise Unobserved("anchor_extract")
        with Image.open(atlas) as wait:
            if wait.format!="PNG" or wait.size!=(240,352) or wait.mode!="RGB" or getattr(wait,"is_animated",False):
                raise Unobserved("anchor_extract")
            ref=Anchors(*(read_image(anchors/(x+".png")) for x in ("title","title_album","album","held")),
                        wait,read_image(anchors/"noise.png"),
                        album_hover=read_image(anchors/"album_hover.png")
                        if (anchors/"album_hover.png").exists() else None)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
        code=str(exc) if isinstance(exc,Unobserved) else "anchor_extract"
        report.write(json.dumps({x:_failure(code) for x in ROLES}).encode("ascii"))
        return 2
    for role in ROLES:
        stage="role_restore"
        try:
            if role=="port":
                restore_game(run,game,digest,nosync=True)
            stage="role_start"
            original=role=="original"
            # This isolated Album worker has no other original/port
            # directories. Use the canonical guarded role names instead
            # of introducing a second allowlist for virtual games.
            with owned_role(obs,run,role,role,godot,game,common,virtual=original) as (proc,xid):
                stage="route"
                window=(VirtualOpeningWindow(os.environ["DISPLAY"],int(xid),16,role,proc.pid)
                        if original else OwnedOpeningWindow(os.environ["DISPLAY"],int(xid),24,role,
                                                          proc.pid,exact_focus=True))
                # Capture refusal doesn't contaminate the other independently
                # restored role, but a teardown refusal does.
                try:
                    rows[role]=route(window,ref,role,obs.STOP.checkpoint)
                except Unobserved as exc:
                    rows[role]=_failure(str(exc))
                stage="role_cleanup"
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
            rows[role]=_failure(stage)
            if stage in ("role_cleanup","route","role_start"):
                for missing in ROLES:
                    rows.setdefault(missing,_failure(stage))
                break
    report.write(json.dumps(rows).encode("ascii"))
    return 2


def published(rc,path,read_report):
    if rc!=2:
        return None
    try:
        with path.open("rb") as f:
            return safe_receipt(read_report(f))
    except (OSError, ValueError, TypeError, RecursionError):
        return None
