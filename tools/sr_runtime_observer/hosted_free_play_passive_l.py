"""Protected first-L passive receipt and one-use same-role PLAY handoff."""
from dataclasses import asdict
from enum import Enum
from subprocess import SubprocessError

import opening_free_play_passive_l as witness
from opening_escape_stable import Unobserved
from opening_free_play_pair import OBSERVED, ROLES

MODE = "free-play-passive-first-l-virtual"
PROFILE = "free_play_passive_first_l_nosync"
ABSENT = witness.NOT_VERIFIED
NOT_ARMED = "passive_l_not_armed"
PLAY_REFUSALS = frozenset(("play_unverified","play_input_unverified","gameplay_route","gameplay_capture_clock","gameplay_geometry"))
REFUSALS = frozenset((
    "passive_l_owner","passive_l_clock","passive_l_context","passive_l_zero_score","passive_l_entry",
    "passive_l_shifted_note","passive_l_motion","passive_l_frozen","passive_l_scope","passive_l_aperture",
    "passive_l_window_cover","passive_l_capture_transport",
))
TRACK_REASONS = witness.NOTE_UNRESOLVED_REASONS | {
    "passive_l_sample_gap","passive_l_follow_deadline",
    "passive_l_visible_at_left_boundary","passive_l_capture_incomplete",
}
FAULTS = (OSError,ValueError,RuntimeError,SubprocessError)
# Pinned private Godot child: no stdout/stderr or exception strings escape.
ANCHOR_EXIT = {
    61:"anchor_pins_or_scope",62:"anchor_engine_boot",63:"anchor_title",
    64:"anchor_selector_form",65:"anchor_selector_paint",66:"anchor_note_form",
    67:"anchor_note_art",68:"anchor_note_chart",69:"anchor_hit_form",
    70:"anchor_hit_asset",71:"anchor_passive_score_form",72:"anchor_png_write",
}
ANCHOR_STOP = {"opening_child_timeout":"anchor_child_timeout",
               "opening_child_signalled":"anchor_child_signalled"}
ANCHOR_LOAD = {"passive_l_anchor_stencil":"anchor_passive_stencil",
               "passive_l_anchor_score":"anchor_passive_score_stencil",
               "passive_l_anchor_score_ones":"anchor_passive_score_ones",
               "passive_l_anchor_score_higher":"anchor_passive_score_higher"}
ANCHOR_STAGES = (frozenset(ANCHOR_EXIT.values()) | frozenset(ANCHOR_STOP.values())
                 | frozenset(ANCHOR_LOAD.values()) | {"anchor_child_unverified",
                    "anchor_directory_unverified","anchor_inventory_unverified",
                    "anchor_selector_refs_unverified","anchor_passive_refs_unverified"})


def anchor_child_stage(status):
    if isinstance(status,Enum) and type(status.value) is str:
        return ANCHOR_STOP.get(status.value,"anchor_child_unverified")
    return ANCHOR_EXIT.get(status,"anchor_child_unverified") if type(status) is int else "anchor_child_unverified"


def anchor_reference_stage(exc):
    return (ANCHOR_LOAD.get(str(exc),"anchor_passive_refs_unverified") if type(exc) is Unobserved
            else "anchor_passive_refs_unverified")


def authorized_ci(env):
    owner = env.get("GITHUB_REPOSITORY_OWNER")
    return (env.get("GITHUB_REPOSITORY") == "SMlc666/urgal" and env.get("GITHUB_REF") == "refs/heads/main"
            and owner == "SMlc666" and owner == env.get("GITHUB_ACTOR") == env.get("GITHUB_TRIGGERING_ACTOR")
            and env.get("GITHUB_EVENT_NAME") == "workflow_dispatch")


def result(reason):
    return asdict(witness.Result(ABSENT,ABSENT,ABSENT,ABSENT,reason))


def checked(detail, *, selector):
    if (type(detail) is not dict or set(detail) != set(result(NOT_ARMED))
            or any(type(value) is not str for value in detail.values())):
        raise ValueError("invalid passive report")
    approach,crossing,beyond,disappearance = (detail[k] for k in ("approach","crossing","beyond_window","disappearance"))
    reason = detail["reason"]
    if (approach not in (ABSENT,"OBSERVED") or crossing not in (ABSENT,"SAMPLED_BOTH_SIDES")
            or beyond not in (ABSENT,"STILL_VISIBLE") or disappearance not in (ABSENT,"UNRESOLVED")
            or detail["native_miss"] != ABSENT or (crossing != ABSENT and approach == ABSENT)
            or (beyond != ABSENT and crossing == ABSENT)
            or (disappearance == "UNRESOLVED") != (reason in witness.NOTE_UNRESOLVED_REASONS)
            or (reason in witness.NOTE_UNRESOLVED_REASONS-{witness.NOTE_UNRESOLVED}
                and beyond != "STILL_VISIBLE")):
        raise ValueError("invalid passive state")
    if selector != OBSERVED:
        if detail != result(NOT_ARMED):
            raise ValueError("passive role unarmed")
    elif (reason not in TRACK_REASONS and (reason not in REFUSALS | PLAY_REFUSALS or detail != result(reason))):
        raise ValueError("invalid passive refusal")
    return detail


def receipt(original, port):
    from hosted_free_play_pair import REPORT_STAGES
    for row in (original,port):
        if (type(row) is not dict or set(row) != {"selector","passive_l"}
                or type(row["selector"]) is not str or row["selector"] not in REPORT_STAGES | ANCHOR_STAGES):
            raise ValueError("invalid passive role")
        checked(row["passive_l"],selector=row["selector"])
    if (any(row["selector"] in ANCHOR_STAGES for row in (original,port))
            and original["selector"] != port["selector"]):
        raise ValueError("passive anchors are shared before either role")
    both = all(row["passive_l"]["crossing"] == "SAMPLED_BOTH_SIDES" for row in (original,port))
    return {"profile":PROFILE,"status":"BOTH_CROSSINGS_SAMPLED" if both else "NOT_RUN","coverage_credit":"NONE",
            **dict(zip(ROLES,(original,port)))}


class Handoff:
    """One accepted PLAY, for one process and window, then read-only."""
    def __init__(self, obs, window, process, refs, selection):
        self.obs,self.window,self.process = obs,window,process
        self.refs,self.selection = refs,selection
        self.used = self.duplicate = False

    def __call__(self, window, before, down, up, checkpoint):
        if self.used:
            self.duplicate = True
            raise Unobserved("passive_l_scope")
        self.used = True
        from hosted_port_room_route import _owner_scope
        from opening_escape_x11 import record_authority

        if window is not self.window or window.expected_pid != self.process.pid:
            return result("passive_l_scope")
        try:
            with _owner_scope(window,depth=window.depth) as owner:
                def verify():
                    if self.obs.owned_anchor(self.process) is not True:
                        raise Unobserved("passive_l_scope")
                    record_authority(window)
                    owner.check()

                played = witness.Played(window,before,down,up)
                data = witness.capture_after_play(window,self.refs,self.selection,played,verify,checkpoint,passive=True)
                if type(data) is not witness.Result:
                    raise ValueError("passive result shape")
                return checked(asdict(data),selector=OBSERVED)
        except FAULTS as exc:
            checkpoint()
            reason = str(exc) if type(exc) is Unobserved else ""
            if reason in ("actor_effect_input","keymap_unverified","input_scope","record_unverified"):
                reason = "passive_l_aperture"
            elif reason == "tail_capture_cover":
                reason = "passive_l_window_cover"
            elif reason in ("tail_capture_x11","port_actor_image"):
                reason = "passive_l_capture_transport"
            return result(reason if reason in REFUSALS else "passive_l_scope")
