"""Bounded, owned Godot child sessions for the local semantic explorer."""
from contextlib import contextmanager
from dataclasses import dataclass
from functools import partial
from io import BytesIO
import json
import os
from pathlib import Path
from queue import Empty, Queue
import re
import stat
import subprocess
import tempfile
from threading import Thread
import uuid

from compare import Refused, _json

PROJECT = Path(__file__).resolve().parents[2]
_BASE_ENV = frozenset({"PATH", "PATHEXT", "SYSTEMROOT", "SYSTEMDRIVE", "WINDIR", "COMSPEC", "LANG", "LC_ALL"})
_ISOLATED = ("HOME", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "XDG_CONFIG_HOME",
             "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "TEMP", "TMP", "TMPDIR")


def _isolated_env(directory):
    env = {k: v for k, v in os.environ.items() if k.upper() in _BASE_ENV}
    for key in _ISOLATED:
        folder = Path(directory) / key
        folder.mkdir()
        env[key] = str(folder)
    return env


def _read_bounded_records(proc, output, prefix, bad, *, line_limit, max_lines, max_records,
                          foreign_prefixes=()):
    """Only frame bytes and EOF here; individual wires still validate receipts."""
    marked = 0
    try:
        for _ in range(max_lines):
            line = proc.stdout.readline(line_limit + 1)
            if not line:
                output.put(None)
                return
            if (len(line) > line_limit or not line.endswith(b"\n")
                    or b"SCRIPT ERROR:" in line or b"Parse Error:" in line):
                break
            if line.startswith(prefix):
                marked += 1
                if marked > max_records:
                    break
                output.put(line[len(prefix):])
            elif line.startswith(foreign_prefixes):
                break
    except (OSError, ValueError):
        pass
    output.put(bad)


@dataclass(frozen=True)
class TitleChannel:
    prefix: bytes
    script: str
    flag: str
    codes: dict[str, bytes]
    scenes: tuple[str, ...]
    timed: bool
    trace_scene_ready: bool = False
    closed_refusals: dict[str, frozenset[str]] | None = None
    successor_catalog: bool = False


_CHANNEL_FAMILIES = (b"ENTIS_TITLE_CHANNEL_", b"HY_TITLE_CHANNEL_", b"HY_POINTER_CHANNEL_", b"ENTIS_INPUT_CHANNEL_")
TIMEOUT = 8
_CHANNEL_BAD_PIPE = object()

HY_PREFIX = b"HY_TITLE_CHANNEL_V1 "
HY_CODES = {"start": b"S", "free_play": b"F"}
HY_STATES = ("story_wait", "song_select")
HY_AUTHORED_ADAPTER = "hy_port_title"
HY_POINTER_ADAPTER = "hy_port_pointer"
HY_LOCAL_CHOICE_ADAPTER = "hy_port_local_choice"
HY_LOCAL_CHOICE_EVENTS = {
    "hy.local_ready": {"fields": {"scene": "str", "selection": "str", "site": "str"}},
    "action.accepted": {"fields": {"name": "str"}},
}
_HY_POINTER_CODES = {**HY_CODES, "back": b"B", "next": b"N", "exit": b"E"}
_HY_ALBUM_CODES = {"album": b"G", "album_page_one": b"1", "album_page_two": b"2", "album_exit": b"Q"}
_HY_POINTER_EVENTS = {
    "scene.ready": {"fields": {"scene": "str", "selection": "str"}},
    "action.accepted": {"fields": {"name": "str"}},
}
HY_POINTER_REFUSALS = {
    "offer": frozenset({"port_boot", "port_offer", "port_game_close"}),
    "action": frozenset({"port_dispatch", "port_settlement", "port_game_close"}),
    "closed": frozenset({"port_close", "port_game_close"}),
}
_HY_POINTER_SAVE_NAMES = frozenset({"SRAuthoredRead-v1.dat", "SRSys.sav"})
_HY_AUTHORED = TitleChannel(
    HY_PREFIX, "tools/runtime_compare/drivers/hy_title_channel.gd", "--hy-title-channel-v1",
    HY_CODES, HY_STATES, False)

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
_ENTIS_NAMED_MODAL_EVENTS = {
    **_ENTIS_INPUT_EVENTS, "scene.ready": {"fields": {"scene": "str", "modal_depth": "int", "modal_kind": "str"}},
}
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
    successor_catalog=True)


class TitlePortFailure(Refused):
    """Opt-in closed child refusal or a bounded transport failure."""


class TitlePort:
    def __init__(self, proc, channel, nonce, header, accepts, *, timeout=TIMEOUT):
        self.proc, self.channel, self.nonce, self.header, self.accepts = proc, channel, nonce, header, accepts
        self.timeout = timeout
        self.sent = False
        self.scene = "title"
        self.successor_catalog = None
        self.output = Queue()
        self.reader = Thread(target=self._read_pipe, daemon=True)
        self.reader.start()

    def read_offer(self):
        offer = self._record("offer", {"enabled"})
        self.enabled = offer["enabled"]
        if (type(self.enabled) is not list or len(self.enabled) > len(self.channel.codes)
                or any(type(name) is not str or name not in self.channel.codes for name in self.enabled)):
            raise Refused("explore_enabled")
        self.actions = {name: partial(self._action, name) for name in self.channel.codes}

    def _read_pipe(self):
        _read_bounded_records(self.proc, self.output, self.channel.prefix, _CHANNEL_BAD_PIPE,
                              line_limit=2048, max_lines=48, max_records=2,
                              foreign_prefixes=_CHANNEL_FAMILIES)

    def _next(self):
        try:
            return self.output.get(timeout=self.timeout)
        except Empty as exc:
            if self.channel.closed_refusals is not None:
                raise TitlePortFailure("channel_timeout") from exc
            raise Refused("explore_action_receipt") from exc

    def _record(self, kind, fields):
        raw = self._next()
        if type(raw) is not bytes:
            raise Refused("explore_action_receipt")
        row = _json(raw)
        refusals = self.channel.closed_refusals
        if (refusals is not None and type(row) is dict and set(row) == {"kind", "nonce", "reason"}
                and row["kind"] == "refused" and row["nonce"] == self.nonce
                and type(row["reason"]) is str and row["reason"] in refusals.get(kind, ())):
            # An advertised failure is only evidence after one complete
            # terminal record, pipe EOF and the expected owned child exit.
            self._wait_closed(2)
            raise TitlePortFailure(row["reason"])
        if type(row) is not dict or row.get("kind") != kind or row.get("nonce") != self.nonce:
            raise Refused("explore_action_receipt")
        expected = fields | {"kind", "nonce"}
        if kind == "action" and self.channel.successor_catalog and "successor_catalog" in row:
            catalog = row["successor_catalog"]
            if type(catalog) is not str or catalog not in ENTIS_SUCCESSOR_CATALOG_STATES:
                raise Refused("explore_action_receipt")
            expected.add("successor_catalog")
        if set(row) != expected:
            raise Refused("explore_action_receipt")
        return row

    def observe(self):
        terminal = self.scene != "title"
        # A parked child may wait while the reference starts. EOF, unexpected
        # channel output, or exit invalidates the old offer; no request is sent.
        if not terminal and (self.sent or self.proc.poll() is not None or not self.output.empty()):
            raise Refused("explore_view")
        return {"state": scene_state(self.scene), "enabled": [] if terminal else self.enabled,
                "terminal": terminal}

    def _finish(self, code, kind, fields):
        if self.sent:
            raise Refused("explore_action_receipt")
        self.sent = True
        pipe = self.proc.stdin
        request = self.nonce.encode("ascii") + b":" + code
        if pipe.write(request) != len(request):
            raise Refused("explore_action_receipt")
        pipe.close()  # the child requires exactly one whole request and EOF
        row = self._record(kind, fields)
        self._wait_closed(0)
        return row

    def _wait_closed(self, code):
        try:
            # Do not report an unsealed action or refusal as observed.
            if self._next() is not None or self.proc.wait(timeout=self.timeout) != code:
                raise Refused("explore_action_receipt")
        except (Refused, subprocess.TimeoutExpired) as exc:
            if self.channel.closed_refusals is not None:
                raise TitlePortFailure("port_child_exit_unverified") from exc
            if isinstance(exc, Refused):
                raise
            raise Refused("explore_action_receipt") from exc

    def close(self):
        if not self.sent:
            self._finish(b"X", "closed", set())

    @contextmanager
    def _action(self, name):
        fields = {"accepted", "scene", "after_us"} if self.channel.timed else {"accepted", "scene"}
        row = self._finish(self.channel.codes[name], "action", fields)
        if row["accepted"] != name:
            raise Refused("explore_action_receipt")
        # Hy's two same-callback witnesses do not establish elapsed time.
        relative = row.get("after_us", 0)
        if row["scene"] not in self.channel.scenes or type(relative) is not int or not 0 <= relative <= 5_000_000:
            raise Refused("explore_settlement")
        self.scene = row["scene"]
        self.successor_catalog = row.get("successor_catalog")
        if self.accepts is not None:
            self.accepts.append(name)
        yield _stream(self.header, accepted_action(name), scene_state(self.scene, relative), {"end": True})



@contextmanager
def start_title_port(godot, channel, header, args, accepts=None, *, project=PROJECT, timeout=TIMEOUT,
                     progress=lambda _: None):
    """One trusted diagnostic child; profile/trace data cannot choose argv."""
    nonce = uuid.uuid4().hex
    progress("port_temp")
    temporary = tempfile.TemporaryDirectory(prefix="urgal-title-channel-")
    try:
        env = _isolated_env(temporary.name)
        if channel.trace_scene_ready:
            trace_dir = Path(temporary.name) / "trace"
            trace_dir.mkdir()
            env.update(URGAL_RUNTIME_TRACE_DIR=trace_dir.as_posix(),
                       URGAL_RUNTIME_TRACE_BUILD=header["fingerprint"],
                       URGAL_RUNTIME_TRACE_EVENTS="scene.ready")
        progress("port_spawn")
        proc = subprocess.Popen(
            [str(godot), "--headless", "--audio-driver", "Dummy", "--path", str(project), "--script",
             "res://" + channel.script, "--", channel.flag, nonce, *args],
            cwd=project, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env)
        port = None
        try:
            progress("port_offer")
            port = TitlePort(proc, channel, nonce, header, accepts, timeout=timeout)
            port.read_offer()
            progress("port_offer_ready")
            yield port
            progress("port_close")
            port.close()
        finally:
            try:
                if proc.poll() is None:
                    proc.kill()
                try:
                    proc.wait(timeout=TIMEOUT)
                except subprocess.TimeoutExpired as exc:
                    raise Refused("explore_action_receipt") from exc
                if port is not None:
                    port.reader.join(timeout=TIMEOUT)
                proc.stdin.close()
                proc.stdout.close()
            except Exception:
                progress("port_process_cleanup")
                raise
    finally:
        try:
            temporary.cleanup()
        except Exception:
            progress("port_temp_cleanup")
            raise


def start_hy_authored_title_port(godot, profile, game, *, port_tree, project=PROJECT,
                                 progress=lambda _: None):
    """Right factory for an already verified staged, unpatched Hy installation.

    The caller verifies the staged bytes and exact imported project tree; this
    adapter owns the actual Godot boot, gesture, settled CPU receipt and exit.
    The tree label binds that caller's verification to the separate Hy profile.
    """
    return _start_authored_title_port(godot, profile, game, port_tree, project, progress,
                                      _HY_AUTHORED, HY_AUTHORED_ADAPTER)


def _hy_pointer_state(state, *, rhythm_entry=False, album_entry=False):
    if type(state) is not dict:
        raise Refused("explore_settlement")
    scene = state.get("scene")
    if scene in ("title", "story_wait") and state.keys() == {"scene"}:
        selection = "none"
    elif ((scene == "song_select" or rhythm_entry and scene == "rhythm_ready")
          and state.keys() == {"scene", "selection"}
          and type(state["selection"]) is str and re.fullmatch(r"SR(?:0[1-9]|1[0-9]|20)", state["selection"])):
        selection = state["selection"]
    elif album_entry and scene == "album" and state.keys() == {"scene", "selection"} and state["selection"] in (
            "page_1", "page_2"):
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


def _verify_hy_pointer_saves(root):
    from owned_explorer_pipe import _save_scope_entry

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
    with os.scandir(directory) as files:
        for entry in files:
            if (entry.name not in _HY_POINTER_SAVE_NAMES
                    or _save_scope_entry(Path(entry.path), stat.S_ISREG).st_nlink != 1):
                raise Refused("owned_save_scope")


_HY_START_PHASES = (
    "opening_media", "panel_transition", "script_timer", "stage_transition", "text_reveal",
    "wait_arrive", "wait_depart", "wait_prepare",
)
_HY_START_OFFSETS = ("dispatch_us", "first_avg_cpu_us", "first_non_title_cpu_us", "max_callback_gap_us")


def _hy_owned_timing(value, prior, action, state, enabled, media):
    """A strict optional semantic extension; not a new trace or media event."""
    from owned_explorer_pipe import _acceptance_sample, _check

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
    from owned_explorer_pipe import _acceptance_sample, _check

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
    from owned_explorer_pipe import _check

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


def _hy_natural_window(value, prior, action, state, enabled, media):
    from owned_explorer_pipe import _check
    from compare_hy_first_l_frames import TraceError, validate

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
    _check(value.keys() == {"status", "receipt", "trace"} and value["status"] == "observed"
           and selected == "SR01")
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
    return value


def _hy_natural_port_type():
    from owned_explorer_pipe import _BAD, _check, OwnedPort
    from time import perf_counter_ns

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
                    queue.put((perf_counter_ns(), value))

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

    return NaturalPort


def start_hy_authored_pointer_port(godot, profile, game, *, port_tree, project=PROJECT,
                                   progress=lambda _: None, diagnostic=False, acceptance_timing=False, dialogue_timing=False,
                                   extended_continuation=False, rhythm_entry=False, rhythm_window=False,
                                   album_entry=False, natural_window=False):
    """Opt-in multi-action right factory, with a scoped and incomplete Hy catalog."""
    from owned_explorer_pipe import (EXTENDED_OWNED_CONTINUATION_ACTIONS, OWNED_CONTINUATION_ACTIONS,
                                     OwnedActionWindow, OwnedPort, start_owned_port)

    godot, project, game, header = _prepared_authored_port(godot, profile, game, port_tree, project,
                                                           HY_POINTER_ADAPTER)
    # Do not interpret unsampled media as absent or semantic zeroes as timing.
    if profile.get("events") != _HY_POINTER_EVENTS:
        raise Refused("explore_state")
    if (type(dialogue_timing) is not bool or dialogue_timing and (not diagnostic or acceptance_timing)
            or type(extended_continuation) is not bool or extended_continuation and not dialogue_timing
            or type(rhythm_entry) is not bool
            or rhythm_entry and (not diagnostic or acceptance_timing or dialogue_timing or extended_continuation)
            or type(rhythm_window) is not bool or rhythm_window and not rhythm_entry
            or type(natural_window) is not bool or natural_window and (not rhythm_entry or rhythm_window)
            or type(album_entry) is not bool
            or album_entry and (not diagnostic or acceptance_timing or dialogue_timing or rhythm_entry)):
        raise Refused("explore_state")
    state_validator = partial(_hy_pointer_state, rhythm_entry=rhythm_entry, album_entry=album_entry)
    flag = ("--hy-pointer-album-diagnostic-v1" if album_entry else
            "--hy-pointer-rhythm-natural-diagnostic-v1" if natural_window else
            "--hy-pointer-rhythm-window-diagnostic-v1" if rhythm_window else
            "--hy-pointer-rhythm-diagnostic-v1" if rhythm_entry else
            "--hy-pointer-dialogue-diagnostic-v1" if dialogue_timing else
            "--hy-pointer-diagnostic-v1" if diagnostic else "--hy-pointer-channel-v1")
    validator = _hy_dialogue_timing if dialogue_timing else _hy_owned_timing if acceptance_timing else None
    port_class = _hy_natural_port_type() if natural_window else OwnedPort
    options = {"session_factory": partial(port_class, closed_refusals=HY_POINTER_REFUSALS,
                                          **({"acceptance_validator": validator} if validator else {}))} if diagnostic else {}
    codes = {**_HY_POINTER_CODES, "advance": b"A"} if diagnostic and not acceptance_timing else _HY_POINTER_CODES
    if rhythm_entry:
        codes = {**codes, "play": b"P"}
    if album_entry:
        codes = {**codes, **_HY_ALBUM_CODES}
    if rhythm_window:
        options["action_window"] = OwnedActionWindow("play", _HY_PLAY_WINDOW_RECEIVE_SECONDS, _hy_rhythm_window)
    if natural_window:
        options["action_window"] = OwnedActionWindow("play", _HY_PLAY_WINDOW_RECEIVE_SECONDS, _hy_natural_window)
    return start_owned_port(godot, project, _HY_AUTHORED.script, flag, (str(game),),
                            header, b"HY_POINTER_CHANNEL_V1 ", codes, state_validator,
                            timeout=65, action_limit=(EXTENDED_OWNED_CONTINUATION_ACTIONS if extended_continuation
                                                      else OWNED_CONTINUATION_ACTIONS), progress=progress,
                            verify_saves=_verify_hy_pointer_saves, acceptance_timing=acceptance_timing or dialogue_timing, **options)


def start_hy_local_choice_port(godot, profile, game, *, port_tree, project=PROJECT, progress=lambda _: None):
    """Bounded local offers on a verified staged Hy game; never a parity profile.

    Trusted code must choose this factory and verify the game/tree. The child
    publishes a process-local namespace, not a reference-matchable site ID.
    The recorded semantic path expects scene.ready and does not use this lane.
    """
    from owned_explorer_pipe import OWNED_CONTINUATION_ACTIONS, OwnedPort, start_owned_port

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
    row = _entis_input_state({k: state[k] for k in ("scene", "modal_depth")})
    kind = state["modal_kind"]
    if type(kind) is not str or kind not in (("none",) if state["scene"] == "title" else ("config", "load")):
        raise Refused("explore_settlement")
    row["fields"]["modal_kind"] = kind
    return row


ENTIS_STORY_FRONTIER_REASONS = frozenset({
    "poll_not_observed", "platform_filter_missing", "receiver_unbound", "window_filter_unbound", "filter_window_mismatch",
    "input_buffered", "idle_owner_changed", "no_keyboard_mapping",
    "keyboard_mapping_unsupported", "keyboard_mapping_ambiguous",
})


def _entis_catalog_reason(value, state, enabled):
    from owned_explorer_pipe import _check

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


def start_entis_authored_input_port(godot, profile, game, *, port_tree, project=PROJECT,
                                    progress=lambda _: None, acceptance_timing=False, story_successor=False,
                                    extended_continuation=False, named_modal=False):
    """Opt-in owned Entis semantic session, not the title-only pinned probe."""
    from owned_explorer_pipe import (EXTENDED_OWNED_CONTINUATION_ACTIONS, OWNED_CONTINUATION_ACTIONS,
                                     start_owned_port)

    if type(named_modal) is not bool or named_modal and (story_successor or acceptance_timing or extended_continuation):
        raise Refused("explore_state")
    adapter = ENTIS_NAMED_MODAL_ADAPTER if named_modal else ENTIS_INPUT_ADAPTER
    godot, project, game, header = _prepared_authored_port(godot, profile, game, port_tree, project, adapter)
    if (profile.get("events") != (_ENTIS_NAMED_MODAL_EVENTS if named_modal else _ENTIS_INPUT_EVENTS)
            or type(story_successor) is not bool or (story_successor and acceptance_timing)
            or type(extended_continuation) is not bool or (extended_continuation and not story_successor)):
        raise Refused("explore_state")
    extras = ("--owned-named-modal",) if named_modal else ("--owned-story-successor",) if story_successor else ()
    args = (str(game), *extras)
    codes = {**_ENTIS_INPUT_CODES, "new_game": b"N", "advance": b"A"} if story_successor else _ENTIS_INPUT_CODES
    parse = (_entis_named_modal_state if named_modal else
             partial(_entis_input_state, story_successor=True) if story_successor else _entis_input_state)
    return start_owned_port(godot, project, "tools/runtime_compare/drivers/entis_input_channel.gd",
                            "--entis-input-channel-v1", args, header, b"ENTIS_INPUT_CHANNEL_V1 ",
                            codes, parse, timeout=65,
                            action_limit=(EXTENDED_OWNED_CONTINUATION_ACTIONS if extended_continuation
                                          else OWNED_CONTINUATION_ACTIONS), progress=progress, acceptance_timing=acceptance_timing,
                            **({"catalog_reason_validator": _entis_catalog_reason} if story_successor else {}))


def _entis_story_config_state(state):
    if type(state) is dict and state.get("scene") == "story_config":
        _entis_input_state({**state, "scene": "front_modal"}, story_successor=True)
    else:
        _entis_input_state(state, story_successor=True)
    return {"event": "entis.story_menu_ready", "t_us": 0, "fields": state}


def start_entis_story_config_port(godot, profile, game, *, port_tree, project=PROJECT):
    """Only the observed Entis Story Config control/modal; no full catalog."""
    from owned_explorer_pipe import OWNED_CONTINUATION_ACTIONS, start_owned_port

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
    from owned_explorer_pipe import _check

    _check(type(row) is dict and row.keys() == {"scene", "modal_depth", "bgm_step"})
    step = row["bgm_step"]
    _check(type(step) is int and -1 <= step <= (256 if row["scene"] == "story_config" else -1))
    return _entis_story_config_state({k: row[k] for k in ("scene", "modal_depth")})


def start_entis_story_bgm_port(godot, profile, game, *, port_tree, project=PROJECT):
    """Code-bound verified setting effect; no claims about other controls."""
    from owned_explorer_pipe import OWNED_CONTINUATION_ACTIONS, OwnedPort, _check, start_owned_port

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
    from owned_explorer_pipe import OWNED_CONTINUATION_ACTIONS, OwnedPort, _check, start_owned_port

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


def _start_authored_title_port(godot, profile, game, port_tree, project, progress, channel, adapter):
    godot, project, game, header = _prepared_authored_port(godot, profile, game, port_tree, project, adapter)
    return start_title_port(godot, channel, header, (str(game),), project=project, timeout=65, progress=progress)


def _prepared_authored_port(godot, profile, game, port_tree, project, adapter):
    identity = {"adapter": adapter, "fingerprint": port_tree}
    if (type(port_tree) is not str or re.fullmatch(r"[0-9a-f]{40}", port_tree) is None
            or profile.get("right") != identity):
        raise Refused("unsupported_fingerprint")
    game = Path(game).resolve(strict=True)
    project = Path(project).resolve(strict=True)
    godot = Path(godot).resolve(strict=True)
    if not game.is_dir() or not (project / "project.godot").is_file() or not godot.is_file():
        raise Refused("adapter_unavailable")
    return godot, project, game, {"schema": 1, **identity, "status": "ready"}


def scene_state(scene, t_us=0):
    return {"event": "scene.ready", "t_us": t_us, "fields": {"scene": scene}}


def accepted_action(name):
    return {"event": "action.accepted", "t_us": 0, "fields": {"name": name}}


def _stream(*rows):
    return BytesIO(b"".join(json.dumps(row, separators=(",", ":")).encode("ascii") + b"\n" for row in rows))
