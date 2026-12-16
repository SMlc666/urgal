"""Observe a single title Data Load click against two matched quiet controls."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import time

from PIL import Image

from hosted_hover_session import CAPTURE_STAGES, fixed_boundary, sample
from hosted_title_mix import Refused
from native_opening_calibration import observe_title
from opening_click_anchor import ClickAnchors, HOVERED, MODAL, OTHER, TITLE
from opening_escape_x11 import record_scope
from opening_first_route import OwnedOpeningWindow, VirtualOpeningWindow
from opening_hover_sound import BURST, QUIET, UNOBSERVED
from opening_letter_x11 import DATA_LOAD, actuate
from option_pair import Window, read_image
from title_hover_profile import set_disposable


ROLES = ("original", "port")
CASES = {"enabled_click": "enabled_hover", "enabled_idle": "enabled_idle", "muted_click": "muted_hover"}
STAGES = CAPTURE_STAGES | frozenset(("click_anchor", "restore", "profile", "boot", "stream", "capture",
    "click_window_unverified", "click_title_unverified", "click_hover_unverified",
    "click_input_unverified", "click_repeated_edge", "click_modal_unverified", "hover_lead_not_quiet"))
SCRIPT = Path(__file__).with_name("extract_title_click_anchors.gd")


class ClickEdge:
    # Sample's legacy require_neutral hook means “baseline unchanged”; here
    # that is an already hovered button (including during the quiet lead).
    def __init__(self, stage, click, *, actuating):
        self.stage, self.click, self.actuating = stage, click, actuating
        self.triggered = None
        self.after = 0

    def require_neutral(self):
        if self.stage() != HOVERED:
            raise Refused("click_hover_unverified")

    def observe(self):
        if self.triggered is None or not self.actuating:
            self.require_neutral()
            return
        state = self.stage()
        if state == MODAL:
            if not self.after and time.monotonic() - self.triggered > .8:
                raise Refused("click_modal_unverified")
            self.after += 1
        elif self.after or state not in (HOVERED, OTHER) or time.monotonic() - self.triggered > .8:
            raise Refused("click_modal_unverified")

    def trigger_once(self):
        if self.triggered is not None:
            raise Refused("click_repeated_edge")
        self.require_neutral()
        self.triggered = time.monotonic()
        if self.actuating:
            try:
                self.click(self.require_neutral)
            except (ValueError, OSError, RuntimeError, subprocess.SubprocessError) as exc:
                if isinstance(exc, Refused):
                    raise
                raise Refused("click_input_unverified") from exc

    def finish(self):
        if self.triggered is None or self.actuating and self.after < 2:
            raise Refused("click_modal_unverified")
        self.observe()


def _ready(stage, obs, expected, refusal):
    consecutive = 0
    deadline = time.monotonic()+8
    while time.monotonic() < deadline:
        obs.STOP.checkpoint()
        consecutive = consecutive+1 if stage() == expected else 0
        if consecutive >= 2:
            return
        time.sleep(.09)
    raise Refused(refusal)


def paired(rows):
    if type(rows) is not dict or set(rows) != set(ROLES):
        return "NOT_RUN"
    for role in ROLES:
        arm = rows[role]
        if (type(arm) is not dict or set(arm) != set(CASES) or any(
                result not in (QUIET, BURST, UNOBSERVED) for result in arm.values())
                or arm["enabled_idle"] != QUIET or arm["muted_click"] != QUIET):
            return "NOT_RUN"
    if rows["original"]["enabled_click"] != BURST:
        return "NOT_RUN"
    if rows["port"]["enabled_click"] == BURST:
        return "BOTH_CLICK_ASSOCIATED_BURSTS_OBSERVED"
    if rows["port"]["enabled_click"] == QUIET:
        return "NO_PORT_CLICK_ASSOCIATED_BURST_OBSERVED_IN_WINDOW"
    return "NOT_RUN"


def _anchors(private_child, obs, run, godot, game, common):
    area = run/"click-anchors"
    area.mkdir(mode=0o700)
    env = dict(common, SR_OPENING_CLICK_GAME=str(game), SR_OPENING_CLICK_ANCHORS=str(area),
               SR_OPENING_CLICK_AUTHORIZED="1")
    code = private_child(obs, [godot,"--path",str(SCRIPT.parents[2]),"--headless",
                               "--audio-driver","Dummy","--script",str(SCRIPT)],env,40)
    if code != 0:
        raise Refused("click_anchor")
    art = area/"load_art.png"
    if art.is_symlink() or not art.is_file() or not 0 < art.stat().st_size < 1500000:
        raise Refused("click_anchor")
    with Image.open(art) as modal:
        if modal.format != "PNG" or getattr(modal,"is_animated",False):
            raise Refused("click_anchor")
        return ClickAnchors(read_image(area/"neutral.png"), read_image(area/"load_hover.png"), modal)


def diagnose(owned_role, restore_game, private_child, obs, fixture, run, godot, game,
             common, report, monitor, digest):
    try:
        anchors = _anchors(private_child, obs, run, godot, game, common)
    except (ValueError,OSError,RuntimeError,subprocess.SubprocessError):
        report.write(b'{"status":"NOT_RUN","stage":"click_anchor"}')
        return 2
    rows = {role:{} for role in ROLES}
    for role in ROLES:
        role_name = "title-audio-"+role
        sandbox = run/role_name
        original = role == "original"
        for arm, profile in CASES.items():
            stage = "restore"
            try:
                restore_game(run,game,digest)
                stage = "profile"
                set_disposable(game, profile)
                stage = "boot"
                with owned_role(obs,run,role_name,role,godot,game,common,
                                virtual=original,title_audio=True) as (proc,xid):
                    stage = "click_window_unverified"
                    window = (VirtualOpeningWindow(os.environ["DISPLAY"],int(xid),16,role,proc.pid) if original
                              else OwnedOpeningWindow(os.environ["DISPLAY"],int(xid),24,role,proc.pid,exact_focus=True))
                    record_scope(window)
                    window.command("mousemove","639","479")
                    if original:
                        observe_title(window,obs.STOP.checkpoint)

                    def phase():
                        try:
                            # Every sample is bracketed by the live owned window check.
                            record_scope(window)
                            image=window.grab()
                            window.check()
                            return anchors.observe(image)
                        except (ValueError,OSError,RuntimeError,subprocess.SubprocessError) as err:
                            raise Refused("click_window_unverified") from err

                    _ready(phase,obs,TITLE,"click_title_unverified")
                    record_scope(window)
                    Window.command(window,"mousemove",*map(str,DATA_LOAD))
                    _ready(phase,obs,HOVERED,"click_hover_unverified")
                    stage = "capture"

                    def click(approve):
                        actuate(window,approve,obs.STOP.checkpoint,target=DATA_LOAD)

                    edge = ClickEdge(phase, click, actuating=arm!="enabled_idle")
                    rows[role][arm] = sample(obs,fixture,monitor,edge,proc,pcm_dir=sandbox/"tmp")
                    stage = "hover_role_cleanup_failed"
                with fixed_boundary(stage):
                    shutil.rmtree(sandbox)
            except (ValueError,OSError,RuntimeError,subprocess.SubprocessError) as exc:
                code = exc.stage if isinstance(exc,Refused) and exc.stage in STAGES else stage
                report.write(json.dumps(dict(status="NOT_RUN",role=role,arm=arm,stage=code)).encode("ascii"))
                return 2
    report.write(json.dumps(dict(status=paired(rows),**rows)).encode("ascii"))
    return 2


def published(rc, path, read_report):
    if rc != 2:
        return None
    try:
        with path.open("rb") as source:
            row = read_report(source)
        if type(row) is not dict:
            return None
        if row in ({"status":"NOT_RUN","stage":"click_anchor"},
                   {"status":"NOT_RUN","stage":"click_anchor_editor_import"}):
            return row
        if (set(row) == {"status","role","arm","stage"} and row["status"] == "NOT_RUN"
                and row["role"] in ROLES and row["arm"] in CASES and row["stage"] in STAGES):
            return row
        if set(row) != {"status",*ROLES}:
            return None
        arms = {r:row[r] for r in ROLES}
        if any(type(arm) is not dict or set(arm) != set(CASES) or not all(
                arm[k] in (QUIET,BURST,UNOBSERVED) for k in CASES) for arm in arms.values()):
            return None
        return row if row["status"] == paired(arms) else None
    except (ValueError,OSError,TypeError):
        return None
