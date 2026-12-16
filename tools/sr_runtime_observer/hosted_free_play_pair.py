"""Protected cache-only Free Play sidecar; publish only allowlisted role states."""
import json
import os
from pathlib import Path
import stat
import subprocess

from native_opening_calibration import CalibrationError, observe_title
from opening_escape_stable import Unobserved
from opening_escape_x11 import record_scope
from opening_first_route import OwnedOpeningWindow, VirtualOpeningWindow
from opening_free_play_pair import OBSERVED, ROLES, STAGES, References, route
from opening_zip_cache import held_file, matches_pin

SCRIPT = Path(__file__).with_name("extract_free_play_selector.gd")
REPORT_STAGES = STAGES | {
    "anchor_editor_import", "archive_unverified", "anchor_cleanup", "fresh_profile_unverified", "role_restore",
    "role_start", "role_cleanup", "route", "prior_role_unverified",
}
EXPECTED_REFS = frozenset(x + ".png" for x in (
    "title", "title_freeplay", "sr01", "sr02", "empty", "disabled", "windmill",
))
INPUT_STAGES = frozenset((
    "record_unverified", "record_down_not_delivered", "record_up_not_delivered",
    "input_send", "button_state_unverified",
))


def receipt(original, port):
    if any(type(stage) is not str or stage not in REPORT_STAGES for stage in (original, port)):
        raise ValueError("bad Free Play receipt")
    return {"status": "OBSERVED" if original == port == OBSERVED else "NOT_RUN",
            "original": original, "port": port}


def _write(report, rows):
    report.write(json.dumps(receipt(*(rows[x] for x in ROLES)), separators=(",", ":")).encode("ascii"))
    return 2  # Only the dedicated status can credit Free Play, never ORIGINAL_PAIR.


def editor_failed(report):
    return _write(report, {role: "anchor_editor_import" for role in ROLES})


def fresh_game(game, diagnostic_nosync_ini):
    """Reject a source with gameplay history; independently verify the NoSync edit."""
    directory = os.open(game, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        parent = os.fstat(directory)
        if parent.st_uid != os.geteuid() or stat.S_IMODE(parent.st_mode) != 0o700:
            raise Unobserved("fresh_profile_unverified")
        fd = os.open("SR.ini", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
        with os.fdopen(fd, "rb") as source:
            node = os.fstat(source.fileno())
            if (not stat.S_ISREG(node.st_mode) or node.st_nlink != 1 or node.st_uid != os.geteuid()
                    or not 0 < node.st_size <= 4096):
                raise Unobserved("fresh_profile_unverified")
            raw = source.read(4097)
    finally:
        os.close(directory)
    old, new = b"\r\nFPSMode=Full\r\n", b"\r\nFPSMode=NoSync\r\n"
    if raw.count(new) != 1 or diagnostic_nosync_ini(raw.replace(new, old, 1)) != raw:
        raise Unobserved("fresh_profile_unverified")
    # Each role also gets a new private HOME/XDG/Wine prefix in owned_role.
    # Never remove packaged saves to make a contaminated cache pass.
    def refused(error):
        raise error
    for directory, folders, files in os.walk(game, onerror=refused, followlinks=False):
        if any((Path(directory)/name).is_symlink() or name.casefold().endswith(".sav")
               for name in folders + files):
            raise Unobserved("fresh_profile_unverified")


def diagnose(owned_role, restore_game, private_child, diagnostic_nosync_ini, reap_children,
             obs, run, godot, game, common, report, digest, max_zip):
    anchors = run/"free-play-anchors"
    stage = "archive_unverified"
    try:
        with held_file(run/"original_zip_sha256.zip", max_zip, restored=True) as (archive, _):
            if not matches_pin(archive, digest):
                raise Unobserved(stage)
        stage = "fresh_profile_unverified"
        fresh_game(game, diagnostic_nosync_ini)
        stage = "anchor_extract"
        anchors.mkdir(mode=0o700)
        env = dict(common, SR_FREE_PLAY_GAME=str(game), SR_FREE_PLAY_ANCHORS=str(anchors),
                   SR_FREE_PLAY_APPROVED="1")
        if private_child(obs, [godot, "--path", str(SCRIPT.parents[2]), "--headless",
                               "--audio-driver", "Dummy", "--script", str(SCRIPT)], env, 40) != 0:
            raise Unobserved(stage)
        if reap_children() != "confirmed":
            stage = "anchor_cleanup"
            raise Unobserved(stage)
        if anchors.is_symlink() or frozenset(p.name for p in anchors.iterdir()) != EXPECTED_REFS:
            raise Unobserved(stage)
        refs = References.load(anchors)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
        obs.STOP.checkpoint()
        return _write(report, {role: stage for role in ROLES})

    rows = {}
    for role in ROLES:
        obs.STOP.checkpoint()
        original = role == "original"
        stage = "role_restore"
        try:
            if not original:
                restore_game(run, game, digest, nosync=True)
            stage = "fresh_profile_unverified"
            fresh_game(game, diagnostic_nosync_ini)
            stage = "role_start"
            with owned_role(obs, run, role, role, godot, game, common, virtual=original) as (proc, xid):
                stage = "route"
                window = (VirtualOpeningWindow(os.environ["DISPLAY"], int(xid), 16, role, proc.pid)
                          if original else OwnedOpeningWindow(os.environ["DISPLAY"], int(xid), 24, role,
                                                              proc.pid, exact_focus=True))
                try:
                    if original:
                        record_scope(window)
                        observe_title(window, obs.STOP.checkpoint)
                    rows[role] = route(window, refs, role, obs.STOP.checkpoint)
                except CalibrationError:
                    rows[role] = "title_neutral"
                except Unobserved as exc:
                    obs.STOP.checkpoint()
                    label = str(exc)
                    rows[role] = (label if label in STAGES else
                                  "input_unverified" if label in INPUT_STAGES else "route")
                stage = "role_cleanup"
            if reap_children() != "confirmed":
                raise Unobserved("role_cleanup")
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
            obs.STOP.checkpoint()
            rows[role] = stage
            # Without proven teardown, the next independently restored role
            # may not start. A witnessed optical/input refusal can continue.
            for missing in ROLES:
                rows.setdefault(missing, "prior_role_unverified")
            break
    return _write(report, rows)


def published(rc, path, read_report):
    if rc != 2:
        return None
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as report:
            node = os.fstat(report.fileno())
            if not stat.S_ISREG(node.st_mode) or node.st_nlink != 1 or node.st_uid != os.geteuid():
                return None
            row = read_report(report)
        if type(row) is not dict or set(row) != {"status", *ROLES}:
            return None
        expected = receipt(*(row[x] for x in ROLES))
        return expected if row == expected else None
    except (OSError, ValueError, TypeError, RecursionError):
        return None
