"""Ordinary owned Siglus native-wait/selection adapter, no fixture or original.

The trusted caller stages a lawful compatible installation and verifies the
source/build, including the independently selected resource policy. This
adapter does not choose a decoder policy, supply resource configuration, or
attempt to obtain it. Native wait generations and pointer
rectangles are local receipt evidence, never compared as portable identities.
"""
from functools import partial
import os
from pathlib import Path
import re
import stat

from compare import Refused
from owned_explorer_pipe import (
    PROJECT, OWNED_CONTINUATION_ACTIONS, OwnedPort, _check, _prepared_authored_port, _save_scope_entry, start_owned_port,
)

SIGLUS_AUTHORED_ADAPTER = "siglus_authored_native_owned"
SCRIPT = "tools/runtime_compare/drivers/siglus_owned_native.gd"
FLAG = "--siglus-native-owned-v1"
PREFIX = b"SIGLUS_NATIVE_OWNED_V1 "
SIGLUS_NATIVE_EVENTS = {
    "scene.ready": {"fields": {"scene": "str"}},
    "action.accepted": {"fields": {"name": "str"}},
    "frame.submitted": {"fields": {"layer": "str", "phase": "str"}},
}
# In a true original-led run the original adapter may only admit native
# input semantics, not the same rendered pixel layer. Keep right-side frame
# proof mandatory locally; the shared trace then contains semantics only.
SIGLUS_SEMANTIC_EVENTS = {name: SIGLUS_NATIVE_EVENTS[name] for name in
                          ("scene.ready", "action.accepted")}
SIGLUS_RUNTIME_ACTIVITY_REFUSALS = frozenset({
    "port_offer_runtime_host_return_menu",
    "port_offer_runtime_host_restart_scene",
    "port_offer_runtime_host_end_game",
    "port_offer_runtime_host_proc_unadmitted",
    "port_offer_runtime_modal",
    "port_offer_runtime_message_reveal",
    "port_offer_runtime_message_key_unadmitted",
    "port_offer_runtime_key_wait_unadmitted",
    "port_offer_runtime_mwnd_animation",
    "port_offer_runtime_time_wait",
    "port_offer_runtime_frame_wait",
    "port_offer_runtime_audio_wait",
    "port_offer_runtime_event_wait",
    "port_offer_runtime_movie_wait",
    "port_offer_runtime_quake_wait",
    "port_offer_runtime_wipe_wait",
    "port_offer_runtime_continuous_unadmitted",
    "port_offer_runtime_poll_unadmitted",
    "port_offer_runtime_pending_return",
    "port_offer_runtime_mixed_unknown",
    "port_offer_runtime_menu_transition",
    "port_offer_runtime_proc_progress",
})
_OFFER_REFUSALS = frozenset({"port_boot", "port_offer", "port_game_close",
                            "port_offer_no_frame", "port_offer_cpu_omits", "port_offer_core_unavailable",
                            "port_offer_render_mode_unadmitted",
                            "port_offer_native_snapshot_unverified", "port_offer_scope_unstable",
                            "port_offer_scope_unobserved", "port_offer_scope_unobserved_with_omissions",
                            "port_offer_vm_halted", "port_offer_group_unadmitted", "port_offer_mwnd_unadmitted"}) | SIGLUS_RUNTIME_ACTIVITY_REFUSALS
_REFUSALS = {
    "offer": _OFFER_REFUSALS,
    "action": frozenset({"port_dispatch", "port_settlement", "port_game_close"}),
    "closed": frozenset({"port_close", "port_game_close"}),
}


def _state(value, *, enable_group=False, enable_mwnd=False):
    scopes = ("hard_decide", "message_key_wait", "native_selbtn")
    if enable_group:
        scopes += ("native_group_wait",)
    if enable_mwnd:
        scopes += ("native_mwnd_wait",)
    _check(type(value) is dict and value.keys() == {"scene"} and value["scene"] in scopes)
    return {"event": "scene.ready", "t_us": 0, "fields": value}


def _verify_saves(root):
    # Ordinary launcher installation sandbox, isolated from the input data.
    # Verify ownership metadata only; no save contents enter the trace.
    with os.scandir(root) as installations:
        entry = next(installations, None)
        if (entry is None or re.fullmatch(r"siglus_title-[0-9a-f]{32}", entry.name) is None
                or next(installations, None) is not None):
            raise Refused("owned_save_scope")
    directory = Path(entry.path)
    _save_scope_entry(directory, stat.S_ISDIR)
    with os.scandir(directory) as files:
        for entry in files:
            if _save_scope_entry(Path(entry.path), stat.S_ISREG).st_nlink != 1:
                raise Refused("owned_save_scope")


class SiglusAuthoredPort(OwnedPort):
    MAX_RECORD_BYTES = 8192

    def _admit_codes(self, state, enabled):
        _check(type(enabled) is list and len(enabled) <= 96 and all(type(name) is str for name in enabled)
               and enabled == sorted(set(enabled)))
        if state["fields"]["scene"] == "hard_decide":
            _check(set(enabled) <= {"advance_key", "advance_pointer"})
        elif state["fields"]["scene"] == "message_key_wait":
            _check(set(enabled) <= {"advance_key"})
        elif state["fields"]["scene"] == "native_group_wait":
            _check(all(re.fullmatch(r"select_group_button_(?:0|[1-9][0-9]{0,9})", name) is not None
                       and int(name.rsplit("_", 1)[1]) <= 2147483647 for name in enabled))
        elif state["fields"]["scene"] == "native_mwnd_wait":
            _check(all(re.fullmatch(r"select_mwnd_choice_(?:0|[1-9][0-9]{0,2})", name) is not None
                       and int(name.rsplit("_", 1)[1]) < 128 for name in enabled))
        else:
            _check(all(re.fullmatch(r"select_choice_(?:0|[1-9][0-9]{0,2})", name) is not None
                       and int(name.rsplit("_", 1)[1]) < 128 for name in enabled))
        # Same shared dynamic owned wire, current offer ordinal only. Never
        # send a compressed selector result or use a global fixed slot list.
        return {name: f"@{index:02d}".encode("ascii") for index, name in enumerate(enabled)}

    def _media_fields(self, action):
        return {"post_action"} if action is not None else set()

    def _window(self, state, row, action, media):
        if action is None:
            self.frame_evidence = []
            return (state,)
        packet = row["post_action"]
        _check(type(packet) is dict and packet.keys() == {"frame_us", "settled_us", "native_steps", "width", "height"}
               and all(type(value) is int for value in packet.values())
               and 0 <= packet["frame_us"] <= packet["settled_us"] <= 30_000_000
               and 1 <= packet["native_steps"] <= 2**53-1
               and all(1 <= packet[dimension] <= 16384 for dimension in ("width", "height")))
        self.frame_evidence.append(dict(packet))
        # A real CPU submission, not exact visible/GPU pixels, not audio
        # coverage or time parity. The shared profile has no timing threshold.
        frame = {"event": "frame.submitted", "t_us": packet["frame_us"],
                 "fields": {"layer": "cpu_canvas_submit", "phase": "fresh_successor"}}
        return frame, {**state, "t_us": packet["settled_us"]}


class SiglusSemanticPort(SiglusAuthoredPort):
    def _window(self, state, row, action, media):
        # Validate and retain the same actual CPU submission receipt. A
        # missing/invalid frame still refuses this action. Merely project
        # that engine-local observation out of a non-comparable trace.
        return super()._window(state, row, action, media)[-1:]


def start_siglus_authored_port(godot, profile, game, *, port_tree, project=PROJECT, progress=lambda _: None,
                               timeout=30, defer_ready=False, enable_group=False, enable_mwnd=False):
    """Run the ordinary launcher for an independently admitted game directory.

    Only a resolved actual native hard-wait or selection scope is admitted;
    readiness does not imply title identification or general game coverage.
    Caller verifies the independently admitted production build and resource policy.
    """
    events = profile.get("events")
    _check(events == SIGLUS_NATIVE_EVENTS or events == SIGLUS_SEMANTIC_EVENTS)
    _check(type(enable_group) is bool and type(enable_mwnd) is bool and type(defer_ready) is bool and type(timeout) is int and
           (75 <= timeout <= 150 if defer_ready else 30 <= timeout <= 90))
    session = SiglusSemanticPort if events == SIGLUS_SEMANTIC_EVENTS else SiglusAuthoredPort
    godot, project, game, header = _prepared_authored_port(godot, profile, game, port_tree, project,
                                                           SIGLUS_AUTHORED_ADAPTER)
    args = (f"--game-dir={game.as_posix()}",) + (("--owned-startup-75s",) if defer_ready else ())
    if enable_group:
        args += ("--owned-group-v1",)
    if enable_mwnd:
        args += ("--owned-mwnd-v1",)
    return start_owned_port(godot, project, SCRIPT, FLAG, args, header, PREFIX,
                            {}, partial(_state, enable_group=enable_group, enable_mwnd=enable_mwnd), session_factory=partial(session, closed_refusals=_REFUSALS, settlement_incomplete_close=True),
                            action_limit=OWNED_CONTINUATION_ACTIONS, timeout=timeout, progress=progress, verify_saves=_verify_saves,
                            defer_ready=defer_ready)
