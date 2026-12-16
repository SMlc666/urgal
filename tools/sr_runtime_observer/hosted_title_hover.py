"""One independently guarded title hover experiment with two per-side controls."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import time

from native_opening_calibration import observe_title
from opening_first_route import OwnedOpeningWindow, VirtualOpeningWindow
from option_pair import read_image
from sr_accept import classify as native_title
from hosted_hover_session import CAPTURE_STAGES, TitleEdge, fixed_boundary, sample
from hosted_title_mix import Refused
from opening_hover_anchor import BEFORE, PortHover
from opening_hover_sound import BURST, QUIET, UNOBSERVED, paired
from title_hover_profile import CASES, set_disposable


ROLES = ("original", "port")
ANCHOR_SCRIPT = Path(__file__).with_name("extract_title_hover_anchors.gd")
STAGES = frozenset(("hover_anchor", "hover_profile_unverified", "boot", "window", "restore",
                    "stream", "capture", "hover_lead_not_quiet", "hover_neutral_unverified",
                    "hover_visual_edge_unverified", "hover_repeated_edge")) | CAPTURE_STAGES


def ready_neutral(phase, obs):
    consecutive = 0
    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        obs.STOP.checkpoint()
        if phase() == BEFORE:
            consecutive += 1
            if consecutive >= 2:
                return
        else:
            consecutive = 0
        time.sleep(.09)
    raise Refused("hover_neutral_unverified")


def diagnose(owned_role, restore_game, private_child, obs, fixture, run, godot, game,
             common, report, monitor, digest):
    anchors = run/"hover-port-anchors"
    try:
        anchors.mkdir(mode=0o700)
        env = dict(common, SR_OPENING_HOVER_GAME=str(game), SR_OPENING_HOVER_ANCHORS=str(anchors),
                   SR_OPENING_HOVER_PORT_AUTHORIZED="1")
        code = private_child(obs, [godot,"--path",str(ANCHOR_SCRIPT.parents[2]),"--headless",
                                   "--audio-driver","Dummy","--script",str(ANCHOR_SCRIPT)], env, 40)
        if code != 0:
            raise Refused("hover_anchor")
        expected = PortHover(read_image(anchors/"neutral.png"),read_image(anchors/"start.png"))
    except (ValueError,OSError,RuntimeError,subprocess.SubprocessError):
        report.write(b'{"status":"NOT_RUN","stage":"hover_anchor"}')
        return 2
    rows = {}
    for role in ROLES:
        rows[role] = {}
        for variant in CASES:
            # Use the same short namespace as the validated title-mix
            # worker, one isolated role at a time. Re-extraction and a
            # fresh mkdir still happen per arm; reuse only the name after
            # the prior teardown succeeded and its directory was removed.
            role_name = "title-audio-" + role
            sandbox = run / role_name
            stage = "restore"
            try:
                restore_game(run, game, digest)
                stage = "hover_profile_unverified"
                set_disposable(game, variant)
                stage = "boot"
                original = role == "original"
                with owned_role(obs,run,role_name,role,godot,game,common,
                                virtual=original,title_audio=True) as (proc,xid):
                    stage = "window"
                    if original:
                        window = VirtualOpeningWindow(os.environ["DISPLAY"],int(xid),16,role,proc.pid)
                        window.command("mousemove","639","479")
                        observe_title(window,obs.STOP.checkpoint)
                    else:
                        window = OwnedOpeningWindow(os.environ["DISPLAY"],int(xid),24,role,proc.pid,exact_focus=True)
                        window.command("mousemove","639","479")

                    def phase():
                        try:
                            if original:
                                window.verify_input_boundary()
                            else:
                                window.check()
                            image = window.grab().convert("RGB")
                            return native_title(image)[0] if original else expected.observe(image)
                        except (ValueError,OSError,RuntimeError,subprocess.SubprocessError) as err:
                            raise Refused("hover_window_unverified") from err

                    def move_once():
                        if original:
                            window.verify_input_boundary()
                        else:
                            window.check()
                        window.command("mousemove","80","48")  # Authored Start, never click.

                    ready_neutral(phase, obs)
                    stage = "capture"
                    edge = TitleEdge(phase, move_once, hover=variant!="enabled_idle")
                    rows[role][variant] = sample(obs,fixture,monitor,edge,proc,pcm_dir=sandbox/"tmp")
                    stage = "hover_role_cleanup_failed"
                with fixed_boundary("hover_role_cleanup_failed"):
                    shutil.rmtree(sandbox)
            except (ValueError,OSError,RuntimeError,subprocess.SubprocessError) as err:
                code = err.stage if isinstance(err,Refused) and err.stage in STAGES else stage
                report.write(json.dumps(dict(status="NOT_RUN",role=role,arm=variant,stage=code)).encode())
                return 2
    report.write(json.dumps(dict(status=paired(rows),**rows)).encode())
    return 2


def published(rc, path, read_report):
    if rc != 2:
        return None
    try:
        with path.open("rb") as source:
            row = read_report(source)
        if type(row) is not dict:
            return None
        if row == {"status":"NOT_RUN","stage":"hover_anchor"}:
            return row
        if (set(row) == {"status","role","arm","stage"} and row["status"] == "NOT_RUN"
                and row["role"] in ROLES and row["arm"] in CASES and row["stage"] in STAGES):
            return row
        if set(row) != {"status",*ROLES}:
            return None
        shapes = {r:row[r] for r in ROLES}
        for role in ROLES:
            arm = shapes[role]
            if type(arm) is not dict or set(arm) != set(CASES) or not all(
                    arm[k] in (QUIET,BURST,UNOBSERVED) for k in CASES):
                return None
        return row if row["status"] == paired(shapes) else None
    except (ValueError,OSError,TypeError):
        return None
