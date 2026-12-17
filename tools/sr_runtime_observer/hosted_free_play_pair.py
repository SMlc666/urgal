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
import opening_free_play_first_note as first_note
import hosted_free_play_passive_l as passive_l

SCRIPT = Path(__file__).with_name("extract_free_play_selector.gd")
CONTINUATION_SCRIPT = SCRIPT.with_name("extract_free_play_first_note.gd")
PASSIVE_SCRIPT = SCRIPT.with_name("extract_free_play_passive_l.gd")
REPORT_STAGES = STAGES | {
    "anchor_editor_import", "archive_unverified", "anchor_cleanup", "fresh_profile_unverified", "role_restore",
    "role_start", "role_cleanup", "route", "prior_role_unverified",
}
EXPECTED_REFS = frozenset(x + ".png" for x in (
    "title", "title_freeplay", "sr01", "sr02", "empty", "disabled", "windmill",
))
CONTINUATION_REFS = EXPECTED_REFS | frozenset(x + ".png" for x in (
    "sr01_init_picture", "sr02_picture_control", "sr_staff", "sr_stem_atlas", "sr_letter_atlas",
    "sr01_play_focus_0", "sr01_play_focus_1", "sr01_play_focus_2",
))
PASSIVE_REFS = CONTINUATION_REFS | frozenset(("sr_score_frame.png","sr_score_atlas.png","sr_clef.png"))
CONTINUATION_STAGES = frozenset(first_note.RESULTS.values()) | {
    first_note.NO_STAFF, first_note.NO_NOTE, first_note.WRONG_NOTE_ORDER,
    "play_unverified", "play_input_unverified", "gameplay_capture_clock", "gameplay_geometry", "gameplay_route",
}
NOT_ARMED = "play_not_armed"
INPUT_STAGES = frozenset((
    "record_unverified", "record_down_not_delivered", "record_up_not_delivered",
    "input_send", "button_state_unverified",
))


def receipt(original, port):
    if any(type(stage) is not str or stage not in REPORT_STAGES for stage in (original, port)):
        raise ValueError("bad Free Play receipt")
    return {"status": "OBSERVED" if original == port == OBSERVED else "NOT_RUN",
            "original": original, "port": port}


def continuation_receipt(original, port):
    for row in (original, port):
        if type(row) is not dict or set(row) != {"selector", "first_note"}:
            raise ValueError("bad Free Play continuation shape")
        sel, note = row["selector"], row["first_note"]
        if (type(sel) is not str or sel not in REPORT_STAGES or type(note) is not str
                or (sel == OBSERVED and note not in CONTINUATION_STAGES)
                or (sel != OBSERVED and note != NOT_ARMED)):
            raise ValueError("bad Free Play continuation states")
    passed = all(row["first_note"] == first_note.RESULTS[first_note.ART] for row in (original, port))
    return {"status": "OBSERVED" if passed else "NOT_RUN", "original": original, "port": port}


def _write(report, rows, *, continuation=False, passive=False):
    formatter = passive_l.receipt if passive else continuation_receipt if continuation else receipt
    report.write(json.dumps(formatter(*(rows[x] for x in ROLES)), separators=(",", ":")).encode("ascii"))
    return 2  # Only the dedicated status can credit Free Play, never ORIGINAL_PAIR.


def _role_stage(stage, continuation, passive=False):
    if passive:
        return {"selector":stage,"passive_l":passive_l.result(passive_l.NOT_ARMED)}
    return {"selector": stage, "first_note": NOT_ARMED} if continuation else stage


def editor_failed(report, *, continuation=False, passive=False):
    return _write(report, {role: _role_stage("anchor_editor_import", continuation, passive) for role in ROLES},
                  continuation=continuation,passive=passive)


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
             obs, run, godot, game, common, report, digest, max_zip, *, continuation=False, passive=False):
    if type(continuation) is not bool or type(passive) is not bool or (passive and continuation):
        raise ValueError("invalid Free Play continuation scope")
    anchors = run/"free-play-anchors"
    script = PASSIVE_SCRIPT if passive else CONTINUATION_SCRIPT if continuation else SCRIPT
    expected_refs = PASSIVE_REFS if passive else CONTINUATION_REFS if continuation else EXPECTED_REFS
    stage = "archive_unverified"
    try:
        with held_file(run/"original_zip_sha256.zip", max_zip, restored=True) as (archive, _):
            if not matches_pin(archive, digest):
                raise Unobserved(stage)
        stage = "fresh_profile_unverified"
        fresh_game(game, diagnostic_nosync_ini)
        stage = "anchor_directory_unverified" if passive else "anchor_extract"
        anchors.mkdir(mode=0o700)
        env = dict(common, SR_FREE_PLAY_GAME=str(game), SR_FREE_PLAY_ANCHORS=str(anchors),
                   SR_FREE_PLAY_APPROVED="1")
        if continuation or passive:
            env["SR_FREE_PLAY_CONTINUATION"] = "1"
        if passive:
            env.update(SR_FREE_PLAY_PASSIVE_PROBE="1", SR_FREE_PLAY_HIT_PROBE="1")  # Authored anchors only.
        if passive:
            stage = "anchor_child_unverified"
        status = private_child(obs, [godot, "--path", str(script.parents[2]), "--headless",
                                    "--audio-driver", "Dummy", "--script", str(script)], env, 40)
        if status != 0 or (passive and type(status) is not int):
            if passive:
                stage = passive_l.anchor_child_stage(status)
            raise Unobserved(stage)
        if reap_children() != "confirmed":
            stage = "anchor_cleanup"
            raise Unobserved(stage)
        if passive:
            stage = "anchor_inventory_unverified"
        if anchors.is_symlink() or frozenset(p.name for p in anchors.iterdir()) != expected_refs:
            raise Unobserved(stage)
        if passive:
            stage = "anchor_selector_refs_unverified"
        refs = References.load(anchors)
        note_refs = first_note.References.load(anchors) if continuation else None
        if passive:
            stage = "anchor_passive_refs_unverified"
            passive_refs = passive_l.witness.References.load(anchors)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
        obs.STOP.checkpoint()
        if passive and (stage == "anchor_cleanup" or reap_children() != "confirmed"):
            return 2  # An unsettled reader never produces publicly relayable role rows.
        if passive and stage == "anchor_passive_refs_unverified":
            stage = passive_l.anchor_reference_stage(exc)
        return _write(report, {role: _role_stage(stage, continuation, passive) for role in ROLES},
                      continuation=continuation,passive=passive)

    rows = {}
    role_pids = set()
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
                if continuation or passive:
                    if type(proc.pid) is not int or proc.pid < 2 or proc.pid in role_pids:
                        raise Unobserved("role_start")
                    role_pids.add(proc.pid)
                stage = "route"
                window = (VirtualOpeningWindow(os.environ["DISPLAY"], int(xid), 16, role, proc.pid)
                          if original else OwnedOpeningWindow(os.environ["DISPLAY"], int(xid), 24, role,
                                                              proc.pid, exact_focus=True))
                try:
                    if original:
                        record_scope(window)
                        observe_title(window, obs.STOP.checkpoint)
                    if passive:
                        handoff = passive_l.Handoff(obs,window,proc,passive_refs,refs.selector)
                        selector, evidence = first_note.route(window,refs,passive_refs.entry,role,obs.STOP.checkpoint,
                                                              continuation=True,after_play=handoff)
                        if selector == OBSERVED:
                            if not handoff.used or handoff.duplicate:
                                raise first_note.ContinuationRefusal("passive_l_scope")
                            row = {"selector":selector,"passive_l":evidence}
                            try:
                                passive_l.receipt(row,row)
                            except ValueError:
                                raise first_note.ContinuationRefusal("passive_l_scope") from None
                        else:
                            if handoff.used or evidence != NOT_ARMED:
                                raise Unobserved("passive_l_scope")
                            row = _role_stage(selector,False,True)
                        rows[role] = row
                    elif continuation:
                        selector, note = first_note.route(window, refs, note_refs, role, obs.STOP.checkpoint,
                                                         continuation=True)
                        row = {"selector": selector, "first_note": note}
                        continuation_receipt(row, row)  # Validate the one result before retaining it.
                        rows[role] = row
                    else:
                        rows[role] = route(window, refs, role, obs.STOP.checkpoint)
                except CalibrationError:
                    rows[role] = _role_stage("title_neutral", continuation, passive)
                except first_note.ContinuationRefusal as exc:
                    obs.STOP.checkpoint()
                    if not (continuation or passive):
                        raise
                    label = str(exc)
                    stage_note = (label if label in {"play_unverified", "gameplay_capture_clock", "gameplay_geometry"}
                                  else "play_input_unverified" if label in INPUT_STAGES | {"input_scope", "input_unverified"}
                                  else "gameplay_route")
                    rows[role] = ({"selector":OBSERVED,"passive_l":passive_l.result(
                        label if label in passive_l.REFUSALS else stage_note)} if passive else
                        {"selector":OBSERVED,"first_note":stage_note})
                except Unobserved as exc:
                    obs.STOP.checkpoint()
                    label = str(exc)
                    stage_selector = (label if label in STAGES else
                                      "input_unverified" if label in INPUT_STAGES else "route")
                    rows[role] = _role_stage(stage_selector, continuation, passive)
                stage = "role_cleanup"
            if reap_children() != "confirmed":
                raise Unobserved("role_cleanup")
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
            obs.STOP.checkpoint()
            if passive and (stage == "role_cleanup" or reap_children() != "confirmed"):
                return 2
            rows[role] = _role_stage(stage, continuation, passive)
            # Without proven teardown, the next independently restored role
            # may not start. A witnessed optical/input refusal can continue.
            for missing in ROLES:
                rows.setdefault(missing, _role_stage("prior_role_unverified", continuation, passive))
            break
    if passive:
        obs.STOP.checkpoint()
    return _write(report, rows, continuation=continuation,passive=passive)


def published(rc, path, read_report, *, continuation=False, passive=False):
    if rc != 2:
        return None
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as report:
            node = os.fstat(report.fileno())
            if not stat.S_ISREG(node.st_mode) or node.st_nlink != 1 or node.st_uid != os.geteuid():
                return None
            row = read_report(report)
        keys = {"status", *ROLES} | ({"profile","coverage_credit"} if passive else set())
        if type(row) is not dict or set(row) != keys:
            return None
        formatter = passive_l.receipt if passive else continuation_receipt if continuation else receipt
        expected = formatter(*(row[x] for x in ROLES))
        return expected if row == expected else None
    except (OSError, ValueError, TypeError, RecursionError):
        return None
