"""Cache-only Album Exit sidecar: never serialize frames, hashes or raw errors."""
from contextlib import ExitStack
import json
import os
from pathlib import Path
import subprocess
import time

from PIL import Image

from native_album_held import Snapshot, classify
from native_opening_calibration import CalibrationError, observe_title, owned_wait
from opening_album_atlas import optional_exit_atlas
from opening_album_exit import (
    Anchors, FRAME_MS, GAP_MS, LIMIT_MS, NATIVE_HELD_STAGES, RESULT_STAGES, Shot,
    HOVER_HELD_STAGES, HOVER_RELEASE_STAGES, ORIGINAL_PREFLIGHT_STAGES, check_release_bracket,
    hover_release_source_refusal, measure,
    measure_hover_release, safe_receipt,
)
from opening_escape_stable import Interval, NS_MS, Unobserved, valid
from opening_escape_x11 import record_authority, record_scope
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


def _port_release_shot(win, owner):
    start = time.monotonic_ns()
    try:
        record_authority(win)
        owner.check()
        im = win.grab().convert("RGB")
        owner.check()
        record_authority(win)
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        raise Unobserved("input_scope") from exc
    return Shot(Interval(start,time.monotonic_ns()),im)


PREHOVER_DWELL_MS = 35
PREHOVER_BUDGET_MS = 650


def _original_hover(win, ref, native_button, *, clock):
    """One synchronous Album image with typed native hover on both sides."""
    record_scope(win)
    outer = clock()
    pre = native_button()
    start = clock()
    im = win.grab().convert("RGB")
    present = Shot(Interval(start,clock()),im)
    post, end = native_button(), clock()
    if not isinstance(pre, Snapshot) or pre != post or (pre.down,pre.focus,pre.tile) != (0,1,1):
        raise Unobserved("exit_prehover_native_unverified")
    if (not valid(present.interval,FRAME_MS) or not valid(Interval(outer,end),FRAME_MS)
            or not outer <= start < present.interval.end <= end):
        raise Unobserved("exit_prehover_clock_unverified")
    if not ref.page_is(im,"album"):
        raise Unobserved("exit_prehover_album_unverified")
    atlas = ref.exit_atlas
    if atlas.classify(present.image) != "hover_tile":
        raise Unobserved("exit_prehover_atlas_unverified")
    return present, post, end, tuple(present.image.getpixel(p) for p in atlas.points)


def _wait_original_hover(win, ref, native_button, check_target, checkpoint, *, clock, sleep):
    if ref.exit_atlas is None or native_button is None:
        raise Unobserved("exit_prehover_anchor_unavailable")
    start = clock()
    first = last = None
    first_refusal = None
    # At 18ms minimum sleeps this cannot need more than the time budget
    # in samples, even on a synthetic clock that fails to progress.
    for _ in range(40):
        if clock()-start >= PREHOVER_BUDGET_MS*NS_MS:
            break
        checkpoint()
        check_target()
        try:
            item = _original_hover(win,ref,native_button,clock=clock)
        except Unobserved as exc:
            if str(exc) not in ORIGINAL_PREFLIGHT_STAGES:
                raise
            first_refusal = first_refusal or str(exc)
            first = last = None
        else:
            check_target()
            present, model, _, pixels = item
            if (last is None or (last[1],last[3]) != (model,pixels)
                    or not 0 <= present.interval.begin-last[0].interval.end <= GAP_MS*NS_MS):
                first = present.interval
            elif (present.interval.end-first.end >= PREHOVER_DWELL_MS*NS_MS
                    and clock()-start <= PREHOVER_BUDGET_MS*NS_MS):
                return model, pixels
            last = item
        sleep(.018)
    raise Unobserved(first_refusal or "exit_prehover_unstable")


def route(win,ref,role,checkpoint,native_button=None,*,release_owner=None,original_prehover=False):
    if original_prehover and (role != "original" or (win.role,win.depth) != ("original",16)):
        raise Unobserved("input_scope")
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

    before_state = settled = None
    held=[]
    def preflight(check_target):
        nonlocal settled
        settled = _wait_original_hover(win,ref,native_button,check_target,checkpoint,
                                      clock=time.monotonic_ns,sleep=time.sleep)

    def approve_exit():
        nonlocal before_state
        if original_prehover:
            try:
                present, model, end, pixels = _original_hover(win,ref,native_button,clock=time.monotonic_ns)
            except Unobserved as exc:
                if str(exc) not in ORIGINAL_PREFLIGHT_STAGES:
                    raise
                raise Unobserved("exit_prehover_fresh_unverified") from None
            if settled != (model,pixels):
                raise Unobserved("exit_prehover_fresh_unverified")
            before_state = model, end
            return present
        present = _click_approval(win,ref,"album")
        if native_button is not None:
            before_state = (native_button(), time.monotonic_ns())
        return present

    def verify_held():
        if native_button is None:
            held.append((shot(), None))
        else:
            start = time.monotonic_ns()
            pre = native_button()
            present = shot()
            post = native_button()
            held.append((present, (pre, post, Interval(start, time.monotonic_ns()))))

    # Leave the press and held sampling unchanged. The first port release
    # sample is taken in actuate, immediately after verified Button1 up,
    # exactly as before. Only its read-only owner checks are cheaper.
    port_release = role == "port" and release_owner is not None
    def release_shot():
        return _port_release_shot(win,release_owner)
    options = {"sample_after":release_shot} if port_release else {}
    if original_prehover:
        options["preflight"] = preflight
    # Only an eligible pair can give meaning to a held diagnostic.
    before,(down,up),raw=actuate(win,approve_exit,checkpoint,
                            sample=shot,target=ALBUM_EXIT,verify_held=verify_held,**options)
    if len(held)!=1 or not raw:
        raise Unobserved("invalid_release_bracket")
    present, held_state = held[0]
    check_release_bracket(present,down,up)
    try:
        ref.check_held(present,before,down)
    except Unobserved as exc:
        if role != "original" or str(exc) not in NATIVE_HELD_STAGES:
            raise
        # Even exact native memory state cannot grant optical parity.
        detail = "unverified"
        if before_state is not None and held_state is not None:
            state, end = before_state
            pre, post, span = held_state
            if (valid(before.interval, FRAME_MS) and before.interval.end <= end <= down.begin
                    and down.begin - before.interval.end <= FRAME_MS * NS_MS
                    and valid(span, FRAME_MS) and down.end <= span.begin and span.end <= up.begin):
                detail = classify(state, pre, post)
        refusal = dict(_failure(str(exc)), native_button=detail)
        atlas = ref.exit_atlas
        if atlas is not None:
            earlier = "unverified"
            if len(raw) == 2:
                first = raw[0]
                if (valid(first.interval,FRAME_MS) and down.end <= first.interval.begin
                        and first.interval.end <= present.interval.begin
                        and ref.page_is(first.image,"album")):
                    earlier = atlas.classify(first.image)
            refusal["atlas_button"] = {"earlier_sample":earlier,
                                        "held_sample":atlas.classify(present.image)}
        # This never grants a pressed-image match or adds an input. Only
        # continue read-only acquisition after the same pair has completed.
        if (len(raw) == 2 and str(exc) in HOVER_HELD_STAGES and detail == "down_with_pressed_tile"
                and refusal.get("atlas_button") == {"earlier_sample":"hover_tile","held_sample":"hover_tile"}):
            try:
                source_refusal = hover_release_source_refusal(ref,before,raw[0],present,down,up,detail)
                if source_refusal is not None:
                    refusal["release_only"] = {"status":"NOT_RUN","stage":source_refusal}
                    return refusal
                samples = _after_release(ref,raw[-1],up,shot,checkpoint)
                record_scope(win)
                refusal["release_only"] = measure_hover_release(
                    ref,before,raw[0],present,down,up,samples,detail)
            except Unobserved as diagnostic:
                checkpoint()  # Do not absorb a requested stop.
                refusal["release_only"] = {"status":"NOT_RUN","stage":
                    str(diagnostic) if str(diagnostic) in HOVER_RELEASE_STAGES else "input_scope"}
            except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
                checkpoint()
                # Preserve the preexisting held verdict on optional capture loss.
                refusal["release_only"] = {"status":"NOT_RUN","stage":"input_scope"}
        return refusal
    samples = _after_release(ref,raw[-1],up,release_shot if port_release else shot,checkpoint)
    # Focus, hierarchy and receiver lifetime are required, not mere image shape.
    record_scope(win)
    return measure(ref,present,down,up,samples,port_capture=port_release)


def _after_release(ref, first, up, shot, checkpoint):
    samples=[first]
    start_title=None
    title_count=0
    while len(samples)<192 and time.monotonic_ns()<up.begin+(LIMIT_MS-50)*NS_MS:
        checkpoint()
        current=samples[-1]
        if ref.page_is(current.image,"title"):
            start_title = current.interval.begin if start_title is None else start_title
            title_count += 1
            # A long span alone is not a cohort. Slow but temporally valid
            # captures may span 180ms after only two or three Title samples.
            if title_count >= 4 and current.interval.end-start_title>180*NS_MS:
                break
        else:
            start_title=None
            title_count=0
        time.sleep(.018)
        samples.append(shot())
    return samples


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
                        if (anchors/"album_hover.png").exists() else None,
                        exit_atlas=optional_exit_atlas(anchors/"exit_atlas.png", ALBUM_EXIT))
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
                    with ExitStack() as readers:
                        native = None
                        if original:
                            try:
                                record_scope(window)
                                native = readers.enter_context(owned_wait(proc.pid, game/"SR.exe"))
                            except (CalibrationError, OSError):
                                # Native diagnostic is optional, optical
                                # acceptance criteria are unchanged.
                                pass
                        owner = None
                        if not original:
                            # Prepare one authenticated connection before any
                            # measured edge; no connection setup after up.
                            from hosted_port_room_route import _owner_scope
                            try:
                                owner = readers.enter_context(_owner_scope(window))
                            except (OSError, ValueError, subprocess.SubprocessError) as exc:
                                raise Unobserved("input_scope") from exc
                        rows[role]=route(window,ref,role,obs.STOP.checkpoint,
                                         native.album_exit if native is not None else None,
                                         release_owner=owner, original_prehover=original)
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
