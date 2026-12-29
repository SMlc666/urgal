"""Explore the live, independently projected Hy native action catalog."""
import argparse
from contextlib import contextmanager
from functools import partial
from io import BytesIO
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from time import monotonic, sleep

from capture_hy_inline import (TITLE_TIMEOUT, WAIT_TIMEOUT, NativeLaunchRefused, owned_hy_child,
                               verified_runtime, ColdReplayIni)
from capture_hy_rhythm_natural import RetainedNatural
from compare_hy_first_l_frames import (TraceError, analyze as analyze_canvas, bounded_natural_optics,
                                       compare as compare_canvas, validate as validate_canvas)
from compare_hy_rhythm_receipts import _trace as receipt_trace, compare_receipts
from compare import (
    EXPLORE_REASONS, MAX_EXPLORE_DEPTH, MAX_EXPLORE_EDGES, Refused, _discovery_view, _header, _read_action_trace, _state_key, explore,
    load_profile, accepted_action, leased_action, _stream,
)
from native.hy_sr_canvas import NATURAL_OPTICS_UNMATCHED
from native.hy_sr_dispatch import EXE_SHA256, FINGERPRINT
from native.hy_sr_rhythm import INSTALL_REFUSALS
from native.hy_sr_title_pointer import (PAIR, SUPPORTED_ACTIONS, ClosedOfferWaiter, TitleOfferChanged,
                                        TitleOfferHostDeadline, read_title_arm_audit, read_title_offer_audit,
                                        run_title_action, wait_closed_title_offer, wait_closed_title_selector)
from native.hy_sr_ui_pump import PROGRESS as PUMP_PROGRESS
from native.windows_game_input import PointerAttempt, foreground_owned_client, observe_owned_window, tap_owned_client
from run_hy_port_authored_smoke import ROOT, invoke, isolated_env
from frontier_hints import encode_hints, parse_hints
from adapters.hy_port import (HY_CONTROL_IDENTITY_ADAPTER, HY_POINTER_ADAPTER, HY_STATES, HY_PORT_NATURAL_OUTCOMES, HY_PORT_MOTION_OUTCOMES,
                              _HY_PORT_OPTICS_UNMATCHED, _HY_NATURAL_WINDOW_REFUSALS, _HY_POINTER_EVENTS, _ranking_selection,
                              _HY_CONTROL_DRAG_EVENTS, _HY_CONFIG_TRACK_FIELDS, _control_drag_row, _config_value_vector, _config_value_rows,
                              _HY_AUDIO_START_EVENTS, _HY_CONTROL_DRAG_AUDIO_EVENTS, hy_audio_window_rows,
                              _HY_CONTROL_VALUE_COMPARE, _HY_AUDIO_COVERAGE_COMPARE, _HY_AUDIO_ROLE_COMPARE, _HY_BGM_CURRENT_DOMAIN, raw_control_events,
                              start_hy_authored_control_identity_port, start_hy_authored_pointer_port)
from hy_motion_wire import MOTION_KEYS, MOTION_UNKNOWN, native_rows as native_motion_rows, native_natural_rows

LEFT = {"adapter": "hy_original_title", "fingerprint": FINGERPRINT}
CONTROL_LEFT = {"adapter": "hy_original_control_catalog", "fingerprint": FINGERPRINT}
CONTROL_IDENTITY_LEFT = {"adapter": "hy_original_control_identity", "fingerprint": FINGERPRINT}
REFUSALS = frozenset({
    "inline_title_offer_changed", "inline_title_offer_unavailable", "inline_title_offer_host_deadline",
    "inline_title_action_unsupported",
    "inline_title_action_window_unverified", "inline_title_action_arm_refused", "inline_title_action_arm_timeout",
    "inline_title_action_pointer_refused", "inline_title_action_native_unverified",
})

WINDOW_STATES = frozenset({"dialog", "foreground_expected", "background_expected",
                           "foreground_other", "background_other", "hidden", "unknown", "absent"})
PORT_CLEANUP_PHASES = frozenset({"port_close", "port_process_cleanup", "port_temp_cleanup",
                                 "port_child_exit", "port_save_scope"})


FAILURE_REASONS = EXPLORE_REASONS | frozenset({
    "native_host_unavailable", "unsupported_native_build", "inline_dependency_unavailable",
    "inline_site_unavailable", "scope_unverified", "prepare_nonzero", "import_nonzero",
})
EXCEPTION_KINDS = (
    (Refused, "refused"), (NativeLaunchRefused, "native_launch_refused"),
    (subprocess.TimeoutExpired, "process_timeout"), (subprocess.SubprocessError, "process_error"),
    (FileNotFoundError, "file_not_found"), (PermissionError, "permission_error"),
    (BrokenPipeError, "broken_pipe"), (TimeoutError, "os_timeout"), (OSError, "os_error"),
    (KeyError, "key_error"), (ValueError, "value_error"),
)


def _failure(phase, error=None, reason=None):
    # Never print exception text, names from a child, paths, or process output.
    if reason is None:
        candidate = error.args[0] if isinstance(error, (Refused, NativeLaunchRefused)) and error.args else None
        reason = (candidate if type(candidate) is str and candidate in FAILURE_REASONS else
                  "sharing_violation" if getattr(error, "winerror", None) == 32 else "unavailable")
    kind = (None if error is None else
            next((label for cls, label in EXCEPTION_KINDS if isinstance(error, cls)), "unexpected"))
    return {"phase": phase, "reason": reason, "exception": kind}


def title_profile(tree, *, control_catalog=False, control_identity=False, control_drag=False, audio_starts=False, logical_motion=False, audio_roles=False, audio_bgm_current=False):
    if (any(type(v) is not bool for v in (control_drag, audio_starts, logical_motion, audio_roles, audio_bgm_current))
            or (audio_roles or audio_bgm_current) and not audio_starts
            or (control_drag or audio_starts or logical_motion) and not control_identity):
        raise Refused("adapter_unavailable")
    if type(tree) is not str or re.fullmatch(r"[0-9a-f]{40}", tree) is None:
        raise Refused("unsupported_fingerprint")
    raw = {"schema": 1, "id": ("hy_live_control_identity_motion" if logical_motion and not (control_drag or audio_starts) else
                              "hy_live_control_drag_audio_motion" if logical_motion and control_drag and audio_starts else
                              "hy_live_control_audio_motion" if logical_motion and audio_starts else
                              "hy_live_control_drag_motion" if logical_motion and control_drag else
                              "hy_live_control_drag_and_audio_starts" if control_drag and audio_starts else
                              "hy_live_control_identity_audio_start_exploration" if audio_starts else
                              "hy_live_control_drag_exploration" if control_drag else
                              "hy_live_control_identity_exploration" if control_identity else
                              "hy_live_control_exploration" if control_catalog else "hy_authored_title_native_observation_retained"),
           "left": CONTROL_IDENTITY_LEFT if control_identity else CONTROL_LEFT if control_catalog else LEFT,
           "right": {"adapter": HY_CONTROL_IDENTITY_ADAPTER if control_identity else HY_POINTER_ADAPTER, "fingerprint": tree},
           "events": raw_control_events(control_drag, audio_starts, logical_motion, audio_roles, audio_bgm_current),
           "route": [{"expect": "scene.ready"}]}  # Required v1 shape; explore never drives this.
    if audio_roles:
        raw["id"] += "_roles"
    if audio_bgm_current:
        raw["id"] += "_bgm_slot"
    return load_profile(BytesIO(json.dumps(raw).encode("ascii")))


def _title_state():
    return {"event": "scene.ready", "t_us": 0, "fields": {"scene": "title", "selection": "none"}}


# The Hy profile interprets published field identities from the own native
# catalog; the catalog (not this mapping) establishes what is enabled now.
_CONTROL_NAMES = {
    "ttitlemenu.btnstart": "start", "ttitlemenu.btnload": "load",
    "ttitlemenu.btnalbum": "album", "ttitlemenu.btnmusic": "music",
    "ttitlemenu.btnfreeplay": "free_play", "ttitlemenu.btnranking": "ranking",
    "ttitlemenu.btnnetranking": "internet_ranking", "ttitlemenu.btnconfig": "config",
    "ttitlemenu.btnexit": "quit_game",
    "tsongselectmenu.btnback": "back", "tsongselectmenu.btnnext": "next",
    "tsongselectmenu.btnplay": "play", "tsongselectmenu.btnexit": "exit",
    "talbummenu.pagebtn1": "album_page_one", "talbummenu.pagebtn2": "album_page_two",
    "talbummenu.pagebtn3": "album_page_three", "talbummenu.exitbtn": "album_exit",
    "tconfigmenu.bgmvbtnl": "bgm_lower", "tconfigmenu.bgmvbtnr": "bgm_raise",
    "tconfigmenu.btnexit": "config_exit",
    "tsubwinunit.meswinmousedown": "advance", "tsubwinunit.novelwinmousedown": "advance",
}
_STORY_IDS = frozenset(("tsubwinunit.meswinmousedown", "tsubwinunit.novelwinmousedown"))
_CONTROL_FORMS = {"title": "ttitlemenu.", "song_select": "tsongselectmenu.",
                  "album": "talbummenu.", "config": "tconfigmenu.", "story_wait": "tsubwinunit.",
                  "ranking": "tsongrankingmenu.", "load": "tsavemenu.", "rhythm_ready": "tmusicunit."}
_CONTROL_ID = re.compile(r"[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*\Z")
# Finite reasons from a retired, undelivered native control-point watch.
# A pending null is still handled by the same existing bounded RPC wait.
_CONTROL_POINT_REFUSALS = frozenset((
    "arm_entry_view", "arm_entry_candidate", "arm_entry_changed",
    "arm_close_view", "arm_close_candidate", "arm_close_changed",
    "arm_point_moved", "scope_lost", "pump_unclosed", "armed_binding_lost",
    "watch_expired", "arm_close_read_error",
))
# Finite, passive root queue and bridge phases. These are refusal
# evidence only; they cannot make any action pass or imply physical input.
_CONTROL_EDGE_PHASES = frozenset(("unavailable", "not_seen", "entered", "consumed", "unconsumed", "mismatch", "multiple"))
_CONTROL_CAPTURE_PHASES = frozenset(("not_seen", "unverified", "chain", "flat", "changed"))
_CONTROL_BRIDGE_PHASES = frozenset(("not_applicable", "not_seen", "entered", "returned", "lease_refused", "binding_refused", "multiple"))
_CONTROL_CLICK_REFUSALS = frozenset(("scope_lost", "pump_unclosed", "armed_binding_lost", "watch_expired"))
# Existing Story predicates/receipts only. No native addresses or arbitrary
# detail strings may be admitted, and a refusal can never be an advance.
_CONTROL_STORY_REFUSALS = frozenset("story_" + phase for phase in (
    "await_release", "await_release_pump", "await_first_dispatch", "await_dispatch_return",
    "await_next_barrier", "await_next_wait", "watch_scope_lost", "watch_pump_unclosed",
    "watch_armed_binding_lost", "release_competing", "release_unowned", "release_unarmed",
    "release_hit_lost", "release_pump", "release_owner", "release_entry_unknown",
    "release_entry_wait", "release_entry_witness", "release_entry_receiver", "release_entry_stack",
    "release_entry_pressed", "release_return_scope", "release_exit_unknown", "release_exit_owner",
    "release_exit_mode", "release_exit_cursor", "release_exit_marker", "release_pump_close",
    "dispatch_provider", "dispatch_entry_unowned", "dispatch_entry_pump", "dispatch_entry_overlap",
    "dispatch_after_barrier", "dispatch_entry_owner", "dispatch_return_scope", "dispatch_terminal_other",
    "dispatch_wait_unready", "first_dispatch_unknown", "first_dispatch_owner", "first_dispatch_mode",
    "first_dispatch_cursor", "first_dispatch_ordinal", "advance_owner", "next_wait_scope",
    "next_wait_unknown", "next_wait_changed", "next_wait_barrier", "next_wait_cursor",
    "next_wait_projection", "cleanup_entry", "cleanup_return", "successor_entry", "successor_close",
    "scope_invalidated", "pump_unclosed", "pump_read_error", "ordinary_click_bridge"))

# Only a failed drag's finite first native gate, never coordinates, values,
# addresses or untrusted provider text. Ordinary button receipts unchanged.
_CONTROL_DRAG_REFUSALS = frozenset({f"{phase}_{gate}" for phase in ("down", "move", "up") for gate in (
    "entry_scope", "entry_lease", "entry_input", "entry_capture", "entry_value", "entry_read",
    "return_scope", "return_capture", "return_value", "return_read", "unclosed", "close_capture", "close_value")}
    | {"close_scope", "close_move_unclosed", "close_pending_input", "hold_capture", "hold_value",
       "root_move_unclosed", "up_changed_value", "unexpected_click", "hold_entry", "pump_invalid",
       "root_move_entry", "root_move_return", "unclassified"}
    | {"move_entry_"+gate for gate in ("thread", "hover_caller", "caller", "watch", "deadline",
        "sender", "stack", "prior_unknown")}
    | {f"move_entry_prior_{phase}_{closure}" for phase in ("down", "move", "up")
       for closure in ("active", "returned")}
    | {f"move_entry_{kind}_{phase}{sender}" for kind in ("hover", "prior")
       for phase in ("during_leaf_up", "after_leaf_up", "after_root_up", "up_unqualified")
       for sender in ("", "_other_sender")}
    | {"move_entry_hover_caller_other_sender", "terminal_hover_unclosed"}
    | {f"terminal_hover_{phase}_{gate}" for phase in ("entry", "return")
       for gate in ("scope", "capture", "value")}
    | {"terminal_hover_entry_input", "terminal_hover_return_read"})
_CONTROL_PENDING_RHYTHM = frozenset(("rhythm_no_pump", "rhythm_perform_not_observed",
    "rhythm_perform_active", "rhythm_owned", "rhythm_update_closed", "rhythm_sheet_closed",
    "rhythm_compose_closed", "rhythm_pump_closed", "rhythm_unavailable"))
# The raw native view already proves a published ordinary button, its
# exact typed front form and a live callback binding. A separate safety
# boundary excludes external ranking, quit and host display changes even
# if the other side could offer them. A separately witnessed manual story
# WAIT exposes the semantic non-component action, never its handler name. Unknown
# local fields are kept by raw ID; the shared explorer must independently
# find the same live callable on both sides BEFORE either input is sent.
_RAW_LOCAL_FORMS = frozenset(("title", "song_select", "album", "config", "ranking"))
_RAW_DENIED = frozenset(("ttitlemenu.btnexit", "ttitlemenu.btnnetranking",
                         "tconfigmenu.dispfullbtn", "tconfigmenu.dispwindowbtn"))


def _raw_local_control(view, identity):
    scene = view["state"]["scene"]
    if scene == "story_wait":
        return identity in _STORY_IDS  # Only the independently proven ordinary manual WAIT is executable.
    if scene == "load":
        return identity == "tsavemenu.closebutton"  # No slot choice, save/load, scroll or unknown method.
    if scene == "config" and identity in _HY_CONFIG_TRACK_FIELDS:
        return identity in view.get("drags", ())  # Typed track can be visible/readable but not executable.
    return (scene in _RAW_LOCAL_FORMS and identity.startswith(_CONTROL_FORMS[scene])
            and identity not in _RAW_DENIED)


def _control_offer(value):
    keys = {"generation", "candidates", "catalog_complete", "state"}
    if (type(value) is not dict or set(value) not in
            (keys, keys | {"drags"}, keys | {"config_values"}, keys | {"drags", "config_values"})
            or type(value["generation"]) is not int or not 0 < value["generation"] < 2**32
            or value["catalog_complete"] is not False or type(value["state"]) is not dict
            or value["state"].keys() != {"scene", "selection"} or type(value["candidates"]) is not list
            or not 0 <= len(value["candidates"]) <= 96
            or any(type(i) is not str or len(i) > 64 or not _CONTROL_ID.fullmatch(i) for i in value["candidates"])
            or value["candidates"] != sorted(set(value["candidates"]))):
        raise Refused("explore_view")
    scene, selection = value["state"]["scene"], value["state"]["selection"]
    if "drags" in value:
        drags=value["drags"]
        if (scene!="config" or type(drags) is not list or not 1<=len(drags)<=9
                or any(type(name) is not str or name not in value["candidates"] for name in drags)
                or drags!=sorted(set(drags))):
            raise Refused("explore_view")
    if "drags" in value and "config_values" not in value:
        raise Refused("explore_view")
    if "config_values" in value:
        fields = set(_config_value_vector(value["config_values"]))
        if (scene != "config" or not set(value.get("drags", ())) <= fields <= set(value["candidates"])):
            raise Refused("explore_view")
    if (type(scene) is not str or scene not in _CONTROL_FORMS or type(selection) is not str
            or (not value["candidates"]) != (scene == "rhythm_ready")
            or any(not i.startswith(_CONTROL_FORMS[scene]) for i in value["candidates"])
            or (scene in ("title", "config", "story_wait", "load") and selection != "none")
            or (scene == "story_wait" and len(set(value["candidates"]) & _STORY_IDS) != 1)
            or (scene in ("song_select", "rhythm_ready") and not re.fullmatch(r"SR(?:0[1-9]|1[0-9]|20)", selection))
            or (scene == "album" and selection not in ("page_1", "page_2"))
            or (scene == "ranking" and not _ranking_selection(selection))):
        raise Refused("explore_view")
    return value


class OriginalControlCatalog:
    """One real owned Hy session implementing the existing shared explorer interface."""
    def __init__(self, live, profile, waiter, *, timeout=TITLE_TIMEOUT, diagnostic=None):
        self.live, self.api, self.waiter = live, live.ui.exports_sync, waiter
        self.diagnostic = diagnostic if diagnostic is not None else {}
        self.header = {"schema": 1, **profile["left"], "status": "ready"}
        self.raw_identity = profile["left"] == CONTROL_IDENTITY_LEFT
        events = profile.get("events")
        self.control_drag = self.raw_identity and type(events) is dict and "hy.control.drag" in events
        self.audio_starts = self.raw_identity and type(events) is dict and "hy.audio.coverage" in events
        self.audio_roles = self.raw_identity and type(events) is dict and "hy.audio.role_coverage" in events
        self.audio_bgm_current = self.raw_identity and type(events) is dict and "hy.audio.bgm_current_coverage" in events
        self.logical_motion = self.raw_identity and type(events) is dict and "hy.motion.effect" in events
        if (events != raw_control_events(self.control_drag, self.audio_starts, self.logical_motion, self.audio_roles, self.audio_bgm_current)
                or self.raw_identity and profile.get("right", {}).get("adapter") != HY_CONTROL_IDENTITY_ADAPTER):
            raise Refused("adapter_unavailable")
        self.spent = True
        self._bind(self._read_offer(None, timeout))

    def _alive(self):
        return not (self.live.overflow.is_set() or self.live.detached.is_set() or not self.live.inbox.empty())

    def _count_control(self, operation, failure):
        # All labels come from code-defined host operations, never target
        # data, exception strings or pointer/receiver values. Keep the same
        # shared explorer refusal semantics and report only bounded counts.
        counts = self.diagnostic.setdefault("control_refusals", {})
        key = operation + "_" + failure
        counts[key] = min(65535, counts.get(key, 0) + 1)

    def _control_refused(self, operation, failure, reason="explore_view"):
        self._count_control(operation, failure)
        raise Refused(reason)

    def _wait_rpc(self, method, *args, timeout, boolean=False, operation=None, closed_wait=False,
                  pending_values=()):
        operation = method if operation is None else operation
        deadline = monotonic() + timeout
        pending = None
        def timed_out():
            if pending is not None:
                self._count_control(operation, pending)
            self._control_refused(operation, "timeout")
        while self._alive() and monotonic() < deadline:
            try:
                remaining=deadline-monotonic()
                # Native Promise resolves at the genuinely closed pump. Leave
                # a small host deadline margin so no new RPC outlives it.
                if closed_wait and remaining<=.05:
                    break
                supplied=(*args,min(1200,int(remaining*1000)-25)) if closed_wait else args
                value = self.waiter.request_call(getattr(self.api, method), *supplied, seconds=remaining)
            except TitleOfferHostDeadline:
                # A deadline reached inside the synchronous waiter is the
                # same bounded operation timeout as the outer loop reaching
                # it between calls. Never issue another RPC after either.
                timed_out()
            except Exception:
                self._control_refused(operation, "rpc_refused", "explore_action_receipt")
            if boolean:
                if value is True:
                    return value
                if value is not False:
                    self._control_refused(operation, "invalid")
            elif type(value) is str and value in pending_values:
                pending = value
            elif value is not None:
                return value
            sleep(min(.02, max(0., deadline - monotonic())))
        if self._alive():
            timed_out()
        self._control_refused(operation, "scope_lost")

    def _read_offer(self, expected, timeout, *, successor=False):
        phase = "refresh" if expected is not None else "successor" if successor else "initial"
        deadline = monotonic() + timeout
        self._wait_rpc("request_control_view", expected, timeout=timeout, boolean=True,
                       operation=phase + "_request")
        diagnose = successor and self.raw_identity
        raw = self._wait_rpc("control_view", *((True,) if diagnose else ()),
                             timeout=max(0., deadline-monotonic()), operation=phase + "_view",
                             pending_values=_CONTROL_PENDING_RHYTHM if diagnose else ())
        try:
            view = _control_offer(raw)
            if (("drags" in view and not self.control_drag)
                    or ("config_values" in view) != (self.control_drag and view["state"]["scene"] == "config")):
                raise Refused("explore_view")
        except Refused:
            self._control_refused(phase + "_view", "invalid")
        if expected is not None and view["generation"] != expected:
            self._control_refused(phase + "_view", "changed")
        return view

    def _bind(self, view):
        self.bound = view
        self.spent = False
        self.names = {}
        generation = view["generation"]
        for n, identity in enumerate(view["candidates"]):
            if self.raw_identity:
                name = "advance" if view["state"]["scene"] == "story_wait" and identity in _STORY_IDS else identity
            else:
                name = _CONTROL_NAMES.get(identity, f"unmapped_control_{n}")
            if name in self.names:
                raise Refused("explore_enabled")
            self.names[name] = identity
        self.diagnostic["catalog_max_candidates"] = max(self.diagnostic.get("catalog_max_candidates", 0), len(self.names))
        if self.raw_identity:
            # Raw identity is not permission to bypass the paired explorer.
            # No alias, name-based action script or guessed callback address.
            allowed = {name for name, identity in self.names.items() if _raw_local_control(view, identity)}
            unmapped = len(self.names) - len(allowed)
        else:
            allowed = {name for name, identity in self.names.items()
                       if identity in _CONTROL_NAMES and name not in ("quit_game", "internet_ranking")}
            unmapped = sum(identity not in _CONTROL_NAMES for identity in self.names.values())
        self.diagnostic["catalog_max_unmapped"] = max(self.diagnostic.get("catalog_max_unmapped", 0), unmapped)
        self.actions = {name: partial(leased_action, partial(self._current, generation), self._action, name)
                        for name in allowed}

    def _current(self, generation):
        return not self.spent and self._alive() and self.bound["generation"] == generation

    def observe(self):
        if not self._current(self.bound["generation"]):
            self._control_refused("refresh_lease", "invalid" if self._alive() else "scope_lost")
        if self._read_offer(self.bound["generation"], 1.5) != self.bound:
            self._control_refused("refresh_view", "changed")
        state = {"event": "scene.ready", "t_us": 0, "fields": dict(self.bound["state"])}
        return {"state": state, "enabled": sorted(self.names), "terminal": False, "catalog_complete": False}

    def _motion_rows(self, generation, scene="story_wait"):
        def outcome(label, rows):
            if scene == "story_wait":
                counts = self.diagnostic.setdefault("motion_window_outcomes", {})
                counts[label] = min(65535, counts.get(label, 0) + 1)
            return rows

        # One bounded passive observation on this same closed successor,
        # not an additional input or a predetermined story/song route. An
        # unavailable passive sample must not poison the semantic action.
        # An outstanding RPC or lost owner still refuses the entire session.
        normalize = native_natural_rows if scene == "rhythm_ready" else native_motion_rows
        try:
            if not self._alive():
                raise Refused("explore_view")
            admitted = self.waiter.request_call(self.api.request_control_motion, generation, seconds=.5)
            if admitted is False:
                label = ("observer_unavailable" if getattr(self.live, "logical_motion_available", None) is False
                         else "admission_refused")
                return outcome(label, normalize(None, generation))
            if admitted is not True:
                raise Refused("explore_view")
            deadline = monotonic() + (7.5 if scene == "rhythm_ready" else 1.5)
            while self._alive():
                remaining = deadline-monotonic()
                if remaining <= 0:
                    break
                value = self.waiter.request_call(self.api.control_motion_result, generation,
                                                 seconds=min(.5, remaining))
                if monotonic() >= deadline:
                    break  # A late positive does not close this observation window.
                if value is not None:
                    rows = normalize(value, generation)
                    label = ("closed_observed" if any(row["event"] == "hy.motion.effect"
                                                      and row["fields"]["update"] != "unverified" for row in rows)
                             else "closed_unqualified")
                    return outcome(label, rows)
                sleep(min(.02, max(0., deadline-monotonic())))
            if not self._alive() or self.waiter.thread is not None:
                raise Refused("explore_view")
            self.waiter.request_call(self.api.cancel_control_motion, generation, seconds=.5)
            return outcome("window_unobserved", normalize(None, generation))
        except Refused:
            raise
        except Exception:
            raise Refused("explore_view") from None

    @contextmanager
    def _action(self, name):
        self.observe()
        if name not in self.actions:
            raise Refused("explore_action_registry")
        generation, identity = self.bound["generation"], self.names[name]
        prior_scene = self.bound["state"]["scene"]
        before = (_config_value_rows("before", self.bound["config_values"])
                  if "config_values" in self.bound else ())
        drag = identity in self.bound.get("drags", ())
        self.spent = True
        self._wait_rpc("watch_control_click", generation, identity, timeout=1.5, boolean=True)
        grant = self._wait_rpc("control_point", generation, timeout=1.5, closed_wait=True)
        if type(grant) is dict and "refused" in grant:
            if (grant.keys() != {"generation", "refused"}
                    or type(grant["generation"]) is not int or grant["generation"] != generation
                    or type(grant["refused"]) is not str or grant["refused"] not in _CONTROL_POINT_REFUSALS):
                self._control_refused("control_point", "invalid", "explore_action_receipt")
            self._control_refused("control_point", grant["refused"])
        keys={"generation", "point", "window"} | ({"drag_point"} if drag else set())
        if (type(grant) is not dict or grant.keys() != keys
                or type(grant["generation"]) is not int or grant["generation"] != generation
                or type(grant["window"]) is not int or not 0 < grant["window"] < 2**32
                or type(grant["point"]) is not list or len(grant["point"]) != 2
                or any(type(n) is not int or not 0 < n < limit - 1 for n, limit in zip(grant["point"], (640,480)))
                or foreground_owned_client(self.live.pid) != grant["window"]):
            raise Refused("explore_action_receipt")
        if drag and (type(grant["drag_point"]) is not list or len(grant["drag_point"])!=2
                     or grant["drag_point"]==grant["point"]
                     or any(type(n) is not int or not 0<n<limit-1 for n,limit in zip(grant["drag_point"],(640,480)))):
            raise Refused("explore_action_receipt")

        def before_press():
            try:
                self._wait_rpc("control_hit", generation, timeout=1.5, boolean=True, closed_wait=True)
                # No earlier native Click may be credited to this gesture.
                return (self.waiter.request_call(self.api.control_click_result, seconds=.25) is None
                        and self._alive())
            except Exception:
                return False

        def phase(expected):
            try:
                return (self._wait_rpc("control_drag_phase",generation,expected,timeout=1.5,boolean=True,closed_wait=True) is True
                        and self._alive() and foreground_owned_client(self.live.pid)==grant["window"])
            except Refused:
                return False

        def before_release():
            if drag:
                return phase("pressed")
            # Ordinary host hold: only a same-owner input attempt, not a
            # native release or physical-event attribution claim.
            sleep(.035)
            return self._alive() and foreground_owned_client(self.live.pid) == grant["window"]

        drag_args = {"drag_point":tuple(grant["drag_point"]), "after_drag":lambda: phase("moved")} if drag else {}
        if tap_owned_client(self.live.pid, size=(640,480), point=tuple(grant["point"]),
                            expected_window=grant["window"], recheck=True, uncoalesced_move=True,
                            before_press=before_press, before_release=before_release, **drag_args):
            raise Refused("explore_action_receipt")
        # Story acceptance additionally requires a genuinely new native
        # dispatcher barrier and closed pump, not the mouse callback alone.
        story = identity in _STORY_IDS
        status = "native_drag_observed" if drag else "native_advance_observed" if story else "native_click_observed"
        successor = "observed" if story else "unobserved"
        got = self._wait_rpc("control_click_result", True, timeout=WAIT_TIMEOUT if story else 4)
        if story and type(got) is dict and "refused" in got:
            if (got.keys() != {"generation", "id", "refused"}
                    or type(got["generation"]) is not int or got["generation"] != generation
                    or got["id"] != identity or type(got["refused"]) is not str
                    or got["refused"] not in _CONTROL_STORY_REFUSALS):
                self._control_refused("control_click_result", "invalid", "explore_action_receipt")
            failures = self.diagnostic.setdefault("control_click_failures", {})
            key = identity + ":" + got["refused"]
            if key in failures or len(failures) < 96:
                failures[key] = min(65535, failures.get(key, 0) + 1)
            self._control_refused("control_click_result", got["refused"])
        if not story and type(got) is dict and "refused" in got:
            keys = {"id", "generation", "refused", "down", "capture", "up", "bridge"} | ({"drag_refusal"} if drag else set())
            phases = (("refused", _CONTROL_CLICK_REFUSALS), ("down", _CONTROL_EDGE_PHASES),
                      ("up", _CONTROL_EDGE_PHASES), ("capture", _CONTROL_CAPTURE_PHASES),
                      ("bridge", _CONTROL_BRIDGE_PHASES))
            if drag:
                phases += (("drag_refusal", _CONTROL_DRAG_REFUSALS),)
            if (got.keys() != keys or type(got["generation"]) is not int or got["generation"] != generation
                    or got["id"] != identity
                    or any(type(got[k]) is not str or got[k] not in allowed for k, allowed in phases)):
                self._control_refused("control_click_result", "invalid", "explore_action_receipt")
            # A small count per real discovered identity and terminal phase,
            # not a stream of arbitrary target events or native addresses.
            failures = self.diagnostic.setdefault("control_click_failures", {})
            key = identity + ":" + "/".join(got[k] for k in ("refused","down","capture","up","bridge"))
            if key in failures or len(failures) < 96:
                failures[key] = min(65535, failures.get(key, 0) + 1)
            if drag:
                gates = self.diagnostic.setdefault("control_drag_failures", {})
                gate = identity + ":" + got["drag_refusal"]
                if gate in gates or len(gates) < 96:
                    gates[gate] = min(65535, gates.get(gate, 0) + 1)
            self._control_refused("control_click_result", got["refused"])
        keys={"id", "generation", "status", "host_attributed", "successor"} | ({"values"} if drag else set())
        if (type(got) is not dict or got.keys() != keys
                or type(got["generation"]) is not int or got["generation"] != generation
                or got["id"] != identity or got["status"] != status
                or got["host_attributed"] is not False or got["successor"] != successor):
            raise Refused("explore_action_receipt")
        values = _control_drag_row(name,got["values"]) if drag else ()
        if drag and not values:
            raise Refused("explore_action_receipt")
        self.diagnostic[status] = self.diagnostic.get(status, 0) + 1
        # A closed callback proves semantic consumption, not the causal
        # physical edge, timing, pixels, or destination. The latter comes
        # only from a newly closed, independently projected native view.
        view = self._read_offer(None, WAIT_TIMEOUT, successor=True)
        if view["generation"] <= generation:
            raise Refused("explore_settlement")
        self._bind(view)
        reached = self.observe()["state"]
        self.diagnostic["fresh_successor_observed"] = self.diagnostic.get("fresh_successor_observed", 0) + 1
        after = _config_value_rows("after", view["config_values"]) if "config_values" in view else ()
        audio = ()
        if self.audio_starts:
            try:
                packet = self._wait_rpc("control_audio_result", generation, view["generation"], timeout=1.5)
                s = packet.get("status") if type(packet) is dict else None
                keys = ({"status", "generation", "successor_generation"} | ({"starts"} if s == "observed" else set())
                        | ({"roles"} if self.audio_roles else set())
                        | ({"bgm_current"} if self.audio_bgm_current else set()))
                if (s not in ("observed", "unverified") or packet.keys() != keys
                        or type(packet["generation"]) is not int or packet["generation"] != generation
                        or type(packet["successor_generation"]) is not int or packet["successor_generation"] != view["generation"]):
                    raise Refused("explore_media_coverage")
                audio = hy_audio_window_rows({key: value for key, value in packet.items()
                                              if key not in ("generation", "successor_generation")}, self.audio_roles,
                                             self.audio_bgm_current, prior_scene)
            except Refused:
                # Scope/refusal is not an independently closed unknown domain.
                self.spent = True
                self.diagnostic["audio_windows_incomplete"] = self.diagnostic.get("audio_windows_incomplete", 0) + 1
                raise Refused("explore_media_coverage") from None
            key = "audio_windows_observed" if s == "observed" else "audio_windows_unverified"
            self.diagnostic[key] = self.diagnostic.get(key, 0) + 1
            if s == "observed":
                self.diagnostic["audio_start_max"] = max(self.diagnostic.get("audio_start_max", 0), len(packet["starts"]))
            if self.audio_bgm_current:
                status = packet["bgm_current"]["status"]
                key = "bgm_current_windows_" + status
                self.diagnostic[key] = self.diagnostic.get(key, 0) + 1
            if self.audio_roles:
                roles = packet["roles"]
                key = "role_windows_observed" if roles["status"] == "observed" else "role_windows_unverified"
                self.diagnostic[key] = self.diagnostic.get(key, 0) + 1
                if roles["status"] == "observed":
                    self.diagnostic["role_start_max"] = max(self.diagnostic.get("role_start_max", 0), len(roles["starts"]))
        motion = ()
        if self.logical_motion and reached["fields"]["scene"] in ("story_wait", "rhythm_ready"):
            motion = self._motion_rows(view["generation"], reached["fields"]["scene"])
            if self.observe()["state"] != reached:
                raise Refused("explore_settlement")
        yield _stream(self.header, accepted_action(name), *before, *values, *audio, *after, *motion, reached, {"end": True})


def _dismiss_startup_opening(live, waiter, *, offer_seconds=15, diagnostic=None):
    """At most one ordinary left pointer pair; optional acceleration only."""
    api = live.ui.exports_sync
    counts = diagnostic.setdefault("opening_skip_outcomes", {}) if diagnostic is not None else {}

    def note(label):
        counts[label] = min(65535, counts.get(label, 0) + 1)

    def alive():
        return not (live.overflow.is_set() or live.detached.is_set() or not live.inbox.empty())

    def await_rpc(method, *args, seconds, boolean=False, closed_wait=False):
        deadline = monotonic() + seconds
        while alive() and monotonic() < deadline:
            try:
                remaining=deadline-monotonic()
                if closed_wait and remaining<=.05:
                    break
                supplied=(*args,min(1200,int(remaining*1000)-25)) if closed_wait else args
                value = waiter.request_call(getattr(api, method), *supplied, seconds=remaining)
            except TitleOfferHostDeadline:
                note(method + "_rpc_deadline")
                # An uncancellable RPC cannot be followed by another.
                raise Refused("explore_action_receipt") from None
            except Exception:
                note(method + "_rpc_refused")
                raise Refused("explore_action_receipt") from None
            if boolean:
                if value is True:
                    return True
                if value is not False:
                    note(method + "_invalid")
                    raise Refused("explore_action_receipt")
            elif value is not None:
                return value
            sleep(min(.02, max(0., deadline-monotonic())))
        if not alive():
            note(method + "_scope_lost")
            raise Refused("explore_action_receipt")
        return None

    grant = await_rpc("opening_skip_offer", seconds=offer_seconds)
    if grant is None:
        note("offer_unobserved")
        return False
    if (type(grant) is not dict or grant.keys() != {"generation", "point", "window"}
            or type(grant["generation"]) is not int or grant["generation"] != 1
            or type(grant["window"]) is not int or not 0 < grant["window"] < 2**32
            or type(grant["point"]) is not list or len(grant["point"]) != 2
            or any(type(n) is not int or not 0 < n < limit-1 for n,limit in zip(grant["point"],(640,480)))):
        note("offer_invalid")
        raise Refused("explore_action_receipt")
    if foreground_owned_client(live.pid) != grant["window"]:
        note("offer_foreground_lost")
        raise Refused("explore_action_receipt")
    note("offer_observed")
    hit_failure = None
    attempt = PointerAttempt()

    def hit():
        nonlocal hit_failure
        try:
            if await_rpc("opening_skip_hit", 1, seconds=1.5, boolean=True, closed_wait=True) is not True:
                hit_failure = "hover_unobserved"
                return False
            note("hover_observed")
            # A pre-existing dismissal cannot be credited to this host gesture.
            if waiter.request_call(api.opening_skip_result,1,seconds=.25) is not None:
                hit_failure = "prior_result"
                return False
            if not alive():
                hit_failure = "hover_scope_lost"
                return False
            return True
        except Exception:
            hit_failure = "hover_rpc_refused"
            return False

    def before_release():
        sleep(.035)  # Existing normal Hy click duration; no native method invocation.
        return alive() and foreground_owned_client(live.pid)==grant["window"]

    def safe_fallback():
        # A positive ordinary pointer insertion is not native consumption.
        # Fall back only if there is no unfinished host RPC or physical pair
        # and the same live foreground owner remains. Never retry dismissal.
        safe_input = (attempt.down == "not_attempted" and attempt.up == "not_attempted"
                      or (attempt.down, attempt.up) == ("queued", "queued"))
        return (safe_input and waiter.thread is None and alive()
                and foreground_owned_client(live.pid)==grant["window"])

    error = tap_owned_client(live.pid, size=(640,480), point=tuple(grant["point"]),
                             expected_window=grant["window"], recheck=True, uncoalesced_move=True,
                             before_press=hit, before_release=before_release, attempt=attempt)
    if error:
        # Only finite code-defined PointerAttempt fields; never raw exceptions.
        note(hit_failure or "pointer_" + attempt.boundary)
        if hit_failure in (None, "hover_unobserved") and safe_fallback():
            note("natural_fallback")
            return False
        raise Refused("explore_action_receipt")
    note("host_pair_returned")
    result = await_rpc("opening_skip_result", 1, seconds=3)
    if result is None:
        note("callback_unobserved")
        if safe_fallback():
            note("natural_fallback")
            return False
        raise Refused("explore_action_receipt")
    if (type(result) is not dict or result.keys() != {"generation","status"}
            or type(result["generation"]) is not int or result["generation"] != 1 or result["status"] != "dismissed"):
        note("callback_invalid")
        raise Refused("explore_action_receipt")
    note("callback_observed")
    return True


@contextmanager
def start_hy_original_control(game, profile, progress, diagnostic=None, *, control_identity=False, opening_skip=False,
                              audio_starts=False, logical_motion=False, cold_ini=None, audio_roles=False, audio_bgm_current=False):
    if profile.get("left") != (CONTROL_IDENTITY_LEFT if control_identity else CONTROL_LEFT):
        raise Refused("unsupported_fingerprint")
    if (opening_skip or logical_motion) and not control_identity:
        raise Refused("adapter_unavailable")
    if control_identity and profile.get("right", {}).get("adapter") != HY_CONTROL_IDENTITY_ADAPTER:
        raise Refused("adapter_unavailable")
    events = profile.get("events")
    control_drag = control_identity and type(events) is dict and "hy.control.drag" in events
    if (any(type(v) is not bool for v in (audio_starts, logical_motion, audio_roles, audio_bgm_current))
            or (audio_roles or audio_bgm_current) and not audio_starts
            or (audio_starts or logical_motion) and not control_identity
            or events != raw_control_events(control_drag, audio_starts, logical_motion, audio_roles, audio_bgm_current)):
        raise Refused("adapter_unavailable")
    waiter = ClosedOfferWaiter()
    body_error = None
    begun = closed = False

    def advance(label):
        nonlocal closed
        if label == "closed":
            closed = True  # Only the existing successful owned-child cleanup.
        progress(label)

    def count_ini(label):
        if diagnostic is not None:
            counts = diagnostic.setdefault("cold_ini_outcomes", {})
            counts[label] = min(65535, counts.get(label, 0) + 1)

    try:
        if cold_ini is not None:
            cold_ini.begin()
            begun = True
        device, cwd, exe, already_exited = verified_runtime(game, progress=advance)
        with owned_hy_child(device, cwd, exe, already_exited, progress=advance,
                            ui_only=True, control_catalog=True, **({"opening_skip": True} if opening_skip else {}),
                            **({"control_drag": True} if control_drag else {}),
                            **({"audio_starts": True} if audio_starts else {}),
                            **({"audio_roles": True} if audio_roles else {}),
                            **({"audio_bgm_current": True} if audio_bgm_current else {}),
                            **({"logical_motion": True} if logical_motion else {})) as live:
            try:
                if logical_motion and diagnostic is not None:
                    # Retain the actual optional installation result already
                    # returned by this owned child, independently of gameplay.
                    installs = diagnostic.setdefault("motion_observer_install_outcomes", {})
                    label = "available" if live.logical_motion_available else "unavailable"
                    installs[label] = min(65535, installs.get(label, 0) + 1)
                dismissed = _dismiss_startup_opening(live, waiter, diagnostic=diagnostic) if opening_skip else False
                session = OriginalControlCatalog(live, profile, waiter, diagnostic=diagnostic)
                if opening_skip and session.observe()["state"]["fields"] != {"scene": "title", "selection": "none"}:
                    raise Refused("explore_settlement")
                if opening_skip and diagnostic is not None:
                    key = "opening_dismissed_title_observed" if dismissed else "opening_dismissal_unobserved"
                    diagnostic[key] = diagnostic.get(key, 0) + 1
                yield session
            except Exception as exc:
                body_error = exc
                raise
    except Exception as exc:
        if body_error is not None:
            if exc is not body_error and diagnostic is not None:
                diagnostic["original_cleanup_failure"] = _failure("original_cleanup", exc)
            if isinstance(body_error, Refused):
                raise body_error from None
            if diagnostic is not None:
                diagnostic["original_failure"] = _failure("original_control", body_error)
            raise Refused("adapter_unavailable") from None
        if isinstance(exc, Refused):
            raise
        raise Refused("adapter_unavailable") from None
    finally:
        reaped = waiter.reap_after_close()
        if begun:
            try:
                ini_outcome = cold_ini.finish(closed and reaped)
                count_ini(ini_outcome)
            except (OSError, NativeLaunchRefused) as exc:
                count_ini("refused")
                if diagnostic is not None:
                    diagnostic["original_cleanup_failure"] = _failure("original_ini_cleanup", exc)
                raise Refused("scope_unverified") from None
            if ini_outcome == "not_closed":
                if diagnostic is not None:
                    diagnostic["original_cleanup_failure"] = _failure("original_ini_cleanup", reason="explore_action_receipt")
                if body_error is None:
                    raise Refused("explore_action_receipt")
        if not reaped:
            if diagnostic is not None:
                diagnostic["original_cleanup_failure"] = _failure("original_rpc_cleanup", reason="explore_action_receipt")
            if body_error is None:
                raise Refused("explore_action_receipt")


class OriginalTitle:
    def __init__(self, live, header, diagnostics, progress, *, timeout=TITLE_TIMEOUT, offers=None,
                 semantic_followup=None):
        self.header = header
        self.offers = offers if offers is not None else ClosedOfferWaiter()
        self.api = live.ui.exports_sync
        self.live, self.diagnostics, self.progress = live, diagnostics, progress
        self.semantic_followup = semantic_followup
        self.bound = self._offer(timeout, "original_offer")
        if self.bound is None:
            self._offer_failure("original_offer", self._no_offer_reason())
            raise Refused("explore_unobserved_frontier")
        self.diagnostics["title_candidates"] = list(self.bound["controls"])
        self.progress("title_offer_ready")
        # An observed candidate is not a code-bound ability to consume it.
        self.actions = {name: partial(self._action, name) for name in SUPPORTED_ACTIONS}
        self.diagnostics["unsupported_in_scope"] = [
            name for name in self.bound["controls"] if name not in self.actions]
        self.spent = False

    def _alive(self):
        return not (self.live.overflow.is_set() or self.live.detached.is_set() or not self.live.inbox.empty())

    def _no_offer_reason(self):
        return ("offer_overflow" if self.live.overflow.is_set() else
                "offer_detached" if self.live.detached.is_set() else
                "offer_unexpected_message" if not self.live.inbox.empty() else "offer_timeout")

    def _offer_failure(self, phase, reason, error=None):
        failure = _failure(phase, error, reason)
        if reason == "offer_timeout":
            try:
                pump = self.api.progress()
                if type(pump) is str and pump in PUMP_PROGRESS:
                    failure["pump"] = pump
            except Exception:
                pass
        if phase == "original_revalidate":
            if reason == "offer_timeout":
                try:
                    failure["offer_audit"] = read_title_offer_audit(self.api)
                except Exception:
                    failure["offer_audit"] = "unavailable"
            # Independent snapshot only, never a condition or a claimed cause
            # of the refusal. The usual foreground check is still at input.
            try:
                window = observe_owned_window(self.live.pid, size=(640, 480))
                if type(window) is str and window in WINDOW_STATES:
                    failure["window"] = window
            except Exception:
                pass
        self.diagnostics["original_failure"] = failure

    def _offer(self, timeout, phase):
        try:
            expected = self.bound["id"] if phase == "original_revalidate" else None
            return wait_closed_title_offer(self.api, timeout, self._alive, waiter=self.offers, expected=expected)
        except TitleOfferHostDeadline:
            # Do not issue another RPC while the abandoned one is pending.
            self._offer_failure(phase, "offer_host_deadline")
            raise Refused("explore_view" if expected is not None else "explore_unobserved_frontier") from None
        except TitleOfferChanged:
            self._offer_failure(phase, "offer_changed")
            raise Refused("explore_view") from None
        except Exception as exc:
            self._offer_failure(phase, "offer_rpc", exc)
            raise Refused("explore_view") from exc

    def observe(self):
        # Revalidate the same *live* offer generation. A semantic ABA cannot
        # cause this child to arm a newly allocated same-looking title.
        phase = "original_revalidate"
        if self.spent:
            self._offer_failure(phase, "offer_spent")
            raise Refused("explore_view")
        current = self._offer(1.5, phase)
        if current != self.bound:
            self._offer_failure(phase, self._no_offer_reason() if current is None else "offer_changed")
            raise Refused("explore_view")
        self.progress("title_revalidated")
        # The native pump attests only this pair, not all enabled title controls.
        return {"state": _title_state(), "enabled": list(self.bound["controls"]),
                "terminal": False, "catalog_complete": False}

    def reobserve_selector(self):
        if not self.spent or not self._alive():
            return False
        try:
            return (wait_closed_title_selector(self.api, self.bound["id"], self._alive, waiter=self.offers)
                    and observe_owned_window(self.live.pid, size=(640, 480)) == "foreground_expected"
                    and self._alive())
        except Exception:
            return False  # Owned teardown must reap any timed-out RPC before publication.

    def _action(self, name):
        if self.spent or name not in self.bound["controls"] or name not in self.actions:
            raise Refused("explore_action_receipt")
        self.observe()
        self.spent = True
        pointer_audit = {}
        try:
            got, why = run_title_action(self.live.pid, self.api, name, 1.5, WAIT_TIMEOUT,
                                        self._alive, self.progress, expected_offer=self.bound["id"],
                                        closed_offers=self.offers, pointer_audit=pointer_audit)
        except Exception:
            got, why = None, None
        if (type(got) is dict and got.keys() == {"status", "action", "selector_ready", "host_attributed"}
                and got["status"] == "native_observed" and got["action"] == name
                and type(got["selector_ready"]) is bool and got["host_attributed"] is False):
            self.diagnostics["action"] = dict(got)
        else:
            self.diagnostics["action"] = {"status": "unverified", "action": name,
                "reason": why if type(why) is str and why in REFUSALS else "native_action_unavailable"}
            if self.diagnostics["action"]["reason"] == "inline_title_action_arm_refused":
                try:
                    self.diagnostics["action"]["arm_audit"] = read_title_arm_audit(self.api)
                except Exception:
                    self.diagnostics["action"]["arm_audit"] = "unavailable"
        if pointer_audit and ("native" in pointer_audit or self.diagnostics["action"].get("reason") in {
                "inline_title_action_pointer_refused", "inline_title_action_native_unverified",
                "native_action_unavailable"}):
            self.diagnostics["action"]["pointer_audit"] = pointer_audit

        # This separate observational callback runs with both actual
        # processes still owned. It never produces left action.accepted.
        if self.semantic_followup is not None:
            self.semantic_followup(self, self.diagnostics["action"])
        raise Refused("explore_action_receipt")


@contextmanager
def start_hy_original_title(game, profile, diagnostics, progress, *, semantic_followup=None, natural=None):
    if profile.get("left") != LEFT:
        raise Refused("unsupported_fingerprint")
    if profile.get("events") != _HY_POINTER_EVENTS:
        raise Refused("adapter_unavailable")  # Native media projection is not yet admitted.
    diagnostics["owned_close_completed"] = False
    phase, stopping = "original_verify", False
    offers = ClosedOfferWaiter()

    def lifecycle(step):
        nonlocal phase, stopping
        if step == "stop_child":
            stopping = True
        elif step == "closed":
            diagnostics["owned_close_completed"] = True
        if not stopping:
            phase = "original_" + step
        if natural is not None and step in INSTALL_REFUSALS:
            diagnostics["rhythm_provider"] = {"status": "unavailable", "reason": step}
        progress(step)

    try:
        device, cwd, exe, already_exited = verified_runtime(game, progress=lifecycle)
        with owned_hy_child(device, cwd, exe, already_exited, progress=lifecycle,
                            ui_only=True, pointer_title=True,
                            **({"natural": natural} if natural is not None else {})) as live:
            phase = "original_offer"
            title = OriginalTitle(live, {"schema": 1, **LEFT, "status": "ready"},
                                  diagnostics, progress, offers=offers, semantic_followup=semantic_followup)
            phase = "original_use"
            yield title
        if natural is not None:
            natural.close()
        diagnostics["owned_close_completed"] = True
    except Exception as exc:
        if stopping and not diagnostics["owned_close_completed"]:
            diagnostics["original_cleanup_failure"] = _failure("original_close", exc)
        elif phase != "original_use":
            diagnostics.setdefault("original_failure", _failure(phase, exc))
        if isinstance(exc, Refused) or (phase == "original_use" and diagnostics["owned_close_completed"]):
            raise
        raise Refused("adapter_unavailable") from exc
    finally:
        if not offers.reap_after_close():
            diagnostics["owned_close_completed"] = False
            diagnostics["original_cleanup_failure"] = _failure(
                "original_close", reason="offer_rpc_waiter_unreleased")


def _native_semantic_destination(action):
    """Only a closed exact Free Play callback plus separately ready selector.

    This is a semantic observation, not a receipt for the host's gesture.
    The native-only path has no sampled release FIFO identity.
    """
    if type(action) is not dict or action.get("action") != "free_play":
        return None
    audit = action.get("pointer_audit")
    native = audit.get("native") if type(audit) is dict else None
    fields = {"status", "release", "callback", "selector", "empty_closes", "close_pending"}
    if (type(native) is not dict or native.get("close_pending") is not False
            or type(native.get("empty_closes")) is not int or not 0 <= native["empty_closes"] <= 255):
        return None
    signs = (native.get("status"), native.get("release"), native.get("callback"), native.get("selector"))
    if (set(action) == {"status", "action", "selector_ready", "host_attributed", "pointer_audit"}
            and action["status"] == "native_observed" and action["host_attributed"] is False
            and action["selector_ready"] is True and set(native) == fields
            and signs == ("selector_ready", "observed", "returned", "ready")):
        return "closed_native_release_callback"
    only = native.get("native_only")
    if (set(action) == {"status", "action", "reason", "pointer_audit"}
            and action["status"] == "unverified" and action["reason"] == "inline_title_action_native_unverified"
            and set(native) == fields | {"native_only"} and native["empty_closes"] > 0
            and signs == ("refused", "callback_outside", "outside_scoped", "not_attempted")
            and type(only) is dict and set(only) == {"callback", "selector", "host_attributed"}
            and only["callback"] == "same_empty_pump_returned" and only["selector"] == "ready"
            and only["host_attributed"] is False):
        return "same_empty_pump_callback"
    return None


def _observe_semantic_destination(profile, port, diagnostics, action, progress, *, original):
    source = _native_semantic_destination(action)
    if (source is None or diagnostics.get("original_cleanup_failure") or diagnostics.get("original_failure")
            or diagnostics.get("title_candidates") != PAIR):
        return None
    result = {"status": "port_unverified", "action": "free_play", "lifecycle": "retained_pair",
              "original": {"native_observation": source, "scene": "song_select", "host_attributed": False,
                           "catalog_complete": False, "selector_revalidated": False},
              "strict_comparison": "not_run", "render_comparison": "not_run"}
    if not original.reobserve_selector():
        return {**result, "status": "original_unverified", "reason": "selector_before"}
    phase = "port_offer"
    try:
        # The same two owned processes, with the original freshly reobserved.
        expected_view = (_state_key(_title_state()), tuple(sorted(PAIR)), False, False)
        view = _discovery_view(profile, port, include_catalog=True)
        if (_header(profile, "right", port.header) != "ready" or view != expected_view
                or not callable(port.actions.get("free_play"))):
            raise Refused("explore_view")
        phase = "port_action"
        progress("port_semantic_action")
        rows = _read_action_trace(profile, "right", port.actions["free_play"])
        if len(rows) != 2 or rows[0] != accepted_action("free_play"):
            raise Refused("explore_action_receipt")
        scene = rows[-1]["fields"].get("scene")
        phase = "port_settlement"
        after = _discovery_view(profile, port, include_catalog=True)
        if (scene not in HY_STATES or _state_key(rows[-1]) != after[0]
                or after[2:] != (False, False) or port.history != ["free_play"] or rows[-1]["t_us"] != 0):
            raise Refused("explore_settlement")
        progress("port_semantic_ready")
        result["port"] = {"action_accepted": True, "scene": scene,
                          "cpu_settled": True, "catalog_complete": False}
        # Do not substitute the already latched native result for a fresh
        # closed UI pump, or allow a replaced right destination.
        if not original.reobserve_selector():
            return {**result, "status": "original_unverified", "reason": "selector_after"}
        result["original"]["selector_revalidated"] = True
        phase = "port_revalidate"
        if _discovery_view(profile, port, include_catalog=True) != after:
            raise Refused("explore_settlement")
        result["status"] = ("same_semantic_destination" if scene == result["original"]["scene"]
                            else "different_semantic_destination")
    except Exception:
        result["reason"] = phase
    return result


def _retained_natural_followup(profile, port, original, natural, progress):
    """Continue from the actual left selector, not a replayed title or chart."""
    result = {"status": "original_unverified", "action": "play", "lifecycle": "retained_pair",
              "strict_comparison": "not_run", "render_comparison": "not_run",
              "judgment_comparison": "not_run"}
    phase = "selector_offer"
    performed = False
    if natural.disabled:
        return {**result, "reason": natural.install_failure}
    try:
        if not natural.prepare_play(original.live, original.bound["id"], original.offers, original._alive):
            return {**result, "reason": phase}
        selected = natural.config["tag"]  # Exact actual source row witnessed by the fresh native offer.
        result["original"] = {"selection": selected, "play_candidate": True,
                              "host_attributed": False, "catalog_complete": False}
        phase = "port_offer"
        view = _discovery_view(profile, port, include_catalog=True)
        fields = dict(view[0][1])
        if (port.history != ["free_play"] or view[2:] != (False, False)
                or fields.get("scene") != "song_select"):
            raise Refused("explore_view")
        result["port"] = {"selection": fields.get("selection"), "play_candidate": "play" in view[1],
                          "catalog_complete": False}
        if fields.get("selection") != selected:
            return {**result, "status": "different_selection", "reason": phase}
        if "play" not in view[1] or not callable(port.actions.get("play")):
            return {**result, "status": "port_unverified", "reason": phase}
        port_phase, port_status = "port_revalidate", None

        def observe_during(read_perform):
            nonlocal port_phase, port_status
            result["original"]["pointer_pair_submitted"] = True
            read_started = False

            def consume_original():
                nonlocal read_started
                if not read_started:
                    read_started = True
                    try:
                        read_perform()
                    except Exception:
                        pass  # An unavailable original never fabricates a receipt.

            def on_submitted():
                result["port"]["request_submitted"] = True
                # The normal P command is already in the owned Godot child;
                # its reader remains active during this actual native wait.
                consume_original()

            try:
                if _discovery_view(profile, port, include_catalog=True) != view:
                    raise Refused("explore_view")
                port_phase = "port_play"
                progress("port_rhythm_action")
                rows = _read_action_trace(profile, "right", partial(port.actions["play"], on_submitted=on_submitted))
                if len(rows) != 2 or rows[0] != accepted_action("play"):
                    raise Refused("explore_action_receipt")
                port_phase = "port_rhythm_settlement"
                after = _discovery_view(profile, port, include_catalog=True)
                final = rows[-1]["fields"]
                if (_state_key(rows[-1]) != after[0] or after[2:] != (False, False)
                        or port.history != ["free_play", "play"] or rows[-1]["t_us"] != 0
                        or not result["port"].get("request_submitted")
                        or _discovery_view(profile, port, include_catalog=True) != after):
                    raise Refused("explore_settlement")
                result["port"].update(action_accepted=True, scene=final.get("scene"), cpu_settled=True)
                port_status = ("same_semantic_destination" if final == {"scene": "rhythm_ready", "selection": selected}
                               else "different_semantic_destination")
                progress("port_rhythm_ready")
            except Exception:
                pass  # Preserve this side's first fixed refusal, still read original.
            finally:
                consume_original()  # A rejected/stale right offer submitted nothing.

        phase = "original_play"
        if natural.play(original.live, original.offers, original._alive, progress,
                        observe_during=observe_during) != "perform":
            return {**result, "reason": phase}
        performed = True
        result["original"]["phase3_returned"] = True
        if port_status is None:
            result.update(status="port_unverified", reason=port_phase)
        else:
            result["status"] = port_status
    except Exception:
        result.update(status="port_unverified" if phase.startswith("port_") else "original_unverified", reason=phase)
    finally:
        # Retain the original until the actual native judgment and bounded
        # canvas window, even if the right request is refused. No new input.
        if performed:
            try:
                if not natural.finish(original.live, original._alive):
                    result.update(status="original_unverified", reason="original_natural_window")
            except Exception:
                result.update(status="original_unverified", reason="original_natural_window")
    return result


def _natural_trace(packet, side, expected_score=0):
    if type(packet) is not dict or "records" not in packet:
        return None
    trace = validate_canvas({k: v for k, v in packet.items() if k != "records"}, packet["records"])
    source, _, anchors, score, _ = trace
    return (trace if source == side and score == expected_score and set(anchors) == {"judgment", "window_end"}
            and anchors["judgment"] < anchors["window_end"] else None)


_CANVAS_COLLECTOR_STATES = frozenset({"incomplete", "complete", "canvas_wire", "canvas_time", "canvas_clock",
    "canvas_gap", "canvas_sequence", "canvas_crop_layout", "canvas_anchor", "canvas_canceled", "canvas_optics"})
_CANVAS_COUNTS = ("handoffs", "fresh_crops", "identified_frames")


def _capture_validity(packet, side, expected_score, summary=None, *, optics=None):
    """One closed side's capture evidence, not a paired visual verdict."""
    unknown = {"status": "unknown", "reason": "trace_unavailable"}
    collector = {}
    if side == "original":
        # Even a partial collector describes only the admitted prefix, never
        # a complete trace. Its bounded counts are not comparable to GPU FPS.
        if (type(summary) is not dict or summary.keys() != {"state", "note", *_CANVAS_COUNTS}
                or type(summary["state"]) is not str or summary["state"] not in _CANVAS_COLLECTOR_STATES
                or any(type(summary[k]) is not int for k in _CANVAS_COUNTS)
                or not 0 <= summary["identified_frames"] <= summary["fresh_crops"] <= summary["handoffs"] <= 256
                or summary["note"] != ("identified" if summary["identified_frames"] else "unidentified")):
            return {"status": "unknown", "reason": "collector_unverified"}
        collector = {"collector": {k: summary[k] for k in ("state", *_CANVAS_COUNTS)}}
        if summary["state"] != "complete":
            return {"status": "unknown", "reason": summary["state"], **collector}
    if packet is None:
        return {**unknown, **collector}
    try:
        if (type(packet) is not dict or type(packet.get("records")) is not list
                or len(packet["records"]) > (258 if side == "original" else 83)
                or type(expected_score) is not int):
            raise TraceError("trace_scope_unverified")
        trace = _natural_trace(packet, side, expected_score)
        if trace is None:
            raise TraceError("trace_scope_unverified")
        frames = len(trace[1])
        identified = sum(dy is not None for _, dy in trace[1])
        if (not frames or side == "original" and
                (frames, identified) != (summary["handoffs"], summary["identified_frames"])):
            raise TraceError("trace_scope_unverified")
        checked = analyze_canvas(trace)
    except (TraceError, KeyError, TypeError, ValueError):
        return {"status": "unknown", "reason": "trace_unverified"}
    # Only fixed analyzer labels and counts, no timestamps, displacement
    # samples, note geometry, or raw records. Inconclusive remains explicit.
    # Sample coverage is relative to this side's verified judgment, not a
    # wall-clock frame rate. A dirty handoff or ROI observation is not every
    # presented frame. Missing baseline/sample times remain None.
    judged, ending = (trace[2][name] for name in ("judgment", "window_end"))
    before = [(t, dy) for t, dy in trace[1] if t < judged]
    after = [(t, dy) for t, dy in trace[1] if t >= judged]
    coverage = {
        "frames_before_judgment": len(before), "frames_at_or_after_judgment": len(after),
        "identified_before_judgment": sum(dy is not None for _, dy in before),
        "identified_at_or_after_judgment": sum(dy is not None for _, dy in after),
        "last_pre_to_judgment_us": judged - before[-1][0] if before else None,
        "judgment_to_first_post_us": after[0][0] - judged if after else None,
        "judgment_to_last_post_us": after[-1][0] - judged if after else None,
        "judgment_to_window_end_us": ending - judged, "max_gap_us": checked["max_gap_us"],
    }
    validity = {"status": "validated_trace", "frames": frames, "identified_frames": identified,
                "motion": checked["motion"], "issues": checked["issues"], "coverage": coverage, **collector}
    unmatched = NATURAL_OPTICS_UNMATCHED if side == "original" else _HY_PORT_OPTICS_UNMATCHED
    diagnostic = bounded_natural_optics(optics, before, after, unmatched)
    if diagnostic is not None:
        crop_missing = diagnostic["post"].get("no_crop", 0) + (diagnostic["last_pre"] == "no_crop")
        if side != "original" or crop_missing <= summary["handoffs"] - summary["fresh_crops"]:
            validity["optics"] = diagnostic
    return validity


def _host_receipt_timing(left, right):
    # These two windows are local host perf_counter_ns arrivals from the
    # retained original collector and owned port reader, not child ticks.
    # Never align or export the absolute timestamps, or call this scanout.
    def valid(value):
        return (type(value) is tuple and len(value) == 2 and all(type(t) is int for t in value)
                and 0 <= value[0] < value[1])
    if not valid(left) or not valid(right):
        return None, None

    def signed_us(ns):
        return (1 if ns >= 0 else -1) * (abs(ns) // 1000)

    intersection = min(left[1], right[1]) - max(left[0], right[0])
    return max(0, intersection // 1000), {
        "basis": "host_receipt_envelope",
        "relation": "overlap" if intersection > 0 else "disjoint" if intersection < 0 else "touching",
        "original_span_us": (left[1] - left[0]) // 1000,
        "godot_span_us": (right[1] - right[0]) // 1000,
        "godot_minus_original_open_us": signed_us(right[0] - left[0]),
        "godot_minus_original_close_us": signed_us(right[1] - left[1]),
        "disjoint_gap_us": max(0, -intersection) // 1000,
    }


def _seal_natural_observation(result, natural, port):
    # No raw frame, native worker/window, coordinates or trace records in the
    # public report. Both independent owners have already closed.
    phase3 = result.get("original", {}).get("phase3_returned") is True
    right_accepted = result.get("port", {}).get("action_accepted") is True
    if not phase3 and not right_accepted:
        return result
    validity = result["capture_validity"] = {
        "original": {"status": "unknown", "reason": "native_receipt_unverified"},
        "godot": {"status": "unknown", "reason": "window_unavailable"},
    }
    source = natural.sealed_result() if phase3 else None
    if source is None:
        if phase3:
            result.update(status="original_unverified", reason="original_natural_close")
    else:
        result["original"]["natural_judgment"] = source["receipt"]
        receipt = source["receipt"]
        validity["original"] = _capture_validity(source.get("trace"), "original",
            receipt["score_after"] - receipt["score_before"], source.get("canvas_summary"),
            optics=source.get("optics"))
    if not right_accepted:
        return result
    try:
        right = port.closed_action_window
        if type(right) is not dict or right.get("status") != "observed":
            # Preserve only the already admitted, closed refusal vocabulary.
            # Unknown or malformed data never becomes a public diagnostic.
            if (type(right) is dict and right.keys() == {"status", "reason"}
                    and right["status"] == "not_run" and type(right["reason"]) is str
                    and right["reason"] in _HY_NATURAL_WINDOW_REFUSALS):
                result["port"]["natural_window"] = {"status": "not_run", "reason": right["reason"]}
                validity["godot"] = {"status": "unknown", "reason": right["reason"]}
            return result
        if right.keys() not in ({"status", "receipt", "trace"}, {"status", "receipt", "trace", "optics"}):
            return result
        receipt = right["receipt"]
        right_bytes = BytesIO(("HY_RHYTHM_PORT=" + json.dumps(receipt) + "\n").encode("ascii"))
        # Independently validate the same existing scalar receipt grammar even
        # when no original receipt can reach the paired reader.
        receipt_trace(right_bytes, "right")
        right_bytes.seek(0)
        result["port"]["natural_judgment"] = receipt
        validity["godot"] = _capture_validity(right["trace"], "godot",
            receipt["score_after"] - receipt["score_before"], optics=right.get("optics"))
        if source is None:
            return result
        left_bytes = BytesIO(("HY_RHYTHM_NATURAL=" + json.dumps(source["receipt"]) + "\n").encode("ascii"))
        result["judgment_comparison"] = compare_receipts(left_bytes, right_bytes)["status"]
        if result["judgment_comparison"] == "not_run":
            return result  # The existing exact same-chart profile join is a prerequisite for ROI comparison.
        a, b = _natural_trace(source.get("trace"), "original"), _natural_trace(right.get("trace"), "godot")
        if a is not None and b is not None:
            canvas = compare_canvas(a, b)
            overlap, timing = _host_receipt_timing(source.get("host_window"),
                                                    getattr(port, "closed_natural_host_window", None))
            result["natural_canvas"] = {"scope": "first_l_composed_note_roi",
                "relation": canvas["relation"], "original_motion": canvas["original"]["motion"],
                "godot_motion": canvas["godot"]["motion"], "host_receipt_overlap_us": overlap}
            if timing is not None:
                result["natural_canvas"]["host_receipt_timing"] = timing
            # Independent semantic/ROI observations can remain useful;
            # the existing concurrent criterion still needs positive host
            # capture-window overlap, and qualified optics on each side.
            if overlap and canvas["relation"] in {"observed_difference", "observed_timing_difference",
                                                  "no_resolved_difference_observed"}:
                result["render_comparison"] = canvas["relation"]
    except (Refused, TraceError, KeyError, TypeError, ValueError):
        pass
    return result


def _retained_followup(profile, diagnostics, pair, progress, original, action, *, natural=None):
    if "advisory" not in pair and "port" in pair:
        pair["advisory"] = _observe_semantic_destination(
            profile, pair["port"], diagnostics, action, progress, original=original)
        if (natural is not None and pair["advisory"] is not None
                and pair["advisory"]["status"] == "same_semantic_destination"):
            pair["rhythm"] = _retained_natural_followup(profile, pair["port"], original, natural, progress)


@contextmanager
def _guarded_port(factory, diagnostics, progress):
    """Preserve an owned normal close even when the prepared peer refuses."""
    phase = "port_validate"
    body_error = None

    def advance(step):
        nonlocal phase
        phase = step
        progress(step)

    try:
        with factory(progress=advance) as port:
            try:
                yield port
            except Exception as exc:
                body_error = exc
                # The authenticated parked child (including the Windows
                # console wrapper's actual Godot child) must get its normal
                # non-action shutdown, even when the other factory refuses.
                advance("port_abort_close")
                try:
                    # Already broken or unparked sessions cannot send X.
                    # OwnedPort.close() checks that existing gate itself.
                    port.close()
                except Exception as close_error:
                    diagnostics["port_abort_close_failure"] = _failure(phase, close_error)
                else:
                    if port._closed is True:
                        progress("port_abort_closed")
                    else:
                        diagnostics["port_abort_close_failure"] = _failure(phase, reason="explore_action_receipt")
                raise
        # Only after the ordinary owned right context retired normally.
        # The counts are finite observation outcomes (including replays),
        # never a comparison gate, distinct actions or parity verdict.
        outcomes = getattr(port, "natural_outcomes", None)
        if getattr(port, "_closed", False) is True and type(outcomes) is dict and outcomes and all(
                k in HY_PORT_NATURAL_OUTCOMES and type(v) is int and 0 < v <= 65535 for k, v in outcomes.items()):
            totals = diagnostics.setdefault("port_natural_outcomes", {})
            for key, count in outcomes.items():
                totals[key] = min(65535, totals.get(key, 0) + count)
        outcomes = getattr(port, "motion_outcomes", None)
        if getattr(port, "_closed", False) is True and type(outcomes) is dict and outcomes and all(
                k in HY_PORT_MOTION_OUTCOMES and type(v) is int and 0 < v <= 65535 for k, v in outcomes.items()):
            totals = diagnostics.setdefault("port_motion_window_outcomes", {})
            for key, count in outcomes.items():
                totals[key] = min(65535, totals.get(key, 0) + count)
    except Exception as exc:
        if body_error is not None:
            if exc is not body_error:
                diagnostics["port_failure"] = _failure(phase, exc)
                raise body_error from None
            raise
        diagnostics["port_failure"] = _failure(phase, exc)
        if isinstance(exc, Refused):
            raise
        raise Refused("adapter_unavailable") from exc


@contextmanager
def _retained_port(godot, profile, game, *, port_tree, project, diagnostics, progress, pair, natural=None):
    advisory = None
    rhythm_observation = None
    diagnostics.pop("rhythm_observation", None)
    diagnostics.pop("semantic_observation", None)
    pair.clear()
    try:
        options = {"diagnostic": True, "rhythm_entry": True, "natural_window": True} if natural is not None else {}
        factory = partial(start_hy_authored_pointer_port, godot, profile, game,
                          port_tree=port_tree, project=project, **options)
        with _guarded_port(factory, diagnostics, progress) as port:
            pair["port"] = port
            yield port
            if diagnostics.get("owned_close_completed") is True and not diagnostics.get("original_cleanup_failure"):
                advisory = pair.get("advisory")
                rhythm_observation = pair.get("rhythm")
        if advisory is not None and port._closed is True:
            diagnostics["semantic_observation"] = advisory
            if rhythm_observation is not None and natural is not None:
                diagnostics["rhythm_observation"] = _seal_natural_observation(rhythm_observation, natural, port)
    finally:
        pair.clear()


def _control_explore_budget(expanded, frontier_hints=()):
    if type(expanded) is not bool or type(frontier_hints) is not tuple or frontier_hints and not expanded:
        raise Refused("scope_unverified")
    if frontier_hints:
        # This is only the same bounded core's scheduling input. Validate
        # again for trusted direct callers, before any game launch.
        if (any(type(path) is not tuple or any(type(action) is not str for action in path)
                for path in frontier_hints) or parse_hints(encode_hints(frontier_hints)) != frontier_hints):
            raise Refused("scope_unverified")
    if not expanded:
        return {"max_edges": 8, "max_depth": 3}
    # Existing owner-only private Release job has 55 minutes. Stop starting
    # pairs/replay/retained actions at 20 minutes of exploration, reserving
    # ample time for independently bounded startup, an in-flight action,
    # closure, collection, and the existing job setup.
    budget = {"max_edges": MAX_EXPLORE_EDGES, "max_depth": MAX_EXPLORE_DEPTH,
              "fair_branches": True, "time_budget_seconds": 20 * 60}
    if frontier_hints:
        budget["frontier_hints"] = frontier_hints
    return budget


def outcome(game, godot, run, codec, *, root=ROOT, natural_reference=None, control_catalog=False, control_identity=False,
            opening_skip=False, control_drag=False, audio_starts=False, expanded_exploration=False,
            logical_motion=False, audio_roles=False, audio_bgm_current=False, frontier_hints=()):
    installed = root / "native/bin/windows/urgal_native.dll"
    diagnostic = {"title_candidates": [], "unsupported_in_scope": [], "action": None,
                  "owned_close_completed": False}
    failure, cleanup_failure = None, None
    report, code = {"status": "not_run", "first": {"kind": "smoke_unavailable"}}, 2
    install_attempted = False
    phase = "bootstrap_paths"

    def progress(label):
        # Only code-defined capture lifecycle labels come through here.
        print("HY_TITLE_EXPLORER_PHASE=" + label, file=sys.stderr, flush=True)

    try:
        budget = _control_explore_budget(expanded_exploration, frontier_hints)
        game, godot, run, codec = (path.resolve(strict=True) for path in (game, godot, run, codec))
        temp = Path(os.environ["RUNNER_TEMP"]).resolve(strict=True)
        if (run.parent != temp or game != run / "game"
                or godot != run / "godot/Godot_v4.7-stable_win64_console.exe"
                or codec != run / "urgal-native/Release/urgal_native.dll" or installed.exists()):
            raise Refused("scope_unverified")
        # The caller restored the exact archive; the native factory re-pins EXE and INI.
        phase = "bootstrap_env"
        env = isolated_env(run, "title-explore-bootstrap")
        phase = "bootstrap_tree"
        code, receipt = invoke(["git", "rev-parse", "HEAD^{tree}"], root, run, env, timeout=10, capture=True)
        if code or invoke(["git", "diff", "--quiet", "HEAD", "--"], root, run, env, timeout=10)[0]:
            raise Refused("unsupported_fingerprint")
        tree = receipt.strip().decode("ascii", errors="replace")
        control_catalog = control_catalog or control_identity
        if ((opening_skip or control_drag or audio_starts or logical_motion) and not control_identity
                or type(expanded_exploration) is not bool
                or expanded_exploration and not (control_identity and opening_skip)):
            raise Refused("scope_unverified")
        if control_catalog and natural_reference is not None:
            raise Refused("scope_unverified")
        profile = title_profile(tree, control_catalog=control_catalog, control_identity=control_identity,
                                control_drag=control_drag, audio_starts=audio_starts, logical_motion=logical_motion, audio_roles=audio_roles, audio_bgm_current=audio_bgm_current)
        natural = None
        if natural_reference is not None:
            phase = "bootstrap_natural"
            reference = natural_reference.resolve(strict=True)
            if reference != run / "urgal-native/Release/urgal_hy_first_l_refs.dll":
                raise Refused("scope_unverified")
            try:
                natural = RetainedNatural.prepare(game, reference)
            except (OSError, ValueError, KeyError, AttributeError):
                # The exact scoped helper path was verified, but this optional
                # chart/reference preparation failed before either child exists.
                # Preserve the independent default title lane; no rhythm action.
                diagnostic["rhythm_provider"] = {"status": "unavailable",
                                                 "reason": "natural_preparation_unavailable"}
        phase = "bootstrap_prepare"
        if invoke([sys.executable, str(root / "tools/prepare_entis_player.py")],
                  root, run, env, timeout=55)[0]:
            raise Refused("prepare_nonzero")
        phase = "bootstrap_import"
        if invoke([str(godot), "--headless", "--audio-driver", "Dummy", "--path", str(root),
                   "--editor", "--import", "--quit"], root, run, env, timeout=120)[0]:
            raise Refused("import_nonzero")
        phase = "bootstrap_codec"
        installed.parent.mkdir(parents=True, exist_ok=True)
        install_attempted = True
        shutil.copyfile(codec, installed)
        phase = "explore"
        if control_catalog:
            # Both factories publish independently observed action catalogs to
            # the same explorer. No chosen title action or scripted route.
            diagnostic = {"admission": "live_control_identity" if control_identity else "live_control_catalog",
                          "catalog_complete": False,
                          "scope": ("semantic_state_nine_config_tracks_audio_starts_and_logical_motion" if logical_motion and control_drag and audio_starts else
                                    "semantic_state_and_nine_config_tracks_and_logical_motion" if logical_motion and control_drag else
                                    "semantic_state_audio_starts_and_logical_motion" if logical_motion and audio_starts else
                                    "semantic_state_and_logical_motion" if logical_motion else
                                    "semantic_state_nine_config_tracks_and_audio_starts" if control_drag and audio_starts else
                                    "semantic_state_and_nine_config_track_values_only" if control_drag else
                                    "semantic_and_audio_starts" if audio_starts else "semantic_state_only"),
                          "physical_host_attribution": "not_run",
                          "media_comparison": ("audio_starts_clock_roi_and_natural_judgment_only" if audio_starts and logical_motion else
                                               "clock_roi_and_natural_judgment_only" if logical_motion else
                                               "audio_starts_only" if audio_starts else "not_run"),
                          "catalog_max_candidates": 0, "catalog_max_unmapped": 0,
                          "native_click_observed": 0, "fresh_successor_observed": 0}
            if audio_bgm_current:
                diagnostic["bgm_current_comparison"] = "pre_action_current_menu_slot_playing_only"
            if audio_roles:
                diagnostic["role_media_comparison"] = "role_starts_only_source_identity_unverified"
            cold_ini = ColdReplayIni(game, run)
            if expanded_exploration and logical_motion:
                # Once per existing owner-expanded run, from its already
                # verified staged executable. Technical code anchors only;
                # not a second run, action, raw resource, or paint verdict.
                diagnostic["rhythm_paint_code"] = cold_ini.review_musicu_paint_code()
            left_factory = partial(start_hy_original_control, game, profile, progress, diagnostic, cold_ini=cold_ini,
                                   **({"control_identity": True} if control_identity else {}),
                                   **({"opening_skip": True} if opening_skip else {}),
                                   **({"audio_starts": True} if audio_starts else {}),
                                   **({"audio_roles": True} if audio_roles else {}),
                                   **({"audio_bgm_current": True} if audio_bgm_current else {}),
                                   **({"logical_motion": True} if logical_motion else {}))
            right_factory = (partial(start_hy_authored_control_identity_port, godot, profile, game,
                                     port_tree=tree, dfm_source_sha=EXE_SHA256, project=root,
                                     **({"audio_starts": True} if audio_starts else {}),
                                   **({"audio_roles": True} if audio_roles else {}),
                                   **({"audio_bgm_current": True} if audio_bgm_current else {}),
                                   **({"logical_motion": True} if logical_motion else {}))
                             if control_identity else
                             partial(start_hy_authored_pointer_port, godot, profile, game,
                                     port_tree=tree, project=root, diagnostic=True,
                                     album_entry=True, rhythm_entry=True))
            # The right is prepared first. It must not open against settings
            # left behind by an unclosed or refused previous original pair.
            def fresh_right(*, progress):
                cold_ini.ready()
                return right_factory(progress=progress)

            compare_options = dict(_HY_CONTROL_VALUE_COMPARE) if control_drag else {}
            if audio_starts:
                compare_options.update(_HY_AUDIO_ROLE_COMPARE if audio_roles else _HY_AUDIO_COVERAGE_COMPARE)
                if audio_bgm_current:
                    compare_options["optional_event_domains"] = {**compare_options["optional_event_domains"], **_HY_BGM_CURRENT_DOMAIN}
                    compare_options["ordered_event_domains"] = (*compare_options["ordered_event_domains"], *_HY_BGM_CURRENT_DOMAIN)
                if control_drag:
                    compare_options["aligned_payload_keys"] = {
                        **compare_options.get("aligned_payload_keys", {}), "hy.audio.started": ("phase", "channel")}
            if logical_motion:
                compare_options["aligned_payload_keys"] = {
                    **compare_options.get("aligned_payload_keys", {}), **MOTION_KEYS}
                compare_options["unverified_payload_fields"] = {
                    **compare_options.get("unverified_payload_fields", {}), **MOTION_UNKNOWN}
            if expanded_exploration:
                diagnostic["exploration_budget"] = {key: value for key, value in budget.items()
                                                    if key != "frontier_hints"}
                if frontier_hints:
                    diagnostic["frontier_hint_count"] = len(frontier_hints)
            report = explore(profile, left_factory, partial(_guarded_port, fresh_right, diagnostic, progress),
                             prepare_right_first=True, continuous=True,
                             report_extra_actions=True, prune_unpaired_actions=True, **budget, **compare_options)
            code = {"pass": 0, "diff": 1}.get(report["status"], 2)
        else:
            pair = {}
            report = explore(profile, partial(start_hy_original_title, game, profile, diagnostic, progress,
                                     semantic_followup=partial(_retained_followup, profile, diagnostic, pair, progress,
                                                               natural=natural),
                                     **({"natural": natural} if natural is not None else {})),
                             partial(_retained_port, godot, profile, game, port_tree=tree, project=root,
                                     diagnostics=diagnostic, progress=progress, pair=pair,
                                     **({"natural": natural} if natural is not None else {})),
                             max_edges=1, max_depth=1, prepare_right_first=True, continuous=True,
                             report_extra_actions=True)
            code = smoke_exit(report, diagnostic)
    except Exception as exc:
        failure = _failure(phase, exc)
    finally:
        if install_attempted:
            try:
                installed.unlink(missing_ok=True)
            except OSError as exc:
                cleanup_failure = _failure("codec_cleanup", exc)

    # Preserve the explorer's report and native evidence even if a later
    # owned cleanup refuses. The process exit still fails closed.
    if (failure or cleanup_failure or diagnostic.get("original_cleanup_failure")
            or diagnostic.get("port_abort_close_failure")
            or (diagnostic.get("port_failure") or {}).get("phase") in PORT_CLEANUP_PHASES):
        code = 2
    result = {"comparison": report, "native": diagnostic}
    if failure:
        result["failure"] = failure
    if cleanup_failure:
        result["cleanup_failure"] = cleanup_failure
    return result, code


def smoke_exit(report, diagnostic):
    # 3 means native observation plus an intentional comparison refusal,
    # never a paired pass or a cleanup/readiness failure masked as evidence.
    if (diagnostic.get("original_cleanup_failure") or diagnostic.get("port_abort_close_failure")
            or (diagnostic.get("port_failure") or {}).get("phase") in PORT_CLEANUP_PHASES):
        return 2
    if report["status"] == "diff":
        return 1
    action = diagnostic["action"]
    deliberate_refusal = {"path": ("free_play",), "status": "not_run",
                          "first": {"kind": "explore_action_receipt", "side": "left"}}
    return (3 if diagnostic["owned_close_completed"] and action and action["status"] == "native_observed"
            and action["selector_ready"] and deliberate_refusal in report["results"] else 2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("game", "godot", "run", "codec"):
        parser.add_argument(name, type=Path)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--natural-reference-reader", type=Path)
    modes.add_argument("--control-catalog", action="store_true")
    modes.add_argument("--control-identities", action="store_true")
    modes.add_argument("--control-identities-audio", action="store_true")
    parser.add_argument("--dismiss-startup-opening", action="store_true")
    parser.add_argument("--control-drags", action="store_true")
    parser.add_argument("--expanded-exploration", action="store_true",
                        help="Opt in to fair original-led exploration within the existing private Release job budget")
    parser.add_argument("--logical-motion", action="store_true", help="Compare independently observed logical motion after raw story waits")
    parser.add_argument("--frontier-hints", default="",
                        help="Bounded previously discovered semantic paths, priority only")
    parser.add_argument("--control-audio-roles", action="store_true", help="Compare owned voice and numbered-SE Play success, not source identity")
    parser.add_argument("--control-bgm-current", action="store_true", help="Compare current menu BGM slot playing status before ordinary input, not PCM or source identity")
    args = parser.parse_args()
    raw = args.control_identities or args.control_identities_audio
    if args.control_audio_roles and not args.control_identities_audio:
        parser.error("--control-audio-roles requires --control-identities-audio")
    if args.control_bgm_current and not args.control_identities_audio:
        parser.error("--control-bgm-current requires --control-identities-audio")
    if args.logical_motion and not raw:
        parser.error("--logical-motion requires --control-identities")
    if args.dismiss_startup_opening and not raw:
        parser.error("--dismiss-startup-opening requires --control-identities")
    if args.control_drags and not raw:
        parser.error("--control-drags requires --control-identities")
    if args.expanded_exploration and not (raw and args.dismiss_startup_opening):
        parser.error("--expanded-exploration requires --control-identities and --dismiss-startup-opening")
    try:
        frontier_hints = parse_hints(args.frontier_hints)
        _control_explore_budget(args.expanded_exploration, frontier_hints)
    except Refused:
        parser.error("--frontier-hints requires valid bounded paths and --expanded-exploration")
    result, code = outcome(*(getattr(args, name) for name in ("game", "godot", "run", "codec")),
                           natural_reference=args.natural_reference_reader,
                           control_catalog=args.control_catalog, control_identity=raw,
                           opening_skip=args.dismiss_startup_opening, control_drag=args.control_drags,
                           audio_starts=args.control_identities_audio, logical_motion=args.logical_motion, audio_roles=args.control_audio_roles, audio_bgm_current=args.control_bgm_current,
                           expanded_exploration=args.expanded_exploration,
                           frontier_hints=frontier_hints)
    print(json.dumps(result, separators=(",", ":")), flush=True)
    # The dedicated Windows CLI owns and has closed its capture sessions;
    # Frida native provider shutdown is not a game cleanup witness.
    if os.name == "nt":
        os._exit(code)
    return code


if __name__ == "__main__":
    raise SystemExit(main())
