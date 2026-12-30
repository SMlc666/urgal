"""Hy-only owned Godot profiles and their typed semantic observation adapters."""
from functools import partial
import os
from pathlib import Path
import re
import stat
import time

from compare import Refused, _json
from owned_explorer_pipe import (
    PROJECT, EXTENDED_OWNED_CONTINUATION_ACTIONS, OWNED_CONTINUATION_ACTIONS,
    OwnedActionWindow, OwnedPort, _BAD, _IncompleteMedia, _acceptance_sample, _check, _prepared_authored_port,
    _read_bounded_records, _save_scope_entry, start_owned_port,
)
from title_channel import TitleChannel, _start_authored_title_port
from hy_motion_wire import MOTION_EVENTS, rows as motion_rows, paint_rows as motion_paint_rows, natural_rows


HY_PREFIX = b"HY_TITLE_CHANNEL_V1 "
HY_CODES = {"start": b"S", "free_play": b"F"}
HY_STATES = ("story_wait", "song_select")
HY_AUTHORED_ADAPTER = "hy_port_title"
HY_POINTER_ADAPTER = "hy_port_pointer"
HY_CONTROL_IDENTITY_ADAPTER = "hy_port_control_identity"
# This set is only a bounded diagnostic for unverified right observations.
# It never grants a natural row or changes the comparator's event schema.
HY_PORT_NATURAL_OUTCOMES = frozenset({
    "owner_unverified", "automatic_performance", "renderer_unavailable", "owner_changed",
    "multiple_before_submit", "signal_unverified", "paint_unverified", "no_natural_miss",
    "clock_stalled", "paint_unclosed", "deadline", "unclassified", "observed",
    "no_pending_manual_timeout", "manual_timeout_state_changed", "manual_timeout_due_unobserved",
    "manual_timeout_crossing_unsettled", "manual_timeout_beyond_window", "manual_timeout_clock_short",
})
HY_PORT_MOTION_OUTCOMES = frozenset({"admission_refused", "observer_unavailable", "window_unobserved",
                                      "closed_unqualified", "closed_observed", "unclassified"})
HY_LOCAL_CHOICE_ADAPTER = "hy_port_local_choice"
HY_LOCAL_CHOICE_EVENTS = {
    "hy.local_ready": {"fields": {"scene": "str", "selection": "str", "site": "str"}},
    "action.accepted": {"fields": {"name": "str"}},
}
_HY_POINTER_CODES = {**HY_CODES, "back": b"B", "next": b"N", "exit": b"E"}
_HY_ALBUM_CODES = {"album": b"G", "album_page_one": b"1", "album_page_two": b"2", "album_exit": b"Q"}
_HY_SYSTEM_CODES = {"config": b"C", "load": b"L", "bgm_raise": b"U", "bgm_lower": b"D",
                    "config_exit": b"V", "load_exit": b"Z"}
_HY_POINTER_EVENTS = {
    "scene.ready": {"fields": {"scene": "str", "selection": "str"}},
    "action.accepted": {"fields": {"name": "str"}},
}
_HY_CONTROL_DRAG_EVENTS = {**_HY_POINTER_EVENTS,
    "hy.control.drag": {"fields": {"name": "str", "before": "int", "down": "int",
                               "move": "int", "maximum": "int", "inverse": "bool"}},
    "hy.config.value": {"fields": {"name": "str", "phase": "str", "value": "str",
                                 "maximum": "str", "inverse": "str"}},
}
# These are the nine independently evidenced readback identities, not
# executable actions. Never use this schema to select a DFM field or click.
_HY_CONFIG_TRACK_FIELDS = tuple("tconfigmenu." + field for field in (
    "askipslider", "bgmvslider", "keyvslider", "mainvslider", "mesboxslider",
    "rearvslider", "sevslider", "speedslider", "voicevslider"))
_HY_CONTROL_VALUE_COMPARE = {
    "aligned_payload_keys": {"hy.config.value": ("phase", "name")},
    "unverified_payload_fields": {"hy.config.value": ("value", "maximum", "inverse")},
}
_HY_ACTION_EVENTS = {**_HY_POINTER_EVENTS,
    "hy.audio.bgm_slot": {"fields": {"phase": "str", "source": "str"}},
    "hy.audio.started": {"fields": {"channel": "str", "source": "str", "phase": "str"}},
    "hy.frame.cpu": {"fields": {"width": "int", "height": "int", "sha256": "str"}},
    "hy.transition.cpu": {"fields": {"kind": "str", "active": "bool"}},
    "hy.transition.motion": {"fields": {"kind": "str"}},
    "hy.text.projected": {"fields": {"occurrence": "int", "visible": "int", "total": "int"}},
}
_HY_AUDIO_START_EVENTS = {**_HY_POINTER_EVENTS, "hy.audio.started": _HY_ACTION_EVENTS["hy.audio.started"],
                          "hy.audio.coverage": {"fields": {"status": "str"}}}
_HY_CONTROL_DRAG_AUDIO_EVENTS = {**_HY_CONTROL_DRAG_EVENTS, **_HY_AUDIO_START_EVENTS}
_HY_AUDIO_COVERAGE_COMPARE = {"optional_event_domains": {"hy.audio.coverage": ("hy.audio.started",)},
                              "ordered_event_domains": ("hy.audio.coverage",)}


# Role playback success is not source identity. The second domain remains
# explicitly unknown whenever a role starts; no original source ID is read.
_HY_AUDIO_ROLE_EVENTS = {
    "hy.audio.role_started": {"fields": {"channel": "str", "phase": "str"}},
    "hy.audio.role_coverage": {"fields": {"status": "str"}},
    "hy.audio.role_identity": {"fields": {"channel": "str", "phase": "str", "source": "str"}},
    "hy.audio.role_identity_coverage": {"fields": {"status": "str"}},
}
_HY_AUDIO_ROLE_COMPARE = {
    "optional_event_domains": {
        **_HY_AUDIO_COVERAGE_COMPARE["optional_event_domains"],
        "hy.audio.role_coverage": ("hy.audio.role_started",),
        "hy.audio.role_identity_coverage": ("hy.audio.role_identity",),
    },
    "ordered_event_domains": (*_HY_AUDIO_COVERAGE_COMPARE["ordered_event_domains"], "hy.audio.role_coverage"),
}


# Current menu slot playback is independent of START or role identity.
# Non-menu prior states are explicitly out of scope, never stopped tracks.
HY_BGM_CURRENT_SCENES = frozenset({"title", "album", "song_select", "config", "load", "ranking"})
HY_BGM_CURRENT_NONMENU = frozenset({"story_wait", "choice_wait", "rhythm_ready"})
_HY_BGM_CURRENT_EVENTS = {
    "hy.audio.bgm_current": {"fields": {"state": "str"}},
    "hy.audio.bgm_current_coverage": {"fields": {"status": "str"}},
}
_HY_BGM_CURRENT_DOMAIN = {"hy.audio.bgm_current_coverage": ("hy.audio.bgm_current",)}


def raw_control_events(control_drag=False, audio_starts=False, logical_motion=False, audio_roles=False, audio_bgm_current=False):
    # One raw identity profile with independently selected evidence domains.
    _check(type(audio_roles) is bool and type(audio_bgm_current) is bool
           and (not (audio_roles or audio_bgm_current) or audio_starts))
    events = (_HY_CONTROL_DRAG_AUDIO_EVENTS if control_drag and audio_starts else
              _HY_AUDIO_START_EVENTS if audio_starts else _HY_CONTROL_DRAG_EVENTS if control_drag else _HY_POINTER_EVENTS)
    if audio_roles:
        events = {**events, **_HY_AUDIO_ROLE_EVENTS}
    if audio_bgm_current:
        events = {**events, **_HY_BGM_CURRENT_EVENTS}
    return {**events, **MOTION_EVENTS} if logical_motion else events

HY_POINTER_REFUSALS = {
    "offer": frozenset({"port_boot", "port_offer", "port_game_close"}),
    "action": frozenset({"port_dispatch", "port_settlement", "port_game_close"}),
    "closed": frozenset({"port_close", "port_game_close"}),
}
_HY_POINTER_SAVE_NAMES = frozenset({"SRAuthoredRead-v1.dat", "SRSys.sav"})
_HY_AUTHORED = TitleChannel(
    HY_PREFIX, "tools/runtime_compare/drivers/hy_title_channel.gd", "--hy-title-channel-v1",
    HY_CODES, HY_STATES, False)


def start_hy_authored_title_port(godot, profile, game, *, port_tree, project=PROJECT,
                                 progress=lambda _: None):
    """Right factory for an already verified staged, unpatched Hy installation.

    The caller verifies the staged bytes and exact imported project tree; this
    adapter owns the actual Godot boot, gesture, settled CPU receipt and exit.
    The tree label binds that caller's verification to the separate Hy profile.
    """
    return _start_authored_title_port(godot, profile, game, port_tree, project, progress,
                                      _HY_AUTHORED, HY_AUTHORED_ADAPTER)


def _ranking_selection(selection):
    """Typed common Ranking checkpoint: API difficulty, page, opening count."""
    match = re.fullmatch(r"rank_([0-2])_page_(0|[1-9][0-9]?)_of_(0|[1-9][0-9]?)", selection) \
        if type(selection) is str else None
    if match is None:
        return False
    _, page, count = map(int, match.groups())
    return count <= 26 and (page == 0 if count == 0 else page < count)


def _hy_pointer_state(state, *, rhythm_entry=False, album_entry=False, control_identity=False):
    if type(state) is not dict:
        raise Refused("explore_settlement")
    scene = state.get("scene")
    if scene in ("title", "story_wait") and state.keys() == {"scene"}:
        selection = "none"
    elif ((scene == "song_select" or rhythm_entry and scene == "rhythm_ready")
          and state.keys() == {"scene", "selection"}
          and type(state["selection"]) is str and re.fullmatch(r"SR(?:0[1-9]|1[0-9]|20)", state["selection"])):
        selection = state["selection"]
    elif album_entry and rhythm_entry and scene in ("config", "load") and state.keys() == {"scene"}:
        selection = "none"
    elif album_entry and scene == "album" and state.keys() == {"scene", "selection"} and state["selection"] in (
            "page_1", "page_2"):
        selection = state["selection"]
    elif control_identity and scene == "ranking" and state.keys() == {"scene", "selection"} \
            and _ranking_selection(state["selection"]):
        selection = state["selection"]
    else:
        raise Refused("explore_settlement")
    return {"event": "scene.ready", "t_us": 0, "fields": {"scene": scene, "selection": selection}}


def _hy_local_choice_state(state):
    if type(state) is not dict or type(state.get("site")) is not str:
        raise Refused("explore_settlement")
    site = state["site"]
    if state.get("scene") == "choice_wait":
        if state.keys() != {"scene", "site"} or not re.fullmatch(r"hc_[0-9a-f]{24}_(?:0[1-9]|1[0-6])", site):
            raise Refused("explore_settlement")
        fields = {"scene": "choice_wait", "selection": "none"}
    else:
        if site != "none":
            raise Refused("explore_settlement")
        fields = _hy_pointer_state({key: value for key, value in state.items() if key != "site"})["fields"]
    return {"event": "hy.local_ready", "t_us": 0, "fields": {**fields, "site": site}}


def _verify_hy_pointer_saves(root, *, system_menus=False):
    # One fresh installation owns this limited window. Ordinary read or
    # system progress may be written; neither game content nor bytes from
    # the temporary save files are read or included in the result.
    with os.scandir(root) as installations:
        only = next(installations, None)
        if (only is None or re.fullmatch(r"symphonic_rain-[0-9a-f]{32}", only.name) is None
                or next(installations, None) is not None):
            raise Refused("owned_save_scope")
    directory = Path(only.path)
    _save_scope_entry(directory, stat.S_ISDIR)
    allowed = _HY_POINTER_SAVE_NAMES | ({"SRConfig.json", "SR.ini"} if system_menus else set())
    with os.scandir(directory) as files:
        for entry in files:
            if (entry.name not in allowed
                    or _save_scope_entry(Path(entry.path), stat.S_ISREG).st_nlink != 1):
                raise Refused("owned_save_scope")


_HY_START_PHASES = (
    "opening_media", "panel_transition", "script_timer", "stage_transition", "text_reveal",
    "wait_arrive", "wait_depart", "wait_prepare",
)
_HY_START_OFFSETS = ("dispatch_us", "first_avg_cpu_us", "first_non_title_cpu_us", "max_callback_gap_us")


def _hy_owned_timing(value, prior, action, state, enabled, media):
    """A strict optional semantic extension; not a new trace or media event."""
    _check(type(value) is dict)
    if "start_phases" not in value:
        return _acceptance_sample(value)
    sample = _acceptance_sample({k: v for k, v in value.items() if k != "start_phases"})
    _check(sample["status"] == "observed" and action == "start"
           and prior == _hy_pointer_state({"scene": "title"})
           and state == _hy_pointer_state({"scene": "story_wait"})
           and not enabled and not media)
    phases = value["start_phases"]
    _check(type(phases) is dict)
    if phases == {"status": "unobserved"}:
        return value
    _check(phases.keys() == {"status", *_HY_START_OFFSETS, "preparation", "same_phase_wall_us",
                             "skipped_process_pairs", "unattributed_wall_us"}
           and phases["status"] == "observed")
    total = sample["duration_us"]
    bounded = lambda n: type(n) is int and 0 <= n <= total
    walls = phases["same_phase_wall_us"]
    _check(type(walls) is dict and walls.keys() == set(_HY_START_PHASES)
           and all(bounded(v) for v in walls.values())
           and bounded(phases["unattributed_wall_us"])
           and sum(walls.values()) + phases["unattributed_wall_us"] == total
           and all(bounded(phases[k]) for k in _HY_START_OFFSETS)
           and phases["first_non_title_cpu_us"] <= phases["first_avg_cpu_us"]
           and type(phases["skipped_process_pairs"]) is int
           and 0 <= phases["skipped_process_pairs"] <= 1_000_000)
    prep = phases["preparation"]
    _check(prep is None or (type(prep) is dict and prep.keys() == {"begin_us", "end_us"}
                           and bounded(prep["begin_us"]) and bounded(prep["end_us"])
                           and prep["begin_us"] <= prep["end_us"]))
    return value


def _hy_dialogue_timing(value, prior, action, state, enabled, media):
    """Separate mouse-down to AVG text-state CPU boundaries, not title release."""
    _check(type(value) is dict)
    if action != "advance":
        _check(value == {"status": "unobserved"})
        return value
    _check(prior == _hy_pointer_state({"scene": "story_wait"})
           and state == _hy_pointer_state({"scene": "story_wait"})
           and set(enabled) <= {"advance"} and not media)
    if value == {"status": "unobserved"}:
        return value
    sample = _acceptance_sample({k: v for k, v in value.items() if k != "dialogue_phases"})
    phases = value.get("dialogue_phases")
    _check(sample["status"] == "observed" and type(phases) is dict)
    if phases == {"status": "unobserved"}:
        return value
    keys = ("consume_us", "emit_us", "first_text_state_cpu_us")
    _check(phases.keys() in ({"status", *keys}, {"status", *keys, "detail"}) and phases["status"] == "observed"
           and all(type(phases[k]) is int for k in keys)
           and 0 <= phases[keys[0]] <= phases[keys[1]] <= phases[keys[2]] <= sample["duration_us"])
    if "detail" in phases:
        detail = phases["detail"]
        _check(type(detail) is dict)
        if detail != {"status": "unobserved"}:
            exact = {"authored_text_us", "compose_us", "dispatch_return_us", "logical_first_us",
                     "reveal_delay_units", "texture_update_call_us", "voice_calls", "voice_streams", "voice_us"}
            _check(detail.keys() in ({"status", *exact}, {"status", *exact, "pre_text_wait"}) and detail["status"] == "observed"
                   and all(type(detail[k]) is int and detail[k] >= 0 for k in exact))
            consume, emit, first = (phases[k] for k in keys)
            _check(consume <= detail["authored_text_us"] <= emit
                   and detail["authored_text_us"] <= detail["logical_first_us"] <= first
                   and consume <= detail["dispatch_return_us"] <= sample["duration_us"]
                   and detail["compose_us"] + detail["texture_update_call_us"] <= first - detail["logical_first_us"]
                   and detail["voice_us"] <= detail["authored_text_us"] - consume
                   and detail["voice_streams"] <= detail["voice_calls"] <= 32
                   and (detail["voice_calls"] > 0 or detail["voice_us"] == 0)
                   and detail["reveal_delay_units"] <= 30000)
            if "pre_text_wait" in detail:
                waits = detail["pre_text_wait"]
                _check(type(waits) is dict)
                if waits != {"status": "unobserved"}:
                    times = {"panel_transition_us", "script_timer_us", "stage_transition_us", "unattributed_us"}
                    extra = {"max_callback_gap_us", "skipped_pairs"}
                    span = detail["authored_text_us"] - consume
                    _check(waits.keys() == {"status", *times, *extra} and waits["status"] == "observed"
                           and all(type(waits[k]) is int and waits[k] >= 0 for k in times | extra)
                           and sum(waits[k] for k in times) == span
                           and waits["max_callback_gap_us"] <= span and waits["skipped_pairs"] <= 1_000_000)
    return value


_HY_RHYTHM_WINDOW_REFUSALS = frozenset({
    "rhythm_unverified", "invalid_window", "owner_changed", "glyph_source_unavailable", "no_manual_note",
    "chart_budget", "note_overlap", "progress_budget", "clock_regressed", "clock_stalled",
    "candidate_stale", "input_unverified", "projection_budget", "note_projection_unobserved",
    "candidate_window_elapsed", "wall_budget", "key_or_paint_unverified",
    "post_hit_owner_changed", "post_hit_paint_gap", "post_hit_competing_input",
    "post_hit_competing_commit", "post_hit_miss_interference", "post_hit_clock_unobserved",
})
_HY_RHYTHM_WINDOW_FIELDS = {
    "note_motion": {"bounced", "stationary"},
    "treble": {"animated", "animated_prefix", "unchanged_samples"},
    "upper_art": {"matched_samples", "different_samples"},
    "software_mix": {"nonquiet", "quiet_prefix"},
    "key_voice": {"started"},
}
_HY_PLAY_WINDOW_RECEIVE_SECONDS = 65 + 18  # Existing 55s settle + 10s margin, plus the bounded child window.


def _hy_rhythm_window(value, prior, action, state, enabled, media):
    _check(type(value) is dict and action == "play" and not enabled and not media)
    fields = prior.get("fields") if type(prior) is dict else None
    _check(type(fields) is dict and fields.keys() == {"scene", "selection"})
    selected = fields["selection"]
    _check(prior == _hy_pointer_state({"scene": "song_select", "selection": selected})
           and state == _hy_pointer_state({"scene": "rhythm_ready", "selection": selected}, rhythm_entry=True))
    if value.get("status") == "not_run":
        _check(value.keys() == {"status", "reason"} and type(value["reason"]) is str
               and value["reason"] in _HY_RHYTHM_WINDOW_REFUSALS)
    else:
        _check(value.keys() == {"status", *_HY_RHYTHM_WINDOW_FIELDS} and value["status"] == "observed"
               and all(type(value[k]) is str and (value[k] in vocab or value[k] == "unverified")
                       for k, vocab in _HY_RHYTHM_WINDOW_FIELDS.items()))
    return value


_HY_NATURAL_WINDOW_REFUSALS = frozenset({
    "rhythm_unverified", "fixture", "chart", "render", "playback", "owner_changed",
    "clock_regressed", "competing_input", "pre_timeout", "timeout_unverified", "timeout_unobserved",
})


_HY_PORT_OPTICS_UNMATCHED = frozenset({"outside_aperture", "partially_clipped", "other_row_overlap",
                                      "target_unverified", "clef_overlap_unverified", "crop_unmatched"})


def _hy_natural_window(value, prior, action, state, enabled, media):
    from compare_hy_first_l_frames import TraceError, bounded_natural_optics, validate

    _check(type(value) is dict and action == "play" and not enabled and not media)
    fields = prior.get("fields") if type(prior) is dict else None
    _check(type(fields) is dict and fields.keys() == {"scene", "selection"})
    selected = fields["selection"]
    _check(prior == _hy_pointer_state({"scene": "song_select", "selection": selected})
           and state == _hy_pointer_state({"scene": "rhythm_ready", "selection": selected}, rhythm_entry=True))
    if value.get("status") == "not_run":
        _check(value.keys() == {"status", "reason"} and type(value["reason"]) is str
               and value["reason"] in _HY_NATURAL_WINDOW_REFUSALS)
        return value
    _check(value.keys() in ({"status", "receipt", "trace"}, {"status", "receipt", "trace", "optics"})
           and value["status"] == "observed" and selected == "SR01")
    receipt, trace = value["receipt"], value["trace"]
    _check(type(receipt) is dict and receipt.keys() == {"trigger", "tier", "score_before", "score_after", "motion"}
           and receipt["trigger"] == "timeout" and receipt["motion"] == "unresolved"
           and all(type(receipt[k]) is int and 0 <= receipt[k] <= upper
                   for k, upper in (("tier", 3), ("score_before", 999999999), ("score_after", 999999999))))
    if trace is not None:
        _check(type(trace) is dict and type(trace.get("records")) is list and len(trace["records"]) <= 83)
        try:
            source, frames, anchors, score, _ = validate(
                {k: v for k, v in trace.items() if k != "records"}, trace["records"])
        except TraceError:
            _check(False)
        _check(source == "godot" and bool(frames) and set(anchors) == {"judgment", "window_end"}
               and anchors["judgment"] < anchors["window_end"]
               and score == receipt["score_after"] - receipt["score_before"])
        if "optics" in value:
            judged = anchors["judgment"]
            before = [(t, dy) for t, dy in frames if t < judged]
            after = [(t, dy) for t, dy in frames if t >= judged]
            _check(bounded_natural_optics(value["optics"], before, after, _HY_PORT_OPTICS_UNMATCHED) is not None)
    elif "optics" in value:
        _check(False)
    return value


class NaturalPort(OwnedPort):
    # Only this admitted natural mode has a bounded scalar trace and
    # two lifecycle markers. Timestamp pipe arrival, not queue consumption,
    # on the same high-resolution host counter as RetainedNatural; never
    # a child-supplied or the coarse Windows 3.12 monotonic clock.
    MAX_RECORD_BYTES = 16 * 1024

    def __init__(self, *args, **kwargs):
        self._natural_host_window = []
        super().__init__(*args, **kwargs)

    def _read_pipe(self):
        queue = self.records

        class Arrivals:
            @staticmethod
            def put(value):
                queue.put((time.perf_counter_ns(), value))

        _read_bounded_records(self.proc, Arrivals(), self.prefix, _BAD,
                              line_limit=self.MAX_RECORD_BYTES, max_lines=66,
                              max_records=self.action_limit + 4)

    def _next(self):
        while True:
            stamp, raw = super()._next()
            row = _json(raw) if type(raw) is bytes else None
            if type(row) is not dict or row.get("kind") != "rhythm_natural_window":
                return raw
            markers = self._natural_host_window
            _check(self._reply_deadline is not None and self.history[-1:] == ["play"]
                   and row.keys() == {"kind", "nonce", "step", "phase"}
                   and row.get("nonce") == self.nonce and type(row.get("step")) is int
                   and row["step"] == len(self.history) and len(markers) < 2
                   and row["phase"] == ("open" if not markers else "closed")
                   and (not markers or stamp > markers[-1]))
            markers.append(stamp)

    def _ready_reply(self, action=None):
        super()._ready_reply(action)
        if action == "play":
            _check(len(self._natural_host_window) in (0, 2)
                   and (self._action_window_value.get("trace") is None
                        or len(self._natural_host_window) == 2))

    @property
    def closed_natural_host_window(self):
        _check(self._action_window_sealed and self._action_window_value is not None)
        return tuple(self._natural_host_window) if self._action_window_value.get("trace") is not None else None

def _hy_action_event_rows(state, packet):
    if packet == {"status": "incomplete"}:
        raise _IncompleteMedia("adapter_unavailable")
    _check(type(packet) is dict and packet.keys() == {"status", "events", "settled_us"}
           and packet["status"] == "observed" and type(packet["events"]) is list
           and 3 <= len(packet["events"]) <= 96 and type(packet["settled_us"]) is int
           and 0 < packet["settled_us"] <= 60_000_000)
    rows, end = packet["events"], packet["settled_us"]
    prior, frame_count, slots, last_text, transitions, motion = 0, 0, [], None, {}, set()
    for row in rows:
        _check(type(row) is dict and row.keys() == {"event", "fields", "t_us"} and type(row["event"]) is str
               and row["event"] in _HY_ACTION_EVENTS.keys() - _HY_POINTER_EVENTS.keys()
               and type(row["t_us"]) is int and prior <= row["t_us"] <= end
               and type(row["fields"]) is dict)
        name, fields, prior = row["event"], row["fields"], row["t_us"]
        schema = _HY_ACTION_EVENTS[name]["fields"]
        types = {"int": int, "str": str, "bool": bool}
        _check(fields.keys() == schema.keys() and all(type(fields[k]) is types[v] for k, v in schema.items()))
        if name.startswith("hy.audio."):
            bgm_id = bool(re.fullmatch(r"track(?:[0-9]{2}|1[0-9]{2}|2[0-4][0-9]|25[0-5])|song_sr(?:0[1-9]|1[0-9]|20)", fields["source"]))
            _check(fields["phase"] in ("before", "after") and (fields["phase"] != "before" or prior == 0))
            if name == "hy.audio.bgm_slot":
                _check(bgm_id or fields["source"] == "none")
                slots.append(fields["phase"])
            else:
                _check((fields["channel"] == "bgm" and bgm_id) or (fields["channel"] == "ui_se"
                       and re.fullmatch(r"sysse[a-z0-9_]{1,19}", fields["source"])))
        elif name == "hy.frame.cpu":
            _check((fields["width"], fields["height"]) == (640, 480)
                   and re.fullmatch(r"[0-9a-f]{64}", fields["sha256"]))
            frame_count += 1
        elif name == "hy.transition.cpu":
            kind = fields["kind"]
            _check(kind in ("page", "stage", "title_entry", "title_return", "performance_wait")
                   and transitions.get(kind, False) is not fields["active"])
            transitions[kind] = fields["active"]
            motion.discard(kind)
        elif name == "hy.transition.motion":
            kind = fields["kind"]
            _check(transitions.get(kind) is True and kind not in motion)
            motion.add(kind)
        else:
            occurrence, visible, total = fields["occurrence"], fields["visible"], fields["total"]
            _check(1 <= occurrence <= 96 and 0 <= visible <= total <= 65536 and total > 0)
            _check((last_text is None and occurrence == 1) or (last_text is not None and (
                (occurrence == last_text[0] and total == last_text[2] and visible > last_text[1])
                or (occurrence == last_text[0] + 1 and last_text[1] == last_text[2]))))
            last_text = occurrence, visible, total
    _check(slots == ["before", "after"] and rows[0]["event"] == rows[-1]["event"] == "hy.audio.bgm_slot"
           and frame_count == 1 and (last_text is None or last_text[1] == last_text[2]))
    return (*rows, {**state, "t_us": end})


def hy_audio_start_rows(rows):
    """Same bounded untimed media domain for both independently closed owners."""
    _check(type(rows) is list and len(rows) <= 96)
    projected, after = [], False
    for fields in rows:
        _check(type(fields) is dict and fields.keys() == {"channel", "source", "phase"}
               and all(type(v) is str for v in fields.values()) and fields["phase"] in ("before", "after")
               and (not after or fields["phase"] == "after"))
        after = fields["phase"] == "after"
        _check((fields["channel"] == "ui_se" and re.fullmatch(r"sysse[a-z0-9_]{1,19}", fields["source"]))
               or (fields["channel"] == "bgm" and re.fullmatch(r"track(?:[0-9]{2}|1[0-9]{2}|2[0-4][0-9]|25[0-5])", fields["source"])))
        projected.append({"event": "hy.audio.started", "fields": fields, "t_us": 0})
    return tuple(projected)



def _bgm_current_rows(packet, scene):
    _check(type(packet) is dict and type(scene) is str and scene in HY_BGM_CURRENT_SCENES | HY_BGM_CURRENT_NONMENU)
    if scene in HY_BGM_CURRENT_NONMENU:
        _check(packet == {"status": "not_applicable"})
        state = "not_applicable"
    elif packet == {"status": "unverified"}:
        state = None
    else:
        _check(packet.keys() == {"status", "playing"} and packet["status"] == "observed"
               and type(packet["playing"]) is bool)
        state = "playing" if packet["playing"] else "stopped"
    rows = () if state is None else ({"event": "hy.audio.bgm_current", "fields": {"state": state}, "t_us": 0},)
    return (*rows, {"event": "hy.audio.bgm_current_coverage", "fields": {
        "status": "unverified" if state is None else "observed"}, "t_us": 0})


def hy_audio_window_rows(packet, audio_roles=False, audio_bgm_current=False, bgm_scene=None):
    # The producer must distinguish a closed semantic episode with unknown
    # audio from a malformed or unclosed episode. No START may accompany an
    # unknown domain; silence is only an observed empty sequence.
    if packet == {"status": "incomplete"}:
        raise _IncompleteMedia("explore_media_coverage")
    _check(type(packet) is dict and type(audio_roles) is bool and type(audio_bgm_current) is bool)
    bgm = ()
    if audio_bgm_current:
        _check("bgm_current" in packet)
        bgm = _bgm_current_rows(packet["bgm_current"], bgm_scene)
        packet = {key: value for key, value in packet.items() if key != "bgm_current"}
    roles = None
    if audio_roles:
        _check("roles" in packet)
        roles = packet["roles"]
        packet = {key: value for key, value in packet.items() if key != "roles"}
    if packet == {"status": "unverified"}:
        rows, status = (), "unverified"
    else:
        _check(packet.keys() == {"status", "starts"} and packet["status"] == "observed")
        rows, status = hy_audio_start_rows(packet["starts"]), "observed"
    result = (*rows, {"event": "hy.audio.coverage", "fields": {"status": status}, "t_us": 0}, *bgm)
    if not audio_roles:
        return result
    _check(type(roles) is dict)
    if roles == {"status": "unverified"}:
        role_rows, role_status = (), "unverified"
    else:
        _check(roles.keys() == {"status", "starts"} and roles["status"] == "observed"
               and type(roles["starts"]) is list and len(rows) + len(roles["starts"]) <= 96)
        role_rows, after = [], False
        for fields in roles["starts"]:
            _check(type(fields) is dict and fields.keys() == {"channel", "phase"}
                   and fields["channel"] in ("voice", "se") and fields["phase"] in ("before", "after")
                   and (not after or fields["phase"] == "after"))
            after = fields["phase"] == "after"
            role_rows.append({"event": "hy.audio.role_started", "fields": fields, "t_us": 0})
        role_status = "observed"
    return (*result, *role_rows,
            {"event": "hy.audio.role_coverage", "fields": {"status": role_status}, "t_us": 0},
            {"event": "hy.audio.role_identity_coverage", "fields": {
                "status": "observed" if role_status == "observed" and not role_rows else "unverified"}, "t_us": 0})


class HyActionEventPort(OwnedPort):
    MAX_RECORD_BYTES = 32 * 1024

    def _media_fields(self, action):
        return {"post_action"} if action is not None else set()

    def _window(self, state, row, action, media):
        return _hy_action_event_rows(state, row["post_action"]) if action is not None else (state,)


def _control_drag_row(action, value):
    _check(type(value) is dict)
    if value == {"kind": "ordinary"}:
        return ()
    _check(value.keys() == {"kind", "before", "down", "move", "maximum", "inverse"}
           and value["kind"] == "drag" and type(value["maximum"]) is int
           and value["maximum"] in (100, 5000) and type(value["inverse"]) is bool
           and all(type(value[key]) is int and 0 <= value[key] <= value["maximum"]
                   for key in ("before", "down", "move")))
    return ({"event": "hy.control.drag", "t_us": 0,
             "fields": {"name": action, **{key: v for key, v in value.items() if key != "kind"}}},)


def _config_value_vector(value):
    """Validate each independent current field, never map a renamed alias."""
    _check(type(value) is list and len(value) <= 9)
    fields = {}
    for row in value:
        _check(type(row) is dict and row.keys() == {"name", "value", "maximum", "inverse"})
        name, actual, maximum, inverse = (row[key] for key in ("name", "value", "maximum", "inverse"))
        _check(type(name) is str and len(name) <= 64 and re.fullmatch(r"tconfigmenu\.[a-z][a-z0-9_]*", name)
               and name not in fields and type(maximum) is int and maximum in (100, 5000)
               and type(actual) is int and 0 <= actual <= maximum and type(inverse) is bool)
        fields[name] = (actual, maximum, inverse)
    _check(list(fields) == sorted(fields))
    return fields


def _config_value_rows(phase, value):
    _check(phase in ("before", "after"))
    fields = _config_value_vector(value)
    rows = []
    for name in _HY_CONFIG_TRACK_FIELDS:
        # Explicit unknown marker is consumed by the existing aligned
        # payload-coverage mechanism. It is not a default setting value.
        actual, maximum, inverse = ("unverified",) * 3
        if name in fields:
            v, m, i = fields[name]
            actual, maximum, inverse = str(v), str(m), "yes" if i else "no"
        rows.append({"event": "hy.config.value", "t_us": 0, "fields": {
            "phase": phase, "name": name, "value": actual, "maximum": maximum, "inverse": inverse}})
    return tuple(rows)


class HyControlIdentityPort(OwnedPort):
    """Current raw DFM field names, not a registry of global action opcodes."""
    MAX_RECORD_BYTES = 8192

    def __init__(self, *args, control_drag=False, audio_starts=False, logical_motion=False, audio_roles=False, audio_bgm_current=False, **kwargs):
        _check(all(type(v) is bool for v in (control_drag, audio_starts, logical_motion, audio_roles, audio_bgm_current))
               and (not (audio_roles or audio_bgm_current) or audio_starts))
        self.control_drag, self.audio_starts, self.logical_motion = control_drag, audio_starts, logical_motion
        self.audio_roles = audio_roles
        self.audio_bgm_current = audio_bgm_current
        self.MAX_RECORD_BYTES = 32 * 1024 if audio_starts else 16 * 1024 if logical_motion else type(self).MAX_RECORD_BYTES
        self._prior_scene = None
        self.natural_outcomes = {}
        self.motion_outcomes = {}
        super().__init__(*args, **kwargs)

    def _media_fields(self, action):
        return {"post_action"} if (self.control_drag or self.audio_starts or self.logical_motion) and action is not None else set()

    def _window(self, state, row, action, media):
        scene, prior = state["fields"]["scene"], self._prior_scene
        self._prior_scene = scene
        if not (self.control_drag or self.audio_starts or self.logical_motion) or action is None:
            return (state,)
        packet = row["post_action"]
        keys = ({"audio"} if self.audio_starts else set()) | ({"motion"} if self.logical_motion else set())
        if self.control_drag:
            keys |= {"gesture"} | ({"config_before"} if prior == "config" else set()) \
                                | ({"config_after"} if scene == "config" else set())
        _check(type(packet) is dict and packet.keys() == keys)
        before = _config_value_rows("before", packet["config_before"]) if "config_before" in keys else ()
        after = _config_value_rows("after", packet["config_after"]) if "config_after" in keys else ()
        gesture = _control_drag_row(action, packet["gesture"]) if self.control_drag else ()
        audio = hy_audio_window_rows(packet["audio"], self.audio_roles, self.audio_bgm_current, prior) if self.audio_starts else ()
        motion = ()
        if self.logical_motion:
            sample = packet["motion"]
            if scene == "rhythm_ready":
                _check(type(sample) is dict)
                if sample == {"status": "unverified"}:
                    outcome = "unclassified"  # Historical producer; still unknown.
                elif sample.get("status") == "unverified":
                    outcome = sample.get("reason")
                    _check(sample.keys() == {"status", "reason"} and type(outcome) is str
                           and outcome in HY_PORT_NATURAL_OUTCOMES - {"observed", "unclassified"})
                else:
                    _check(sample.keys() == {"status", "natural"} and sample["status"] == "observed"
                           and type(sample["natural"]) is dict)
                    outcome = "observed"
                motion = natural_rows(sample.get("natural"))
                # These are actual validated child windows (including fresh
                # replays), never distinct actions or comparison verdicts.
                self.natural_outcomes[outcome] = min(65535, self.natural_outcomes.get(outcome, 0) + 1)
            elif scene != "story_wait":
                _check(sample == {"status": "not_applicable"})
            else:
                _check(type(sample) is dict and sample.keys() in ({"status", "samples", "paint"},
                                                                  {"status", "samples", "paint", "delivery"})
                       and sample["status"] == "observed" and type(sample["samples"]) is dict)
                motion = (*motion_rows(sample["samples"]), *motion_paint_rows(sample["paint"]))
                reason = sample.get("delivery", "unclassified")
                _check(type(reason) is str and reason in HY_PORT_MOTION_OUTCOMES)
                if "delivery" in sample:
                    _check(reason != "unclassified" and (reason == "closed_observed") ==
                           (bool(sample["samples"]) or sample["paint"] != "unverified"))
                self.motion_outcomes[reason] = min(65535, self.motion_outcomes.get(reason, 0) + 1)
        return (*before, *gesture, *audio, *after, *motion, state)

    _FORMS = {"title": "ttitlemenu", "album": "talbummenu", "song_select": "tsongselectmenu",
              "config": "tconfigmenu", "load": "tsavemenu", "ranking": "tsongrankingmenu"}

    def _admit_codes(self, state, enabled):
        scene = state["fields"]["scene"]
        if scene == "story_wait":
            # The ordinary manual WAIT is a semantic action, not a DFM
            # component. No raw handler name or other verb is valid here.
            _check(state["fields"].get("selection") == "none" and type(enabled) is list
                   and enabled in ([], ["advance"]))
        else:
            form = self._FORMS.get(scene)
            _check(type(enabled) is list and len(enabled) <= 96
                   and all(type(name) is str and len(name) <= 64
                           and re.fullmatch(r"[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*", name)
                           and name.partition(".")[0] == form for name in enabled)
                   and enabled == sorted(set(enabled)))
        # The child independently has the same parked sorted candidates.
        # Only the nonce/step and bounded ordinal are input to it.
        return {name: f"@{i:02d}".encode("ascii") for i, name in enumerate(enabled)}


def start_hy_authored_control_identity_port(godot, profile, game, *, port_tree, dfm_source_sha,
                                           project=PROJECT, progress=lambda _: None, audio_starts=False, logical_motion=False, audio_roles=False, audio_bgm_current=False):
    """Raw DFM class.field actions in the ordinary mixed owned session.

    Trusted caller pins the precise executable providing the component tree;
    no action name, native pointer, or guessed alias selects that source.
    """
    _check(type(dfm_source_sha) is str and re.fullmatch(r"[0-9a-f]{64}", dfm_source_sha)
           and all(type(v) is bool for v in (audio_starts, logical_motion, audio_roles, audio_bgm_current))
           and (not (audio_roles or audio_bgm_current) or audio_starts))
    events = profile.get("events")
    control_drag = type(events) is dict and "hy.control.drag" in events
    _check(events == raw_control_events(control_drag, audio_starts, logical_motion, audio_roles, audio_bgm_current))
    godot, project, game, header = _prepared_authored_port(godot, profile, game, port_tree, project,
                                                           HY_CONTROL_IDENTITY_ADAPTER)
    return start_owned_port(godot, project, _HY_AUTHORED.script, "--hy-pointer-catalog-diagnostic-v1",
                            (str(game), "--owned-control-identities", dfm_source_sha)
                            + (("--owned-control-drag",) if control_drag else ())
                            + (("--owned-audio-starts",) if audio_starts else ())
                            + (("--owned-logical-motion",) if logical_motion else ())
                            + (("--owned-audio-roles",) if audio_roles else ())
                            + (("--owned-audio-bgm-current",) if audio_bgm_current else ()),
                            header, b"HY_POINTER_CHANNEL_V1 ", {},
                            partial(_hy_pointer_state, rhythm_entry=True, album_entry=True, control_identity=True),
                            session_factory=partial(HyControlIdentityPort, control_drag=control_drag, audio_starts=audio_starts, logical_motion=logical_motion, audio_roles=audio_roles, audio_bgm_current=audio_bgm_current,
                                                    closed_refusals=HY_POINTER_REFUSALS),
                            timeout=65, action_limit=OWNED_CONTINUATION_ACTIONS, progress=progress,
                            verify_saves=partial(_verify_hy_pointer_saves, system_menus=True))


def start_hy_authored_pointer_port(godot, profile, game, *, port_tree, project=PROJECT,
                                   progress=lambda _: None, diagnostic=False, acceptance_timing=False, dialogue_timing=False,
                                   extended_continuation=False, rhythm_entry=False, rhythm_window=False,
                                   album_entry=False, natural_window=False, action_events=False):
    """Opt-in multi-action right factory, with a scoped and incomplete Hy catalog."""
    godot, project, game, header = _prepared_authored_port(godot, profile, game, port_tree, project,
                                                           HY_POINTER_ADAPTER)
    # Do not interpret unsampled media as absent or semantic zeroes as timing.
    if type(action_events) is not bool or profile.get("events") != (_HY_ACTION_EVENTS if action_events else _HY_POINTER_EVENTS):
        raise Refused("explore_state")
    if (type(dialogue_timing) is not bool or dialogue_timing and (not diagnostic or acceptance_timing)
            or type(extended_continuation) is not bool or extended_continuation and not dialogue_timing
            or type(rhythm_entry) is not bool or type(album_entry) is not bool
            or (rhythm_entry or album_entry) and (not diagnostic or acceptance_timing or dialogue_timing)
            or type(rhythm_window) is not bool or rhythm_window and not rhythm_entry
            or type(natural_window) is not bool or natural_window and (not rhythm_entry or rhythm_window)
            or action_events and not (album_entry and rhythm_entry)
            or album_entry and (rhythm_window or natural_window)):
        raise Refused("explore_state")
    state_validator = partial(_hy_pointer_state, rhythm_entry=rhythm_entry, album_entry=album_entry)
    flag = ("--hy-pointer-catalog-diagnostic-v1" if album_entry and rhythm_entry else
            "--hy-pointer-album-diagnostic-v1" if album_entry else
            "--hy-pointer-rhythm-natural-diagnostic-v1" if natural_window else
            "--hy-pointer-rhythm-window-diagnostic-v1" if rhythm_window else
            "--hy-pointer-rhythm-diagnostic-v1" if rhythm_entry else
            "--hy-pointer-dialogue-diagnostic-v1" if dialogue_timing else
            "--hy-pointer-diagnostic-v1" if diagnostic else "--hy-pointer-channel-v1")
    validator = _hy_dialogue_timing if dialogue_timing else _hy_owned_timing if acceptance_timing else None
    port_class = NaturalPort if natural_window else HyActionEventPort if action_events else OwnedPort
    options = {"session_factory": partial(port_class, closed_refusals=HY_POINTER_REFUSALS,
                                          **({"acceptance_validator": validator} if validator else {}))} if diagnostic else {}
    codes = {**_HY_POINTER_CODES, "advance": b"A"} if diagnostic and not acceptance_timing else _HY_POINTER_CODES
    if rhythm_entry:
        codes = {**codes, "play": b"P"}
    if album_entry:
        codes = {**codes, **_HY_ALBUM_CODES}
    if album_entry and rhythm_entry:
        codes = {**codes, **_HY_SYSTEM_CODES}
    if rhythm_window:
        options["action_window"] = OwnedActionWindow("play", _HY_PLAY_WINDOW_RECEIVE_SECONDS, _hy_rhythm_window)
    if natural_window:
        options["action_window"] = OwnedActionWindow("play", _HY_PLAY_WINDOW_RECEIVE_SECONDS, _hy_natural_window)
    args = (str(game), "--owned-action-events") if action_events else (str(game),)
    return start_owned_port(godot, project, _HY_AUTHORED.script, flag, args,
                            header, b"HY_POINTER_CHANNEL_V1 ", codes, state_validator,
                            timeout=65, action_limit=(EXTENDED_OWNED_CONTINUATION_ACTIONS if extended_continuation
                                                      else OWNED_CONTINUATION_ACTIONS), progress=progress,
                            verify_saves=(partial(_verify_hy_pointer_saves, system_menus=True) if album_entry and rhythm_entry
                                          else _verify_hy_pointer_saves),
                            acceptance_timing=acceptance_timing or dialogue_timing, **options)


def start_hy_local_choice_port(godot, profile, game, *, port_tree, project=PROJECT, progress=lambda _: None):
    """Bounded local offers on a verified staged Hy game; never a parity profile.

    Trusted code must choose this factory and verify the game/tree. The child
    publishes a process-local namespace, not a reference-matchable site ID.
    The recorded semantic path expects scene.ready and does not use this lane.
    """
    if profile.get("events") != HY_LOCAL_CHOICE_EVENTS:
        raise Refused("explore_state")
    godot, project, game, header = _prepared_authored_port(godot, profile, game, port_tree, project,
                                                           HY_LOCAL_CHOICE_ADAPTER)
    choices = {f"choose_{i}": bytes([48 + i]) for i in range(4)}
    codes = {**_HY_POINTER_CODES, "advance": b"A", **choices}

    class LocalChoicePort(OwnedPort):
        def _ready_reply(self, action=None):
            super()._ready_reply(action)
            self._bind_local_choices(choices, self.state["fields"]["scene"] == "choice_wait")

    return start_owned_port(godot, project, _HY_AUTHORED.script, "--hy-pointer-local-choice-diagnostic-v1",
                            (str(game),), header, b"HY_POINTER_CHANNEL_V1 ", codes, _hy_local_choice_state,
                            timeout=65, action_limit=OWNED_CONTINUATION_ACTIONS, progress=progress,
                            verify_saves=_verify_hy_pointer_saves,
                            session_factory=partial(LocalChoicePort, closed_refusals=HY_POINTER_REFUSALS))
