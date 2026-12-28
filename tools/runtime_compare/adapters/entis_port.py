"""Entis-only owned Godot profiles and their typed semantic observation adapters."""
from functools import partial
import re

from compare import Refused
from owned_explorer_pipe import (
    PROJECT, EXTENDED_OWNED_CONTINUATION_ACTIONS, OWNED_CONTINUATION_ACTIONS,
    OwnedPort, _check, _prepared_authored_port, start_owned_port,
)
from title_channel import TitleChannel, _start_authored_title_port


ENTIS_AUTHORED_ADAPTER = "entis_port_title"
ENTIS_INPUT_ADAPTER = "entis_port_input"
ENTIS_LOCAL_CHOICE_ADAPTER = "entis_port_local_choices"
ENTIS_LOCAL_CHOICE_EVENTS = {
    "entis.local_ready": {"fields": {"scene": "str", "modal_depth": "int", "site": "str"}},
    "action.accepted": {"fields": {"name": "str"}},
}
_ENTIS_INPUT_CODES = {"config": b"C", "continue": b"L", "cancel_request": b"K"}
_ENTIS_INPUT_EVENTS = {
    "scene.ready": {"fields": {"scene": "str", "modal_depth": "int"}},
    "action.accepted": {"fields": {"name": "str"}},
}
ENTIS_SUCCESSOR_CATALOG_STATES = frozenset({"observed", "unverified"})
ENTIS_NAMED_MODAL_ADAPTER = "entis_port_named_modal"
ENTIS_STORY_CONFIG_ADAPTER = "entis_port_story_config"
ENTIS_STORY_CONFIG_EVENTS = {
    "entis.story_menu_ready": {"fields": {"scene": "str", "modal_depth": "int"}},
    "action.accepted": {"fields": {"name": "str"}},
}
_ENTIS_NAMED_MODAL_RECORDING_EVENTS = {
    **_ENTIS_INPUT_EVENTS, "scene.ready": {"fields": {"scene": "str", "modal_depth": "int", "modal_kind": "str"}},
}
_ENTIS_NAMED_MODAL_EVENTS = {
    **_ENTIS_NAMED_MODAL_RECORDING_EVENTS,
    "entis.command": {"fields": {"id_sha256": "str", "full_id_sha256": "str",
                                  "notification": "int", "parameter": "int"}},
}

_ENTIS_NAMED_PATH_EVENTS = {
    **_ENTIS_NAMED_MODAL_EVENTS,
    "entis.command": {"fields": {**_ENTIS_NAMED_MODAL_EVENTS["entis.command"]["fields"],
                                  "control_sha256": "str"}},
}


def entis_modal_button_name(name):
    return type(name) is str and re.fullmatch(r"b\.[0-9a-f]{62}", name) is not None


def entis_modal_command_event(row, action, *, path_identity=False):
    fields = {"id_sha256", "full_id_sha256", "notification", "parameter"}
    if path_identity:
        fields.add("control_sha256")
    _check(entis_modal_button_name(action) and type(row) is dict and row.keys() == fields)
    digests = ("id_sha256", "full_id_sha256", "control_sha256") if path_identity else ("id_sha256", "full_id_sha256")
    identity = "control_sha256" if path_identity else "id_sha256"
    _check(all(type(row[key]) is str and re.fullmatch(r"[0-9a-f]{64}", row[key]) is not None
               for key in digests)
           and action == "b." + row[identity][:62]
           and all(type(row[key]) is int and -(2**31) <= row[key] < 2**31
                   for key in ("notification", "parameter")))
    return {"event": "entis.command", "t_us": 0, "fields": dict(row)}


class EntisNamedModalPort(OwnedPort):
    """Current independently discovered Entis modal command identities."""
    MAX_RECORD_BYTES = 8192

    def __init__(self, *args, path_identity=False, **kwargs):
        super().__init__(*args, **kwargs)
        self.path_identity = path_identity

    def _admit_codes(self, state, enabled):
        _check(type(enabled) is list and len(enabled) <= 96
               and all(type(name) is str for name in enabled) and enabled == sorted(set(enabled)))
        scene = state["fields"]["scene"]
        if scene == "title":
            _check(set(enabled) <= {"config", "continue", "new_game"})
        elif scene == "story_wait":
            _check(set(enabled) <= {"advance"})
        else:
            _check(scene == "front_modal" and all(name == "cancel_request" or entis_modal_button_name(name)
                                                   for name in enabled))
        return {name: f"@{i:02d}".encode("ascii") for i, name in enumerate(enabled)}

    def _media_fields(self, action):
        return {"post_action"} if entis_modal_button_name(action) else set()

    def _window(self, state, row, action, media):
        return (entis_modal_command_event(row["post_action"], action, path_identity=self.path_identity), state) \
            if entis_modal_button_name(action) else (state,)

_ENTIS_NAMED_GLYPH_EVENTS = {
    **_ENTIS_NAMED_MODAL_EVENTS,
    "entis.glyph_presence": {"fields": {"present": "bool"}},
    "entis.glyph_coverage": {"fields": {"status": "str"}},
}
# The original-led path profile independently adds glyph presence. The
# prior leaf/path-only and leaf-glyph recording schemas remain accepted.
_ENTIS_NAMED_PATH_GLYPH_EVENTS = {
    **_ENTIS_NAMED_GLYPH_EVENTS,
    "entis.command": _ENTIS_NAMED_PATH_EVENTS["entis.command"],
}
ENTIS_GLYPH_DOMAINS = {"entis.glyph_coverage": ("entis.glyph_presence",)}


def entis_glyph_rows(state, glyph=None):
    """Compare actual presence only, not text, raster equality or timing."""
    story = state["fields"]["scene"] == "story_wait"
    _check(glyph is None or (story and type(glyph) is str and
                             glyph in ("present", "absent", "unverified")))
    observed = not story or glyph in ("present", "absent")
    rows = ()
    if story and observed:
        rows = ({"event": "entis.glyph_presence", "t_us": 0,
                 "fields": {"present": glyph == "present"}},)
    return (*rows, {"event": "entis.glyph_coverage", "t_us": 0,
                    "fields": {"status": "observed" if observed else "unverified"}})

_ENTIS_REFUSALS = {
    "offer": frozenset({"port_codec_not_loaded", "port_game_boot_unverified", "port_title_wait_unverified",
                        "port_title_poll_unverified", "port_title_return_unverified", "port_title_owner_unverified",
                        "port_title_targets_unavailable", "port_title_projection_unverified",
                        "port_game_close_unverified"}),
    "action": frozenset({"port_request_unverified", "port_action_unverified", "port_consume_arm_unverified",
                         "port_consume_not_observed", "port_consume_command_unverified",
                         "port_consume_context_unverified", "port_consume_output_unverified",
                         "port_consume_duplicate", "port_ready_unverified", "port_game_close_unverified"}),
    "closed": frozenset({"port_request_unverified", "port_game_close_unverified"}),
}
ENTIS_PORT_REFUSALS = frozenset().union(*_ENTIS_REFUSALS.values(), {"port_child_exit_unverified"})
_ENTIS_AUTHORED = TitleChannel(
    b"ENTIS_TITLE_CHANNEL_V1 ", "tools/runtime_compare/drivers/entis_config.gd",
    "--entis-authored-title-channel-v1", {"config": b"C", "continue": b"L"},
    ("config", "load"), False, trace_scene_ready=True, closed_refusals=_ENTIS_REFUSALS,
    successor_catalog=ENTIS_SUCCESSOR_CATALOG_STATES)


def start_entis_authored_title_port(godot, profile, game, *, port_tree, project=PROJECT,
                                    progress=lambda _: None):
    """Right factory for the independently pinned Entis fixture, never a native launcher."""
    return _start_authored_title_port(godot, profile, game, port_tree, project, progress,
                                      _ENTIS_AUTHORED, ENTIS_AUTHORED_ADAPTER)


def _entis_input_state(state, *, story_successor=False):
    if (type(state) is not dict or state.keys() != {"scene", "modal_depth"}
            or type(state["modal_depth"]) is not int):
        raise Refused("explore_settlement")
    scene, depth = state["scene"], state["modal_depth"]
    if not ((scene == "title" and depth == 0) or (scene == "front_modal" and 1 <= depth <= 64)
            or (story_successor and scene == "story_wait" and depth == 0)):
        raise Refused("explore_settlement")
    return {"event": "scene.ready", "t_us": 0, "fields": {"scene": scene, "modal_depth": depth}}


def _entis_named_modal_state(state):
    if type(state) is not dict or state.keys() != {"scene", "modal_depth", "modal_kind"}:
        raise Refused("explore_settlement")
    row = _entis_input_state({k: state[k] for k in ("scene", "modal_depth")}, story_successor=True)
    kind = state["modal_kind"]
    if type(kind) is not str or kind not in (("none",) if state["scene"] in ("title", "story_wait") else ("config", "load")):
        raise Refused("explore_settlement")
    row["fields"]["modal_kind"] = kind
    return row


ENTIS_STORY_FRONTIER_REASONS = frozenset({
    "poll_not_observed", "platform_filter_missing", "receiver_unbound", "window_filter_unbound", "filter_window_mismatch",
    "input_buffered", "idle_owner_changed", "no_keyboard_mapping",
    "keyboard_mapping_unsupported", "keyboard_mapping_ambiguous",
})


def _entis_catalog_reason(value, state, enabled):
    story = _entis_input_state({"scene": "story_wait", "modal_depth": 0}, story_successor=True)
    # This reason is not part of semantic state or proof of a complete catalog.
    _check(type(value) is str)
    if state != story:
        _check(value == "not_story_wait")
    elif enabled:
        _check(tuple(enabled) == ("advance",) and value == "advance_available")
    else:
        _check(value in ENTIS_STORY_FRONTIER_REASONS)
    return value


def _entis_named_glyph_state(row):
    _check(type(row) is dict and row.get("scene") in ("title", "front_modal", "story_wait"))
    glyph = row.get("glyph_presence")
    _check((row["scene"] == "story_wait") == ("glyph_presence" in row) and
           ("glyph_presence" not in row or type(glyph) is str))
    state = _entis_named_modal_state({k: v for k, v in row.items() if k != "glyph_presence"})
    entis_glyph_rows(state, glyph)
    return state


class _EntisNamedGlyphPort(EntisNamedModalPort):
    def _window(self, state, row, action, media):
        base = super()._window(state, row, action, media)
        if action is None:
            return base
        return (*entis_glyph_rows(state, row["state"].get("glyph_presence")), *base)


def start_entis_authored_input_port(godot, profile, game, *, port_tree, project=PROJECT,
                                    progress=lambda _: None, acceptance_timing=False, story_successor=False,
                                    extended_continuation=False, named_modal=False):
    """Opt-in owned Entis semantic session, not the title-only pinned probe."""
    if type(named_modal) is not bool or named_modal and (story_successor or acceptance_timing or extended_continuation):
        raise Refused("explore_state")
    adapter = ENTIS_NAMED_MODAL_ADAPTER if named_modal else ENTIS_INPUT_ADAPTER
    godot, project, game, header = _prepared_authored_port(godot, profile, game, port_tree, project, adapter)
    events = profile.get("events")
    glyph_domain = named_modal and events in (_ENTIS_NAMED_GLYPH_EVENTS, _ENTIS_NAMED_PATH_GLYPH_EVENTS)
    named_path = named_modal and events in (_ENTIS_NAMED_PATH_EVENTS, _ENTIS_NAMED_PATH_GLYPH_EVENTS)
    named_dynamic = glyph_domain or named_path or named_modal and events == _ENTIS_NAMED_MODAL_EVENTS
    expected_events = (_ENTIS_NAMED_PATH_GLYPH_EVENTS if glyph_domain and named_path
                       else _ENTIS_NAMED_GLYPH_EVENTS if glyph_domain
                       else _ENTIS_NAMED_PATH_EVENTS if named_path
                       else _ENTIS_NAMED_MODAL_EVENTS if named_dynamic
                       else _ENTIS_NAMED_MODAL_RECORDING_EVENTS) if named_modal else _ENTIS_INPUT_EVENTS
    if (profile.get("events") != expected_events
            or type(story_successor) is not bool or (story_successor and acceptance_timing)
            or type(extended_continuation) is not bool or (extended_continuation and not story_successor)):
        raise Refused("explore_state")
    extras = (("--owned-named-modal", "--owned-dynamic-modal") +
              (("--glyph-presence",) if glyph_domain else ()) +
              (("--full-button-identity",) if named_path else ())) if named_dynamic else (
              ("--owned-named-modal",) if named_modal else ("--owned-story-successor",) if story_successor else ())
    args = (str(game), *extras)
    codes = {} if named_dynamic else {**_ENTIS_INPUT_CODES, "new_game": b"N", "advance": b"A"} if story_successor or named_modal else _ENTIS_INPUT_CODES
    parse = (_entis_named_glyph_state if glyph_domain else _entis_named_modal_state if named_modal else
             partial(_entis_input_state, story_successor=True) if story_successor else _entis_input_state)
    return start_owned_port(godot, project, "tools/runtime_compare/drivers/entis_input_channel.gd",
                            "--entis-input-channel-v1", args, header, b"ENTIS_INPUT_CHANNEL_V1 ",
                            codes, parse, timeout=65,
                            action_limit=(EXTENDED_OWNED_CONTINUATION_ACTIONS if extended_continuation
                                          else OWNED_CONTINUATION_ACTIONS), progress=progress, acceptance_timing=acceptance_timing,
                            **({"catalog_reason_validator": _entis_catalog_reason} if story_successor else
                               {"session_factory": partial(_EntisNamedGlyphPort if glyph_domain else EntisNamedModalPort,
                                                            settlement_incomplete_close=True, path_identity=named_path)}
                               if named_dynamic else {}))


def _entis_story_config_state(state):
    if type(state) is dict and state.get("scene") == "story_config":
        _entis_input_state({**state, "scene": "front_modal"}, story_successor=True)
    else:
        _entis_input_state(state, story_successor=True)
    return {"event": "entis.story_menu_ready", "t_us": 0, "fields": state}


def start_entis_story_config_port(godot, profile, game, *, port_tree, project=PROJECT):
    """Only the observed Entis Story Config control/modal; no full catalog."""
    if profile.get("events") != ENTIS_STORY_CONFIG_EVENTS:
        raise Refused("explore_state")
    godot, project, game, header = _prepared_authored_port(godot, profile, game, port_tree, project,
                                                           ENTIS_STORY_CONFIG_ADAPTER)
    codes = {**_ENTIS_INPUT_CODES, "new_game": b"N", "advance": b"A", "story_config": b"M"}
    return start_owned_port(godot, project, "tools/runtime_compare/drivers/entis_input_channel.gd",
                            "--entis-input-channel-v1", (str(game), "--owned-story-config"), header,
                            b"ENTIS_INPUT_CHANNEL_V1 ", codes, _entis_story_config_state,
                            timeout=65, action_limit=OWNED_CONTINUATION_ACTIONS)


ENTIS_STORY_BGM_ADAPTER = "entis_port_story_bgm"
ENTIS_STORY_BGM_EVENTS = {
    **ENTIS_STORY_CONFIG_EVENTS, "entis.bgm_applied": {"fields": {"step": "int"}},
}
_ENTIS_BGM_CODES = {"bgm_lower": b"D", "bgm_raise": b"U"}


def _entis_bgm_state(row):
    _check(type(row) is dict and row.keys() == {"scene", "modal_depth", "bgm_step"})
    step = row["bgm_step"]
    _check(type(step) is int and -1 <= step <= (256 if row["scene"] == "story_config" else -1))
    return _entis_story_config_state({k: row[k] for k in ("scene", "modal_depth")})


def start_entis_story_bgm_port(godot, profile, game, *, port_tree, project=PROJECT):
    """Code-bound verified setting effect; no claims about other controls."""
    if profile.get("events") != ENTIS_STORY_BGM_EVENTS:
        raise Refused("explore_state")
    godot, project, game, header = _prepared_authored_port(godot, profile, game, port_tree, project,
                                                           ENTIS_STORY_BGM_ADAPTER)
    codes = {**_ENTIS_INPUT_CODES, "new_game": b"N", "advance": b"A", "story_config": b"M", **_ENTIS_BGM_CODES}

    class BgmPort(OwnedPort):
        def _window(self, state, row, action, media):
            step = row["state"]["bgm_step"]
            if any(name in _ENTIS_BGM_CODES for name in row["enabled"]):
                _check(step >= 0 and state["fields"]["scene"] == "story_config")
            if action in _ENTIS_BGM_CODES:
                _check(step >= 0 and state["fields"]["scene"] == "story_config")
                return ({"event": "entis.bgm_applied", "t_us": 0, "fields": {"step": step}}, state)
            return (state,)

    return start_owned_port(godot, project, "tools/runtime_compare/drivers/entis_input_channel.gd",
                            "--entis-input-channel-v1", (str(game), "--owned-story-bgm"), header,
                            b"ENTIS_INPUT_CHANNEL_V1 ", codes, _entis_bgm_state, timeout=65,
                            action_limit=OWNED_CONTINUATION_ACTIONS, session_factory=BgmPort)


def _entis_local_choice_state(state):
    if type(state) is not dict or state.keys() != {"scene", "modal_depth", "site"} or type(state["site"]) is not str:
        raise Refused("explore_settlement")
    scene, site = state["scene"], state["site"]
    if scene in ("choice_menu", "choice_unverified", "choice_branch"):
        valid = (bool(re.fullmatch(r"ec_[0-9a-f]{24}_(?:0[1-9]|1[0-6])", site))
                 if scene == "choice_menu" else site == "none")
        least = 0 if scene == "choice_branch" else 1
        if not valid or type(state["modal_depth"]) is not int or not least <= state["modal_depth"] <= 64:
            raise Refused("explore_settlement")
    else:
        if site != "none":
            raise Refused("explore_settlement")
        _entis_input_state({"scene": scene, "modal_depth": state["modal_depth"]}, story_successor=True)
    return {"event": "entis.local_ready", "t_us": 0, "fields": dict(state)}


def start_entis_local_choice_port(godot, profile, game, *, port_tree, project=PROJECT, progress=lambda _: None):
    """Bounded owned Entis menu occurrences, never a cross-side identity."""
    if profile.get("events") != ENTIS_LOCAL_CHOICE_EVENTS:
        raise Refused("explore_state")
    godot, project, game, header = _prepared_authored_port(godot, profile, game, port_tree, project,
                                                           ENTIS_LOCAL_CHOICE_ADAPTER)
    choices = {f"select_{i}": key.to_bytes(1, "big") for i, key in enumerate(b"0123456789abcdef")}
    codes = {**_ENTIS_INPUT_CODES, "new_game": b"N", "advance": b"A", **choices}

    class LocalChoicePort(OwnedPort):
        def _ready_reply(self, action=None):
            super()._ready_reply(action)
            scene = self.state["fields"]["scene"]
            if scene in ("choice_unverified", "choice_branch"):
                _check(not self.enabled)
            self._bind_local_choices(choices, scene == "choice_menu")

    return start_owned_port(godot, project, "tools/runtime_compare/drivers/entis_input_channel.gd",
                            "--entis-input-channel-v1", (str(game), "--owned-local-choices"), header,
                            b"ENTIS_INPUT_CHANNEL_V1 ", codes, _entis_local_choice_state,
                            timeout=65, action_limit=OWNED_CONTINUATION_ACTIONS, progress=progress,
                            session_factory=LocalChoicePort)
